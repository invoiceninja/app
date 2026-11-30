import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/list/entity_list_constants.dart';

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
  });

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
          child: Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: t.surfaceAlt,
                  borderRadius: BorderRadius.circular(InRadii.r2),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(child: bar(_widths[i % _widths.length], 12)),
              const SizedBox(width: 12),
              SizedBox(width: 72, child: bar(1, 12)),
            ],
          ),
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
