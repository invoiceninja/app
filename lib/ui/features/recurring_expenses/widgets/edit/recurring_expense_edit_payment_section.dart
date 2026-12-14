import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/edit/entity_edit_field.dart';
import 'package:admin/ui/features/dashboard/widgets/card_shell.dart';
import 'package:admin/ui/features/payments/widgets/payment_type_picker_field.dart';
import 'package:admin/ui/features/recurring_expenses/view_models/recurring_expense_edit_view_model.dart';

/// "Mark paid" revealing the payment type and transaction reference each
/// expense the schedule creates will carry — React's Additional Info fields,
/// laid out as the expense form's Payment card. React also shows a payment
/// Date; it is left out, as v1 does, because the server never copies it to
/// the expenses it creates (`RecurringExpenseToExpenseFactory`).
///
/// Turning the switch off clears the two fields, but the view model keeps
/// them aside until the form closes, so turning it back on brings them back
/// ([RecurringExpenseEditViewModel.setMarkPaid]).
class RecurringExpenseEditPaymentSection extends StatelessWidget {
  const RecurringExpenseEditPaymentSection({super.key, required this.vm});

  final RecurringExpenseEditViewModel vm;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final theme = Theme.of(context);
    final shown = vm.showsPaymentFields;
    return DashboardCardShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          MergeSemantics(
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        context.tr('mark_paid'),
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: tokens.ink,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        context.tr('mark_paid_help'),
                        style: TextStyle(color: tokens.ink3, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: shown,
                  onChanged: vm.isSaving ? null : vm.setMarkPaid,
                ),
              ],
            ),
          ),
          if (shown)
            Padding(
              padding: const EdgeInsets.only(top: InSpacing.sm),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final fields = <Widget>[
                    PaymentTypePickerField(
                      companyId: vm.companyId,
                      label: context.tr('payment_type'),
                      selectedId: vm.draft.paymentTypeId,
                      onChanged: vm.setPaymentTypeId,
                      errorText: vm.fieldErrorFor('payment_type_id'),
                    ),
                    EntityEditField(
                      label: context.tr('transaction_reference'),
                      initial: vm.draft.transactionReference,
                      onChanged: vm.setTransactionReference,
                      errorText: vm.fieldErrorFor('transaction_reference'),
                      autocorrect: false,
                    ),
                  ];
                  if (constraints.maxWidth < 600) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: fields,
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var i = 0; i < fields.length; i++) ...[
                        if (i > 0) SizedBox(width: InSpacing.md(context)),
                        Expanded(child: fields[i]),
                      ],
                    ],
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
