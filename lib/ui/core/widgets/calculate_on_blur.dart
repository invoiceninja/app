import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/utils/amount_expression.dart';
import 'package:admin/utils/formatting.dart';

/// Around an amount field: arithmetic typed into it (`120*1.2`) becomes its
/// result (`144`) when the user leaves the field. `parseDecimal` has already
/// given the form the same value, so nothing is written back.
class CalculateOnBlur extends StatelessWidget {
  const CalculateOnBlur({
    super.key,
    required this.controller,
    required this.child,
    this.useCommaAsDecimalPlace = false,
    this.enabled = true,
  });

  final TextEditingController controller;
  final bool useCommaAsDecimalPlace;

  /// Off for a field whose text is no amount, so that a field never changes
  /// its place in the tree over it.
  final bool enabled;
  final Widget child;

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onFocusChange: (focused) {
      if (focused || !enabled || !isAmountExpression(controller.text)) return;
      controller.text = decimalInputText(
        parseDecimal(
              controller.text,
              useCommaAsDecimalPlace: useCommaAsDecimalPlace,
            ) ??
            Decimal.zero,
      );
    },
    child: child,
  );
}
