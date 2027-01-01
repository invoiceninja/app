import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/domain/expenses/expense_value_sources.dart';
import 'package:admin/domain/expenses/receipt_fill.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/field_action_button.dart';
import 'package:admin/ui/features/expenses/view_models/expense_edit_view_model.dart';
import 'package:admin/ui/features/expenses/widgets/edit/duplicate_expense_prompt.dart';
import 'package:admin/ui/features/expenses/widgets/edit/expense_edit_identity_section.dart';
import 'package:admin/ui/features/expenses/widgets/edit/expense_tax_section.dart';
import 'package:admin/ui/features/expenses/widgets/edit/expense_value_source_label.dart';
import 'package:admin/ui/features/expenses/widgets/edit/mileage_dialog.dart';
import 'package:admin/ui/features/expenses/widgets/edit/receipt_read_banner.dart';
import 'package:admin/ui/features/expenses/widgets/edit/split_expense_dialog.dart';

/// Amount + tax entry for the Expense edit screen. Thin wrapper that feeds the
/// shared [ExpenseTaxSection] from the ViewModel (the Recurring Expense edit
/// screen feeds the same widget from its own VM).
class ExpenseEditAmountTaxSection extends StatelessWidget {
  const ExpenseEditAmountTaxSection({
    super.key,
    required this.vm,
    this.inDialog = false,
  });
  final ExpenseEditViewModel vm;

  /// In the short form an invoice opens: what leads away from the form (Split
  /// into expenses, Tax Settings) is left out.
  final bool inDialog;

  /// Mileage (invoiceninja/invoiceninja#2053): a distance and a rate become
  /// the amount.
  Future<void> _mileage(BuildContext context) async {
    final services = context.read<Services>();
    final result = await showMileageDialog(
      context,
      companyId: vm.companyId,
      currencyId: vm.draft.currencyId,
      clientId: vm.draft.clientId,
      date: vm.draft.date,
    );
    if (result == null || vm.isDisposed || vm.isSaving) return;
    vm.applyMileage(amount: result.amount, note: result.note);
    // Trip to client on an expense with no client: the trip is theirs, set
    // as the Client field sets it (invoice currency and exchange rate too).
    final client = result.client;
    if (client != null && vm.draft.clientId.isEmpty) {
      vm.selectClient(client, currencies: services.statics.currencies);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = vm.draft;
    // The amount and its taxes count as one field for a receipt read: a tax
    // half-typed while the read runs keeps the read off the amount too, and
    // every marker on them stays until the user leaves them. The currency and
    // the date beside the amount keep scopes of their own, so typing a date
    // never holds the read off the amount, nor the amount off the date.
    return ExpenseTaxSection(
      companyId: vm.companyId,
      useCommaAsDecimalPlace: vm.useCommaAsDecimalPlace,
      amount: d.amount,
      amountBeside: ExpenseCurrencyPicker(vm: vm),
      amountTrailing: ExpenseDateField(vm: vm),
      headerAction: FieldActionButton(
        icon: Icons.directions_car_outlined,
        label: context.tr('mileage'),
        onPressed: vm.isSaving ? null : () => _mileage(context),
      ),
      showTaxSettingsHint: !inDialog,
      footer: vm.offersSplit && !inDialog
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FieldActionButton(
                  icon: Icons.call_split,
                  label: context.tr('expense_split'),
                  onPressed: vm.canSplit && !vm.splitting
                      ? () => splitExpenseFromForm(context, vm)
                      : null,
                ),
                // Save ignores it, so it can't be left to be forgotten.
                if (vm.splitPending && !vm.splitting)
                  Text(
                    context.tr('expense_split_pending'),
                    style: TextStyle(color: context.inTheme.warningInk),
                  ),
              ],
            )
          : null,
      wrapAmountFields: (child) => ReceiptFieldFocus(
        vm: vm,
        fields: const [
          ReceiptFillField.amount,
          ReceiptFillField.tax1,
          ReceiptFillField.tax2,
          ReceiptFillField.tax3,
        ],
        child: child,
      ),
      amountError: vm.fieldErrorFor('amount'),
      taxNames: [d.taxName1, d.taxName2, d.taxName3],
      taxRates: [d.taxRate1, d.taxRate2, d.taxRate3],
      taxAmounts: [d.taxAmount1, d.taxAmount2, d.taxAmount3],
      usesInclusiveTaxes: d.usesInclusiveTaxes,
      calculateTaxByAmount: d.calculateTaxByAmount,
      currencyId: d.currencyId,
      taxTotal: d.taxAmountSum,
      total: d.grossAmount,
      onAmountChanged: vm.setAmount,
      onTaxNameChanged: (slot, v) =>
          _apply(slot, vm.setTaxName1, vm.setTaxName2, vm.setTaxName3, v),
      onTaxRateChanged: (slot, v) =>
          _apply(slot, vm.setTaxRate1, vm.setTaxRate2, vm.setTaxRate3, v),
      onTaxAmountChanged: (slot, v) =>
          _apply(slot, vm.setTaxAmount1, vm.setTaxAmount2, vm.setTaxAmount3, v),
      onUsesInclusiveTaxesChanged: vm.setUsesInclusiveTaxes,
      onCalculateByAmountChanged: vm.setCalculateTaxByAmount,
      amountHelper: _amountHelper(context),
      taxHelpers: [
        ReceiptFieldMarker.of(vm, ReceiptFillField.tax1),
        ReceiptFieldMarker.of(vm, ReceiptFillField.tax2),
        ReceiptFieldMarker.of(vm, ReceiptFillField.tax3),
      ],
    );
  }
}

extension on ExpenseEditAmountTaxSection {
  /// The receipt marker, and on a phone a short duplicate note: the prompt
  /// above the form is out of sight there while the keyboard is up.
  Widget? _amountHelper(BuildContext context) {
    final marker = ExpenseValueSourceLabel.of(vm, ExpenseSourcedField.amount);
    final phone = MediaQuery.sizeOf(context).shortestSide < 600;
    if (!phone || vm.possibleDuplicates.isEmpty) return marker;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        ?marker,
        DuplicateAmountNote(vm: vm),
      ],
    );
  }
}

void _apply(
  int slot,
  ValueChanged<String> s1,
  ValueChanged<String> s2,
  ValueChanged<String> s3,
  String v,
) {
  if (slot == 1) {
    s1(v);
  } else if (slot == 2) {
    s2(v);
  } else {
    s3(v);
  }
}
