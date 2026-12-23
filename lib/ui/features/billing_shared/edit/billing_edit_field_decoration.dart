import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/ui/core/widgets/field_label.dart';

/// Canonical compact field decoration for the billing-doc edit cards, wide
/// and narrow. Mirrors `SearchableDropdownField`'s look (dense, md
/// padding, rounded outline, accent focus) so plain `TextField`s, the
/// Client/Design pickers, and `InDateField` all render with the SAME
/// height, corners and inset. Without this the wide form mixed three field
/// heights, and the narrow one two shapes: a bare `InputDecoration` takes the
/// theme's rounder border and wider inset.
///
/// [dropdown] is for a `DropdownButtonFormField`: its button sets a 24 px
/// floor under the text where a text field's line is 20, so with its label
/// above ([LabeledField.above]) it takes two pixels less padding to come out
/// the same height (`field_label.dart` does it for a bare decoration).
InputDecoration billingFieldDecoration(
  BuildContext context, {
  String? label,
  String? hint,
  String? errorText,
  bool dropdown = false,
}) {
  final tokens = context.inTheme;
  final border = inFieldBorder(tokens, radius: InRadii.r1);
  return InputDecoration(
    // lint: allow-inside-label every caller wraps its field in LabeledField
    labelText: label,
    hintText: hint,
    errorText: errorText,
    isDense: true,
    contentPadding: EdgeInsets.symmetric(
      horizontal: InSpacing.md(context),
      vertical: dropdown && LabeledField.above(context)
          ? InSizes.fieldPadV - 2
          : InSizes.fieldPadV,
    ),
    border: border,
  );
}
