import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart' show SemanticsRole;

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/domain/list_status_tabs.dart';
import 'package:admin/domain/sidebar_badge_modes.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/trailing_if_room.dart';
import 'package:admin/ui/features/shell/widgets/sidebar_badge.dart';
import 'package:admin/ui/core/widgets/on_stage_stream_builder.dart';

/// What the list scaffold should do with the status strip this frame.
enum StatusStripAction {
  /// Render nothing.
  hide,

  /// Render the strip at [StatusStripDecision.selectedIndex].
  show,

  /// Render nothing **and** clear the active tab: its bucket exists but this
  /// company can't use it (Products filtered to Low stock, then inventory
  /// tracking switched off). Leaving it would show a list filtered to nothing
  /// with no visible control to undo it.
  healThenHide,
}

@immutable
class StatusStripDecision {
  const StatusStripDecision(this.action, {this.selectedIndex = -1});

  final StatusStripAction action;

  /// Index into the resolved tabs, `0` for `All`, or **-1** when the active
  /// filters match no tab — a status the user hand-picked in the search field,
  /// say. Deliberately not falling back to `All`: "All" means *no* status
  /// filter, and underlining it while one is applied would be a lie.
  final int selectedIndex;
}

/// Every condition that can suppress the status strip, in one pure function.
///
/// Extracted from the scaffold because it is unreachable from a test there —
/// pumping `EntityListScreenScaffold` needs the whole `Services` graph — and
/// the conditions interact in ways that are easy to get wrong. They have been:
/// gating the heal on "no tabs available" alone silently cleared a restored
/// filter on Products, because [availabilityKnown] is false on the first frame
/// (the company row is a Drift read and cannot arrive synchronously) and
/// "not known yet" is not "switched off".
///
/// [tabs] must already be inventory-filtered (`listStatusTabsFor`).
StatusStripDecision decideStatusStrip({
  required bool embedded,
  required bool settingEnabled,
  required String? activeModeId,
  required List<ResolvedStatusTab> tabs,
  required bool availabilityKnown,
}) {
  // An embedded list is scoped to a parent record while the counts are
  // company-wide, so "Draft 47" on one client's Invoices tab would be a lie.
  // It gets count-free segments in its toolbar instead
  // ([EmbeddedStatusSegments]), decided by this same function with
  // `embedded: false` — every other rule here applies to them unchanged.
  if (embedded) return const StatusStripDecision(StatusStripAction.hide);

  // An active tab always shows its strip, even with the setting off: a
  // `badge_mode` restored from nav_state or applied by a saved view is a live
  // filter, and hiding its only control would strand the user.
  if (!settingEnabled && activeModeId == null) {
    return const StatusStripDecision(StatusStripAction.hide);
  }

  if (tabs.isEmpty) {
    // Only heal once we actually KNOW the bucket is unavailable. While the
    // answer is still pending, an empty tab list means "ask again next frame",
    // not "this company can't use it".
    return (activeModeId != null && availabilityKnown)
        ? const StatusStripDecision(StatusStripAction.healThenHide)
        : const StatusStripDecision(StatusStripAction.hide);
  }

  return StatusStripDecision(
    StatusStripAction.show,
    selectedIndex: activeModeId == null
        ? 0
        : tabs.indexWhere((t) => t.listModeId == activeModeId),
  );
}

/// The one-tap status strip above an entity list (invoiceninja/flutter#98).
///
/// Each tab is one of the entity's sidebar-counter buckets, so the number here
/// and the number on the rail are the same query — and, because the list is
/// narrowed by the same `badgeModePredicate`, so are the rows underneath.
///
/// Purely presentational: selection comes in as an index derived from the
/// ViewModel's `activeBadgeModeId`, and taps go straight back out. It holds no
/// filter state of its own, so the strip and the search field's chips cannot
/// drift apart.
class EntityListStatusTabs extends StatefulWidget {
  const EntityListStatusTabs({
    required this.tabs,
    required this.selectedIndex,
    required this.showCounts,
    required this.streamKey,
    required this.countStream,
    required this.onTap,
    this.contentPadding = EdgeInsetsDirectional.zero,
    this.enabled = true,
    this.wrap = false,
    this.dense = false,
    this.trailing,
    super.key,
  });

  /// `All` first, then the entity's buckets in lifecycle order — build it with
  /// `listStatusTabsFor`.
  final List<ResolvedStatusTab> tabs;

  /// Index into [tabs], or **-1** when the active filters match no tab (the
  /// user hand-picked a status in the search field, say). Deliberately not
  /// falling back to `All`: "All" means *no* status filter, and the user has
  /// one — underlining it would be a lie.
  final int selectedIndex;

  /// Whether to render the count badges. False while the list is showing
  /// archived / deleted rows, where the active-only counts would simply be
  /// wrong. Changes tab *width*, not strip *height*, so nothing jumps.
  final bool showCounts;

  /// Identity of the data the counts are drawn from (entity + company).
  /// A change here rebuilds the stream cache; [countStream] itself is expected
  /// to be a fresh closure on every build and is never compared.
  final String streamKey;

  /// Live count for one badge-mode id. Injected rather than reached for through
  /// `Services` so this widget is pumpable without the DI graph.
  final Stream<int> Function(String modeId) countStream;

  final void Function(ResolvedStatusTab tab) onTap;

  /// Inset for the tabs themselves. Applied inside the scroller (or around the
  /// [wrap] layout) so the strip's bottom rule stays full-bleed — insetting the
  /// whole widget would leave a divider that starts 24 px in and runs to the
  /// screen edge.
  final EdgeInsetsDirectional contentPadding;

  /// False while the list is in multi-select. The strip stays laid out (so the
  /// body doesn't jump on every enter/exit) but stops accepting taps — a tap
  /// would reload the list and silently clear the user's selection.
  final bool enabled;

  /// Lay the tabs out in a [Wrap] instead of a horizontal scroller.
  ///
  /// Off for entity lists, where the strip is chrome above rows that render
  /// either way and a scrolled-off tab costs nothing but a swipe. **On for the
  /// dashboard's Invoices & Quotes panel**, where the strip *is* the feature:
  /// its items carry counts, so an item pushed off the edge hides state rather
  /// than a navigation target — the same reason the Tasks filter chips wrap
  /// (`docs/pane-width-and-overflow.md`). Seven tabs are ~615 px against a
  /// ~334 px phone card and a ~570 px card in the desktop two-column band, so
  /// scrolled it would hide four counts including a red one.
  ///
  /// Self-measuring, so there is no breakpoint to pass: one run where it fits,
  /// two (three in German, or at a large text scale) where it doesn't. Safe
  /// under the wide dashboard grid's `IntrinsicHeight` — `RenderWrap` answers
  /// intrinsics via `getDryLayout`, it is not a `LayoutBuilder`.
  final bool wrap;

  /// Tighter vertical padding, for an entity list at the Compact list density.
  /// A parameter rather than a read of `ListDensityScope` so the widget stays
  /// presentational — and so the dashboard's [wrap] strip, which shares this
  /// widget and is out of the density's scope, never picks it up. The touch
  /// floor still applies.
  final bool dense;

  /// Shown at the end of the strip's row only while it fits after the tabs
  /// ([TrailingIfRoom]) — a wide list's totals line (docs/entity-lists.md
  /// § A money list's totals line). It never pushes or squeezes a tab: when
  /// the tabs need the row, it is simply not drawn. Ignored by the [wrap]
  /// layout. Brings its own end padding.
  final Widget? trailing;

  @override
  State<EntityListStatusTabs> createState() => _EntityListStatusTabsState();
}

class _EntityListStatusTabsState extends State<EntityListStatusTabs> {
  final _scroll = ScrollController();

  /// One stream per tab, built once per [EntityListStatusTabs.streamKey].
  ///
  /// Load-bearing: `watchEntityCount` returns a **fresh** stream per call, and
  /// this strip rebuilds with the list's ViewModel — i.e. on every Drift
  /// emission and every page load. Feeding a `StreamBuilder` inline would tear
  /// down and re-subscribe every count query on every notify. Same cache the
  /// Sidebar counters settings preview uses, for the same reason.
  final _streams = <String, Stream<int>>{};
  String? _cachedFor;

  /// One stable key per tab **position**, so the selected tab can be scrolled
  /// into view. A restored "Overdue" is the fourth tab and off-screen on a
  /// phone, so without the scroll the strip opens looking like nothing is
  /// selected.
  ///
  /// Keyed by index rather than by "the selected one": a single key that moved
  /// with the selection would re-parent that tab's subtree on every switch,
  /// tearing down and re-subscribing its count stream for nothing.
  final _tabKeys = <GlobalKey>[];
  bool _didRevealSelection = false;
  bool _didScheduleFirstFrame = false;

  @override
  void initState() {
    super.initState();
    _ensureKeys();
    _ensureStreams();
    _scheduleFirstFrame();
  }

  @override
  void didUpdateWidget(EntityListStatusTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    _ensureKeys();
    _ensureStreams();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _ensureKeys() {
    while (_tabKeys.length < widget.tabs.length) {
      _tabKeys.add(GlobalKey());
    }
  }

  void _ensureStreams() {
    if (_cachedFor == widget.streamKey) return;
    _cachedFor = widget.streamKey;
    _streams
      ..clear()
      ..addEntries(
        widget.tabs.map(
          (t) => MapEntry(t.countModeId, widget.countStream(t.countModeId)),
        ),
      );
  }

  /// Reveal the restored tab, then rebuild once so the edge fades can read a
  /// scroll position that only exists after the first layout.
  ///
  /// `attach` adds the controller's listener but does not itself notify, so
  /// without the rebuild a strip nobody scrolls never paints its trailing fade.
  /// The reveal keeps its own latch — it must fire once, for a restored
  /// selection — while the rebuild is unconditional (a strip whose selection is
  /// tab 0 still overflows and still needs the hint).
  void _scheduleFirstFrame() {
    if (_didScheduleFirstFrame) return;
    _didScheduleFirstFrame = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _revealSelection();
      setState(() {});
    });
  }

  void _revealSelection() {
    if (_didRevealSelection || widget.selectedIndex <= 0) return;
    _didRevealSelection = true;
    final index = widget.selectedIndex;
    if (index >= _tabKeys.length) return;
    final ctx = _tabKeys[index].currentContext;
    if (ctx == null) return;
    // `Scrollable.ensureVisible` walks every enclosing scrollable, which is
    // safe here only because `_bodyWithBanner` mounts this strip as a plain
    // `Column` sibling of the list — the walk finds nothing but our own
    // horizontal scroller. Don't move the strip inside a scroll view without
    // switching to `_scroll.position.ensureVisible` (which takes a
    // `RenderObject`, not a context, and needs a `hasClients` guard). The one
    // host that IS inside one — the dashboard's Invoices & Quotes panel — uses
    // `wrap: true`, which has no scroller and never reaches this.
    Scrollable.ensureVisible(ctx, alignment: 0.5, duration: Duration.zero);
  }

  /// The tab buttons, in strip order. Shared by both layout modes so the two
  /// cannot drift apart.
  List<Widget> _buttons(InTheme tokens) => [
    for (var i = 0; i < widget.tabs.length; i++)
      _StatusTabButton(
        key: _tabKeys[i],
        tab: widget.tabs[i],
        active: i == widget.selectedIndex,
        tokens: tokens,
        wrapped: widget.wrap,
        dense: widget.dense,
        countStream: widget.showCounts
            ? _streams[widget.tabs[i].countModeId]
            : null,
        onTap: widget.enabled ? () => widget.onTap(widget.tabs[i]) : null,
      ),
  ];

  /// Wrapped layout: every tab visible at rest, the strip growing by a run
  /// rather than hiding its trailing counts. No scroller, so no fades, no
  /// reveal and no first-frame rebuild to schedule.
  Widget _wrapped(InTheme tokens) => Padding(
    padding: widget.contentPadding,
    child: Wrap(
      spacing: InSpacing.sm,
      runSpacing: InSpacing.sm,
      children: _buttons(tokens),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    if (widget.wrap) {
      return Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _wrapped(tokens),
            Divider(height: 1, thickness: 1, color: tokens.border),
          ],
        ),
      );
    }
    _scheduleFirstFrame();
    // The strip can be hosted without a Scaffold (embedded / test pumps), so it
    // supplies the Material its InkWells need. Transparent = no visual change.
    return Material(
      type: MaterialType.transparency,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // A width change that leaves `pixels` alone — a rotation, a window
          // resize, the pane widening until the strip fits — reaches no
          // `ScrollController` listener: `applyContentDimensions` only schedules
          // a `ScrollMetricsNotification`. Without this the strip keeps whichever
          // fades the previous width called for.
          _withTrailing(
            NotificationListener<ScrollMetricsNotification>(
              onNotification: (_) {
                if (mounted) setState(() {});
                return false;
              },
              child: Stack(
                children: [
                  SingleChildScrollView(
                    controller: _scroll,
                    scrollDirection: Axis.horizontal,
                    padding: widget.contentPadding,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: _buttons(tokens),
                    ),
                  ),
                  // Fades hinting that more tabs scroll off-screen, GATED on the
                  // scroll position — the same shape `EntityDetailTabs` uses.
                  // Unconditional, the trailing one veils the last tab's own count
                  // badge as soon as the strip reaches its end: the scroller has no
                  // trailing `contentPadding`, and the badge is the tab's last child
                  // behind only `InSpacing.md` (8 px on a phone), so it sits inside
                  // the 24 px gradient. Reachable by flicking the strip, and by a
                  // `badge_mode` restored from `nav_state` naming the last tab —
                  // `_revealSelection` clamps to `maxScrollExtent` and parks it
                  // flush against that edge. The leading fade was missing outright,
                  // so a scrolled strip gave no hint that "All" was off-screen.
                  Positioned.fill(
                    child: IgnorePointer(
                      child: AnimatedBuilder(
                        animation: _scroll,
                        builder: (context, _) {
                          // `hasContentDimensions`, not just `hasClients`: the
                          // position attaches on the first build but its extents
                          // only exist after layout, and reading one early throws a
                          // null check straight out of
                          // `ScrollPosition.minScrollExtent`.
                          final p =
                              _scroll.hasClients &&
                                  _scroll.position.hasContentDimensions
                              ? _scroll.position
                              : null;
                          final atStart =
                              p == null || p.pixels <= p.minScrollExtent;
                          final atEnd =
                              p == null || p.pixels >= p.maxScrollExtent;
                          return Stack(
                            children: [
                              if (!atStart) _edgeFade(tokens, leading: true),
                              if (!atEnd) _edgeFade(tokens, leading: false),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Divider(height: 1, thickness: 1, color: tokens.border),
        ],
      ),
    );
  }

  /// The tabs, with [EntityListStatusTabs.trailing] after them while it fits.
  /// Always the one [TrailingIfRoom], a null trailing included: the tabs'
  /// scroller must keep its place in the tree, or a line arriving would
  /// remount it while the old one still holds the scroll controller.
  Widget _withTrailing(Widget tabs) =>
      TrailingIfRoom(lead: tabs, trailing: widget.trailing);

  /// A gradient hinting that more tabs lie beyond one edge.
  ///
  /// `PositionedDirectional` + `AlignmentDirectional` so it lands on the
  /// correct physical edge in Arabic / Hebrew too. Not shared with
  /// `EntityDetailTabs._leadingFade`: that strip fades its start edge only,
  /// its end edge being the opaque all-tabs slot.
  Widget _edgeFade(InTheme tokens, {required bool leading}) =>
      PositionedDirectional(
        top: 0,
        bottom: 0,
        start: leading ? 0 : null,
        end: leading ? null : 0,
        child: Container(
          width: 24,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: leading
                  ? AlignmentDirectional.centerEnd
                  : AlignmentDirectional.centerStart,
              end: leading
                  ? AlignmentDirectional.centerStart
                  : AlignmentDirectional.centerEnd,
              colors: [tokens.bg.withValues(alpha: 0), tokens.bg],
            ),
          ),
        ),
      );
}

class _StatusTabButton extends StatelessWidget {
  const _StatusTabButton({
    required this.tab,
    required this.active,
    required this.tokens,
    required this.countStream,
    required this.onTap,
    this.wrapped = false,
    this.dense = false,
    super.key,
  });

  final ResolvedStatusTab tab;
  final bool active;
  final InTheme tokens;

  /// In a wrapped strip the 2 px underline is wrong: it takes its meaning from
  /// sitting on the strip's bottom rule, and on the first run it would float
  /// mid-surface reading as a stray line. Selection becomes an `accentSoft`
  /// fill instead — the treatment `SidebarNavItem` uses for this same
  /// vocabulary (a label plus a `SidebarBadge` count, no rule beneath), and the
  /// one `SidebarBadge.active` already exists to retune its palette against.
  final bool wrapped;

  /// See [EntityListStatusTabs.dense].
  final bool dense;

  /// Null hides the badge entirely (archived / deleted view).
  final Stream<int>? countStream;

  /// Null while the list is in multi-select — renders, doesn't respond.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    // Inactive uses `ink2`, matching the entity-detail tab strip: muted but
    // clearly readable against the active state.
    final color = active ? tokens.ink : tokens.ink2;
    final stream = countStream;
    // `MergeSemantics` OUTSIDE, so the role node and the `InkWell`'s gesture
    // node collapse into one: `SemanticsRole.tab` asserts that the node
    // carrying it also carries a tap action, which the role node alone
    // does not.
    return MergeSemantics(
      child: Semantics(
        // Without this the strip is seven unrelated nodes: a screen reader
        // reads "Draft", then "12", and never says which of them is showing.
        // `tab` is the role Material's own `TabBar` declares, and its debug
        // check requires `selected` alongside — the same fix `SidebarNavItem`
        // carries, for a stronger at-rest cue than this underline.
        // Only while it is actually activatable: the role asserts a tap
        // action, and during multi-select the strip stays laid out with
        // `onTap` null (a tap would clear the user's selection). A tab nobody
        // can activate should not announce itself as one either.
        role: onTap == null ? null : SemanticsRole.tab,
        selected: active,
        child: _button(context, color, stream),
      ),
    );
  }

  /// The label and its count. [count] is null before the first emission —
  /// nothing is drawn for it then, as a flash of "0" that jumps reads as a bug.
  ///
  /// In the wrapped (dashboard Invoices / Quotes) strip an inactive tab whose
  /// count is 0 draws its label in `ink3`: faded, but still a tab — it stays
  /// tappable. The list strip keeps `ink2` at zero; there the neutral badge
  /// already says it.
  Widget _content(
    BuildContext context,
    Color color,
    int? count, {
    bool hasCount = false,
  }) {
    final faded = wrapped && !active && count == 0;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          context.tr(tab.labelKey),
          style: TextStyle(
            fontSize: 13,
            fontWeight: active ? FontWeight.w600 : FontWeight.w500,
            color: faded ? tokens.ink3 : color,
          ),
        ),
        if (hasCount && count != null) ...[
          const SizedBox(width: InSpacing.sm),
          SidebarBadge(
            count: count,
            active: active,
            // Zero wears the neutral palette whatever the bucket's tone: a red
            // "0" would claim urgency about the one outcome that means there's
            // nothing to do. Unlike the rail, the badge still renders at zero —
            // "Draft 0" is the answer to the question the tab asks.
            tone: count == 0 ? SidebarBadgeTone.neutral : tab.tone,
            // The wrapped form is the dashboard's, where the tab is already a
            // fill on a card.
            bordered: !wrapped,
          ),
        ],
      ],
    );
  }

  Widget _button(BuildContext context, Color color, Stream<int>? stream) {
    return InkWell(
      onTap: onTap,
      borderRadius: wrapped ? BorderRadius.circular(InRadii.r2) : null,
      child: ConstrainedBox(
        // A floor, never a fixed height: clamping the line box slices Inter
        // Tight's descenders once the UI text scale passes ~1.14.
        constraints: BoxConstraints(
          minHeight: Env.isTouchPrimary ? InSizes.touchTarget : 0,
        ),
        child: Container(
          // The wrapped (dashboard) chip is a compact pill: 6 px top and
          // bottom, about 30 px with its label; at the list strip's 12 it was
          // 42 px, taller than the rows it filters.
          padding: EdgeInsets.symmetric(
            horizontal: wrapped ? 10 : InSpacing.md(context),
            vertical: wrapped
                ? 6
                : (dense ? InSpacing.sm : InSpacing.md(context)),
          ),
          decoration: wrapped
              ? BoxDecoration(
                  color: active ? tokens.accentSoft : Colors.transparent,
                  borderRadius: BorderRadius.circular(InRadii.r2),
                )
              : BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: active ? tokens.accent : Colors.transparent,
                      width: 2,
                    ),
                  ),
                ),
          // `Align(widthFactor: 1)` rather than the `Container`'s own
          // `alignment`: a `Container` with an alignment expands to its
          // incoming maxWidth, which is infinite inside the scrolling `Row`
          // (so it shrink-wrapped) but FINITE inside the `Wrap` — where every
          // tab would stretch to the full card width and the strip would
          // render one tab per line. The factors size it to the row instead,
          // while the heightFactor still centres it in the touch-target floor.
          child: Align(
            alignment: Alignment.center,
            widthFactor: 1,
            heightFactor: 1,
            // The count stream wraps the label as well as the badge: in the
            // wrapped (dashboard) strip a tab with nothing in it fades its
            // label too, so the zero reads at a glance.
            child: stream == null
                ? _content(context, color, null)
                : OnStageStreamBuilder<int>(
                    stream: stream,
                    builder: (context, snap) =>
                        _content(context, color, snap.data, hasCount: true),
                  ),
          ),
        ),
      ),
    );
  }
}

/// The status tabs of a list embedded in a record's tab, as one-click
/// segments in its toolbar — beside the search field, before New.
///
/// The same catalog as the strip above a standalone list (`listStatusTabsFor`)
/// and the same state (`badge_mode`, `exclusiveStatusFilters`), with two
/// differences that are the point:
///
///  * **No counts.** The strip's counts are company-wide, and "Draft 47" over
///    one client's three invoices would be a lie — which is why an embedded
///    list once had no status control but the Status chip.
///  * **Only where the toolbar has room.** `EmbeddedListTopRow` places them
///    when the search field keeps `kEmbeddedSearchMinWidth` beside them
///    ([naturalWidth]); otherwise they are left out and the Status chip in the
///    search field is the way to filter, as before.
///
/// A row of the dashboard strip's wrapped chips (an `accentSoft` fill for the
/// selected one, no underline) in one bordered box. The border is a
/// foreground decoration, and on touch the box has no padding, so the 44 px
/// chips still fit the header row's slot.
class EmbeddedStatusSegments extends StatelessWidget {
  const EmbeddedStatusSegments({
    required this.tabs,
    required this.selectedIndex,
    required this.onTap,
    this.enabled = true,
    super.key,
  });

  /// `All` first — build it with `listStatusTabsFor`.
  final List<ResolvedStatusTab> tabs;

  /// As [EntityListStatusTabs.selectedIndex]: -1 selects nothing.
  final int selectedIndex;

  final void Function(ResolvedStatusTab tab) onTap;

  /// As [EntityListStatusTabs.enabled].
  final bool enabled;

  /// The gap before the box, which the segments carry themselves so a host
  /// that ends up drawing nothing pays nothing for them.
  static const double leadingGap = 12;

  static const double _spacing = 2;
  static double _boxPadding() => Env.isTouchPrimary ? 0 : 3;

  /// The width the segments take at rest, measured: every label at its
  /// selected (heavier) weight, so selecting one never pushes the row past
  /// the width it was placed at.
  static double naturalWidth(
    BuildContext context,
    List<ResolvedStatusTab> tabs,
  ) {
    if (tabs.isEmpty) return 0;
    final painter = TextPainter(
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    );
    var width = 0.0;
    try {
      for (final tab in tabs) {
        painter
          ..text = TextSpan(
            text: context.tr(tab.labelKey),
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          )
          ..layout();
        width += painter.width + 20;
      }
    } finally {
      painter.dispose();
    }
    return leadingGap +
        width +
        _spacing * (tabs.length - 1) +
        _boxPadding() * 2 +
        // Rounding in the measured labels.
        tabs.length;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: leadingGap),
      child: Material(
        type: MaterialType.transparency,
        child: Container(
          padding: EdgeInsets.all(_boxPadding()),
          decoration: BoxDecoration(
            color: tokens.surface,
            borderRadius: BorderRadius.circular(InRadii.r2),
          ),
          foregroundDecoration: BoxDecoration(
            border: Border.all(color: tokens.border),
            borderRadius: BorderRadius.circular(InRadii.r2),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < tabs.length; i++) ...[
                if (i > 0) const SizedBox(width: _spacing),
                _StatusTabButton(
                  tab: tabs[i],
                  active: i == selectedIndex,
                  tokens: tokens,
                  wrapped: true,
                  countStream: null,
                  onTap: enabled ? () => onTap(tabs[i]) : null,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
