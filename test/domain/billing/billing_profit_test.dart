import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/domain/billing/billing_profit.dart';
import 'package:admin/domain/billing/totals_calculator.dart';

void main() {
  final d = Decimal.parse;

  BillingTotalsResult totals(String total, {String tax = '0'}) =>
      BillingTotalsResult(
        subtotal: d(total),
        total: d(total),
        taxAmount: d(tax),
        taxBreakdown: const {},
      );

  LineItem line(String cost, {String quantity = '1', bool optional = false}) =>
      emptyLineItem().copyWith(
        productCost: d(cost),
        quantity: d(quantity),
        isOptional: optional,
      );

  test('the price less the cost, and its share of the price', () {
    final p = billingProfit(
      totals('200'),
      lineItems: [
        line('30', quantity: '4'),
        line('0'),
      ],
    )!;
    expect(p.amount, d('80'));
    expect(p.percent, d('40'));
  });

  test('tax and surcharges are not profit', () {
    final p = billingProfit(
      totals('135', tax: '20'),
      lineItems: [line('60')],
      surcharges: [d('10'), d('5')],
    )!;
    expect(p.amount, d('40'));
    expect(p.percent, d('40'));
  });

  test('no cost anywhere is not known, rather than all profit', () {
    expect(billingProfit(totals('200'), lineItems: [line('0')]), isNull);
    expect(
      billingProfit(totals('200'), lineItems: [line('9', optional: true)]),
      isNull,
      reason: 'an optional line is not in the total',
    );
  });

  test('a loss, and a document that comes to nothing', () {
    final loss = billingProfit(totals('50'), lineItems: [line('80')])!;
    expect(loss.amount, d('-30'));
    expect(loss.percent, d('-60'));
    final free = billingProfit(totals('0'), lineItems: [line('80')])!;
    expect(free.amount, d('-80'));
    expect(free.percent, isNull);
  });
}
