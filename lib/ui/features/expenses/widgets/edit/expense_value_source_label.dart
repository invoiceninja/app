import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/domain/expenses/expense_value_sources.dart';
import 'package:admin/domain/expenses/receipt_fill.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/expenses/view_models/expense_edit_view_model.dart';
import 'package:admin/ui/features/expenses/widgets/edit/receipt_read_banner.dart';
import 'package:admin/utils/bidi.dart';

/// "From bank", "From rule · *name*" or "From history · 7 of 9 Uber
/// expenses" under an expense field, in the helper's place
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
      ExpenseSourcedField.shouldBeInvoiced => null,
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

  /// "From history · 7 of 9 Uber expenses" and its siblings; plain "From
  /// history" when the name is unknown. [name] dresses the vendor's or
  /// client's name for where it is shown (the default: as it is).
  static String historyText(
    BuildContext context,
    HistoryEvidence? h, {
    String Function(String name)? name,
  }) {
    if (h == null || h.name.isEmpty) return context.tr('from_history');
    final shown = name?.call(h.name) ?? h.name;
    final counts = {
      'count': '${h.count}',
      'total': '${h.outOf}',
      'name': shown,
    };
    return switch (h.kind) {
      HistoryEvidenceKind.mostUsed => context.tr('from_history_used', counts),
      HistoryEvidenceKind.lastUsed => context.tr('from_history_last_used', {
        'name': shown,
      }),
      HistoryEvidenceKind.billed => context.tr('from_history_billed', counts),
      HistoryEvidenceKind.notBilled => context.tr(
        'from_history_not_billed',
        counts,
      ),
    };
  }

  /// The label's words; [name] dresses a vendor, client or rule name.
  String _text(BuildContext context, String Function(String name) name) =>
      switch (value.source) {
        ExpenseValueSource.receipt => context.tr('from_receipt'),
        ExpenseValueSource.bank => context.tr('from_bank'),
        ExpenseValueSource.rule =>
          value.ruleDeleted
              ? context.tr('from_deleted_rule')
              : value.ruleName == null
              ? context.tr('from_rule')
              : context.tr('from_rule_named', {'name': name(value.ruleName!)}),
        ExpenseValueSource.history => historyText(
          context,
          value.history,
          name: name,
        ),
      };

  @override
  Widget build(BuildContext context) {
    final color = context.inTheme.ink3;
    final icon = switch (value.source) {
      ExpenseValueSource.receipt => Icons.document_scanner_outlined,
      ExpenseValueSource.bank => Icons.account_balance_outlined,
      ExpenseValueSource.rule => Icons.rule,
      ExpenseValueSource.history => Icons.history,
    };
    // A name is the user's own text, in any script: in a right-to-left
    // sentence it is isolated so an English "Uber, Inc." keeps its order and
    // leaves the Arabic or Hebrew around it in place
    // (docs/right-to-left-layout.md). Display only: `tr()` output stays
    // plain, and so does what the screen reader hears.
    final plain = _text(context, (n) => n);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final text = rtl ? _text(context, firstStrongIsolate) : plain;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: color),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            text,
            semanticsLabel: text == plain ? null : plain,
            style: TextStyle(color: color, fontSize: 12),
          ),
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
