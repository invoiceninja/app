import 'package:material_ui/material_ui.dart';

/// A [MenuAnchor] that Android's **back** gesture closes, instead of navigating
/// away from the screen underneath it.
///
/// `MenuAnchor` binds Escape (`DismissMenuAction`, `raw_menu_anchor.dart`) and
/// Flutter wraps its panel in a `TapRegion` that closes on an outside tap — so
/// desktop and touch-tap both work. But it is **not a route** and carries no
/// back handling whatsoever: there is no `PopScope`, `BackButtonListener` or
/// `NavigatorPopHandler` anywhere in `menu_anchor.dart` or
/// `raw_menu_anchor.dart`. `PopupMenuButton`, which these menus replaced, is a
/// `_PopupMenuRoute extends PopupRoute`, so back closed it for free. Matching
/// its outside-tap semantics (`consumeOutsideTap: true`) while silently
/// dropping its back semantics is what left every entity list row's `⋮` in a
/// state where Android's back navigated off the list rather than closing the
/// menu — invisible on a reviewer's desktop, which has Escape.
///
/// **A `PopScope` cannot fix this.** `ModalRoute.onPopInvokedWithResult`
/// notifies *every* registered `PopEntry`, so a `canPop: false` entry here
/// would stop nothing: `SystemBackGate`'s entry (`system_back_gate.dart`) is
/// registered on the same route and its handler would still run
/// `NavHistoryController.back()`. The fix has to sit **above** route popping,
/// which is what a `ChildBackButtonDispatcher` is: `Router` consults its
/// children before it calls `popRoute()` at all.
///
/// Registered only while the menu is open, and **imperatively rather than
/// through `BackButtonListener`**. That widget registers in
/// `didChangeDependencies`, which leaves two bad options: mount it always and
/// every visible list row puts a dispatcher in the parent's child list (each
/// re-taking priority on any `Router` notification, since `Router.of`
/// establishes a dependency), or mount it only while open and the tree depth
/// around `MenuAnchor` changes — which re-inflates its element, disposing the
/// very menu the listener exists to close.
///
/// The `Router` is looked up with `maybeOf`, so a host without one (a widget
/// test that pumps a bare `MaterialApp`, a widget preview) degrades to plain
/// `MenuAnchor` behaviour rather than throwing.
///
/// `test/lint/menu_anchor_back_dismiss_test.dart` fails the build on a bare
/// `MenuAnchor` in `lib/`.
class BackDismissibleMenuAnchor extends StatefulWidget {
  const BackDismissibleMenuAnchor({
    super.key,
    required this.menuChildren,
    required this.builder,
    this.consumeOutsideTap = false,
    this.childFocusNode,
    this.controller,
    this.clearOfAnchor = false,
  });

  /// Passed through to [MenuAnchor.menuChildren].
  final List<Widget> menuChildren;

  /// Passed through to [MenuAnchor.builder]. The `MenuController` handed to it
  /// is this widget's own, so the usual
  /// `controller.isOpen ? controller.close() : controller.open()` trigger works
  /// unchanged.
  final MenuAnchorChildBuilder builder;

  /// Passed through to [MenuAnchor.consumeOutsideTap] — `true` where an outside
  /// tap should only dismiss the menu rather than also activating whatever it
  /// landed on.
  final bool consumeOutsideTap;

  /// Passed through to [MenuAnchor.childFocusNode]. With none, opening the
  /// menu moves the focus into it (a post-frame `setFirstFocus`); with one,
  /// the anchor asks *that* node for the focus instead. A menu on a text
  /// editor's toolbar passes the editor's own node, so opening it leaves the
  /// caret and the selection where they are (`MarkdownTextField`'s format
  /// menu: a blurred editor drops back to its reader, toolbar and menu with
  /// it). Such a menu never sees Esc (the anchor's dismiss shortcut wraps
  /// only its own subtree), so the child handles Esc itself, through
  /// [controller].
  final FocusNode? childFocusNode;

  /// The menu's controller, for a caller that has to close it from outside
  /// (the editor's Esc, above). Null: the anchor makes its own.
  final MenuController? controller;

  /// Never lay the menu over its own anchor: it opens wholly below the
  /// anchor, or wholly above it where there is more room there, and a menu
  /// taller than that room scrolls. For a bar's menu — a record's or an
  /// editor's `⋮` in the app bar. Left to itself, `_MenuLayout` moves a menu
  /// that fits neither below nor above up until it fits on screen, so on a
  /// phone the editor's long `⋮` started part way up the app bar, the top of
  /// the blue Save button showing above it.
  final bool clearOfAnchor;

  @override
  State<BackDismissibleMenuAnchor> createState() =>
      _BackDismissibleMenuAnchorState();
}

class _BackDismissibleMenuAnchorState extends State<BackDismissibleMenuAnchor> {
  late final MenuController _controller = widget.controller ?? MenuController();

  /// Cached in [didChangeDependencies] rather than read on open: `Router.of`
  /// depends on an inherited widget, and taking that dependency lazily from a
  /// callback is what makes the framework complain about it.
  BackButtonDispatcher? _root;
  ChildBackButtonDispatcher? _child;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _root = Router.maybeOf(context)?.backButtonDispatcher;
  }

  @override
  void dispose() {
    // A menu open at dispose never gets its `onClose`.
    _release();
    super.dispose();
  }

  /// The tallest the menu may be to stay clear of its anchor
  /// ([BackDismissibleMenuAnchor.clearOfAnchor]), measured as it opens.
  double? _maxHeight;

  void _onOpen() {
    if (widget.clearOfAnchor) _measure();
    _claim();
  }

  void _measure() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) return;
    final anchor = box.localToGlobal(Offset.zero) & box.size;
    final view = View.maybeOf(context);
    final screen = view == null
        ? MediaQuery.sizeOf(context)
        : view.physicalSize / view.devicePixelRatio;
    final reserved = _reserved(context);
    final below = screen.height - reserved.bottom - anchor.bottom;
    final above = anchor.top - reserved.top;
    final room = below >= above ? below : above;
    final height = room < 0 ? 0.0 : room;
    if (height == _maxHeight) return;
    setState(() => _maxHeight = height);
  }

  /// What the menu keeps clear of: the default 8, the safe area and the
  /// keyboard (docs/upstream-workarounds.md, entry 33) — the window's, not
  /// this context's: an anchor in an `AppBar` sees its `MediaQuery` with the
  /// padding removed, so a bar's menu reserved no room for the home
  /// indicator.
  static EdgeInsets _reserved(BuildContext context) {
    final view = View.maybeOf(context);
    final data = view == null
        ? MediaQuery.of(context)
        : MediaQueryData.fromView(view);
    return const EdgeInsets.all(_kMenuViewPadding) +
        data.padding +
        data.viewInsets;
  }

  void _claim() {
    if (_child != null) return;
    final root = _root;
    if (root == null) return;
    _child = root.createChildBackButtonDispatcher()
      ..addCallback(_onBack)
      ..takePriority();
  }

  void _release() {
    // `removeCallback` is what un-registers us: the child forgets itself from
    // its parent once it has no callbacks left.
    _child?.removeCallback(_onBack);
    _child = null;
  }

  Future<bool> _onBack() async {
    // Defensive: `onClose` should always have released us first, but a stale
    // registration must never swallow the user's back.
    if (!_controller.isOpen) return false;
    _controller.close();
    return true; // handled — the Router does not pop
  }

  @override
  Widget build(BuildContext context) {
    // A menu taller than the screen starts at the safe area's top but is
    // sized to the whole window (`_MenuLayout`), so its end ran off the bottom
    // of a notched phone, past where it can be scrolled: a quote's Delete.
    // Reserving the safe area and the keyboard sizes it to the room it has
    // (docs/upstream-workarounds.md, entry 33).
    // Read for the rebuild alone: [_reserved] reads the window, which
    // registers no dependency on its metrics.
    MediaQuery.sizeOf(context);
    MediaQuery.viewInsetsOf(context);
    final reserved = _reserved(context);
    final maxHeight = widget.clearOfAnchor ? _maxHeight : null;
    return MenuAnchor(
      reservedPadding: reserved,
      style: maxHeight == null
          ? null
          : MenuStyle(
              maximumSize: WidgetStatePropertyAll(
                Size(double.infinity, maxHeight),
              ),
            ),
      controller: _controller,
      consumeOutsideTap: widget.consumeOutsideTap,
      childFocusNode: widget.childFocusNode,
      menuChildren: widget.menuChildren,
      onOpen: _onOpen,
      onClose: _release,
      builder: widget.builder,
    );
  }
}

/// `MenuAnchor`'s own default `reservedPadding`.
const double _kMenuViewPadding = 8;
