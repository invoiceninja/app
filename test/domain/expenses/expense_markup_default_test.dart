import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/expenses/expense_markup_default.dart';

/// The user's default expense markup in their synced settings
/// (`flutter_expense_billing.markup`): read forgivingly, written as text,
/// removed for none.
void main() {
  Decimal? read(Object? markup) => ExpenseMarkupDefault.fromSettings({
    'flutter_expense_billing': {'markup': markup},
  });

  test('reads a stored percent', () {
    expect(read('10'), Decimal.fromInt(10));
    expect(read('12.5'), Decimal.parse('12.5'));
    expect(read(7), Decimal.fromInt(7));
  });

  test('anything unusable is no markup, never an error', () {
    expect(ExpenseMarkupDefault.fromSettings(null), isNull);
    expect(ExpenseMarkupDefault.fromSettings({}), isNull);
    expect(
      ExpenseMarkupDefault.fromSettings({
        'flutter_expense_billing': <Object>[],
      }),
      isNull,
    );
    expect(read(null), isNull);
    expect(read(''), isNull);
    expect(read('0'), isNull);
    expect(read('-5'), isNull);
    expect(read('1001'), isNull);
    expect(read('abc'), isNull);
  });

  test('writes the percent as text, and removes it for none', () {
    expect(ExpenseMarkupDefault.patch(Decimal.parse('12.5')), {
      'flutter_expense_billing.markup': '12.5',
    });
    expect(ExpenseMarkupDefault.patch(null), {
      'flutter_expense_billing.markup': null,
    });
    expect(ExpenseMarkupDefault.patch(Decimal.zero), {
      'flutter_expense_billing.markup': null,
    });
  });
}
