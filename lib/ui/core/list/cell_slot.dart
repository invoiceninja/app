import 'package:material_ui/material_ui.dart';

import 'package:admin/domain/columns/column_definition.dart';
import 'package:admin/ui/core/list/list_column_widths.dart';
import 'package:admin/ui/core/widgets/cell_copy_hover.dart';

/// One cell of a wide-table row: aligns the cell, wraps it in the hover-copy
/// affordance, and gives it the column's width — `Expanded` for a flex column,
/// a fixed `SizedBox` otherwise.
///
/// The row-side twin of `_HeaderCell` in `entity_list_column_headers.dart`,
/// which has always been generic and resolves the same width branch. Every
/// entity tile carried a private copy of this class; fifteen of the seventeen
/// were byte-identical and the other two differed only in brace style.
///
/// [entity] is used solely to resolve `column.valueBuilder` for the copy value
/// (a `copiesCellName` column takes it from the cell's own label instead), so
/// nothing here is entity-specific.
class CellSlot<T> extends StatelessWidget {
  const CellSlot({
    required this.column,
    required this.entity,
    required this.child,
    super.key,
  });

  final ColumnDefinition<T> column;
  final T entity;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final aligned = Align(
      alignment: column.align == ColumnAlign.end
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart,
      child: child,
    );
    final cell = CellCopyHover(
      value: column.valueBuilder?.call(entity),
      valueFromChild: column.copiesCellName,
      align: column.align,
      child: aligned,
    );
    // In selection mode a click anywhere on the row toggles it, the Number
    // included: the cell's own targets (its link, the copy button) stand
    // aside so the click reaches the row (docs/row-actions-and-values.md).
    // Always the wrapper, only its flag changing, so entering selection does
    // not remount the cell.
    final slot = IgnorePointer(
      ignoring: ListRowSelectingScope.of(context),
      child: cell,
    );
    // The table's resolved width (a dragged one, or the stretch), else the
    // declared one — the same lookup the header strip makes.
    final width = ListColumnLayout.widthOf(context, column);
    if (width == null) return Expanded(child: slot);
    return SizedBox(width: width, child: slot);
  }
}

/// Whether the list rows below it are in selection mode, put above each row
/// by the list scaffold. Read by [CellSlot]: while selecting, a click on any
/// cell — a Number link, a client name link, a copy button — toggles the row
/// instead of doing what the cell does, since the row's own tap
/// (`onSelectTap`) is the only thing a click should mean then. Without it the
/// link's opaque `GestureDetector` won the gesture arena and a click on the
/// Number opened the record.
class ListRowSelectingScope extends InheritedWidget {
  const ListRowSelectingScope({
    required this.selecting,
    required super.child,
    super.key,
  });

  final bool selecting;

  /// False with no scope above (a row built outside a list scaffold).
  static bool of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<ListRowSelectingScope>()
          ?.selecting ??
      false;

  @override
  bool updateShouldNotify(ListRowSelectingScope oldWidget) =>
      selecting != oldWidget.selecting;
}
