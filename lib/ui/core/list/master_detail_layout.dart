import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show HorizontalDragGestureRecognizer;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/nav_history_controller.dart';
import 'package:admin/app/services.dart';
import 'package:admin/ui/features/clients/widgets/client_limit.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/list/master_detail_nav_scope.dart';
import 'package:admin/ui/core/list/narrow_pane_transition.dart';
import 'package:admin/ui/core/utils/history_back.dart';
import 'package:admin/ui/core/utils/text_input_focus.dart';
import 'package:admin/ui/core/widgets/hidden_shell_navigator.dart';
import 'package:admin/ui/core/widgets/last_frame_boundary.dart';
import 'package:admin/ui/core/widgets/shortcut_tooltip.dart';
import 'package:admin/ui/core/utils/router_state.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/quick_create.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/utils/session_permissions.dart';
import 'package:admin/ui/core/widgets/empty_state.dart';
import 'package:admin/ui/features/help/open_help.dart';

// Re-exported so existing `master_detail_layout.dart` imports of these two
// keep working; they live in their own leaf so the detail scaffold and tab
// strip can read them without pulling in this file's graph.
export 'package:admin/ui/core/list/master_detail_nav_scope.dart'
    show MasterDetailNavController, MasterDetailNavScope;

/// How long the pane takes to slide away when closed to the list: the
/// opening slide's 220 ms on touch, 120 ms with a pointer, where the close
/// is a key press the user is waiting on (docs/motion-and-haptics.md § A
/// pane's record and editor appear in a 90 ms fade with a pointer). Reduced
/// motion skips it altogether.
Duration get kPaneCloseSlide => Env.isTouchPrimary
    ? const Duration(milliseconds: 220)
    : const Duration(milliseconds: 120);

/// Slide-over master-detail used by every entity route block on wide
/// desktop windows. The list **always** renders at full width; the
/// detail / edit / create floats above it as a pane pinned to the
/// end edge (the right, or the left in a right-to-left locale) —
/// Notion / Slack-thread / iOS-Files style.
///
///   * `/<entity>`               → bare URL, no pane, list full width.
///   * `/<entity>/:id`           → list full width + detail pane on top.
///   * `/<entity>/:id/edit`      → list full width + edit pane on top.
///   * `/<entity>/new`           → list full width + create pane on top.
///   * `?view=full`              → pane fills the window, list hidden
///                                  (mounted offstage so its State
///                                  survives a toggle back).
///
/// On narrow viewports (`< Breakpoints.slideOver`) the layout falls
/// back to today's full-page navigation — same as before this widget
/// existed.
class MasterDetailLayout extends StatefulWidget {
  const MasterDetailLayout({
    super.key,
    required this.basePath,
    required this.list,
    required this.rightPane,
    required this.hasPane,
    this.viewMode,
    this.entityType,
  });

  /// Base entity URL — `/transactions`, `/clients`, etc. Used by the
  /// pane's close button to route back to the bare list URL.
  final String basePath;

  /// The list widget. Built once by the enclosing `ShellRoute`'s
  /// pageBuilder and reused across every child route inside this
  /// entity's branch.
  final Widget list;

  /// The right-pane host — go_router's `ShellRoute` `child`, i.e. the
  /// **Navigator** that renders `/x/:id`, `/x/:id/edit` and `/x/new`.
  ///
  /// Always supplied, even on the bare list URL where there is nothing to
  /// show. [hasPane] — not a null check — decides whether it is visible; see
  /// [_hiddenPaneHost] for why it must stay mounted regardless.
  final Widget rightPane;

  /// Whether the URL has navigated past the bare list path, i.e. whether
  /// [rightPane] currently has something to render. Derived from
  /// `state.matchedLocation` by `buildEntityRouteBlock` — the same signal
  /// that used to be encoded as a null [rightPane].
  final bool hasPane;

  /// `?view=full` flag from the URL. Null = slide-over. `'full'` =
  /// list hidden, pane fills window.
  final String? viewMode;

  /// The entity this block lists — only for the empty half of a foldable's
  /// book-posture split, which offers "New `entity`" when the user may create
  /// one. Null offers none (an entity with no create screen).
  final EntityType? entityType;

  @override
  State<MasterDetailLayout> createState() => _MasterDetailLayoutState();
}

/// Entities whose Edit / Create screens default to the slide-over
/// sidebar panel instead of the full-width editor. These have narrow
/// forms that work well alongside the master table; *every other*
/// entity opens Edit / Create full-width on desktop.
///
/// The full-screen choice is deliberately **never remembered** — neither
/// across an app restart nor row-to-row within a session. The user's
/// explicit F-key / expand toggle ([_toggleFullScreenInUrl]) only
/// rewrites the current URL; the next screen resolves fresh from this
/// table.
const Set<String> _kEditDefaultsToSlide = <String>{
  '/products',
  '/transactions',
  '/payments',
  // A name and a switch — a full-width editor would be mostly empty.
  '/documents',
};

/// Whether navigating to [basePath]'s Edit / Create route opens a
/// **full-width** editor (vs. the slide-over panel). Single source of truth
/// shared by [_MasterDetailLayoutState._resolveDesiredMode] and the route
/// block's selected-row suppression (`router.dart`) — a full-width editor
/// covers the list, so the row must not paint "selected" on the way there.
bool editOpensFullWidth(String basePath) =>
    !_kEditDefaultsToSlide.contains(basePath);

/// Where the pane's close/back chrome should navigate. An **edit** form
/// returns to its read-only **detail** parent (`/x/:id`), preserving the pane
/// mode (`?view=full`) so the close reads as an in-pane edit→view content swap
/// with no geometry change. A **detail** (`/x/:id`) or **create** (`/x/new`)
/// form returns to the bare **list** ([basePath]). Every master-detail entity
/// has a detail screen (`buildEntityRouteBlock` asserts it), so an `/edit`
/// route always has a real `/x/:id` parent. Pure for unit testing.
String entityCloseTargetPath({
  required String basePath,
  required String currentPath, // GoRouterState uri.path (no query)
  required bool isFullView, // current uri ?view == 'full'
}) {
  const editSuffix = '/edit';
  if (currentPath.endsWith(editSuffix)) {
    final detail = currentPath.substring(
      0,
      currentPath.length - editSuffix.length,
    );
    return isFullView ? '$detail?view=full' : detail;
  }
  return basePath;
}

/// The entity base path an editor URL sits under: `/quotes/new` → `/quotes`,
/// `/quotes/q_1/edit` → `/quotes`. Companion to [entityCloseTargetPath] for
/// callers that only hold the current URL — notably `EntityEditScaffold`,
/// which lives inside the pane and never receives `basePath`. Pure for
/// unit testing.
String entityBasePathFromEditorPath(String path) {
  const editSuffix = '/edit';
  const newSuffix = '/new';
  if (path.endsWith(newSuffix)) {
    return path.substring(0, path.length - newSuffix.length);
  }
  if (path.endsWith(editSuffix)) {
    final detail = path.substring(0, path.length - editSuffix.length);
    final slash = detail.lastIndexOf('/');
    return slash <= 0 ? detail : detail.substring(0, slash);
  }
  return path;
}

/// A record a phone's AI assistant opened closes back to the chat rather than
/// up to its list: on an iPhone the pane's arrow and the edge swipe are the
/// only back there is (docs/ai-assistant.md § Back to the chat). A create form
/// goes back to the screen it was opened from ([createFormReturns]). False
/// everywhere else.
bool _goesBack(BuildContext context, {required String basePath}) {
  final history = context.read<NavHistoryController?>();
  if (history == null) return false;
  if (!history.backReopens && !createFormReturns(context, basePath: basePath)) {
    return false;
  }
  unawaited(historyBackGuarded(context));
  return true;
}

class _MasterDetailLayoutState extends State<MasterDetailLayout>
    with TickerProviderStateMixin {
  final MasterDetailNavController _navController = MasterDetailNavController();

  /// One key each for the list and the pane root, used in **every** branch
  /// below. A breakpoint flip (a foldable opening or closing, a window
  /// crossing [Breakpoints.slideOver], a phone opening a record) changes the
  /// tree's shape — `Stack` ⇄ `LayoutBuilder`, a bare list ⇄ an `Offstage`
  /// one, `Material` ⇄ `Scaffold` around the pane — and without a key every
  /// such flip remounts the subtree: the list loses its scroll offset, search
  /// text and selection, the pane its focus and shortcut scope. With one key
  /// the element is reparented instead (docs/foldables.md).
  final GlobalKey _listKey = GlobalKey(debugLabel: 'MasterDetailLayout.list');
  final GlobalKey _paneKey = GlobalKey(debugLabel: 'MasterDetailLayout.pane');

  /// Whether anything in the list holds focus — see [_keyedList].
  final FocusNode _listFocus = FocusNode(
    debugLabel: 'MasterDetailLayout.list',
    canRequestFocus: false,
    skipTraversal: true,
  );

  /// [MasterDetailLayout.list] under its stable key, hidden while [offstage].
  /// The `Offstage` is always present (never a bare list in one branch and a
  /// wrapped one in another), so the key's parent chain differs only above it.
  ///
  /// [ExcludeFocus] too: kept alive, the list also kept keyboard focus when a
  /// record covered it — a search field focused beside the record in a
  /// foldable's split stayed focused once the device went flat, with the
  /// keyboard up over the record and every keystroke filtering the invisible
  /// list. A remount used to drop that focus for free.
  ///
  /// `ExcludeFocus` only stops new focus: a field focused beside the record in
  /// the split and then reparented here keeps its focus, so hiding the list
  /// also drops whatever focus is inside it ([_listFocus]).
  Widget _keyedList({required bool offstage}) {
    if (offstage && _listFocus.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _listFocus.hasFocus) {
          FocusManager.instance.primaryFocus?.unfocus();
        }
      });
    }
    // `TickerMode` too, always present for the same key reason: it is the
    // on-stage signal everything under the list reads. A covered list pauses
    // its Drift watches (`GenericListViewModel.setOnStage`, the
    // `OnStageStreamBuilder` labels) instead of re-querying on every save made
    // in the record over it, and catches up once when it is uncovered
    // (docs/offstage-watches.md). It also gives up the `/` search slot and its
    // shortcut hints while covered, as a hidden branch's list does.
    return Offstage(
      offstage: offstage,
      child: TickerMode(
        enabled: !offstage,
        child: ExcludeFocus(
          excluding: offstage,
          child: KeyedSubtree(
            key: _listKey,
            // Tracks focus anywhere in the list; takes none itself.
            child: Focus(
              focusNode: _listFocus,
              canRequestFocus: false,
              skipTraversal: true,
              child: widget.list,
            ),
          ),
        ),
      ),
    );
  }

  /// Tracks whether we've already fired the sticky-mode redirect for
  /// the *current* (basePath, selectedId) tuple. Reset whenever either
  /// changes so each new pane entry gets one redirect attempt — without
  /// this we'd loop redirecting forever on every rebuild.
  String? _lastRedirectKey;

  /// The location the user collapsed to the slide-over themselves (the
  /// pane's expand control, or F). The one bare edit URL the promotion
  /// leaves alone; forgotten once the layout is anywhere else.
  String? _userCollapsedAt;

  /// Drives the slide-over's IN / OUT translate. `0` = pane fully
  /// off-screen past the end edge (or unmounted); `1` = docked. Created in
  /// [initState] (not a lazy field) so the Ticker is never built during
  /// dispose.
  late final AnimationController _slide;
  late final Animation<Offset> _slideOffset;

  /// Drives the slide-over ⇄ full-screen geometry. `0` = slide-over
  /// rect pinned to the end edge; `1` = the pane fills the layout
  /// area. The expand / collapse toggle animates this; row-to-row and
  /// fresh opens snap it.
  late final AnimationController _expand;
  late final Animation<double> _expandCurve;

  /// First-paint flag. Cold-start with a deep-linked pane URL
  /// (`/transactions/tx_42` on app launch) snaps the pane open without
  /// animating — the user didn't click anything, so the slide-in would
  /// feel unmotivated. Subsequent opens animate.
  bool _didFirstSync = false;

  /// Whether the last build laid out the book-posture split, where the pane
  /// never slides — so closing it has no slide-out to wait for.
  bool _inFoldSplit = false;

  // ─── Phone width: the list ⇄ record page transition ───────────────────
  // docs/page-transitions.md. One controller moves both pages — the record
  // in ([NarrowPanePrimary]), the list under it ([NarrowPaneSecondary]) — so
  // nothing on screen runs on its own clock.

  /// `0` = the list, `1` = the record covering it.
  late final AnimationController _narrow;

  /// The record pane's boundary, read for its last frame when a navigation
  /// has already torn the record down ([_overImage]).
  final GlobalKey _narrowPaneBoundary = GlobalKey(
    debugLabel: 'MasterDetailLayout.narrowPane',
  );

  /// The iOS edge swipe back to the list.
  late final HorizontalDragGestureRecognizer _swipe;

  /// A finger is driving [_narrow], or a released swipe is still settling:
  /// the transition follows it linearly, as Flutter's own back swipe does.
  bool _swiping = false;

  /// The live list is painted under the record while it moves.
  bool _listUnderPane = false;

  /// What a record opened over when it was not this list — the screen of
  /// another branch (a dashboard row, a client's invoice) — as its last frame.
  ui.Image? _underImage;

  /// A closed record's last frame, sliding away over the list: by the time
  /// the URL says "list", go_router has already torn the record down.
  ui.Image? _overImage;

  /// Whether this layout was on stage at its last build. Off stage it is a
  /// hidden branch, so a record that appears as it comes back was opened from
  /// somewhere else, not from this list.
  bool _wasOnStage = false;

  /// Where this layout's last build was, to tell a record changed while the
  /// branch was hidden (a dashboard row naming another client) from the
  /// branch simply coming back to the record it was left on (the drawer).
  String? _lastLocation;
  bool _narrowSeeded = false;

  bool get _hasPane => widget.hasPane;
  bool get _isFullScreen => widget.viewMode == 'full';

  /// Whether the pane should be **docked** (`_slide` at 1) vs
  /// translated off-screen (0). True whenever a pane exists on a wide
  /// viewport — deliberately independent of full-screen: [_expand]
  /// (not [_slide]) owns the slide-over ⇄ full-screen geometry, so
  /// entering full-screen must NOT slide the (single, unified) pane
  /// away.
  bool _shouldPaneBeDocked() => Breakpoints.isSlideOver(context) && _hasPane;

  /// Resolve the desired pane mode (`'full'` or `'slide'`) for the
  /// current URL. The redirect logic in [_buildTree] uses this to
  /// decide whether to snap the URL into `?view=full` after the user
  /// opens a row.
  ///
  /// Per-screen-type default (the choice is never remembered — see
  /// [_kEditDefaultsToSlide]):
  ///   - **Edit / Create** (`/edit`, `/new`): full-width on desktop for
  ///     every entity *except* [_kEditDefaultsToSlide] (products, bank
  ///     transactions, payments), whose narrow forms stay in the sidebar
  ///     panel.
  ///   - **Detail**: the sidebar preview.
  ///
  /// An explicit `?view=full` (in-cell link, or the user's F-toggle /
  /// expand button for this exact screen) still wins for that URL only.
  String _resolveDesiredMode(String matchedLocation) {
    if (_isEditOrNew(matchedLocation)) {
      return editOpensFullWidth(widget.basePath) ? 'full' : 'slide';
    }
    return 'slide';
  }

  @override
  void initState() {
    super.initState();
    _slide = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      // The close is awaited before the URL changes (`_closePaneAnimated`),
      // so with a pointer it is kept short: Esc, then the list, at once.
      reverseDuration: kPaneCloseSlide,
    );
    // Mirrored under a right-to-left `textDirection` by the SlideTransition
    // that plays it, so the pane always enters from the end edge.
    _slideOffset = Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero)
        .animate(
          CurvedAnimation(
            parent: _slide,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          ),
        );
    _expand = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    );
    _expandCurve = CurvedAnimation(
      parent: _expand,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    // Hand the animated-close path to the controller so list-tile
    // clicks can request a slide-out via `MasterDetailNavScope.
    // requestClose` (matches the X / Esc behavior).
    _navController.closePane = _closePaneAnimated;
    _narrow = AnimationController(vsync: this)
      ..addStatusListener(_onNarrowStatus);
    _swipe = HorizontalDragGestureRecognizer(debugOwner: this)
      ..onStart = _onSwipeStart
      ..onUpdate = _onSwipeUpdate
      ..onEnd = _onSwipeEnd
      ..onCancel = _onSwipeCancel;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Only reconcile the open/close translate here. `_expand` (slide ⇄
    // full geometry) is NOT synced from didChangeDependencies: a `?view`
    // toggle changes the GoRouterState inherited dependency, so this
    // fires on the same frame as didUpdateWidget — and a null-oldWidget
    // `_syncExpand` would snap `_expand` to the target, clobbering the
    // forward()/reverse() the didUpdateWidget path just started. Cold
    // start is handled by _syncSlideVisibility's first-sync snap;
    // every later change goes through didUpdateWidget's _syncExpand.
    _syncSlideVisibility();
    if (!_narrowSeeded) {
      _narrowSeeded = true;
      // A layout built with a record already open: a cold start (snaps — no
      // boundary has painted yet) or the first visit to this branch, landing
      // on a record (a dashboard row), which opens over the screen it left.
      _narrow.value = widget.hasPane ? 1 : 0;
      if (widget.hasPane) _markPaneOpening();
      if (widget.hasPane && _narrowAnimates) _openNarrow(fromList: false);
    }
  }

  /// Close a drawer left open on the list when a record covers it.
  ///
  /// The list keeps its State under the pane now ([_listKey]) — before, opening
  /// a record on a phone remounted it, which threw an open drawer away. Kept,
  /// that drawer sat open and invisible behind the record: the first Android
  /// back press closed it instead of the record, and the list came back with
  /// it still out. A record opens over an open drawer by a deep link, a widget
  /// tap or a keyboard jump — a drawer tap closes it first.
  void _closeCoveredListDrawer() {
    // Only a window under the rail breakpoint gives the list a drawer.
    if (Breakpoints.isGlobalNavVisible(context)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ScaffoldState? scaffold;
      void visit(Element e) {
        if (scaffold != null) return;
        if (e is StatefulElement && e.state is ScaffoldState) {
          scaffold = e.state as ScaffoldState;
          return;
        }
        e.visitChildren(visit);
      }

      (_listKey.currentContext as Element?)?.visitChildren(visit);
      final found = scaffold;
      if (found != null && found.isDrawerOpen) found.closeDrawer();
    });
  }

  @override
  void didUpdateWidget(MasterDetailLayout oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.hasPane && !oldWidget.hasPane) _closeCoveredListDrawer();
    // Sticky-mode writes are explicit — they only fire from
    // [_toggleFullScreenInUrl]. URL changes here (opening a row,
    // clicking the X, switching entities) reflect routing state and
    // must NOT overwrite the user's last toggle preference, or
    // clicking a fresh row would clobber the sticky map back to null.
    _syncSlideVisibility();
    _syncExpand(oldWidget);
    _syncNarrow(oldWidget);
  }

  @override
  void dispose() {
    _listFocus.dispose();
    _slide.dispose();
    _expand.dispose();
    _narrow.dispose();
    _swipe.dispose();
    _underImage?.dispose();
    _overImage?.dispose();
    super.dispose();
  }

  // ─── Phone width: the list ⇄ record page transition ───────────────────

  /// The pane is being carried in right now — the phone's [_narrow] or the
  /// slide-over's [_slide] running forward — so a record or create page
  /// arriving with it must not also move itself ([PaneArrivalScope]).
  bool _paneArriving() =>
      _paneJustOpened ||
      _narrow.status == AnimationStatus.forward ||
      _slide.status == AnimationStatus.forward;

  /// The pane opened in this frame — moving or, under reduced motion or in a
  /// foldable's split, simply there. Either way its first page arrives with it.
  bool _paneJustOpened = false;

  void _markPaneOpening() {
    _paneJustOpened = true;
    SchedulerBinding.instance.addPostFrameCallback(
      (_) => _paneJustOpened = false,
    );
  }

  /// Whether a record appearing or going away right now should move rather
  /// than cut: a phone-width layout outside a foldable's split, with motion.
  bool get _narrowAnimates =>
      !Breakpoints.isSlideOver(context) &&
      bookFoldOf(context) == null &&
      !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  NarrowPaneStyle get _narrowStyle => NarrowPaneStyle.of(context);

  double get _pixelRatio => MediaQuery.devicePixelRatioOf(context);

  void _syncNarrow(MasterDetailLayout oldWidget) {
    if (!oldWidget.hasPane && widget.hasPane) _markPaneOpening();
    if (oldWidget.hasPane && widget.hasPane) {
      // A hidden branch brought back on another record than the one it was
      // left on: that record was opened from wherever the user just was.
      if (!_wasOnStage &&
          _narrowAnimates &&
          routerStateOf(context).matchedLocation != _lastLocation) {
        _openNarrow(fromList: false);
      }
      return;
    }
    if (oldWidget.hasPane == widget.hasPane) return;
    if (!_narrowAnimates) {
      _swiping = false;
      _narrow.value = widget.hasPane ? 1 : 0;
      return;
    }
    if (widget.hasPane) {
      // On stage, the user was looking at this list; off stage, at another
      // branch's screen.
      _openNarrow(fromList: _wasOnStage);
    } else {
      _closeNarrow();
    }
  }

  /// The record arrives. From this list, the live list moves under it; from
  /// anywhere else, the last frame of the screen the user left does — and
  /// with no such frame (a cold start) the record is simply there.
  void _openNarrow({required bool fromList}) {
    _disposeOverImage();
    if (fromList) {
      _listUnderPane = true;
    } else {
      final under = LastFrameBoundary.captureAncestor(context, _pixelRatio);
      if (under == null) {
        _narrow.value = 1;
        return;
      }
      _disposeUnderImage();
      _underImage = under;
      _narrow.value = 0;
    }
    _swiping = false;
    _narrow.duration = _narrowStyle.openDuration;
    _narrow.forward();
  }

  /// The record goes back to the list. Off stage there is no one to show it
  /// to (a company switch, a branch change); otherwise its last frame slides
  /// away — from wherever a swipe left it — over the live list.
  void _closeNarrow() {
    _disposeUnderImage();
    final over = _wasOnStage
        ? LastFrameBoundary.captureKeyed(_narrowPaneBoundary, _pixelRatio)
        : null;
    if (over == null || _narrow.value == 0) {
      over?.dispose();
      _swiping = false;
      _listUnderPane = false;
      _narrow.value = 0;
      return;
    }
    _disposeOverImage();
    _overImage = over;
    if (_swiping) {
      _narrow.animateBack(
        0,
        duration: kNarrowSwipeSettle,
        curve: kNarrowSwipeSettleCurve,
      );
    } else {
      _narrow.reverseDuration = _narrowStyle.closeDuration;
      _narrow.reverse();
    }
  }

  void _onNarrowStatus(AnimationStatus status) {
    if (!mounted) return;
    switch (status) {
      case AnimationStatus.completed:
        _listUnderPane = false;
        _swiping = false;
        _disposeUnderImage();
      case AnimationStatus.dismissed:
        _swiping = false;
        _disposeOverImage();
      case AnimationStatus.forward || AnimationStatus.reverse:
        break;
    }
    // Which layers paint (the list, a frozen frame) changes at the ends.
    setState(() {});
  }

  void _disposeUnderImage() {
    final image = _underImage;
    _underImage = null;
    // After the frame that stops drawing it.
    if (image != null) {
      SchedulerBinding.instance.addPostFrameCallback((_) => image.dispose());
    }
  }

  void _disposeOverImage() {
    final image = _overImage;
    _overImage = null;
    if (image != null) {
      SchedulerBinding.instance.addPostFrameCallback((_) => image.dispose());
    }
  }

  /// The swipe is offered only where the record is the pane's only page: on
  /// an editor the pane's own Navigator has the detail to swipe back to.
  bool _narrowCanSwipe() {
    if (_narrowStyle != NarrowPaneStyle.cupertino || !widget.hasPane) {
      return false;
    }
    if (_narrow.isAnimating && !_swiping) return false;
    final loc = routerStateOf(context).matchedLocation;
    if (!loc.startsWith(widget.basePath)) return false;
    final rest = loc.substring(widget.basePath.length);
    return '/'.allMatches(rest).length == 1;
  }

  double get _narrowWidth =>
      context.size?.width ?? MediaQuery.sizeOf(context).width;

  bool get _rtl => Directionality.of(context) == TextDirection.rtl;

  void _onSwipeStart(DragStartDetails details) {
    _narrow.stop();
    setState(() {
      _swiping = true;
      _listUnderPane = true;
    });
  }

  void _onSwipeUpdate(DragUpdateDetails details) {
    final dx = details.primaryDelta ?? 0;
    _narrow.value -= (_rtl ? -dx : dx) / _narrowWidth;
  }

  void _onSwipeEnd(DragEndDetails details) {
    var velocity = details.velocity.pixelsPerSecond.dx / _narrowWidth;
    if (_rtl) velocity = -velocity;
    // Flutter's own rule (`_CupertinoBackGestureController.dragEnd`): a fling
    // decides by its direction, a slow release by how far the page has gone.
    final close = velocity.abs() >= 1.0 ? velocity > 0 : _narrow.value < 0.5;
    if (close) {
      _commitSwipeClose();
    } else {
      _settleSwipeOpen();
    }
  }

  void _onSwipeCancel() => _settleSwipeOpen();

  void _settleSwipeOpen() {
    if (_narrow.value >= 1) {
      setState(() {
        _swiping = false;
        _listUnderPane = false;
      });
      return;
    }
    _narrow.animateTo(
      1,
      duration: kNarrowSwipeSettle,
      curve: kNarrowSwipeSettleCurve,
    );
  }

  /// A swipe let go past the point of no return. A create form with unsaved
  /// work comes back first, and its discard prompt decides. Anything else
  /// finishes sliding away live and then navigates — as the wide pane's close
  /// does ([_closePaneAnimated]) — so the URL never changes under a page that
  /// might still come back.
  void _commitSwipeClose() {
    final uri = routerStateOf(context).uri;
    final from = routerStateOf(context).matchedLocation;
    final guarded = uri.path.endsWith('/new') || uri.path.endsWith('/edit');
    // Nor may the page finish sliding off a list it is not going to.
    if (guarded &&
        (context.read<Services>().unsavedChangesGuard.hasUnsaved ||
            createFormReturns(context, basePath: widget.basePath))) {
      _settleSwipeOpen();
      _goToCloseTarget(uri);
      return;
    }
    _narrow
        .animateBack(
          0,
          duration: kNarrowSwipeSettle,
          curve: kNarrowSwipeSettleCurve,
        )
        .whenComplete(() {
          if (!mounted) return;
          // Somewhere else was opened meanwhile: that navigation wins.
          if (routerStateOf(context).matchedLocation != from) return;
          _goToCloseTarget(uri);
        });
  }

  void _goToCloseTarget(Uri uri) {
    if (_goesBack(context, basePath: widget.basePath)) {
      // Nothing closed here: it left, with the record open behind it, which
      // must not stay slid away for when the user is back.
      _narrow.value = 1;
      return;
    }
    GoRouter.of(context).go(
      entityCloseTargetPath(
        basePath: widget.basePath,
        currentPath: uri.path,
        isFullView: uri.queryParameters['view'] == 'full',
      ),
    );
  }

  void _onSwipePointerDown(PointerDownEvent event) {
    if (_narrowCanSwipe()) _swipe.addPointer(event);
  }

  /// The record pane at phone width. This IS the full-page screen at this
  /// viewport, so it owns the `Scaffold` — `ScaffoldWithNav`'s narrow branch
  /// is a deliberate passthrough with no outer one, and the list's Scaffold is
  /// a *sibling* in [_buildNarrow]'s Stack, never an ancestor. Two things ride
  /// on that:
  ///
  ///  * `resizeToAvoidBottomInset` (the default — spelled out because it is
  ///    the whole reason this is a Scaffold and not the `Material` it
  ///    replaces). Nothing in the pane's own chrome or in an entity form
  ///    consumes `MediaQuery.viewInsets.bottom` (a modal sheet opened from in
  ///    here does, but it mounts in the Navigator *below* this Scaffold and so
  ///    reads 0 — correctly, since the body has already been inset). Without
  ///    it a form's viewport keeps full height under the on-screen keyboard,
  ///    `EditableText` sees the caret as already visible and never scrolls,
  ///    and a field low in the form stays behind the keyboard
  ///    (invoiceninja/app#105 — payment Private Notes). Geometry is
  ///    unchanged with no keyboard up, and the 600–1024 band can't
  ///    double-inset: the wide shell Scaffold already zeroed the inset for its
  ///    body.
  ///  * the Material ancestor the embedded detail/edit body needs (`Scaffold`
  ///    builds one from `backgroundColor`) — without it, plain-Container cards
  ///    inherit the fallback DefaultTextStyle and paint the "missing Material"
  ///    yellow underlines + oversized text (which also overflows the time-log
  ///    rows).
  ///
  /// The SafeArea sits *inside* so `bg` still paints behind the status bar
  /// while the header strip starts below it — the narrow twin of the wide
  /// branch's Positioned `top: MediaQuery.paddingOf(context).top`. Bottom
  /// stays free: the body scrolls and nothing docks at the bottom edge.
  ///
  /// The opaque `bg` is also what the page transition needs: the record is a
  /// whole page sliding over the list, not see-through content.
  ///
  /// An editor's header is `surface`, not `bg` (`EntityEditScaffold`), so
  /// there the strip behind the status bar is `surface` too: `bg` drew a grey
  /// band over a white header.
  Widget _narrowPane(BuildContext context) {
    final tokens = context.inTheme;
    final editing = _isEditOrNew(routerStateOf(context).matchedLocation);
    return Scaffold(
      resizeToAvoidBottomInset: true,
      backgroundColor: tokens.bg,
      body: Stack(
        fit: StackFit.expand,
        children: [
          PositionedDirectional(
            top: 0,
            start: 0,
            end: 0,
            height: MediaQuery.paddingOf(context).top,
            child: ColoredBox(
              key: const ValueKey('narrow_pane_status_bar'),
              color: editing ? tokens.surface : tokens.bg,
            ),
          ),
          SafeArea(
            bottom: false,
            child: _PaneRoot(
              key: _paneKey,
              basePath: widget.basePath,
              isFullScreen: true,
              isNarrow: true,
              navController: _navController,
              child: widget.rightPane,
            ),
          ),
        ],
      ),
    );
  }

  static bool _isEditOrNew(String location) =>
      location.endsWith('/edit') || location.endsWith('/new');

  /// Phone width: the list, and the record over it, moved by [_narrow].
  Widget _buildNarrow(BuildContext context) {
    final style = _narrowStyle;
    final covered = widget.hasPane;
    // The list paints only while something over it moves, or with nothing
    // over it at all.
    final showList = !covered || _listUnderPane;
    final under = _underImage;
    final over = _overImage;
    final edge = math.max(
      _rtl
          ? MediaQuery.paddingOf(context).right
          : MediaQuery.paddingOf(context).left,
      20.0,
    );
    return Stack(
      children: [
        Positioned.fill(
          child: NarrowPaneSecondary(
            style: style,
            animation: _narrow,
            linear: _swiping,
            // Under a record it is a picture of where the user came from:
            // not something to tap or to have read out.
            child: IgnorePointer(
              ignoring: covered,
              child: ExcludeSemantics(
                excluding: covered,
                child: _keyedList(offstage: !showList),
              ),
            ),
          ),
        ),
        if (covered && under != null)
          Positioned.fill(
            child: NarrowPaneSecondary(
              style: style,
              animation: _narrow,
              linear: false,
              child: _FrozenFrame(image: under),
            ),
          ),
        if (covered)
          Positioned.fill(
            child: NarrowPanePrimary(
              style: style,
              animation: _narrow,
              linear: _swiping,
              child: LastFrameBoundary(
                key: _narrowPaneBoundary,
                child: _narrowPane(context),
              ),
            ),
          )
        else ...[
          Positioned.fill(child: _hiddenPaneHost()),
          if (over != null)
            Positioned.fill(
              child: NarrowPanePrimary(
                style: style,
                animation: _narrow,
                linear: _swiping,
                child: _FrozenFrame(image: over),
              ),
            ),
        ],
        if (covered && style == NarrowPaneStyle.cupertino)
          PositionedDirectional(
            start: 0,
            width: edge,
            top: 0,
            bottom: 0,
            child: Listener(
              onPointerDown: _onSwipePointerDown,
              behavior: HitTestBehavior.translucent,
            ),
          ),
      ],
    );
  }

  /// Reconcile the pane's dock/undock translate ([_slide]) with the
  /// current URL + viewport. Called from both [didChangeDependencies]
  /// (viewport resize) and [didUpdateWidget] (URL change). Geometry
  /// (slide-over ⇄ full-screen) is handled separately by [_syncExpand].
  ///
  /// **Snap-or-forward only.** The user-initiated close animation
  /// (X button, Esc) runs through [_closePaneAnimated] — which confirms
  /// any unsaved edits first — *before* the URL changes, so by the time
  /// this sync sees `shouldShow == false`,
  /// the controller is already at 0. External closes (sidebar click,
  /// back button, URL bar) land here with the controller still at 1
  /// and the detail Element already torn down by go_router; snapping
  /// to 0 is the only safe option (animating would render a freshly
  /// re-mounted, empty-state widget for 220 ms — the v4 bug).
  void _syncSlideVisibility() {
    final shouldBeDocked = _shouldPaneBeDocked();
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    if (!_didFirstSync) {
      // Cold start — snap regardless of state. Animations are reserved
      // for transitions, not initial paint. A deep link to `?view=full`
      // opens full with no grow.
      _didFirstSync = true;
      _slide.value = shouldBeDocked ? 1 : 0;
      _expand.value = _isFullScreen ? 1 : 0;
      return;
    }
    if (shouldBeDocked && _slide.value < 1) {
      if (reduceMotion) {
        _slide.value = 1;
      } else {
        _slide.forward();
      }
    } else if (!shouldBeDocked && _slide.value > 0) {
      _slide.value = 0;
    }
  }

  /// Reconcile the slide-over ⇄ full-screen geometry animation
  /// ([_expand]) with the current URL.
  ///
  /// Snap (no animation) on a fresh open, a close, a viewport resize,
  /// or a row-to-row / content change — only **animate** when the pane
  /// stays mounted and `viewMode` flips (the user pressed the expand /
  /// collapse control, or an auto edit-default promoted the route).
  /// Cold start is handled by [_syncSlideVisibility]'s first-sync snap.
  void _syncExpand(MasterDetailLayout? oldWidget) {
    if (!_didFirstSync) return; // first-sync snap owns the initial value
    final target = _isFullScreen ? 1.0 : 0.0;
    final modeFlip =
        oldWidget != null &&
        oldWidget.hasPane &&
        widget.hasPane &&
        oldWidget.viewMode != widget.viewMode;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (modeFlip && !reduceMotion) {
      if (target == 1.0) {
        _expand.forward();
      } else {
        _expand.reverse();
      }
    } else if (_expand.value != target && !_expand.isAnimating) {
      // Defense-in-depth: never hard-snap while a grow/shrink is in
      // flight, so a stray non-flip caller can't clobber the animation.
      _expand.value = target;
    }
  }

  /// User-initiated close. Confirms any unsaved edits *before* navigating
  /// so the "Discard changes?" dialog appears over the still-visible form.
  ///
  /// [toParent] (the pane's X / Esc / back chrome): an edit form closes to
  /// its read-only detail parent (preserving `?view`), every other route to
  /// the bare list. Default `false` (the list-tile *deselect* gesture wired
  /// through [MasterDetailNavController.closePane]) always collapses to the
  /// list — clicking the open row again is "close the pane", not "view it".
  ///
  /// Closing **to the list** slides the pane out first (while it's still
  /// mounted, URL unchanged), then navigates; if the user navigated away
  /// mid-animation (e.g. clicked another row) we skip the final `go` so we
  /// don't clobber their new destination. Closing **edit → detail** keeps the
  /// pane docked and just swaps content (no slide-out) — an instant edit→view
  /// swap like the J/K row nav; sliding out then back in would visibly jank.
  Future<void> _closePaneAnimated({bool toParent = false}) async {
    final fromUri = routerStateOf(context).uri;
    final fromLoc = routerStateOf(context).matchedLocation;

    // Only edit/create routes carry the `onExit` discard guard
    // (`buildEntityRouteBlock` in router.dart — the app's only
    // `GoRoute.onExit` guards). Run that same guard up-front so the
    // dialog shows over the form instead of after it has slid away. On
    // Discard `confirmIfDirty` resets the editor (its `onDiscard`), so
    // the `go` below re-enters `onExit` against a clean VM and doesn't
    // double-prompt. Detail panes (`/:id`) have no guard, so we skip the
    // check — closing them stays identical to today (no prompt, even when
    // an unrelated editor in another branch is dirty).
    final isGuarded = fromLoc.endsWith('/edit') || fromLoc.endsWith('/new');
    if (isGuarded) {
      final guard = context.read<Services>().unsavedChangesGuard;
      if (!await guard.confirmIfDirty(context)) return; // user kept editing
      if (!mounted) return;
    }

    final target = toParent
        ? entityCloseTargetPath(
            basePath: widget.basePath,
            currentPath: fromUri.path,
            isFullView: fromUri.queryParameters['view'] == 'full',
          )
        : widget.basePath;
    final closingToList = Uri.parse(target).path == widget.basePath;

    if (closingToList) {
      final reduceMotion =
          MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      if (!reduceMotion &&
          !_inFoldSplit &&
          _slide.status != AnimationStatus.dismissed) {
        await _slide.reverse();
      }
      if (!mounted) return;
      final nowLoc = routerStateOf(context).matchedLocation;
      // User navigated somewhere else mid-animation (e.g. clicked a
      // different row) — their navigation wins; don't clobber it.
      if (nowLoc != fromLoc) return;
      if (nowLoc == widget.basePath) return; // already where we'd go
    }
    // Edit → detail keeps the pane docked: navigate for an instant content
    // swap (no slide-out). The geometry is unchanged because `?view` carries.
    GoRouter.of(context).go(target);
  }

  @override
  Widget build(BuildContext context) {
    // Read here, not in didUpdateWidget: a record that appears in the build
    // that brings a hidden branch back on stage was opened from elsewhere.
    final onStage = TickerMode.valuesOf(context).enabled;
    final tree = PaneArrivalScope(
      isArriving: _paneArriving,
      child: MasterDetailNavScope(
        controller: _navController,
        child: _buildTree(context),
      ),
    );
    _wasOnStage = onStage;
    _lastLocation = routerStateOf(context).matchedLocation;
    return tree;
  }

  /// The shell's Navigator on the bare list URL, mounted but invisible.
  /// [HiddenShellNavigator] carries the full rationale; the short version is
  /// that dropping it strands `navigatorKey.currentState` and makes every
  /// platform back press throw inside go_router (issue #39).
  ///
  /// Both mount points below hand it the **same constraints the visible pane
  /// would get** — `Offstage` lays its child out, and the pane subtree holds
  /// real routes mid-transition while a pane closes, so a 0×0 box would run
  /// their `LayoutBuilder`s and scroll positions at zero width on the way out.
  Widget _hiddenPaneHost() => HiddenShellNavigator(child: widget.rightPane);

  Widget _buildTree(BuildContext context) {
    final isWide = Breakpoints.isSlideOver(context);

    // Forget the last promoted location as soon as the pane closes, so
    // re-opening the *same* edit URL (edit a row, close, edit it again)
    // gets a fresh promotion attempt instead of being deduped into the
    // slide-over. The redirect block below is a no-op without a pane, so
    // clearing here has no other side effect; a successful promotion
    // keeps the pane mounted (`_hasPane` stays true) so it never loops.
    if (!_hasPane) _lastRedirectKey = null;
    // Promoted (or opened full): the next arrival here without `?view`
    // resolves fresh. Otherwise a bare `go` of the same edit URL — another
    // screen's link, the guide's capture tool reopening it for a second shot
    // — found the key still set and stayed in the slide-over: the
    // full-width invoice editor that once opened in the side pane.
    final here = routerStateOf(context).matchedLocation;
    if (_isFullScreen ||
        !_hasPane ||
        (_userCollapsedAt != null && here != _userCollapsedAt)) {
      _userCollapsedAt = null;
    }
    if (_isFullScreen) _lastRedirectKey = null;

    // A foldable in book posture: the list in the half before the fold, the
    // pane in the half after, nothing on the fold — whatever the width, and
    // whatever `?view=full` or the edit-opens-full-width default say, because
    // a centred full-width form at ~950 pt sits exactly on the hinge
    // (docs/foldables.md).
    final fold = bookFoldOf(context);
    _inFoldSplit = fold != null;
    if (fold != null) return _buildFoldSplit(context, fold);

    // Desired-mode redirect: every URL with a pane gets one chance to
    // be promoted to full-screen, based on the per-screen-type default
    // (Edit / Create default to full for every entity except products
    // and bank transactions — see [_resolveDesiredMode] and
    // [_kEditDefaultsToSlide]).
    //
    // Dedup key is `matchedLocation` rather than `(basePath, :id)` so
    // detail (`/clients/c_42`) and edit (`/clients/c_42/edit`) are
    // independent — the redirect re-evaluates when the user clicks
    // Edit, picking up the edit-defaults-to-full rule even when the
    // detail already settled. Cross-entity nav lives in a different
    // State, so no cross-entity leak.
    if (isWide && _hasPane && widget.viewMode == null) {
      final loc = here;
      if (_lastRedirectKey != loc && _userCollapsedAt != loc) {
        _lastRedirectKey = loc;
        if (_resolveDesiredMode(loc) == 'full') {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            // Decided a frame ago: promote only the screen it was decided
            // for, still without `?view` — never a URL the user (or a link)
            // moved to since.
            final now = routerStateOf(context);
            if (now.matchedLocation != loc ||
                now.uri.queryParameters['view'] != null) {
              return;
            }
            _toggleFullScreenInUrl(context, isFullScreen: false);
          });
        }
      }
    }

    // Narrow viewport: full-page navigation, the list and the record moving
    // as one page transition (`_buildNarrow`). The list keeps its slot (and
    // its key) whether or not a record covers it, so opening a record on a
    // phone, or a resize back to wide, reparents it rather than remounting it.
    if (!isWide) return _buildNarrow(context);

    // Wide viewport. The list always renders full-width; a single
    // pane floats on top via a Stack and animates its geometry between
    // the slide-over rect (pinned to the end edge) and the
    // full-screen rect (fills the layout area) via [_expand]. Only ONE
    // `_PaneRoot` (keyed by [_paneKey]; the Navigator inside carries its own
    // GlobalKey) is ever mounted, so the edit-form State survives the grow / shrink and
    // there is no key collision. The list stays painted until the pane
    // is fully settled full-screen AND docked, so it is visibly
    // revealed as the pane grows, shrinks, or slides away on close.
    return LayoutBuilder(
      builder: (context, constraints) {
        return AnimatedBuilder(
          animation: Listenable.merge([_slide, _expand]),
          builder: (context, _) {
            final t = _expandCurve.value;
            // Hide the list only while the full-screen pane fully
            // covers it. The moment a close starts (`_slide` reverses
            // below 1) the table must paint underneath so it's
            // revealed as the pane slides away — not pop in after.
            final listHidden =
                _hasPane &&
                _isFullScreen &&
                _expand.status == AnimationStatus.completed &&
                _slide.value >= 1;
            return Stack(
              children: [
                // The pane floats over the list's end, as in 5.1.30; the
                // list keeps its full width so nothing reflows when a
                // record opens or closes (Hillel preferred it to the
                // Nov 2026 inset: "less stuff needs to move around").
                Positioned.fill(child: _keyedList(offstage: listHidden)),
                // *Positioned*, so this Stack keeps sizing itself from
                // `constraints.biggest`: a non-positioned child would flip it
                // to sizing from its children and collapse the layout.
                if (!_hasPane) Positioned.fill(child: _hiddenPaneHost()),
                if (_hasPane)
                  PositionedDirectional(
                    start: _lerp(
                      constraints.maxWidth - _paneWidth(context),
                      0,
                      t,
                    ),
                    // Full height in both states (safe-area inset only;
                    // 0 on desktop) so the expand reads as a clean
                    // horizontal widen to fill the whole screen.
                    top: MediaQuery.paddingOf(context).top,
                    width: _lerp(_paneWidth(context), constraints.maxWidth, t),
                    bottom: 0,
                    child: SlideTransition(
                      position: _slideOffset,
                      textDirection: Directionality.of(context),
                      child: Material(
                        elevation: _lerp(8, 0, t),
                        color: context.inTheme.bg,
                        child: _PaneRoot(
                          key: _paneKey,
                          basePath: widget.basePath,
                          isFullScreen: _isFullScreen,
                          isNarrow: false,
                          navController: _navController,
                          onClose: () => _closePaneAnimated(toParent: true),
                          child: widget.rightPane,
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  /// The book-posture split: the list in the start half, the pane (or, with
  /// no record open, an empty half offering a new one) in the end half, and
  /// nothing drawn on the fold. The fold arrives in this box's coordinates —
  /// the shell re-based it past the rail (`rebaseDisplayFeatures`).
  ///
  /// The list and the pane keep their keys, so entering or leaving the split
  /// (opening the device flat, folding it closed) reparents rather than
  /// remounts them. No custom animation: the OS animates the resize.
  Widget _buildFoldSplit(BuildContext context, FoldSplit fold) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        // rtl: physical — the fold is where it is on the device; in a
        // right-to-left locale the list takes the right-hand (start) half.
        final rtl = Directionality.of(context) == TextDirection.rtl;
        final foldLeft = fold.fold.left.clamp(0.0, width);
        final foldRight = fold.fold.right.clamp(foldLeft, width);
        final leftHalf = Rect.fromLTWH(0, 0, foldLeft, height);
        final rightHalf = Rect.fromLTWH(
          foldRight,
          0,
          width - foldRight,
          height,
        );
        final tokens = context.inTheme;
        final listHalf = rtl ? rightHalf : leftHalf;
        final paneHalf = rtl ? leftHalf : rightHalf;
        // Each half is its own screen to what it holds: a sheet opened from
        // the record fills the record's half, never the list's.
        final mq = MediaQuery.of(context);
        return Stack(
          children: [
            Positioned.fromRect(
              rect: listHalf,
              child: MediaQuery(
                data: foldHalfMediaQuery(mq, listHalf, width),
                child: _keyedList(offstage: false),
              ),
            ),
            Positioned.fromRect(
              rect: paneHalf,
              child: MediaQuery(
                data: foldHalfMediaQuery(mq, paneHalf, width),
                child: _hasPane
                    // The pane owns its Scaffold here, as on a narrow viewport:
                    // keyboard avoidance and the Material its body needs.
                    ? Scaffold(
                        resizeToAvoidBottomInset: true,
                        backgroundColor: tokens.bg,
                        body: SafeArea(
                          bottom: false,
                          child: _PaneRoot(
                            key: _paneKey,
                            basePath: widget.basePath,
                            isFullScreen: false,
                            isNarrow: false,
                            inFoldSplit: true,
                            navController: _navController,
                            onClose: () => _closePaneAnimated(toParent: true),
                            child: widget.rightPane,
                          ),
                        ),
                      )
                    : ColoredBox(
                        color: tokens.bg,
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: _FoldEmptyHalf(
                                basePath: widget.basePath,
                                entityType: widget.entityType,
                              ),
                            ),
                            Positioned.fill(child: _hiddenPaneHost()),
                          ],
                        ),
                      ),
              ),
            ),
          ],
        );
      },
    );
  }
}

// ─── Pane root (chrome + a11y + keyboard + content swap) ────────────────

/// Common chrome wrapped around either the slide-over pane or the
/// full-screen pane:
///   * [MasterDetailPaneScope] — suppresses the embedded screen's
///     outer `Scaffold` / `AppBar` AND publishes the close + full-
///     screen icons so the screen renders them inline in its own
///     header strip. Both slide-over and full-screen variants use
///     this path; the embedded scaffold's inline header reserves a
///     slot for them.
///   * `CallbackShortcuts` + autofocus so Esc / F / J / K work.
///   * `Semantics(announce:)` for screen readers.
///
/// Content swaps (detail ↔ edit, row-to-row) are instant. An
/// `AnimatedSwitcher` cross-fade isn't safe here — the [child] is the
/// Navigator from `ShellRoute.pageBuilder`, which carries a
/// `GlobalKey<NavigatorState>`. Cross-fading would mount both old and
/// new subtrees simultaneously, colliding the key.
class _PaneRoot extends StatelessWidget {
  const _PaneRoot({
    super.key,
    required this.basePath,
    required this.isFullScreen,
    required this.isNarrow,
    required this.navController,
    required this.child,
    this.onClose,
    this.inFoldSplit = false,
  });

  final String basePath;
  final bool isFullScreen;

  /// The pane is the end half of a foldable's book-posture split: the list is
  /// beside it, so the chrome is an X (no back arrow), and there is no
  /// full-screen to toggle — full width would put the form on the fold.
  final bool inFoldSplit;

  /// Narrow viewport (`< Breakpoints.slideOver`): the pane is rendered
  /// full-page, so the chrome is a mobile-standard leading back arrow
  /// instead of the desktop trailing full-screen-toggle + X.
  final bool isNarrow;
  final MasterDetailNavController navController;
  final Widget child;

  /// Optional close handler used by the X button and the Esc shortcut.
  /// When null (the narrow full-page pane), close falls back to a direct
  /// `go` to the [entityCloseTargetPath] — an edit form to its detail
  /// parent, everything else to the list. The slide-over passes its
  /// layout-state `_closePaneAnimated` so closing runs the slide-out
  /// animation before the URL changes.
  final VoidCallback? onClose;

  void _close(BuildContext context) {
    final handler = onClose;
    if (handler != null) {
      handler();
    } else {
      // Narrow full-page pane: no slide animation, so navigate straight to
      // the close target (edit → detail parent; detail/create → list, or
      // for a create the screen it was opened from). The
      // edit route's `onExit` guard still fires on this `go`, so a dirty edit
      // still prompts before navigating.
      if (_goesBack(context, basePath: basePath)) return;
      final uri = routerStateOf(context).uri;
      GoRouter.of(context).go(
        entityCloseTargetPath(
          basePath: basePath,
          currentPath: uri.path,
          isFullView: uri.queryParameters['view'] == 'full',
        ),
      );
    }
  }

  void _navigateRelative(BuildContext context, String? targetId) {
    if (targetId == null) return;
    final uri = routerStateOf(context).uri;
    // Preserve the current screen mode while keyboard-stepping rows: if
    // we're on an edit form, the next/prev row should open its edit
    // form too (not silently flip to the read-only detail screen).
    // `uri.replace(path:)` already carries the `?view` query param.
    final isEdit = uri.path.endsWith('/edit');
    final newPath = isEdit ? '$basePath/$targetId/edit' : '$basePath/$targetId';
    final next = uri.replace(path: newPath);
    GoRouter.of(context).go(next.toString());
  }

  @override
  Widget build(BuildContext context) {
    // Edit / create forms vs the read-only detail screen. Used only for
    // the screen-reader announcement (no visible verb in the chrome).
    final path = routerStateOf(context).uri.path;
    final isEditing = path.endsWith('/edit') || path.endsWith('/new');
    // Viewport-aware chrome. On a narrow viewport the pane is full-page, so
    // the desktop full-screen toggle is meaningless and the X is replaced by
    // a mobile-standard leading back arrow. On wide the pane floats as a
    // slide-over and keeps the trailing full-screen-toggle + X.
    //
    // Previous / next ride beside them for a record — never a create form,
    // which is not a row — and only with a pointer: on touch a row is a tap
    // away and the bar's width belongs to the record's own actions. They call
    // the exact path `K` / `J` take, so they step, stop and wait for a page
    // the same way.
    final showSteps = !path.endsWith('/new') && !Env.isTouchPrimary;
    final Widget? actionsRow = isNarrow
        ? null
        : _PaneActionsRow(
            basePath: basePath,
            isFullScreen: isFullScreen,
            showFullScreenToggle: !inFoldSplit,
            onClose: () => _close(context),
            steps: showSteps
                ? _PaneStepButtons(
                    edges: navController.edges,
                    onPrev: () =>
                        _navigateRelative(context, navController.prevId()),
                    onNext: () =>
                        _navigateRelative(context, navController.nextId()),
                  )
                : null,
          );
    final Widget? leading = isNarrow
        ? IconButton(
            tooltip: context.tr('back'),
            icon: const Icon(Icons.arrow_back),
            onPressed: () => _close(context),
          )
        : null;
    // Publish the chrome through the scope so the embedded screen's inline
    // header places it alongside its own actions (Edit / Archive / Save).
    // One unified pane handles both slide-over and full-screen.
    return MasterDetailPaneScope(
      paneActions: actionsRow,
      fullScreenToggle: isNarrow || inFoldSplit
          ? null
          : PaneFullScreenButton(isFullScreen: isFullScreen),
      paneLeading: leading,
      // Single-key pane shortcuts (F / J / K / ↑ / ↓ / Esc). Routed
      // through Shortcuts + Actions rather than a bare CallbackShortcuts
      // so they can stand down while a text input has focus — otherwise
      // typing `f` in the embedded edit form would toggle full-screen
      // instead of inserting the letter. `_PaneAction` is *disabled*
      // (not merely no-op) when an EditableText is focused, which makes
      // ShortcutManager return KeyEventResult.ignored so the keystroke
      // falls through to the field. See the plan write-up for the
      // Flutter-source rationale (consumesKey defaults to true).
      child: Shortcuts(
        shortcuts: const <ShortcutActivator, Intent>{
          // No repeats: a held Escape that closed a dialog over the pane
          // would go on to close the pane.
          SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false):
              _PaneCloseIntent(),
          SingleActivator(LogicalKeyboardKey.keyF):
              _PaneToggleFullScreenIntent(),
          SingleActivator(LogicalKeyboardKey.keyJ): _PaneNextIntent(),
          SingleActivator(LogicalKeyboardKey.arrowDown): _PaneNextIntent(),
          SingleActivator(LogicalKeyboardKey.keyK): _PanePrevIntent(),
          SingleActivator(LogicalKeyboardKey.arrowUp): _PanePrevIntent(),
        },
        child: Actions(
          actions: <Type, Action<Intent>>{
            _PaneCloseIntent: GuardedShortcutAction<_PaneCloseIntent>(
              onInvoke: (_) {
                _close(context);
                return null;
              },
            ),
            _PaneToggleFullScreenIntent:
                GuardedShortcutAction<_PaneToggleFullScreenIntent>(
                  onInvoke: (_) {
                    if (inFoldSplit) return null;
                    _toggleFullScreenInUrl(context, isFullScreen: isFullScreen);
                    return null;
                  },
                ),
            _PaneNextIntent: GuardedShortcutAction<_PaneNextIntent>(
              onInvoke: (_) {
                _navigateRelative(context, navController.nextId());
                return null;
              },
            ),
            _PanePrevIntent: GuardedShortcutAction<_PanePrevIntent>(
              onInvoke: (_) {
                _navigateRelative(context, navController.prevId());
                return null;
              },
            ),
          },
          child: Focus(
            autofocus: true,
            child: Semantics(
              container: true,
              label: context.tr(
                isEditing ? 'editing_pane_opened' : 'viewing_pane_opened',
              ),
              // The embedded screen content. Mounted directly — no
              // AnimatedSwitcher (see class-level doc for why) and no
              // floating chrome overlay (the embedded scaffold owns
              // the inline header that hosts our pane actions).
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// The pane's full-screen toggle, the `F` key for a pointer.
class PaneFullScreenButton extends StatelessWidget {
  const PaneFullScreenButton({super.key, required this.isFullScreen});

  final bool isFullScreen;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: isFullScreen
        ? context.tr('exit_full_screen')
        : context.tr('open_in_full_screen'),
    icon: Icon(
      isFullScreen ? Icons.close_fullscreen : Icons.open_in_full,
      size: 18,
    ),
    onPressed: () =>
        _toggleFullScreenInUrl(context, isFullScreen: isFullScreen),
    splashRadius: 18,
  );
}

class _PaneActionsRow extends StatelessWidget {
  const _PaneActionsRow({
    required this.basePath,
    required this.isFullScreen,
    required this.onClose,
    this.showFullScreenToggle = true,
    this.steps,
  });

  final String basePath;
  final bool isFullScreen;
  final VoidCallback onClose;

  /// False in a foldable's book-posture split, where full width would put the
  /// form on the fold.
  final bool showFullScreenToggle;

  /// Previous / next, drawn before the full-screen toggle; null hides them.
  final Widget? steps;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Material(
      color: tokens.bg.withValues(alpha: 0.85),
      borderRadius: BorderRadius.circular(InRadii.r2),
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Help for the record or form in the pane (`invoices.view`,
            // `invoices.edit`), its tab included.
            const Padding(
              padding: EdgeInsetsDirectional.symmetric(horizontal: 4),
              child: HelpButton(),
            ),
            ?steps,
            if (showFullScreenToggle)
              PaneFullScreenButton(isFullScreen: isFullScreen),
            IconButton(
              tooltip: context.tr('close'),
              icon: const Icon(Icons.close, size: 18),
              onPressed: onClose,
              splashRadius: 18,
            ),
          ],
        ),
      ),
    );
  }
}

/// The pane's previous / next buttons — `K` / `J` with a pointer.
///
/// Up and down chevrons, because the rows they step through are a vertical
/// list: the arrows name a direction on screen, not a reading order, so they
/// do not mirror in a right-to-left layout. Each is disabled exactly when its
/// key would not move ([MasterDetailNavController.edges]): at the first row,
/// at the last *loaded* row until the list's next page arrives, and on a
/// record that is not in the list at all (a deep link, the palette).
class _PaneStepButtons extends StatefulWidget {
  const _PaneStepButtons({
    required this.edges,
    required this.onPrev,
    required this.onNext,
  });

  final ValueListenable<({bool hasPrev, bool hasNext})> edges;
  final VoidCallback onPrev;
  final VoidCallback onNext;

  @override
  State<_PaneStepButtons> createState() => _PaneStepButtonsState();
}

class _PaneStepButtonsState extends State<_PaneStepButtons> {
  bool _rebuildPending = false;

  @override
  void initState() {
    super.initState();
    widget.edges.addListener(_onEdges);
  }

  @override
  void didUpdateWidget(_PaneStepButtons oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.edges != widget.edges) {
      oldWidget.edges.removeListener(_onEdges);
      widget.edges.addListener(_onEdges);
    }
  }

  @override
  void dispose() {
    widget.edges.removeListener(_onEdges);
    super.dispose();
  }

  // The list writes the edges from inside its own build, so a `setState` here
  // would mark this widget dirty mid-build. Rebuild after the frame instead.
  void _onEdges() {
    if (_rebuildPending) return;
    _rebuildPending = true;
    SchedulerBinding.instance
      ..addPostFrameCallback((_) {
        _rebuildPending = false;
        if (mounted) setState(() {});
      })
      ..ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) {
    final edges = widget.edges.value;
    Widget step({
      required String labelKey,
      required String key,
      required IconData icon,
      required VoidCallback? onPressed,
    }) => ShortcutTooltip(
      label: context.tr(labelKey),
      keys: [key],
      child: IconButton(
        icon: Icon(icon, size: 20),
        onPressed: onPressed,
        splashRadius: 18,
      ),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        step(
          labelKey: 'previous_record',
          key: 'K',
          icon: Icons.keyboard_arrow_up,
          onPressed: edges.hasPrev ? widget.onPrev : null,
        ),
        step(
          labelKey: 'next_record',
          key: 'J',
          icon: Icons.keyboard_arrow_down,
          onPressed: edges.hasNext ? widget.onNext : null,
        ),
      ],
    );
  }
}

// ─── Shared URL helpers ─────────────────────────────────────────────────

/// Flip the `?view=full` query param on the active URL. Used by the
/// pane's `F` keyboard shortcut, the `open_in_full` / `close_fullscreen`
/// icon button, and the automatic screen-type-default redirect — all
/// must produce identical URLs.
///
/// The choice is **not** remembered: it only rewrites the current URL
/// for this exact screen. There is no per-entity stickiness, and the
/// `view` param is stripped before the route is persisted (see
/// `NavStatePersister`), so the next screen / next launch always
/// resolves fresh from [_resolveDesiredMode].
///
/// `Uri.replace(queryParameters: null)` *keeps* the existing query params
/// (per Dart's docs — it only "replaces" non-null fields). Pass the map
/// directly: an empty map clears the query string.
///
/// **Propagates `state.extra` through the internal `go(...)`.** Cross-
/// entity and clone callers seed the edit draft via the route's `extra`
/// payload (e.g. Client → "New Invoice" passes `emptyInvoice().copyWith(
/// clientId: ...)`); a bare `go(next)` here would silently drop the
/// seed when the auto-promote post-frame redirect fires, opening an
/// empty form. Re-attach the current state's extra so the rewritten URL
/// carries the same payload it arrived with.
void _toggleFullScreenInUrl(
  BuildContext context, {
  required bool isFullScreen,
}) {
  final state = routerStateOf(context);
  final uri = state.uri;
  final params = Map<String, String>.from(uri.queryParameters);
  if (isFullScreen) {
    params.remove('view');
    // A collapse is the user's choice for this screen: the auto-promotion
    // must not take it back ([_MasterDetailLayoutState._userCollapsedAt]).
    context
            .findAncestorStateOfType<_MasterDetailLayoutState>()
            ?._userCollapsedAt =
        state.matchedLocation;
  } else {
    params['view'] = 'full';
  }
  // `uri.replace(queryParameters: {})` leaves an empty query in the resulting
  // URI — `toString()` then emits a bare trailing `?`. Drop the trailing
  // separator by re-building the URI without a query when the map is empty,
  // so de-promotion to slide yields `/things/1/edit`, not `/things/1/edit?`.
  final next = params.isEmpty
      ? Uri(path: uri.path, fragment: uri.hasFragment ? uri.fragment : null)
      : uri.replace(queryParameters: params);
  GoRouter.of(context).go(next.toString(), extra: state.extra);
}

/// Navigate to an entity's create route. No-op when the create route is
/// already the active screen — re-issuing a bare `go(route)` would strip
/// the auto-applied `?view=full` and degrade the full-screen editor to the
/// slide-over panel (the redirect dedup won't re-promote it). `route`
/// carries no query, so compare against `matchedLocation`.
void goToCreateRoute(BuildContext context, String route) {
  // A hosted Free plan at its client cap gets the Upgrade dialog instead of a
  // form the server would refuse (docs/free-plan-limits.md).
  if (route == kNewClientRoute && interceptNewClientAtLimit(context)) return;
  // Bump the create route's seed generation (and clear any stale staged draft)
  // so the keyed `/new` route recreates the create screen — a blank "New" even
  // when a seeded create was left mounted (go_router would reuse it otherwise).
  final basePath = route.endsWith('/new')
      ? route.substring(0, route.length - '/new'.length)
      : route;
  context.read<Services>().stageCreateDraft(basePath, null);
  if (routerStateOf(context).matchedLocation == route) return;
  GoRouter.of(context).go(route);
}

/// The `extra` of a `go` that moves an open editor from a record's `tmp_`
/// id to its real one once its create landed (`isLandedCreateSwap`): the
/// same form on the same record, so `paneRoutePage` shows it without a
/// transition.
const Object kLandedCreateSwap = 'landed-create-swap';

/// Where a new record's editor goes when "After Saving" keeps it open
/// (docs/after-saving.md): the record's own edit route, in the pane mode the
/// create form was in. Pure for unit testing.
String editorPathAfterCreate({
  required String basePath,
  required String id,
  required bool isFullView,
}) => isFullView ? '$basePath/$id/edit?view=full' : '$basePath/$id/edit';

/// Post-save navigation for an entity edit/create screen hosted in a
/// [MasterDetailLayout], when the save leaves the editor — "After Saving" is
/// View Record, or an action made the save (docs/after-saving.md). After a **create**, route to the new row's detail
/// screen — full-width (`?view=full`) when this entity's editor opened
/// full-width (see [editOpensFullWidth]), so the record stays on the wide
/// canvas the user just saved from instead of collapsing into the narrow
/// slide-over preview. After an **edit**, pop back where they came from — or,
/// when the editor is the bottom of its stack (restored at launch, opened by
/// a deep link or a `go`), go to the record's detail: go_router throws
/// `GoError: There is nothing to pop` there (Sentry FLUTTER-ADMIN-K).
///
/// `?view=full` is harmless for the slide-over entities (we don't append it)
/// and on narrow viewports (the layout ignores `viewMode` there and always
/// renders full-page); `NavStatePersister` strips `view` before persisting,
/// so a restart still resolves the detail fresh to the slide-over preview.
void goAfterEntitySave(
  BuildContext context, {
  required bool isCreate,
  required String basePath,
  required String savedId,
}) {
  final detail = '$basePath/$savedId';
  if (!isCreate) {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(detail);
    }
    return;
  }
  context.go(editOpensFullWidth(basePath) ? '$detail?view=full' : detail);
}

// ─── Width math + pane scope marker ──────────────────────────────────────

double _lerp(double a, double b, double t) => a + (b - a) * t;

double _paneWidth(BuildContext context) {
  final w = MediaQuery.sizeOf(context).width;
  return (w * 0.45).clamp(440.0, 560.0);
}

/// [InheritedWidget] published by `_PaneRoot` so embedded scaffolds
/// (`EntityDetailScaffold`, `EntityEditScaffold`, …) can both detect
/// that they're rendered inside a master-detail pane and read the
/// chrome they're expected to surface — the X + full-screen toggle
/// icons. When the scope is present:
///   * Scaffolds suppress their outer `Scaffold` + `AppBar` (see
///     [isInPane]).
///   * Scaffolds append [paneActions] to the end of their inline
///     header row so the icons live in the same strip as Save / Edit
///     and don't float on top of the screen's content (see
///     [paneActionsOf]).
class MasterDetailPaneScope extends InheritedWidget {
  const MasterDetailPaneScope({
    super.key,
    this.paneActions,
    this.paneLeading,
    this.fullScreenToggle,
    required super.child,
  });

  /// The previous / next (pointer only) + full-screen toggle + X row that
  /// embedded scaffolds should place at
  /// the trailing end of their inline header. Supplied by `_PaneRoot` on wide
  /// viewports; null on narrow (where [paneLeading] carries the chrome).
  final Widget? paneActions;

  /// The mobile-standard leading back arrow that embedded scaffolds should
  /// place at the **start** of their inline header. Supplied by `_PaneRoot` on
  /// narrow viewports (the pane is full-page there); null on wide (where
  /// [paneActions] carries the trailing chrome).
  final Widget? paneLeading;

  /// The full-screen toggle alone, for a page in the pane that keeps an
  /// `AppBar` of its own (a client's statement). Null wherever
  /// [paneActions] would leave it out.
  final Widget? fullScreenToggle;

  static bool isInPane(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MasterDetailPaneScope>() !=
      null;

  static Widget? paneActionsOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<MasterDetailPaneScope>()
      ?.paneActions;

  static Widget? paneLeadingOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<MasterDetailPaneScope>()
      ?.paneLeading;

  static Widget? fullScreenToggleOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<MasterDetailPaneScope>()
      ?.fullScreenToggle;

  @override
  bool updateShouldNotify(MasterDetailPaneScope oldWidget) =>
      paneActions != oldWidget.paneActions ||
      paneLeading != oldWidget.paneLeading ||
      fullScreenToggle != oldWidget.fullScreenToggle;
}

// ─── Pane keyboard shortcuts ─────────────────────────────────────────────

// Single-key pane shortcuts (F / J / K / arrows / Esc) stand down while
// the user is typing — typing `f` in the embedded edit form must insert
// `f`, not toggle full-screen. The actions wrap [GuardedShortcutAction]
// from `lib/ui/core/utils/text_input_focus.dart`, which disables itself
// (and overrides `consumesKey`) whenever a text input has focus. See
// the comment on the `Shortcuts` widget above for the Flutter-source
// rationale (consumesKey defaults to true, so a no-op `onInvoke` is
// not enough — the action must report as *disabled*).

class _PaneCloseIntent extends Intent {
  const _PaneCloseIntent();
}

class _PaneToggleFullScreenIntent extends Intent {
  const _PaneToggleFullScreenIntent();
}

class _PaneNextIntent extends Intent {
  const _PaneNextIntent();
}

class _PanePrevIntent extends Intent {
  const _PanePrevIntent();
}

/// The end half of a book-posture split with no record open: says so, and
/// offers a new record where the user may create one. Never auto-selects a
/// row — that would fetch, and open, something nobody asked for.
class _FoldEmptyHalf extends StatelessWidget {
  const _FoldEmptyHalf({required this.basePath, required this.entityType});

  final String basePath;
  final EntityType? entityType;

  @override
  Widget build(BuildContext context) {
    final type = entityType;
    final mayCreate = type != null && sessionMayCreate(context, type);
    return EmptyState(
      icon: Icons.vertical_split_outlined,
      title: context.tr('no_record_selected'),
      action: mayCreate
          ? FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
              onPressed: () => GoRouter.of(context).go('$basePath/new'),
              icon: const Icon(Icons.add),
              label: Text(context.tr(quickCreateLabelKey(type))),
            )
          : null,
    );
  }
}

/// Tells a pane's root page (a record, a create form) whether the pane is
/// carrying it in at this moment. Arriving with the pane, the page does not
/// move itself — one transition, not two on different clocks. Replacing
/// another root page in a pane already open (a create form landing on its
/// new record), it is pushed as any page is (docs/page-transitions.md).
class PaneArrivalScope extends InheritedWidget {
  const PaneArrivalScope({
    super.key,
    required this.isArriving,
    required super.child,
  });

  final ValueGetter<bool> isArriving;

  /// False outside an entity pane.
  static bool of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PaneArrivalScope>()?.isArriving() ??
      false;

  @override
  bool updateShouldNotify(PaneArrivalScope oldWidget) => false;
}

/// A page's last frame standing in for it while it moves — a record that
/// navigation has already torn down, or the screen a record opened over.
/// Inert: it hit-tests nothing and says nothing to a screen reader.
class _FrozenFrame extends StatelessWidget {
  const _FrozenFrame({required this.image});

  final ui.Image image;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: RawImage(
        image: image,
        fit: BoxFit.fill,
        filterQuality: FilterQuality.medium,
      ),
    ),
  );
}
