import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/edit/entity_edit_field.dart';
import 'package:admin/ui/core/widgets/field_label.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/utils/number_label.dart';

/// What [expense]'s field holds until something is typed: its public notes,
/// else [suggestion].
String expenseLineSeed(Expense expense, String suggestion) {
  final notes = expense.publicNotes.trim();
  return notes.isEmpty ? suggestion : notes;
}

/// What each expense's line will say, in Add To Invoice: a field per expense
/// with its amount, seeded from the public notes or, when there are none,
/// from the suggestion. Clearing a field leaves that line blank.
///
/// The caller holds only what was typed ([edited]), so an untouched line
/// follows a change of grouping, which changes what is suggested.
class ExpenseLineDescriptions extends StatefulWidget {
  const ExpenseLineDescriptions({
    super.key,
    required this.expenses,
    required this.suggestionFor,
    required this.amountFor,
    required this.edited,
    required this.onChanged,
  });

  final List<Expense> expenses;
  final String Function(Expense expense) suggestionFor;

  /// The line's amount, empty when there is no currency to show it in.
  final String Function(Expense expense) amountFor;

  /// expense id → what was typed for it.
  final Map<String, String> edited;
  final void Function(Expense expense, String text) onChanged;

  @override
  State<ExpenseLineDescriptions> createState() =>
      _ExpenseLineDescriptionsState();
}

class _ExpenseLineDescriptionsState extends State<ExpenseLineDescriptions> {
  /// Past this many the rest wait behind Show all: a field each for a
  /// hundred expenses would bury the markup and the total.
  static const int _kShown = 5;

  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final expenses = widget.expenses;
    // One more than the limit is shown rather than hidden behind a button.
    final cut = !_all && expenses.length > _kShown + 1;
    final stacked = MediaQuery.textScalerOf(context).scale(1) >= 1.3;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          context.tr('expense_line_descriptions'),
          style: LabeledField.textStyle(context),
        ),
        for (final e in cut ? expenses.take(_kShown) : expenses)
          _row(context, tokens, e, stacked: stacked),
        if (cut)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: () => setState(() => _all = true),
              child: Text(
                context.tr('show_all_count', {'count': '${expenses.length}'}),
              ),
            ),
          ),
      ],
    );
  }

  Widget _row(
    BuildContext context,
    InTheme tokens,
    Expense e, {
    required bool stacked,
  }) {
    final suggestion = widget.suggestionFor(e);
    final typed = widget.edited[e.id];
    final suggested =
        typed == null && e.publicNotes.trim().isEmpty && suggestion.isNotEmpty;
    final amount = widget.amountFor(e);
    final field = EntityEditField(
      key: ValueKey('expense_line_${e.id}'),
      label: e.number.isEmpty
          ? context.tr('description')
          : ltrValue(context, numberLabel(e.number)),
      initial: typed ?? expenseLineSeed(e, suggestion),
      onChanged: (v) => widget.onChanged(e, v),
      maxLines: 4,
      minLines: 1,
      textCapitalization: TextCapitalization.sentences,
      // Always there, so the amount beside the field stays level with it and
      // nothing below moves when the first letter is typed.
      helper: Text(
        suggested ? context.tr('expense_line_suggested') : '',
        style: TextStyle(color: tokens.ink2, fontSize: 12),
      ),
    );
    final total = LtrText(
      amount,
      style: TextStyle(color: tokens.ink, fontWeight: FontWeight.w600),
    );
    if (stacked) {
      return Column(
        key: ValueKey('expense_line_row_${e.id}'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          field,
          if (amount.isNotEmpty)
            Align(alignment: AlignmentDirectional.centerEnd, child: total),
        ],
      );
    }
    return Row(
      key: ValueKey('expense_line_row_${e.id}'),
      children: [
        Expanded(child: field),
        if (amount.isNotEmpty) ...[
          const SizedBox(width: InSpacing.sm),
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 72),
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              widthFactor: 1,
              child: total,
            ),
          ),
        ],
      ],
    );
  }
}
