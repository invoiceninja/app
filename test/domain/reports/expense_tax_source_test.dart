import 'package:decimal/decimal.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';

import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/domain/expense_category.dart';
import 'package:admin/data/models/domain/report_preview.dart';
import 'package:admin/data/models/value/currency.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/client_repository.dart';
import 'package:admin/data/repositories/expense_category_repository.dart';
import 'package:admin/data/repositories/expense_repository.dart';
import 'package:admin/data/repositories/vendor_repository.dart';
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

Currency _currency(String id, String code, int precision) => Currency(
  id: id,
  name: code,
  code: code,
  symbol: code,
  precision: precision,
  thousandSeparator: ',',
  decimalSeparator: '.',
  swapCurrencySymbol: false,
  exchangeRate: Decimal.one,
);

// Whole yen, and the Kuwaiti dinar's three decimals.
final _jpy = _currency('11', 'JPY', 0);
final _kwd = _currency('83', 'KWD', 3);

final _lookups = ReportLookups(
  currencies: {'1': _usd, '3': _eur, '11': _jpy, '83': _kwd},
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
  String taxName3 = '',
  String taxAmount3 = '0',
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
    'tax_name3': taxName3,
    'tax_amount3': taxAmount3,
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

    test('by amount: the rate is worked out even when one is stored', () {
      // A rate left from before the expense switched to amounts.
      final p = _build([
        _expense(
          'a',
          byAmount: true,
          taxName1: 'GST',
          taxRate1: '20',
          taxAmount1: '15',
        ),
      ]);
      expect(_num(p, 0, 'expense_tax.rate'), d('15'));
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

  group("each currency's own decimal places, as the server's export", () {
    test('yen: whole yen, inclusive and exclusive', () {
      final p = _build([
        _expense(
          'a',
          amount: '1234',
          inclusive: true,
          taxName1: 'JCT',
          taxRate1: '10',
          currencyId: '11',
        ),
        _expense(
          'b',
          date: '2026-12-09',
          amount: '1999',
          taxName1: 'JCT',
          taxRate1: '8',
          currencyId: '11',
        ),
      ]);
      // 1234 − 1234 / 1.1 = 112.18…, which the server rounds to 112.
      expect(_num(p, 0, 'expense_tax.amount'), d('112'));
      expect(_num(p, 0, 'expense.net_amount'), d('1122'));
      expect(_num(p, 0, 'expense.amount'), d('1234'));
      // 1999 × 8% = 159.92 → 160.
      expect(_num(p, 1, 'expense_tax.amount'), d('160'));
      expect(_num(p, 1, 'expense.amount'), d('2159'));
    });

    test('yen: two inclusive rates, each rounded on its own', () {
      final p = _build([
        _expense(
          'a',
          amount: '1000',
          inclusive: true,
          taxName1: 'A',
          taxRate1: '10',
          taxName2: 'B',
          taxRate2: '10',
          currencyId: '11',
        ),
      ]);
      // InclusiveTax::backout: round(1000 × 10 / 120, 0) = 83 each.
      expect(_num(p, 0, 'expense_tax.amount'), d('83'));
      expect(_num(p, 1, 'expense_tax.amount'), d('83'));
      expect(_num(p, 0, 'expense.net_amount'), d('834'));
    });

    test('dinar: three decimals, by rate and by amount', () {
      final p = _build([
        _expense(
          'a',
          amount: '12.345',
          taxName1: 'VAT',
          taxRate1: '5',
          currencyId: '83',
        ),
        _expense(
          'b',
          date: '2026-12-09',
          amount: '10',
          byAmount: true,
          taxName1: 'VAT',
          taxAmount1: '0.6174',
          currencyId: '83',
        ),
      ]);
      // 12.345 × 5% = 0.61725 → 0.617, where two places gave 0.62.
      expect(_num(p, 0, 'expense_tax.amount'), d('0.617'));
      expect(_num(p, 0, 'expense.amount'), d('12.962'));
      expect(_num(p, 1, 'expense_tax.amount'), d('0.617'));
      expect(_num(p, 1, 'expense.amount'), d('10.617'));
    });

    test('yen: two inclusive rates, a tax on a half rounds up as the '
        "server's does", () {
      final p = _build([
        _expense(
          'a',
          inclusive: true,
          taxName1: 'A',
          taxRate1: '15',
          taxName2: 'B',
          taxRate2: '5',
          currencyId: '11',
        ),
      ]);
      // ¥100 × 15 / 120 = 12.5 → 13; × 5 / 120 = 4.17 → 4.
      expect(_num(p, 0, 'expense_tax.amount'), d('13'));
      expect(_num(p, 1, 'expense_tax.amount'), d('4'));
      expect(_num(p, 0, 'expense.net_amount'), d('83'));
    });

    test('yen by amount: the stored amounts are summed, then rounded, as '
        'the server does', () {
      final p = _build([
        _expense(
          'a',
          byAmount: true,
          taxName1: 'A',
          taxAmount1: '0.5',
          taxName2: 'B',
          taxAmount2: '0.5',
          currencyId: '11',
        ),
      ]);
      // round(0.5 + 0.5, 0) = 1, not round(0.5) + round(0.5) = 2.
      expect(_num(p, 0, 'expense.amount'), d('101'));
    });

    test('a dollar expense is as before: two places', () {
      final p = _build([
        _expense('a', amount: '19.99', taxName1: 'VAT', taxRate1: '7.25'),
      ]);
      // 19.99 × 7.25% = 1.449275 → 1.45.
      expect(_num(p, 0, 'expense_tax.amount'), d('1.45'));
      expect(_num(p, 0, 'expense.amount'), d('21.44'));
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

    test('taxes by amount group by name, not by each receipt\'s rate', () {
      // 20.02%, 20.04% and 20% of their nets: one VAT, as v1 grouped them.
      final p = _build([
        _expense(
          'a',
          amount: '10.99',
          byAmount: true,
          taxName1: 'VAT',
          taxAmount1: '2.20',
        ),
        _expense(
          'b',
          amount: '4.99',
          byAmount: true,
          taxName1: 'VAT',
          taxAmount1: '1.00',
        ),
        _expense(
          'c',
          byAmount: true,
          taxName1: 'VAT',
          taxAmount1: '20',
          taxAmount3: '3',
        ),
        _expense('d', byAmount: true, taxAmount1: '4'),
      ]);
      // The Rate column still shows what each receipt charged.
      expect(
        [for (var i = 0; i < 3; i++) _num(p, i, 'expense_tax.rate')],
        [d('20.02'), d('20.04'), d('20')],
      );
      final view = _compute(p, group: 'expense_tax.tax');
      final byKey = {for (final g in view.groups) g.key: g};
      // A nameless tax by amount is one group too, never one per rate.
      expect(byKey.keys.toSet(), {'VAT', 'tax'});
      expect(byKey['VAT']!.numericTotals['expense_tax.amount'], {
        '1': d('23.20'),
      });
      expect(byKey['tax']!.numericTotals['expense_tax.amount'], {'1': d('7')});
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

  test("the device read keeps a deleted client's expenses, as the fetch "
      'and the server export do', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final expenses = _Expenses([
      _expense('a', taxName1: 'VAT', taxRate1: '20'),
    ]);
    final source = expenseTaxReportSource(
      expenses: expenses,
      clients: _Clients(),
      vendors: _Vendors(),
      categories: _Categories(),
      idRemap: db.idRemapDao,
      currencies: () => {'1': _usd},
      companyCurrencyId: () async => '1',
    );
    final p = await source.refresh(
      _query(start: Date(2026, 12, 1), end: Date(2026, 12, 31)),
    );
    expect(
      expenses.pages.single.namedArguments[#excludeDeletedClients],
      isFalse,
    );
    expect(
      expenses.reads.single.namedArguments[#excludeDeletedClients],
      isFalse,
    );
    expect(p.rows, hasLength(1));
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

class _Expenses implements ExpenseRepository {
  _Expenses(this.held);
  final List<Expense> held;
  final List<Invocation> pages = [];
  final List<Invocation> reads = [];

  @override
  dynamic noSuchMethod(Invocation i) {
    if (i.memberName == #ensurePageLoaded) {
      pages.add(i);
      return Future<bool>.value(false);
    }
    if (i.memberName == #watchPage) {
      reads.add(i);
      return Stream<List<Expense>>.value(held);
    }
    return super.noSuchMethod(i);
  }
}

class _Clients implements ClientRepository {
  @override
  dynamic noSuchMethod(Invocation i) {
    if (i.memberName == #getByIds) return Future.value(const <Client>[]);
    return super.noSuchMethod(i);
  }
}

class _Vendors implements VendorRepository {
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Categories implements ExpenseCategoryRepository {
  @override
  dynamic noSuchMethod(Invocation i) {
    if (i.memberName == #watchPage) {
      return Stream<List<ExpenseCategory>>.value(const []);
    }
    return super.noSuchMethod(i);
  }
}
