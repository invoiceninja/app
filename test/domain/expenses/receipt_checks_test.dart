import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/expenses/receipt_checks.dart';
import 'package:admin/domain/expenses/receipt_parser.dart';

/// A receipt's arithmetic, checked before it fills anything
/// (`docs/receipt-ocr.md`).
void main() {
  final d = Decimal.parse;
  ReceiptTax tax(String name, {String? rate, String? amount}) => ReceiptTax(
    name: name,
    rate: rate == null ? null : d(rate),
    amount: amount == null ? null : d(amount),
  );
  ReceiptScan scan({
    String? total,
    String? subtotal,
    List<ReceiptTax> taxes = const [],
  }) => ReceiptScan(
    total: total == null
        ? null
        : ReceiptField(d(total), ReceiptConfidence.sure),
    subtotal: subtotal == null ? null : d(subtotal),
    taxes: taxes,
  );

  test('subtotal + tax = total vouches for every tax, even one whose rate '
      'covers only some lines', () {
    final a = checkReceiptArithmetic(
      scan(
        total: '14.23',
        subtotal: '13.67',
        taxes: [tax('TAX', rate: '8.625', amount: '0.56')],
      ),
    );
    expect(a.totalsMatch, isTrue);
    expect(a.taxVerdicts, [ReceiptTaxVerdict.agrees]);
  });

  test('a tip: the sums fail, but the tax agrees with its own rate on the '
      'subtotal, so it still fills', () {
    final a = checkReceiptArithmetic(
      scan(
        total: '14.83',
        subtotal: '13.10',
        taxes: [tax('TAX', rate: '8.625', amount: '1.13')],
      ),
    );
    expect(a.totalsMatch, isFalse);
    expect(a.taxVerdicts, [ReceiptTaxVerdict.agrees]);
    expect(a.taxFills(0), isTrue);
  });

  test('the sums fail and a tax has no rate to check: not filled', () {
    final a = checkReceiptArithmetic(
      scan(
        total: '14.83',
        subtotal: '13.10',
        taxes: [tax('TAX', amount: '1.13')],
      ),
    );
    expect(a.taxVerdicts, [ReceiptTaxVerdict.disagrees]);
    expect(a.taxFills(0), isFalse);
  });

  test('two tiers, one off its rate: that one is not filled, with what its '
      'rate comes to', () {
    // GST 5% of 12.00 is 0.60; PST 7% of 12.00 is 0.84, not 1.40.
    final a = checkReceiptArithmetic(
      scan(
        total: '13.44',
        taxes: [
          tax('GST', rate: '5', amount: '0.60'),
          tax('PST', rate: '7', amount: '1.40'),
        ],
      ),
    );
    expect(a.totalsMatch, isNull, reason: 'no subtotal to add up');
    expect(a.net, d('11.44'));
    // On 11.44 neither agrees to the cent — but with the subtotal they do.
    final withSub = checkReceiptArithmetic(
      scan(
        total: '13.44',
        subtotal: '12.00',
        taxes: [
          tax('GST', rate: '5', amount: '0.60'),
          tax('PST', rate: '7', amount: '1.40'),
        ],
      ),
    );
    expect(withSub.totalsMatch, isFalse);
    expect(withSub.taxVerdicts, [
      ReceiptTaxVerdict.agrees,
      ReceiptTaxVerdict.disagrees,
    ]);
    expect(withSub.expectedTaxes, {1: d('0.84')});
  });

  test('no subtotal: a tax is checked against total minus the taxes', () {
    // VAT 20% on a 12.00 gross: net 10.00, tax 2.00.
    final a = checkReceiptArithmetic(
      scan(
        total: '12.00',
        taxes: [tax('VAT', rate: '20', amount: '2.00')],
      ),
    );
    expect(a.totalsMatch, isNull);
    expect(a.taxVerdicts, [ReceiptTaxVerdict.agrees]);
  });

  test("a receipt's only tax, off its rate with no subtotal, is doubtful: "
      'filled and flagged', () {
    final a = checkReceiptArithmetic(
      scan(
        total: '14.23',
        taxes: [tax('TAX', rate: '8.625', amount: '0.56')],
      ),
    );
    expect(a.taxVerdicts, [ReceiptTaxVerdict.doubtful]);
    expect(a.taxFills(0), isTrue);
  });

  test('nothing to check a tax against: unchecked, and it fills', () {
    final a = checkReceiptArithmetic(
      scan(
        total: '12.00',
        taxes: [tax('VAT', amount: '2.00')],
      ),
    );
    expect(a.taxVerdicts, [ReceiptTaxVerdict.unchecked]);
    expect(a.taxFills(0), isTrue);
  });

  test('each printed figure may be a cent off from rounding', () {
    final a = checkReceiptArithmetic(
      scan(
        total: '10.01',
        subtotal: '8.33',
        taxes: [
          tax('A', rate: '10', amount: '0.83'),
          tax('B', rate: '10', amount: '0.84'),
        ],
      ),
    );
    expect(a.totalsMatch, isTrue);
  });

  test('two rates that each tax their own lines (7% food, 19% the rest) '
      'agree when the bases they imply add up to the net', () {
    // de_supermarket: no subtotal, net = 23.47 - 3.28 = 20.19, and
    // 2.96 / 19% + 0.32 / 7% = 15.58 + 4.57 = 20.15.
    final a = checkReceiptArithmetic(
      scan(
        total: '23.47',
        taxes: [
          tax('MwSt', rate: '19', amount: '2.96'),
          tax('MwSt', rate: '7', amount: '0.32'),
        ],
      ),
    );
    expect(a.taxVerdicts, [ReceiptTaxVerdict.agrees, ReceiptTaxVerdict.agrees]);
    // Bases that don't add up still fail.
    final b = checkReceiptArithmetic(
      scan(
        total: '23.47',
        taxes: [
          tax('MwSt', rate: '19', amount: '1.96'),
          tax('MwSt', rate: '7', amount: '1.32'),
        ],
      ),
    );
    expect(b.taxVerdicts, [
      ReceiptTaxVerdict.disagrees,
      ReceiptTaxVerdict.disagrees,
    ]);
  });

  test('a subtotal equal to the total already holds the tax', () {
    final a = checkReceiptArithmetic(
      scan(
        total: '42.30',
        subtotal: '42.30',
        taxes: [tax('GST', amount: '3.85')],
      ),
    );
    expect(a.totalsMatch, isNull);
    expect(a.taxVerdicts, [ReceiptTaxVerdict.unchecked]);
    // Its rate is checked on the total less the tax.
    final b = checkReceiptArithmetic(
      scan(
        total: '12.00',
        subtotal: '12.00',
        taxes: [tax('VAT', rate: '20', amount: '2.00')],
      ),
    );
    expect(b.totalsMatch, isNull);
    expect(b.taxVerdicts, [ReceiptTaxVerdict.agrees]);
  });

  test('a 0-decimal currency is checked to the unit', () {
    // ¥1,332 with 8% tax ¥98: 8% of 1,234 is 98.72, rounded to ¥99. The
    // printed ¥98 (rounded down) is within one yen.
    final a = checkReceiptArithmetic(
      scan(
        total: '1332',
        taxes: [tax('TAX', rate: '8', amount: '98')],
      ),
      precision: 0,
    );
    expect(a.taxVerdicts, [ReceiptTaxVerdict.agrees]);
  });
}
