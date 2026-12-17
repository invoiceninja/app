import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/static/design_template_completions.dart';

/// The HTML design editor's `$variables` are the server's: what `HtmlEngine`
/// (and `VendorHtmlEngine`) define for an invoice, quote, credit or purchase
/// order PDF. Anything else prints wrong on the real PDF.
void main() {
  Iterable<String> paneVariables() => [
    for (final g in kDesignVariableGroups) ...g.variables,
  ];

  test('the only tag tokens are the line items\' (HtmlEngine defines no '
      'other; the rest exist only in the server\'s preview mock)', () {
    final tokens = [
      for (final t in kDesignTokens) t.token,
      ...paneVariables(),
    ].where((t) => t.endsWith('.tags')).toSet();
    expect(tokens, {r'$product.tags', r'$task.tags'});
  });

  test(r'no $invoices: only payment emails and templates define it '
      '(PaymentHtmlEngine), never an invoice design', () {
    expect(paneVariables(), isNot(contains(r'$invoices')));
  });
}
