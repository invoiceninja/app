import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/expenses/expense_line_text.dart';

void main() {
  test('category, vendor and date', () {
    expect(
      suggestedExpenseLineText(
        category: 'Parking',
        vendor: 'City Parking',
        date: 'Dec 12, 2026',
      ),
      'Parking (City Parking, Dec 12, 2026)',
    );
  });

  test('what is missing is left out', () {
    expect(
      suggestedExpenseLineText(vendor: 'City Parking', date: 'Dec 12, 2026'),
      'City Parking, Dec 12, 2026',
    );
    expect(
      suggestedExpenseLineText(category: 'Parking', date: 'Dec 12, 2026'),
      'Parking (Dec 12, 2026)',
    );
    expect(suggestedExpenseLineText(category: ' Parking '), 'Parking');
    expect(suggestedExpenseLineText(vendor: 'City Parking'), 'City Parking');
  });

  test('a date alone describes nothing', () {
    expect(suggestedExpenseLineText(date: 'Dec 12, 2026'), '');
    expect(suggestedExpenseLineText(), '');
  });

  test('a category named after its vendor says it once', () {
    expect(
      suggestedExpenseLineText(
        category: 'Uber',
        vendor: 'UBER',
        date: 'Dec 12, 2026',
      ),
      'Uber (Dec 12, 2026)',
    );
  });
}
