import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/data/models/domain/billing/billing_doc_fields.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/field_label.dart';
import 'package:admin/ui/features/billing_shared/view_models/billing_doc_edit_view_model.dart';
import 'package:admin/utils/amount_expression.dart';
import 'package:admin/utils/formatting.dart';

/// The shares of the total the deposit field's % menu offers.
const _kShares = [10, 20, 25, 30, 50, 75];

/// A billing document's Partial / Deposit, for both edit layouts: an amount,
/// or a share of the total, typed (`25%`) or picked from the % menu, which a
/// phone's number pad has no key for (invoiceninja/invoiceninja#5315).
///
/// Leaving the field turns what was typed into the amount it came to.
class BillingDocDepositField extends StatelessWidget {
  const BillingDocDepositField({
    super.key,
    required this.vm,
    required this.controller,
    required this.decoration,
    this.focusNode,
    this.onSubmitted,
  });

  final BillingDocPartialSetters<BillingDocPartialFields> vm;
  final TextEditingController controller;

  /// The layout's own look for the box; the % menu is added to it.
  final InputDecoration decoration;
  final FocusNode? focusNode;
  final ValueChanged<String>? onSubmitted;

  void _showAmount() => controller.text = decimalInputText(vm.draft.partial);

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) {
        if (focused) return;
        if (isPercentInput(controller.text) ||
            isAmountExpression(controller.text)) {
          _showAmount();
        }
      },
      child: LabeledField(
        label: context.tr('partial'),
        child: TextField(
          controller: controller,
          focusNode: focusNode,
          decoration: decoration.copyWith(
            suffixIcon: PopupMenuButton<int>(
              tooltip: context.tr('percent'),
              // A share of nothing, or of a credit, is no deposit.
              enabled: vm.totals.total > Decimal.zero,
              onSelected: (share) {
                vm.setPartial('$share%');
                _showAmount();
              },
              itemBuilder: (context) => [
                for (final share in _kShares)
                  PopupMenuItem(value: share, child: Text('$share%')),
              ],
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: InSpacing.md(context),
                  vertical: InSpacing.sm,
                ),
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Text(
                    '%',
                    style: TextStyle(color: context.inTheme.ink3),
                  ),
                ),
              ),
            ),
            // No taller than its neighbours, as `EntityEditField.suffixIcon`.
            suffixIconConstraints: BoxConstraints(
              minWidth: Env.isTouchPrimary ? InSizes.touchTarget : 0,
            ),
          ),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: vm.setPartial,
          textInputAction: TextInputAction.done,
          onSubmitted: onSubmitted,
        ),
      ),
    );
  }
}
