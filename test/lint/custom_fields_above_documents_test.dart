import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A record's custom fields come above its Documents card on its edit form
/// (invoiceninja/flutter#226). They used to be below it on most forms, so a
/// field filled in on every task sat under a drop zone used on few. A company
/// with no custom fields shows no section, so nothing on screen gives the
/// order away until someone sets one up.
void main() {
  for (final path in [
    'payments/widgets/edit/payment_edit_layout.dart',
    'products/widgets/edit/product_edit_layout.dart',
    'projects/widgets/edit/project_edit_layout.dart',
    'recurring_expenses/widgets/edit/recurring_expense_edit_layout.dart',
    'tasks/widgets/edit/task_edit_layout.dart',
  ]) {
    test(path, () {
      final source = File('lib/ui/features/$path').readAsStringSync();
      // Each place the form lays the two out: the section, then the card.
      final order = [
        for (final m in RegExp(
          r'(?<!Widget |const )_[cC]ustomFields(?:Section|Collapsible)\('
          r'|FormDocumentsCard\(',
        ).allMatches(source))
          m.group(0)!.startsWith('_') ? 'fields' : 'documents',
      ];
      expect(order, isNotEmpty);
      for (var i = 0; i < order.length; i += 2) {
        expect(order.sublist(i, i + 2), ['fields', 'documents']);
      }
    });
  }
}
