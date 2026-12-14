import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/domain/report_preview.dart';
import 'package:admin/data/models/value/currency.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/reports/expense_tax_source.dart';
import 'package:admin/domain/reports/local_report_source.dart';
import 'package:admin/domain/reports/record_report_source.dart';
import 'package:admin/domain/reports/report_engine.dart';
import 'package:admin/domain/reports/report_registry.dart';

/// The Expense Tax report is built on the device: a row per tax line of
/// each expense. These pin the rows, and that an expense's net and amount
/// are counted once however many tax lines it has.

Decimal d(String s) => Decimal.parse(s);

final _usd = Currency(
  id: '1',
  name: 'US Dollar',
  code: 'USD',
  symbol: r'$',
  precision: 2,
  thousandSeparator: ',',
  decimalSeparator: '.',
  swapCurrencySymbol: false,
  exchangeRate: Decimal.one,
);

final _eur = Currency(
  id: '3',
  name: 'Euro',
  code: 'EUR',
  symbol: '€',
  precision: 2,
  thousandSeparator: '.',
  decimalSeparator: ',',
  swapCurrencySymbol: false,
  exchangeRate: Decimal.parse('0.9'),
);

final _lookups = ReportLookups(
  currencies: {'1': _usd, '3': _eur},
  companyCurrencyId: '1',
);

ReportQuery _query({
  Date? start,
  Date? end,
  String status = '',
  bool includeDeleted = false,
}) => ReportQuery(
  companyId: 'co',
  now: DateTime(2026, 12, 14, 12),
  label: (key) => key,
  start: start,
  end: end,
  status: status,
  includeDeleted: includeDeleted,
);

Expense _expense(
  String id, {
  String date = '2026-12-10',
  String amount = '100',
  String taxName1 = '',
  String taxRate1 = '0',
  String taxAmount1 = '0',
  String taxName2 = '',
  String taxRate2 = '0',
  String taxAmount2 = '0',
  bool inclusive = false,
  bool byAmount = false,
  bool isDeleted = false,
  String currencyId = '',
  String paymentDate = '',
}) => Expense.fromApi(
  ExpenseApi.fromJson({
    'id': id,
    'number': 'EXP-$id',
    'date': date,
    'amount': amount,
    'tax_name1': taxName1,
    'tax_rate1': taxRate1,
    'tax_amount1': taxAmount1,
    'tax_name2': taxName2,
    'tax_rate2': taxRate2,
    'tax_amount2': taxAmount2,
    'uses_inclusive_taxes': inclusive,
    'calculate_tax_by_amount': byAmount,
    'is_deleted': isDeleted,
    'currency_id': currencyId,
    'payment_date': paymentDate,
  }),
);

int _col(ReportPreview p, String id) =>
    p.columns.indexWhere((c) => c.identifier == id);

String _text(ReportPreview p, int row, String id) =>
    (p.rows[row].cells[_col(p, id)] as ReportStringCell).value ?? '';

Decimal? _num(ReportPreview p, int row, String id) =>
    (p.rows[row].cells[_col(p, id)] as ReportNumberCell).value;

ReportPreview _build(List<Expense> expenses, {ReportQuery? query}) =>
    buildExpenseTaxPreview(
      expenses: expenses,
      query: query ?? _query(),
      lookups: _lookups,
    );

ReportView _compute(ReportPreview preview, {String? group}) =>
    const ReportEngine().compute(
      preview: preview,
      ui: ReportUiState(group: group),
      exchangeRates: const {},
      companyCurrencyId: '1',
    );

void main() {
  group('the rows', () {
    test('one row per tax line, none for an untaxed expense', () {
      final p = _build([
        _expense(
          'a',
          taxName1: 'VAT',
          taxRate1: '20',
          taxName2: 'City',
          taxRate2: '5',
        ),
        _expense('b'),
        _expense('c', taxName1: 'VAT', taxRate1: '0'),
      ]);
      expect(p.rows.map((r) => r.recordId), ['a', 'a', 'c']);
      expect(_text(p, 0, 'expense_tax.name'), 'VAT');
      expect(_text(p, 1, 'expense_tax.name'), 'City');
      expect(_num(p, 0, 'expense_tax.amount'), d('20'));
      expect(_num(p, 1, 'expense_tax.amount'), d('5'));
      // Each line carries the expense's own net and amount.
      expect(_num(p, 0, 'expense.net_amount'), d('100'));
      expect(_num(p, 1, 'expense.amount'), d('125'));
      // A zero-rated tax is a line too: "VAT 0%" is on a return.
      expect(_text(p, 2, 'expense_tax.tax'), 'VAT 0%');
      expect(_text(p, 0, 'expense_tax.tax'), 'VAT 20%');
      expect(p.rows.first.recordWire, 'expense');
    });

    test('a tier with an amount and no name is a line', () {
      final p = _build([_expense('a', byAmount: true, taxAmount1: '7')]);
      expect(p.rows, hasLength(1));
      expect(_text(p, 0, 'expense_tax.name'), '');
      expect(_num(p, 0, 'expense_tax.amount'), d('7'));
    });

    test('inclusive taxes are taken out of the amount', () {
      final p = _build([
        _expense(
          'a',
          amount: '120',
          inclusive: true,
          taxName1: 'VAT',
          taxRate1: '20',
        ),
      ]);
      expect(_num(p, 0, 'expense_tax.amount'), d('20'));
      expect(_num(p, 0, 'expense.net_amount'), d('100'));
      expect(_num(p, 0, 'expense.amount'), d('120'));
    });

    test('two inclusive rates share one net (#12072)', () {
      final e = _expense(
        'a',
        amount: '1000',
        inclusive: true,
        taxName1: 'A',
        taxRate1: '10',
        taxName2: 'B',
        taxRate2: '10',
      );
      final p = _build([e]);
      expect(_num(p, 0, 'expense_tax.amount'), e.taxAmount1Computed);
      expect(_num(p, 1, 'expense_tax.amount'), e.taxAmount2Computed);
      expect(_num(p, 0, 'expense.net_amount'), d('833.34'));
    });

    test('by amount: the stored amount, and its rate of the net', () {
      final p = _build([
        _expense('a', byAmount: true, taxName1: 'GST', taxAmount1: '15'),
      ]);
      expect(_num(p, 0, 'expense_tax.amount'), d('15'));
      expect(_num(p, 0, 'expense_tax.rate'), d('15'));
      expect(_num(p, 0, 'expense.amount'), d('115'));
    });

    test('a deleted expense only when deleted ones are included', () {
      final expenses = [
        _expense('a', taxName1: 'VAT', taxRate1: '20', isDeleted: true),
        _expense('b', taxName1: 'VAT', taxRate1: '20'),
      ];
      expect(_build(expenses).rows.map((r) => r.recordId), ['b']);
      expect(
        _build(
          expenses,
          query: _query(includeDeleted: true),
        ).rows.map((r) => r.recordId).toSet(),
        {'a', 'b'},
      );
    });

    test('the range is on the expense date', () {
      final p = _build([
        _expense('in', date: '2026-12-01', taxName1: 'VAT', taxRate1: '20'),
        _expense('out', date: '2026-11-30', taxName1: 'VAT', taxRate1: '20'),
      ], query: _query(start: Date(2026, 12, 1), end: Date(2026, 12, 31)));
      expect(p.rows.map((r) => r.recordId), ['in']);
    });

    test("the status filter is the server's expense report's", () {
      final expenses = [
        _expense(
          'paid',
          taxName1: 'VAT',
          taxRate1: '20',
          paymentDate: '2026-12-11',
        ),
        _expense('logged', taxName1: 'VAT', taxRate1: '20'),
      ];
      expect(
        _build(
          expenses,
          query: _query(status: 'paid'),
        ).rows.map((r) => r.recordId),
        ['paid'],
      );
      expect(
        _build(
          expenses,
          query: _query(status: 'logged'),
        ).rows.map((r) => r.recordId),
        ['logged'],
      );
    });

    test('an expense created offline is not a link, but keeps its id', () {
      final p = _build([_expense('tmp_1', taxName1: 'VAT', taxRate1: '20')]);
      expect(p.rows.single.recordWire, isNull);
      expect(p.rows.single.recordId, 'tmp_1');
    });

    test('the fetch narrows to the range, and asks everything on All time', () {
      expect(
        expenseTaxFetchFilters(
          _query(start: Date(2026, 12, 1), end: Date(2026, 12, 31)),
        ),
        {
          'date_range': {'2026-12-01,2026-12-31'},
        },
      );
      expect(expenseTaxFetchFilters(_query()), isEmpty);
    });
  });

  group('the totals', () {
    // A has two tax lines (VAT 20 + City 5 on 100); B one (VAT 20 on 50).
    final preview = _build([
      _expense(
        'a',
        date: '2026-12-10',
        taxName1: 'VAT',
        taxRate1: '20',
        taxName2: 'City',
        taxRate2: '5',
      ),
      _expense(
        'b',
        date: '2026-12-09',
        amount: '50',
        taxName1: 'VAT',
        taxRate1: '20',
      ),
    ]);

    test('count net and amount once per expense, and every tax line', () {
      final view = _compute(preview);
      // Not 250 / 310 — A's net and amount are on two rows.
      expect(view.grandTotalsByCurrency['expense.net_amount'], {'1': d('150')});
      expect(view.grandTotalsByCurrency['expense.amount'], {'1': d('185')});
      expect(view.grandTotalsByCurrency['expense_tax.amount'], {'1': d('35')});
      expect(view.grandTotalsByCurrency.containsKey('expense_tax.rate'), false);
    });

    test('a group counts each expense in it once', () {
      final view = _compute(preview, group: 'expense_tax.tax');
      final byKey = {for (final g in view.groups) g.key: g};
      expect(byKey.keys.toSet(), {'VAT 20%', 'City 5%'});
      final vat = byKey['VAT 20%']!;
      expect(vat.numericTotals['expense.net_amount'], {'1': d('150')});
      expect(vat.numericTotals['expense_tax.amount'], {'1': d('30')});
      final city = byKey['City 5%']!;
      expect(city.numericTotals['expense.amount'], {'1': d('125')});
      expect(city.numericTotals['expense_tax.amount'], {'1': d('5')});
    });

    test('expenses in two currencies are totalled apart', () {
      final view = _compute(
        _build([
          _expense('a', taxName1: 'VAT', taxRate1: '20', currencyId: '1'),
          _expense('b', taxName1: 'VAT', taxRate1: '20', currencyId: '3'),
        ]),
      );
      expect(view.grandTotalsByCurrency['expense_tax.amount'], {
        '1': d('20'),
        '3': d('20'),
      });
      expect(view.grandTotalsByCurrency['expense.amount'], {
        '1': d('120'),
        '3': d('120'),
      });
    });
  });

  test('the registry groups by tax first and names its figures', () {
    final def = reportDefinitionFor('expense_tax');
    expect(def.isLocal, isTrue);
    expect(def.requiresExpenseTaxes, isTrue);
    expect(def.openingView?.group, 'expense_tax.tax');
    expect(def.measureLabelKeys['expense.amount'], 'taxed_spend');
    expect(def.requiredPermission, 'view_expense');
  });
}
