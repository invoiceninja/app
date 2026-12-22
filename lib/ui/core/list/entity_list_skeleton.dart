import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/domain/columns/column_definition.dart';
import 'package:admin/ui/core/list/entity_list_constants.dart';
import 'package:admin/ui/core/list/list_column_widths.dart';

/// Placeholder rows for a list's first load with nothing cached: the shape of
/// the rows that are coming, at the list's own row height and density, so the
/// list opens looking like a list rather than an empty panel with a spinner
/// in its corner, and the real rows land in place (docs/entity-lists.md § A
/// first load with nothing cached draws placeholder rows).
///
/// Static: no shimmer, so there is nothing to stop under reduced motion and
/// no frame scheduled while it waits. Not scrollable, and never a scroll
/// controller's client: it stands in for the rows, not for the list.
class EntityListSkeleton extends StatelessWidget {
  const EntityListSkeleton({
    super.key,
    this.wideTable = false,
    this.rows = 12,
    this.shrinkWrap = false,
    this.columns,
    this.trailingSlot = kColWPillSlot,
  });

  /// The wide table's columns: each placeholder row then takes the table
  /// row's slots — the actions, the avatar, one bar per column at its
  /// resolved width (`ListColumnLayout`) and alignment, the status pill — so
  /// the rows land under bars already in their places. Null: the narrow
  /// row's avatar and two bars.
  final List<ColumnDefinition<dynamic>>? columns;

  /// The rows' trailing slot, as `GenericListViewModel.trailingSlotWidth`.
  final double trailingSlot;

  /// A standalone wide table's taller Comfortable floor, as
  /// [EntityListRowFloor.wideTable].
  final bool wideTable;
  final int rows;

  /// Size to the rows (an embedded list inside a record's scroll) rather than
  /// fill the panel and clip.
  final bool shrinkWrap;

  /// The bars' widths, as fractions of the row, so neighbouring rows differ
  /// the way real names and numbers do.
  static const List<double> _widths = [0.42, 0.3, 0.36, 0.24, 0.38, 0.28];

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final height = entityListRowHeight(context, wideTable: wideTable);
    Widget bar(double widthFactor, double barHeight) => FractionallySizedBox(
      alignment: AlignmentDirectional.centerStart,
      widthFactor: widthFactor,
      child: Container(
        height: barHeight,
        decoration: BoxDecoration(
          color: t.surfaceAlt,
          borderRadius: BorderRadius.circular(InRadii.r1),
        ),
      ),
    );
    Widget avatar() => Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: t.surfaceAlt,
        borderRadius: BorderRadius.circular(InRadii.r2),
      ),
    );
    Widget tableRow(int i, List<ColumnDefinition<dynamic>> columns) => Row(
      children: [
        SizedBox(width: colWMoreMenu() + kColActionsLeadingGap),
        SizedBox(
          width: kColLeadingWidth,
          child: Center(child: avatar()),
        ),
        const SizedBox(width: kColCellGap),
        for (final (n, column) in columns.indexed) ...[
          () {
            final cell = Align(
              alignment: column.align == ColumnAlign.end
                  ? AlignmentDirectional.centerEnd
                  : AlignmentDirectional.centerStart,
              child: bar(_widths[(i + n) % _widths.length] + 0.3, 12),
            );
            final width = ListColumnLayout.widthOf(context, column);
            return width == null
                ? Expanded(child: cell)
                : SizedBox(width: width, child: cell);
          }(),
          const SizedBox(width: kColCellGap),
        ],
        SizedBox(width: trailingSlot),
      ],
    );
    Widget row(int i) => DecoratedBox(
      key: ValueKey('entity_list_skeleton_row_$i'),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: t.border)),
      ),
      // A floor, as the real row has: nothing here can grow it.
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: height),
        child: Padding(
          padding: const EdgeInsetsDirectional.symmetric(horizontal: 16),
          child: switch (columns) {
            final columns? => tableRow(i, columns),
            null => Row(
              children: [
                avatar(),
                const SizedBox(width: 12),
                Expanded(child: bar(_widths[i % _widths.length], 12)),
                const SizedBox(width: 12),
                SizedBox(width: 72, child: bar(1, 12)),
              ],
            ),
          },
        ),
      ),
    );
    final column = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [for (var i = 0; i < rows; i++) row(i)],
    );
    return Semantics(
      label: context.tr('loading'),
      child: ExcludeSemantics(
        child: shrinkWrap
            ? column
            : ClipRect(
                child: OverflowBox(
                  alignment: AlignmentDirectional.topStart,
                  maxHeight: double.infinity,
                  child: column,
                ),
              ),
      ),
    );
  }
}
