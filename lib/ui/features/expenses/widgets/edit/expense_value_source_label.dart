import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/domain/expenses/expense_value_sources.dart';
import 'package:admin/domain/expenses/receipt_fill.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/expenses/view_models/expense_edit_view_model.dart';
import 'package:admin/ui/features/expenses/widgets/edit/receipt_read_banner.dart';

/// "From bank", "From rule · *name*" or "Last used for this vendor" (the
/// From history label) under an expense field, in the helper's place
/// (`docs/expense-value-sources.md`). The same look as the "From receipt"
/// marker ([ReceiptFieldMarker]), and like it read with the field's own
/// semantics, so a screen reader hears where the value came from.
class ExpenseValueSourceLabel extends StatelessWidget {
  const ExpenseValueSourceLabel({super.key, required this.value});

  final SourcedValue value;

  /// The label under [field] on [vm], or null for none. A receipt marker
  /// wins: a read is the newest thing to have set the value. A receipt's
  /// offer alone (its date, with Use) is no marker: it goes under the label,
  /// since "From bank" is what the user weighs it against.
  static Widget? of(ExpenseEditViewModel vm, ExpenseSourcedField field) {
    final receiptField = switch (field) {
      ExpenseSourcedField.amount => ReceiptFillField.amount,
      ExpenseSourcedField.date => ReceiptFillField.date,
      ExpenseSourcedField.currency => ReceiptFillField.currency,
      ExpenseSourcedField.vendor => ReceiptFillField.vendor,
      ExpenseSourcedField.category => null,
    };
    final receipt = receiptField == null
        ? null
        : ReceiptFieldMarker.of(vm, receiptField);
    if (receiptField != null && vm.receiptMarker(receiptField) != null) {
      return receipt;
    }
    final source = vm.valueSources[field];
    if (source == null) return receipt;
    final label = ExpenseValueSourceLabel(value: source);
    if (receipt == null) return label;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [label, receipt],
    );
  }

  @override
  Widget build(BuildContext context) {
    final color = context.inTheme.ink3;
    final (IconData icon, String text) = switch (value.source) {
      ExpenseValueSource.receipt => (
        Icons.document_scanner_outlined,
        context.tr('from_receipt'),
      ),
      ExpenseValueSource.bank => (
        Icons.account_balance_outlined,
        context.tr('from_bank'),
      ),
      ExpenseValueSource.rule => (
        Icons.rule,
        value.ruleDeleted
            ? context.tr('from_deleted_rule')
            : value.ruleName == null
            ? context.tr('from_rule')
            : context.tr('from_rule_named', {'name': value.ruleName!}),
      ),
      ExpenseValueSource.history => (
        Icons.history,
        // The 5.1.45 wording, translated in every locale.
        context.tr('last_used_for_this_vendor'),
      ),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: color),
        const SizedBox(width: 4),
        Flexible(
          child: Text(text, style: TextStyle(color: color, fontSize: 12)),
        ),
      ],
    );
  }
}

/// The bank line behind an existing expense and the rule that matched it,
/// read from the device store (never the network) — null for an expense no
/// bank line made. The form never waits on it: labels appear when it lands.
Stream<ExpenseBankOrigin?>? watchExpenseBankOriginIn(
  Services services,
  String companyId,
  String? transactionId,
) {
  if (transactionId == null || transactionId.isEmpty) return null;
  return watchExpenseBankOrigin(
    transaction: services.bankTransactions.watch(
      companyId: companyId,
      id: transactionId,
    ),
    rule: (id) => services.transactionRules.watch(companyId: companyId, id: id),
  );
}
