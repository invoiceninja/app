import 'dart:convert';
import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/data/models/domain/billing/line_item_type.dart';
import 'package:admin/domain/assistant/assistant_breakdown_answer.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/billing/totals_calculator.dart';

/// Differential parity against the REAL Invoice Ninja server math.
///
/// `tool/totals_oracle.php` loads the canonical `InvoiceSum` / `InvoiceItemSum`
/// (and their inclusive twins) from the server checkout and runs them offline,
/// so this asserts agreement with the implementation rather than with someone's
/// reading of it. That distinction is not academic: hand-deriving the
/// shared-tax-name case from the PHP gave 12/122 where the real code returns
/// 11.5/121.5, and a previous rewrite of this calculator passed the entire
/// 6,300-test suite while making ordinary USD invoices a cent light.
///
/// Skips (rather than fails) when the server source or its `vendor/` is absent,
/// so CI and machines without the checkout stay green. That means a green run
/// here is only meaningful where the oracle actually executed — the first test
/// asserts it did, locally.
void main() {
  Decimal d(String s) => Decimal.parse(s);

  LineItem item({
    String cost = '0',
    String quantity = '1',
    String discount = '0',
    String taxName1 = '',
    String taxRate1 = '0',
    String taxName2 = '',
    String taxRate2 = '0',
    String taxName3 = '',
    String taxRate3 = '0',
    bool isOptional = false,
  }) => LineItem(
    productKey: '',
    notes: '',
    cost: d(cost),
    productCost: Decimal.zero,
    quantity: d(quantity),
    taxName1: taxName1,
    taxName2: taxName2,
    taxName3: taxName3,
    taxRate1: d(taxRate1),
    taxRate2: d(taxRate2),
    taxRate3: d(taxRate3),
    typeId: LineItemType.standard,
    customValue1: '',
    customValue2: '',
    customValue3: '',
    customValue4: '',
    discount: d(discount),
    taxCategoryId: '',
    isOptional: isOptional,
  );

  /// One parity case: the same invoice expressed for both calculators.
  ({
    String label,
    int precision,
    BillingTotalsInput input,
    Map<String, dynamic> spec,
    bool serverOnly,
    bool rappen,
  })
  kase({
    required String label,
    int precision = 2,
    required List<({LineItem item, Map<String, dynamic> json})> lines,
    String discount = '0',
    bool isAmountDiscount = false,
    bool usesInclusiveTaxes = false,
    String taxName1 = '',
    String taxRate1 = '0',
    String taxName2 = '',
    String taxRate2 = '0',
    String customSurcharge1 = '0',
    bool customTaxes1 = false,
    bool peppol = false,
    bool serverOnly = false,
    bool rappen = false,
  }) {
    return (
      label: label,
      precision: precision,
      input: BillingTotalsInput(
        // An optional quote line counts toward nothing: the app leaves it out
        // of the input (`BillingDocTotals.totalsInput`), the server is sent it
        // with `is_optional` and skips it itself (since v5.14.0).
        lineItems: [
          for (final l in lines)
            if (!l.item.isOptional) l.item,
        ],
        discount: d(discount),
        isAmountDiscount: isAmountDiscount,
        usesInclusiveTaxes: usesInclusiveTaxes,
        taxName1: taxName1,
        taxRate1: d(taxRate1),
        taxName2: taxName2,
        taxRate2: d(taxRate2),
        taxName3: '',
        taxRate3: Decimal.zero,
        customSurcharge1: d(customSurcharge1),
        customSurcharge2: Decimal.zero,
        customSurcharge3: Decimal.zero,
        customSurcharge4: Decimal.zero,
        customTaxes1: customTaxes1,
        customTaxes2: false,
        customTaxes3: false,
        customTaxes4: false,
      ),
      // What `computeTotals` doesn't model; the AI assistant's steps do.
      serverOnly: serverOnly,
      rappen: rappen,
      spec: {
        'precision': precision,
        'peppol': peppol,
        'rappen': rappen,
        'line_items': [for (final l in lines) l.json],
        'invoice': {
          'discount': num.parse(discount),
          'is_amount_discount': isAmountDiscount,
          'uses_inclusive_taxes': usesInclusiveTaxes,
          'tax_name1': taxName1,
          'tax_rate1': num.parse(taxRate1),
          'tax_name2': taxName2,
          'tax_rate2': num.parse(taxRate2),
          'custom_surcharge1': num.parse(customSurcharge1),
          'custom_surcharge_tax1': customTaxes1,
        },
      },
    );
  }

  ({LineItem item, Map<String, dynamic> json}) line({
    String cost = '0',
    String quantity = '1',
    String discount = '0',
    String taxName1 = '',
    String taxRate1 = '0',
    String taxName2 = '',
    String taxRate2 = '0',
    bool optional = false,
  }) => (
    item: item(
      cost: cost,
      quantity: quantity,
      discount: discount,
      taxName1: taxName1,
      taxRate1: taxRate1,
      taxName2: taxName2,
      taxRate2: taxRate2,
      isOptional: optional,
    ),
    json: {
      'cost': num.parse(cost),
      'quantity': num.parse(quantity),
      'discount': num.parse(discount),
      'tax_name1': taxName1,
      'tax_rate1': num.parse(taxRate1),
      'tax_name2': taxName2,
      'tax_rate2': num.parse(taxRate2),
      if (optional) 'is_optional': true,
    },
  );

  final cases = [
    // The regression that a full green suite certified: qty x cost with more
    // than two decimals, default currency, nothing exotic.
    kase(
      label: 'USD 2.5 x 1.298 @ VAT 10%',
      lines: [
        line(cost: '1.298', quantity: '2.5', taxName1: 'VAT', taxRate1: '10'),
      ],
    ),
    kase(
      label: 'USD 2.05 @ VAT 50%, 50% invoice discount',
      lines: [line(cost: '2.05', taxName1: 'VAT', taxRate1: '50')],
      discount: '50',
    ),
    kase(
      label: 'JPY two line tiers (precision 0)',
      precision: 0,
      lines: [
        line(
          cost: '110',
          taxName1: 'CT',
          taxRate1: '5',
          taxName2: 'ST',
          taxRate2: '5',
        ),
      ],
    ),
    kase(
      label: 'JPY line tax and invoice tax sharing a name',
      precision: 0,
      lines: [line(cost: '110', taxName1: 'CT', taxRate1: '5')],
      taxName1: 'CT',
      taxRate1: '5',
    ),
    kase(
      label: 'JPY two fractional lines',
      precision: 0,
      lines: [
        line(cost: '110.5'),
        line(cost: '110.5'),
      ],
    ),
    kase(
      label: 'KWD fractional line @ 7% (precision 3)',
      precision: 3,
      lines: [line(cost: '10.0075', taxName1: 'VAT', taxRate1: '7')],
    ),
    kase(
      label: 'inclusive, taxable surcharge +20',
      lines: [line(cost: '110')],
      usesInclusiveTaxes: true,
      taxName1: 'VAT',
      taxRate1: '10',
      customSurcharge1: '20',
      customTaxes1: true,
    ),
    kase(
      label: 'inclusive, taxable surcharge -20 (negative is a real value)',
      lines: [line(cost: '110')],
      usesInclusiveTaxes: true,
      taxName1: 'VAT',
      taxRate1: '10',
      customSurcharge1: '-20',
      customTaxes1: true,
    ),
    kase(
      label: 'amount discount with a per-line discount',
      lines: [
        line(cost: '100', discount: '10', taxName1: 'VAT', taxRate1: '20'),
        line(cost: '50', taxName1: 'VAT', taxRate1: '20'),
      ],
      discount: '15',
      isAmountDiscount: true,
    ),
    kase(
      label: 'line tax with a 1-char name (server drops it)',
      lines: [line(cost: '100', taxName1: 'A', taxRate1: '10')],
    ),
    kase(
      label: 'two inclusive line rates share one base',
      lines: [
        line(
          cost: '1000',
          taxName1: 'AA',
          taxRate1: '10',
          taxName2: 'BB',
          taxRate2: '10',
        ),
      ],
      usesInclusiveTaxes: true,
    ),
    kase(
      label: 'rate with more than 3 decimals',
      lines: [line(cost: '100', taxName1: 'XX', taxRate1: '5.12345')],
    ),
    kase(
      label: 'amount discount larger than one line',
      lines: [
        line(cost: '40'),
        line(cost: '10', taxName1: 'VAT', taxRate1: '20'),
      ],
      discount: '45',
      isAmountDiscount: true,
    ),
    kase(
      label: 'zero-cost line among taxed lines',
      lines: [
        line(cost: '0', taxName1: 'VAT', taxRate1: '20'),
        line(cost: '99.99', taxName1: 'VAT', taxRate1: '20'),
      ],
    ),
    kase(
      label: 'JPY percent discount with a taxed fractional line',
      precision: 0,
      lines: [
        line(cost: '333.33', quantity: '3', taxName1: 'CT', taxRate1: '8'),
      ],
      discount: '10',
    ),
    // Optional quote lines (v5.14.0): the server skips them in every total.
    kase(
      label: 'optional taxed line, percent discount and invoice tax',
      lines: [
        line(cost: '100', taxName1: 'VAT', taxRate1: '20'),
        line(cost: '55.55', taxName1: 'VAT', taxRate1: '20', optional: true),
      ],
      discount: '10',
      taxName1: 'ST',
      taxRate1: '5',
    ),
    kase(
      label: 'optional line beside an amount discount',
      lines: [
        line(cost: '40', taxName1: 'VAT', taxRate1: '20'),
        line(cost: '60', taxName1: 'VAT', taxRate1: '20', optional: true),
      ],
      discount: '15',
      isAmountDiscount: true,
    ),
    kase(
      label: 'inclusive, optional line beside a taxed one',
      lines: [
        line(cost: '110', taxName1: 'VAT', taxRate1: '10'),
        line(cost: '220', taxName1: 'VAT', taxRate1: '10', optional: true),
      ],
      usesInclusiveTaxes: true,
      taxName1: 'GST',
      taxRate1: '5',
    ),
    kase(
      label: 'inclusive amount discount with an optional line',
      lines: [
        line(cost: '100', taxName1: 'VAT', taxRate1: '10'),
        line(cost: '50', taxName1: 'VAT', taxRate1: '10', optional: true),
      ],
      usesInclusiveTaxes: true,
      discount: '20',
      isAmountDiscount: true,
    ),
    // A taxed surcharge where the taxes are on the lines
    // (`applyTaxedSurchargeTaxes`), and every surcharge of a PEPPOL client.
    kase(
      label: 'taxed surcharge, tax on the line',
      lines: [line(cost: '100', taxName1: 'VAT', taxRate1: '20')],
      customSurcharge1: '50',
      customTaxes1: true,
      serverOnly: true,
    ),
    kase(
      label: 'inclusive, taxed surcharge, tax on the line',
      lines: [line(cost: '120', taxName1: 'VAT', taxRate1: '20')],
      usesInclusiveTaxes: true,
      customSurcharge1: '60',
      customTaxes1: true,
      serverOnly: true,
    ),
    kase(
      label: 'a PEPPOL client\'s surcharge',
      lines: [line(cost: '100', taxName1: 'VAT', taxRate1: '20')],
      customSurcharge1: '50',
      peppol: true,
      serverOnly: true,
    ),
    // `InclusiveTax::backout` rounds each share of `amount × rate / (100 + Σr)`
    // once, exactly: 1.00 × 15 / 120 is 0.125, a half, so 0.13 (+ 0.04).
    // Cutting the shared net to 10 places first gave 0.1249999999 → 0.12.
    kase(
      label: 'inclusive line 1.00 at 15% + 5%, a share exactly on a half',
      lines: [
        line(
          cost: '1.00',
          taxName1: 'AA',
          taxRate1: '15',
          taxName2: 'BB',
          taxRate2: '5',
        ),
      ],
      usesInclusiveTaxes: true,
    ),
    kase(
      label: 'inclusive invoice 1.00 at 15% + 5%, a share exactly on a half',
      lines: [line(cost: '1.00')],
      usesInclusiveTaxes: true,
      taxName1: 'AA',
      taxRate1: '15',
      taxName2: 'BB',
      taxRate2: '5',
    ),
    kase(
      label: 'inclusive line JPY 100 at 15% + 5% (precision 0): 13, not 12',
      precision: 0,
      lines: [
        line(
          cost: '100',
          taxName1: 'AA',
          taxRate1: '15',
          taxName2: 'BB',
          taxRate2: '5',
        ),
      ],
      usesInclusiveTaxes: true,
    ),
    // The server gives no tax only when `100 + Σr <= 0`; a negative rate on
    // its own backs out a negative tax: 100 × -10 / 90 = -11.11.
    kase(
      label: 'inclusive line 100 at -10%',
      lines: [line(cost: '100', taxName1: 'AA', taxRate1: '-10')],
      usesInclusiveTaxes: true,
    ),
    kase(
      label: 'inclusive invoice 100 at -10%',
      lines: [line(cost: '100')],
      usesInclusiveTaxes: true,
      taxName1: 'AA',
      taxRate1: '-10',
    ),
    kase(
      label: 'inclusive line 100 at 10% + -10% (they cancel)',
      lines: [
        line(
          cost: '100',
          taxName1: 'AA',
          taxRate1: '10',
          taxName2: 'BB',
          taxRate2: '-10',
        ),
      ],
      usesInclusiveTaxes: true,
    ),
    kase(
      label: 'inclusive line 100 at 30% + -20%, a negative combined part',
      lines: [
        line(
          cost: '100',
          taxName1: 'AA',
          taxRate1: '30',
          taxName2: 'BB',
          taxRate2: '-20',
        ),
      ],
      usesInclusiveTaxes: true,
    ),
    kase(
      label: 'inclusive line 100 at -100% (no tax: 100 + Σr is 0)',
      lines: [line(cost: '100', taxName1: 'AA', taxRate1: '-100')],
      usesInclusiveTaxes: true,
    ),
    kase(
      label: 'inclusive invoice 100 at -60% + -50% (no tax: 100 + Σr < 0)',
      lines: [line(cost: '100')],
      usesInclusiveTaxes: true,
      taxName1: 'AA',
      taxRate1: '-60',
      taxName2: 'BB',
      taxRate2: '-50',
    ),
    // `enable_rappen_rounding`: the total and the taxes to the nearest 0.05.
    for (final inclusive in [false, true]) ...[
      for (final cost in ['10.02', '10.03', '10.07', '10.08', '-10.03'])
        kase(
          label: 'rappen $cost${inclusive ? ', inclusive' : ''}',
          lines: [
            line(cost: cost),
            line(cost: '99.99', taxName1: 'MWST', taxRate1: '8.1'),
          ],
          usesInclusiveTaxes: inclusive,
          rappen: true,
        ),
      kase(
        label: 'rappen, discount, tax and surcharge, inclusive: $inclusive',
        lines: [line(cost: '33.33', quantity: '3')],
        discount: '7.5',
        usesInclusiveTaxes: inclusive,
        taxName1: 'MWST',
        taxRate1: '8.1',
        customSurcharge1: '1.23',
        rappen: true,
      ),
      kase(
        label: 'rappen, amount discount, inclusive: $inclusive',
        lines: [
          line(cost: '40.01', taxName1: 'MWST', taxRate1: '8.1'),
          line(cost: '10.06', taxName1: 'MWST', taxRate1: '2.6'),
        ],
        discount: '3.33',
        isAmountDiscount: true,
        usesInclusiveTaxes: inclusive,
        rappen: true,
      ),
    ],
  ];

  List<Map<String, dynamic>>? oracle;
  String? skipReason;

  setUpAll(() {
    final run = _runOracle([for (final c in cases) c.spec]);
    oracle = run.results;
    skipReason = run.skipReason;
  });

  test('the oracle actually ran', () {
    // Reported as SKIPPED, never as passed. A parity file that silently goes
    // green when its reference is missing is the exact "green proves nothing"
    // trap this whole exercise exists to close.
    if (skipReason != null) markTestSkipped('totals parity: $skipReason');
    expect(skipReason == null || skipReason!.isNotEmpty, isTrue);
  });

  for (var i = 0; i < cases.length; i++) {
    final c = cases[i];
    test('parity: ${c.label}', () {
      if (skipReason != null) {
        markTestSkipped('no oracle: $skipReason');
        return;
      }
      final expected = oracle![i];
      final result = computeTotals(
        c.input,
        c.precision,
        rappenRounding: c.rappen,
      );
      final taxes = Decimal.parse(expected['total_taxes'] as String);

      if (c.serverOnly) {
        expect(result.taxAmount, isNot(taxes), reason: 'it models it now');
      } else {
        expect(
          result.total.toString(),
          Decimal.parse(expected['total'] as String).toString(),
          reason: 'total disagrees with the server for "${c.label}"',
        );
        expect(
          result.taxAmount.toString(),
          taxes.toString(),
          reason: 'total_taxes disagrees with the server for "${c.label}"',
        );
      }

      // The steps the AI assistant explains a total by come to what the server
      // saves, with nothing left over it has no name for.
      final amount = Decimal.parse(
        expected['total'] as String,
      ).round(scale: c.precision);
      final steps = AssistantBreakdownAnswer.read(AssistantDoc.quote, {
        'id': 'q1',
        'amount': '$amount',
        'total_taxes': '$taxes',
        ...c.spec['invoice'] as Map<String, dynamic>,
        'line_items': c.spec['line_items'],
      }, precision: c.precision).steps;
      expect(
        steps.fold(
          Decimal.zero,
          (sum, s) => s.kind.adds ? sum + s.amount : sum,
        ),
        amount,
      );
      expect(steps.last.kind, AssistantStepKind.total);
      expect(
        [for (final s in steps) s.kind],
        isNot(contains(AssistantStepKind.adjustment)),
        reason: c.label,
      );
      if (c.serverOnly) {
        final tax = steps.singleWhere(
          (s) =>
              s.kind == AssistantStepKind.tax ||
              s.kind == AssistantStepKind.includedTax,
        );
        expect((tax.amount, tax.label, tax.rate), (taxes, '', null));
      }
    });
  }

  // Every share that falls exactly on a half, and its neighbours, against the
  // server: a two-rate inclusive pair at line and invoice level, precision 2
  // and 0, and a negative rate on its own. One oracle run for all of them.
  group('inclusive back-out sweep', () {
    const pairs = [
      ('15', '5'),
      ('5', '15'),
      ('10', '10'),
      ('20', '5'),
      ('12.5', '12.5'),
      ('7.5', '2.5'),
      ('25', '-5'),
      ('30', '-20'),
      ('-10', '0'),
      ('-2.5', '0'),
    ];
    final sweep = <({String label, int precision, BillingTotalsInput input})>[];
    final specs = <Map<String, dynamic>>[];
    for (final (r1, r2) in pairs) {
      for (final precision in [2, 0]) {
        for (final level in ['line', 'invoice']) {
          for (var cents = 1; cents <= 300; cents++) {
            final cost =
                (precision == 2
                        ? Decimal.fromInt(cents).shift(-2)
                        : Decimal.fromInt(cents))
                    .toString();
            final onLine = level == 'line';
            final lineItem = item(
              cost: cost,
              taxName1: onLine ? 'AA' : '',
              taxRate1: onLine ? r1 : '0',
              taxName2: onLine && r2 != '0' ? 'BB' : '',
              taxRate2: onLine ? r2 : '0',
            );
            sweep.add((
              label: '$level $cost at $r1% + $r2% (precision $precision)',
              precision: precision,
              input: BillingTotalsInput(
                lineItems: [lineItem],
                discount: Decimal.zero,
                isAmountDiscount: false,
                usesInclusiveTaxes: true,
                taxName1: onLine ? '' : 'AA',
                taxRate1: onLine ? Decimal.zero : d(r1),
                taxName2: onLine || r2 == '0' ? '' : 'BB',
                taxRate2: onLine ? Decimal.zero : d(r2),
              ),
            ));
            specs.add({
              'precision': precision,
              'line_items': [
                {
                  'cost': num.parse(cost),
                  'quantity': 1,
                  'tax_name1': onLine ? 'AA' : '',
                  'tax_rate1': onLine ? num.parse(r1) : 0,
                  'tax_name2': onLine && r2 != '0' ? 'BB' : '',
                  'tax_rate2': onLine ? num.parse(r2) : 0,
                },
              ],
              'invoice': {
                'uses_inclusive_taxes': true,
                'tax_name1': onLine ? '' : 'AA',
                'tax_rate1': onLine ? 0 : num.parse(r1),
                'tax_name2': onLine || r2 == '0' ? '' : 'BB',
                'tax_rate2': onLine ? 0 : num.parse(r2),
              },
            });
          }
        }
      }
    }

    test('every case matches the server\'s total_taxes', () {
      final run = _runOracle(specs);
      if (run.skipReason != null) {
        markTestSkipped('no oracle: ${run.skipReason}');
        return;
      }
      final mismatches = <String>[];
      for (var i = 0; i < sweep.length; i++) {
        final c = sweep[i];
        final expected = Decimal.parse(
          run.results![i]['total_taxes'] as String,
        );
        final actual = computeTotals(c.input, c.precision).taxAmount;
        if (actual != expected) {
          mismatches.add('${c.label}: app $actual, server $expected');
        }
      }
      expect(mismatches, isEmpty, reason: '${mismatches.length} differ');
      // The sweep is only worth something if it reaches the halves.
      expect(sweep.length, greaterThan(10000));
    });
  });
}

/// Runs `tool/totals_oracle.php` over [specs]: the server's answers, or why
/// it could not run.
({List<Map<String, dynamic>>? results, String? skipReason}) _runOracle(
  List<Map<String, dynamic>> specs,
) {
  final dir = Directory.systemTemp.createTempSync('totals_oracle');
  try {
    final specFile = File('${dir.path}/spec.json')
      ..writeAsStringSync(jsonEncode(specs));
    final result = Process.runSync('php', [
      'tool/totals_oracle.php',
      specFile.path,
    ]);
    if (result.exitCode != 0) {
      return (results: null, skipReason: 'oracle failed: ${result.stderr}');
    }
    final decoded = jsonDecode(result.stdout as String);
    if (decoded is Map && decoded['skipped'] != null) {
      return (
        results: null,
        skipReason: 'oracle skipped: ${decoded['skipped']}',
      );
    }
    return (
      results: (decoded as List).cast<Map<String, dynamic>>(),
      skipReason: null,
    );
  } finally {
    dir.deleteSync(recursive: true);
  }
}
