/// Shared column-width constants for entity list data tables.
///
/// The screen-level column header strip ([EntityListColumnHeaders]) and the
/// per-entity row tiles (`ClientListTile`, `ProductListTile`, …) read these
/// so headers and rows stay column-aligned. Don't drift them apart.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/domain/columns/column_definition.dart';
import 'package:admin/ui/core/list/embedded_list_scope.dart';
import 'package:admin/ui/core/list/list_density_scope.dart';

/// Reserved width for the trailing pill (status badge) slot on the
/// header. Row tiles that don't render a pill should still reserve this
/// width so the header columns line up with the row cells.
const double kColWPillSlot = 96;

/// The trailing slot of a list whose rows end in one icon button instead of a
/// pill (Tasks' Start / Stop): the button's own width. At the pill's 96 the
/// table was wider than its pane sooner than its columns asked for, and the
/// button was what sat under the edge fade (invoiceninja/app#262).
const double kColWIconSlot = 44;

/// Rendered side length of one row-action icon button in the wide table's
/// leading slot: [InSizes.touchTarget] on a touch device, 32 with a pointer.
/// Same split `NavHistoryButtons._HistoryButton` uses.
///
/// [EntityActionsPopupButton] pins its buttons to this with
/// `IconButton.styleFrom(fixedSize:)` + `tapTargetSize: shrinkWrap` rather
/// than letting Flutter size them, so [colWMoreMenu] can be *derived* from the
/// same number instead of predicting framework internals. Left implicit, an
/// `IconButton`'s layout box is floored at `kMinInteractiveDimension` + the
/// visual-density adjustment whenever `ThemeData.materialTapTargetSize` is
/// `padded` (its default on Android/iOS) — 48 − 8 = 40 under
/// `VisualDensity.compact` — which is both wider than the slot allowed for and
/// *under* the app's own touch floor. See invoiceninja/app#89.
double actionButtonSize() => Env.isTouchPrimary ? InSizes.touchTarget : 32;

/// The same button in a wide header's 45 px row ([InSizes.headerTarget]).
double headerButtonSize() => Env.isTouchPrimary ? InSizes.headerTarget : 32;

/// What Android's larger button (48, not 44) adds above and below itself. A
/// row takes it back from its vertical padding, so the bigger target reaches
/// into the padding and a list shows as many rows on Android as on an iPhone
/// (docs/touch-targets.md § 48 on Android, 44 elsewhere).
double _targetSlack() =>
    Env.isTouchPrimary ? (actionButtonSize() - InSizes.fieldTarget) / 2 : 0;

/// Gap between the circled edit pencil and the `…` overflow menu. Material
/// wants >= 8 dp between adjacent touch targets, and these two do very
/// different things (navigate away vs. open a menu), so a boundary mis-tap is
/// costly — this is the knob to turn if the cluster ever reads too tight,
/// never [actionButtonSize].
const double kColActionsClusterGap = InSpacing.sm;

/// Width of the leading row-actions slot. In the wide data table this holds
/// the circled edit pencil + [kColActionsClusterGap] + the `…` overflow menu.
/// The column-header strip, every wide row tile and [computeTableMinWidth]
/// all read this, and they must stay in lockstep or the table misaligns.
///
/// * touch:   44 + 8 + 44 = **96** (48 + 8 + 48 = 104 on Android), exactly
///   the cluster.
/// * pointer: 32 + 8 + 32 = 72, held at **80** — 8 px of deliberate slack, so
///   fixing the mobile overflow didn't shift every desktop table's columns.
///   (A Nov 2026 build folded Edit into the menu with a mouse and cut this
///   to 40; 5.1.30's pencil and slot came back the same month.)
///
/// A function, not a `const` or a top-level `final`: a `final` would freeze
/// the first-read platform for the whole test process and make any
/// `debugDefaultTargetPlatformOverride` test order-dependent.
double colWMoreMenu() =>
    Env.isTouchPrimary ? actionButtonSize() * 2 + kColActionsClusterGap : 80;

/// Width of the avatar / select-all checkbox slot.
const double kColLeadingWidth = 32;

/// Stable minimum height for a narrow entity-list row, an embedded list's row
/// and a record screen's list-like row at the **Normal** (Comfortable) list
/// density. Read it through [entityListRowHeight], which also answers for
/// Compact and for a standalone wide table — never as a bare `minHeight:`
/// (`list_row_density_wiring_test`).
///
/// Applied as a `minHeight` floor by [EntityListRowFloor] so a row never
/// changes height when its leading slot swaps between avatar and selection
/// checkbox — toggling a row's checkbox must not reflow the list. 52: the
/// 32 px avatar and 10 px above and below. A tall row (2-line identity +
/// money column, a large text scale) still grows past the floor. Also used
/// for the master-detail auto-scroll estimate.
const double kEntityListRowHeight = 52;

/// The Comfortable floor of a **standalone list's wide table** row: 5.1.30's
/// 72, restored in Nov 2026 after a redesign took every row to 52 (Hillel
/// preferred the old desktop table). Narrow rows, embedded lists and record
/// rows keep [kEntityListRowHeight]; Compact is unchanged for all of them.
/// See docs/list-density.md § Comfortable wide rows are 5.1.30's 72 px.
const double kWideEntityListRowHeight = 72;

/// Vertical padding of every list row under the **Compact** list density —
/// see [listRowPadding] / [listRowVerticalPadding].
const double kCompactListRowVerticalPadding = 4;

/// The row floor for the active list density: at Normal,
/// [kWideEntityListRowHeight] for a standalone list's wide table row
/// ([wideTable]) and [kEntityListRowHeight] for every other row; at Compact, the tallest thing a row always holds — the
/// [actionButtonSize] buttons — plus [kCompactListRowVerticalPadding] above
/// and below: **40** with a pointer, **52** on touch, where the targets win
/// (Android's larger one comes out of the padding). Same job as the Normal floor (no reflow on the avatar ↔ checkbox swap)
/// and an honest scroll estimate on both kinds of device.
///
/// [subscribe] false reads the density without registering a dependency —
/// for a callback outside `build` (the scaffold's scroll-to-row estimate).
/// See `docs/list-density.md`.
double entityListRowHeight(
  BuildContext context, {
  bool subscribe = true,
  bool wideTable = false,
}) {
  final compact = subscribe
      ? ListDensityScope.isCompactOf(context)
      : ListDensityScope.isCompactRead(context);
  if (!compact) {
    return wideTable ? kWideEntityListRowHeight : kEntityListRowHeight;
  }
  return math.max(
    40,
    actionButtonSize() + 2 * (kCompactListRowVerticalPadding - _targetSlack()),
  );
}

/// A list row's vertical padding: [normal] at the Normal list density,
/// [kCompactListRowVerticalPadding] at Compact. For the record rows that keep
/// their own horizontal inset (activity, history, sends, email history);
/// entity-list tiles use [listRowPadding].
double listRowVerticalPadding(BuildContext context, {required double normal}) =>
    ListDensityScope.isCompactOf(context)
    ? kCompactListRowVerticalPadding
    : normal;

/// Padding inside every entity-list row tile: vertically 10 standalone / 14
/// inside an [EmbeddedListScope] — or [normalVertical] for a tile with its
/// own — at the Normal density, 4 at Compact; horizontally 16 (the gutter
/// [computeTableMinWidth] adds back), except on a [narrow] row on a touch
/// device.
///
/// A narrow row always sits inside a panel or card that is itself inset 16
/// from the screen, so a second 16 inside it was a doubled gutter on a
/// 360 px phone. There it is 12 at the start, and at the end 4 when the row
/// [endsInTarget] — a 44 px `⋮` or call button, whose glyph is centred, so
/// the dots still land ~26 px inside the panel — else 12, so an amount is
/// never left against the panel's edge (multi-select hides the `⋮`). With a
/// pointer the 32 px controls keep the 16. See docs/entity-lists.md § A
/// narrow touch row sits in a panel already inset 16.
EdgeInsetsDirectional listRowPadding(
  BuildContext context, {
  double? normalVertical,
  bool narrow = false,
  bool endsInTarget = false,
}) {
  final v =
      listRowVerticalPadding(
        context,
        normal: normalVertical ?? (EmbeddedListScope.of(context) ? 14 : 10),
      ) -
      _targetSlack();
  if (narrow && Env.isTouchPrimary) {
    return EdgeInsetsDirectional.fromSTEB(12, v, endsInTarget ? 4 : 12, v);
  }
  return EdgeInsetsDirectional.fromSTEB(16, v, 16, v);
}

/// Inset around a standalone list's wide table panel: the horizontal 24 lines
/// the panel's edges up with the header band's row, the status-tab strip's
/// start and the frameless desktop title bar's nav arrows. Comfortable is
/// 5.1.30's card inset, 24 on every side; Compact keeps a 4 px gap under the
/// strip's rule and 16 below the panel (docs/list-density.md).
EdgeInsetsDirectional entityListTableInset({required bool compact}) => compact
    ? const EdgeInsetsDirectional.fromSTEB(24, 4, 24, 16)
    : const EdgeInsetsDirectional.all(24);

/// The [entityListRowHeight] floor every entity-list row sits on.
///
/// `minHeight`, never a fixed height: tall tiles (2-line identity + money
/// column, a large text scale) grow past it and are never clipped.
class EntityListRowFloor extends StatelessWidget {
  const EntityListRowFloor({
    super.key,
    required this.child,
    this.wideTable = false,
  });

  final Widget child;

  /// A standalone list's wide table row: the taller Comfortable floor
  /// ([kWideEntityListRowHeight]).
  final bool wideTable;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(
      minHeight: entityListRowHeight(context, wideTable: wideTable),
    ),
    child: child,
  );
}

/// Horizontal gap between cells in the table grid: 5.1.30's 12 (a Nov 2026
/// redesign's 16 went back with the rest of the wide table).
const double kColCellGap = 12;

/// Gap between the leading row-actions slot ([colWMoreMenu]) and the
/// avatar / select-checkbox slot. Intentionally tighter than the 12 px
/// inter-column [kColCellGap] so the action cluster sits flush against the
/// checkbox. Used by the header strip and every wide row tile at exactly
/// that one position so they stay column-aligned. (The actions slot already
/// hugs its cluster — [colWMoreMenu] = edit + gap + menu on touch, plus 8 px
/// of slack with a pointer — so 0 here keeps the checkbox tight to the menu.)
const double kColActionsLeadingGap = 0;

/// Minimum width for a flex column when the table sums its min widths to
/// decide whether to engage the horizontal scroller. Today only one column
/// per entity flexes (typically the identity / name column).
const double kColumnFlexMinWidth = 220;

/// Total minimum width the wide-mode data-table needs to lay out without
/// overflowing. Add up the slot widths used by every row tile and column
/// header so the scaffold can decide when to engage the horizontal
/// scroller. Mirrors the (previously duplicated) `_computeTableMinWidth`
/// helper that lived in each list screen.
///
/// [widths] overrides a column's declared width — a width the user dragged
/// (`resolveColumnWidths`); a column missing from it counts its own.
/// [trailingSlot] is the list's `GenericListViewModel.trailingSlotWidth`.
double computeTableMinWidth(
  List<ColumnDefinition<dynamic>> columns, {
  Map<String, double> widths = const {},
  double trailingSlot = kColWPillSlot,
}) {
  var total = colWMoreMenu() + kColActionsLeadingGap; // actions + tight gap
  total += kColLeadingWidth + kColCellGap; // avatar/checkbox + gap
  for (final c in columns) {
    total += widths[c.id] ?? (c.isFlex ? kColumnFlexMinWidth : c.width!);
    total += kColCellGap;
  }
  total += trailingSlot;
  // Mirror the row's horizontal padding (`EdgeInsetsDirectional.fromSTEB(16, _, 16, _)`).
  return total + 32;
}
