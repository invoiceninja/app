import 'package:decimal/decimal.dart';

import 'package:admin/data/db/dao/id_remap_dao.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/domain/report_preview.dart';
import 'package:admin/data/models/value/currency.dart';
import 'package:admin/data/repositories/client_repository.dart';
import 'package:admin/data/repositories/expense_category_repository.dart';
import 'package:admin/data/repositories/expense_repository.dart';
import 'package:admin/data/repositories/vendor_repository.dart';
import 'package:admin/domain/entity_state.dart';
import 'package:admin/domain/expense_tax_math.dart';
import 'package:admin/domain/reports/local_report_source.dart';
import 'package:admin/domain/reports/record_report_source.dart';
import 'package:admin/domain/reports/report_column_types.dart';

/// The Expense Tax report: one row per tax line of each expense — up to
/// three, one per tier that has a name or an amount. An expense with no tax
/// has no row.
///
/// No server export writes a row per tax; v1 built this from its local
/// store. So it is built here, from the expenses the device holds after
/// fetching the ones dated in the range (`GET /expenses?date_range=`).
///
/// An expense's net and amount repeat on each of its lines, so those two
/// columns are totalled once per expense ([ReportAggregation.oncePerRecord],
/// counted by [ReportRow.recordId]); the tax amount is the line's own and
/// sums.
RecordReportSource<Expense> expenseTaxReportSource({
  required ExpenseRepository expenses,
  required ClientRepository clients,
  required VendorRepository vendors,
  required ExpenseCategoryRepository categories,
  required IdRemapDao idRemap,
  required Map<String, Currency> Function() currencies,
  required Future<String> Function() companyCurrencyId,
  Future<String Function(Decimal rate)> Function()? percent,
}) => RecordReportSource<Expense>(
  name: 'Expense Tax',
  fetchPage: (companyId, page, states, filters) => expenses.ensurePageLoaded(
    companyId: companyId,
    page: page,
    states: states,
    extraFilters: filters,
    // A narrowed sweep of its own (CLAUDE.md § Sync).
    ignoreCursor: true,
    // `ExpenseExport` keeps an archived client's expenses.
    excludeDeletedClients: false,
  ),
  fetchFilters: expenseTaxFetchFilters,
  readRecords: (query, states) => expenses
      .watchPage(
        companyId: query.companyId,
        loadedPages: kRecordReportAllPages,
        states: states,
        extraFilters: {
          if (!query.isAllTime)
            'date_range': {
              'date,${query.start!.toIso()},${query.end!.toIso()}',
            },
        },
        // The fetch keeps a deleted client's expenses, as `ExpenseExport`
        // and v1 do; so does the read, or their tax is left out.
        excludeDeletedClients: false,
      )
      .first,
  readLookups: (companyId, records) async {
    final clientIds = {
      for (final e in records)
        if (e.clientId.isNotEmpty) e.clientId,
    };
    final vendorIds = {
      for (final e in records)
        if (e.vendorId.isNotEmpty) e.vendorId,
    };
    final remap = await idRemap.resolveAllAnyType({...clientIds, ...vendorIds});
    String real(String id) => remap[id] ?? id;
    final clientRows = await clients.getByIds(
      companyId: companyId,
      ids: clientIds.map(real),
    );
    final vendorNames = await reportNamesById(
      vendorIds.map(real),
      (id) => vendors.watch(companyId: companyId, id: id).first,
      (v) => v.name,
    );
    final categoryRows = await categories
        .watchPage(
          companyId: companyId,
          loadedPages: kRecordReportAllPages,
          states: EntityState.values.toSet(),
        )
        .first;
    // Each rate as the company writes a percentage, for the Tax column.
    final formatRate = await percent?.call();
    final currencyMap = currencies();
    final companyCurrency = await companyCurrencyId();
    // As [ReportLookups.currencyOr]: a by-amount rate is worked out on the
    // net at the expense currency's precision, so its label must be too.
    int precisionOf(Expense e) =>
        (currencyMap[e.currencyId.isEmpty ? companyCurrency : e.currencyId] ??
                currencyMap[companyCurrency])
            ?.precision ??
        2;
    return ReportLookups(
      names: {
        'client': {for (final c in clientRows) c.id: c.displayName},
        'vendor': vendorNames,
        'category': {for (final c in categoryRows) c.id: c.name},
        if (formatRate != null)
          kExpenseTaxRateLabels: {
            for (final e in records)
              for (final line in expenseTaxLines(e, precision: precisionOf(e)))
                line.rate.toString(): formatRate(line.rate),
          },
      },
      remap: remap,
      currencies: currencyMap,
      companyCurrencyId: companyCurrency,
    );
  },
  build: (records, query, lookups) =>
      buildExpenseTaxPreview(expenses: records, query: query, lookups: lookups),
  namesToFetch: (records, query, lookups) {
    final kept = [
      for (final e in records)
        if (_matches(e, query, lookups) &&
            expenseTaxLines(e, precision: _precisionOf(e, lookups)).isNotEmpty)
          e,
    ];
    return {
      'client': unnamedIds(lookups, 'client', kept.map((e) => e.clientId)),
      'vendor': unnamedIds(lookups, 'vendor', kept.map((e) => e.vendorId)),
    };
  },
  hydrateNames: (companyId, ids) async {
    await reportEnsureLoaded(
      ids['client'],
      (id) => clients.ensureLoaded(companyId: companyId, id: id),
    );
    await reportEnsureLoaded(
      ids['vendor'],
      (id) => vendors.ensureLoaded(companyId: companyId, id: id),
    );
  },
);

/// The [ReportLookups.names] kind holding each rate's display text, keyed by
/// the rate's `Decimal.toString()`.
const String kExpenseTaxRateLabels = 'tax_rate';

/// The list filters a refresh sends: the expenses dated in the range.
///
/// The two-part `start,end`, which every server applies to `expenses.date`
/// (`QueryFilters::date_range`). Nothing else is narrowed on the wire: the
/// status, client, vendor, category, project and tag filters are applied on
/// the device, so the rows are the same online and off.
Map<String, Set<String>> expenseTaxFetchFilters(ReportQuery query) => {
  if (!query.isAllTime)
    'date_range': {'${query.start!.toIso()},${query.end!.toIso()}'},
};

/// One tax of an expense: its tier's name, rate and amount.
typedef ExpenseTaxLine = ({String name, Decimal rate, Decimal amount});

/// [expense]'s tax lines — each tier with a name or a non-zero amount, in
/// tier order — with each amount rounded to [precision], the expense
/// currency's decimal places.
///
/// The amount is worked out as the expense screens work it out
/// ([expenseTierTaxAmount]), so a tax by rate, by amount and inclusive all
/// come out as they show them — but rounded as the server's `ExpenseExport`
/// rounds (`$expense->currency->precision`), not always to two places: a yen
/// expense's tax is whole yen, a dinar's has three decimals, and the
/// report's sums agree with the server's. By amount, the rate is what the
/// amount is of the net, as v1 computed it: a rate the expense still stores
/// from before it switched to amounts is not what was charged.
List<ExpenseTaxLine> expenseTaxLines(Expense expense, {int precision = 2}) =>
    expenseTaxAmountsAt(expense, precision).lines;

/// [expense]'s net, amount (tax included) and tax lines at [precision], as
/// the server's `ExpenseExport::calcTaxes` works them out: each tax rounded
/// on its own, the net (inclusive) or the amount (exclusive) what is left.
({Decimal net, Decimal gross, List<ExpenseTaxLine> lines}) expenseTaxAmountsAt(
  Expense expense,
  int precision,
) {
  final totalRate = expense.taxRate1 + expense.taxRate2 + expense.taxRate3;
  Decimal tierAmount(Decimal rate, Decimal stored) =>
      expense.calculateTaxByAmount
      ? stored.round(scale: precision)
      : expenseTierTaxAmount(
          amount: expense.amount,
          rate: rate,
          usesInclusiveTaxes: expense.usesInclusiveTaxes,
          totalRate: totalRate,
          precision: precision,
        );
  final tiers = [
    (
      expense.taxName1,
      expense.taxRate1,
      tierAmount(expense.taxRate1, expense.taxAmount1),
    ),
    (
      expense.taxName2,
      expense.taxRate2,
      tierAmount(expense.taxRate2, expense.taxAmount2),
    ),
    (
      expense.taxName3,
      expense.taxRate3,
      tierAmount(expense.taxRate3, expense.taxAmount3),
    ),
  ];
  // By amount, the server rounds the stored amounts' sum, not each one.
  final tax = expense.calculateTaxByAmount
      ? (expense.taxAmount1 + expense.taxAmount2 + expense.taxAmount3).round(
          scale: precision,
        )
      : tiers.fold(Decimal.zero, (sum, t) => sum + t.$3);
  final amount = expense.amount.round(scale: precision);
  final net = expense.usesInclusiveTaxes ? amount - tax : amount;
  final gross = expense.usesInclusiveTaxes ? amount : amount + tax;
  Decimal rateOf(Decimal stored, Decimal taxAmount) {
    if (!expense.calculateTaxByAmount) return stored;
    if (net == Decimal.zero) return Decimal.zero;
    return (taxAmount * Decimal.fromInt(100) / net)
        .toDecimal(scaleOnInfinitePrecision: 10)
        .round(scale: 2);
  }

  return (
    net: net,
    gross: gross,
    lines: [
      for (final (name, rate, taxAmount) in tiers)
        if (name.trim().isNotEmpty || taxAmount != Decimal.zero)
          (name: name.trim(), rate: rateOf(rate, taxAmount), amount: taxAmount),
    ],
  );
}

/// The decimal places [e]'s amounts are rounded to in the report: its
/// currency's, else two.
int _precisionOf(Expense e, ReportLookups lookups) =>
    lookups.currencyOr(e.currencyId)?.precision ?? 2;

/// The report's columns, the default ones first.
const List<String> kExpenseTaxColumnIds = [
  'expense.number',
  'expense.date',
  'expense.vendor_id',
  'expense.category_id',
  'expense_tax.name',
  'expense_tax.rate',
  'expense.net_amount',
  'expense_tax.amount',
  'expense.amount',
  'expense_tax.tax',
  'expense.payment_date',
  'client.name',
  'expense.currency_id',
  'expense.record_state',
];

ReportColumnSpec _text(String labelKey) =>
    (labelKey: labelKey, type: ReportColumnType.string, aggregation: null);

final Map<String, ReportColumnSpec> _kColumns = {
  'expense.number': _text('number'),
  'expense.date': (
    labelKey: 'date',
    type: ReportColumnType.date,
    aggregation: null,
  ),
  'expense.vendor_id': _text('vendor'),
  'expense.category_id': _text('category'),
  'expense_tax.name': _text('tax_name'),
  'expense_tax.rate': (
    labelKey: 'tax_rate',
    type: ReportColumnType.number,
    aggregation: ReportAggregation.none,
  ),
  // The expense's, on each of its lines: once per expense.
  'expense.net_amount': (
    labelKey: 'net_amount',
    type: ReportColumnType.money,
    aggregation: ReportAggregation.oncePerRecord,
  ),
  // The line's own.
  'expense_tax.amount': (
    labelKey: 'tax_amount',
    type: ReportColumnType.money,
    aggregation: ReportAggregation.sum,
  ),
  // Tax included, as v1's: what the expense cost. Once per expense.
  'expense.amount': (
    labelKey: 'amount',
    type: ReportColumnType.money,
    aggregation: ReportAggregation.oncePerRecord,
  ),
  // Name and rate together ("VAT 20%") — what the report groups by. A tax
  // by amount is its name alone: its rate is worked out per expense.
  'expense_tax.tax': _text('tax'),
  'expense.payment_date': (
    labelKey: 'payment_date',
    type: ReportColumnType.date,
    aggregation: null,
  ),
  'client.name': _text('client'),
  // The ISO code the view model reads each row's currency from.
  'expense.currency_id': _text('currency'),
  'expense.record_state': _text('record_state'),
};

/// Whether [e] has the status [key] in the server's expense report
/// (`ExpenseExport::addExpenseStatusFilter`), which differs from the list's:
/// paid is a payment date alone, and logged needs a positive amount.
bool expenseMatchesReportStatus(Expense e, String key) => switch (key) {
  'logged' =>
    e.amount > Decimal.zero &&
        e.invoiceId.isEmpty &&
        e.paymentDate == null &&
        !e.shouldBeInvoiced,
  'pending' => e.shouldBeInvoiced && e.invoiceId.isEmpty,
  'invoiced' => e.invoiceId.isNotEmpty,
  'paid' => e.paymentDate != null,
  'unpaid' => e.paymentDate == null,
  _ => false,
};

bool _matches(Expense e, ReportQuery query, ReportLookups lookups) {
  if (e.isDeleted && !query.includeDeleted) return false;
  if (!reportIdMatches(query.clientIds, e.clientId, lookups) ||
      !reportIdMatches(query.vendorIds, e.vendorId, lookups) ||
      !reportIdMatches(query.categoryIds, e.categoryId, lookups) ||
      !reportIdMatches(query.projectIds, e.projectId, lookups)) {
    return false;
  }
  if (query.tagIds.isNotEmpty && !e.tagIds.any(query.tagIds.contains)) {
    return false;
  }
  final statuses = reportCsv(query.status);
  if (statuses.isNotEmpty &&
      !statuses.contains('all') &&
      !statuses.any((s) => expenseMatchesReportStatus(e, s))) {
    return false;
  }
  return reportDateInRange(e.date, query);
}

/// The report's rows from [expenses] — a row per tax line of every expense
/// that passes [query]'s filters, newest first and in tier order within an
/// expense.
ReportPreview buildExpenseTaxPreview({
  required Iterable<Expense> expenses,
  required ReportQuery query,
  ReportLookups lookups = const ReportLookups(),
}) {
  final kept = [
    for (final e in expenses)
      if (_matches(e, query, lookups)) e,
  ];
  kept.sort((a, b) {
    final ad = a.date;
    final bd = b.date;
    if (ad != null && bd != null) {
      final byDate = bd.compareTo(ad);
      if (byDate != 0) return byDate;
    } else if (ad != bd) {
      return ad == null ? 1 : -1;
    }
    final byNumber = a.number.compareTo(b.number);
    return byNumber != 0 ? byNumber : a.id.compareTo(b.id);
  });
  return ReportPreview(
    columns: reportColumnsOf(kExpenseTaxColumnIds, _kColumns, query),
    rows: [
      for (final e in kept)
        for (final line in expenseTaxAmountsAt(
          e,
          _precisionOf(e, lookups),
        ).lines)
          _row(e, line, query, lookups),
    ],
  );
}

/// The group a line falls in: its name and rate ("VAT 20%"), or the rate
/// alone when it has no name. A tax by amount has no rate of its own — the
/// one shown is its amount over the net, different on almost every receipt —
/// so it is the name alone, and a nameless one is "Tax": one group each,
/// never one per receipt.
String _taxKey(
  Expense e,
  ExpenseTaxLine line,
  String rateText,
  ReportQuery query,
) {
  if (e.calculateTaxByAmount) {
    return line.name.isEmpty ? query.label('tax') : line.name;
  }
  return line.name.isEmpty ? rateText : '${line.name} $rateText';
}

ReportRow _row(
  Expense e,
  ExpenseTaxLine line,
  ReportQuery query,
  ReportLookups lookups,
) {
  final currency = lookups.currencyOr(e.currencyId);
  final amounts = expenseTaxAmountsAt(e, currency?.precision ?? 2);
  final rateText =
      lookups.names[kExpenseTaxRateLabels]?[line.rate.toString()] ??
      '${line.rate}%';
  final cells = <String, ReportCell>{
    'expense.number': reportText(e.number),
    'expense.date': reportDate(e.date),
    'expense.vendor_id': reportText(
      lookups.nameOf('vendor', e.vendorId),
      wire: 'vendor',
      id: lookups.idOf(e.vendorId),
    ),
    'expense.category_id': reportText(lookups.nameOf('category', e.categoryId)),
    'expense_tax.name': reportText(line.name),
    'expense_tax.rate': reportNumber(line.rate),
    'expense.net_amount': reportMoney(amounts.net),
    'expense_tax.amount': reportMoney(line.amount),
    'expense.amount': reportMoney(amounts.gross),
    'expense_tax.tax': reportText(_taxKey(e, line, rateText, query)),
    'expense.payment_date': reportDate(e.paymentDate),
    'client.name': reportText(
      lookups.nameOf('client', e.clientId),
      wire: 'client',
      id: lookups.idOf(e.clientId),
    ),
    'expense.currency_id': reportText(currency?.code ?? ''),
    'expense.record_state': reportRecordState(
      isDeleted: e.isDeleted,
      archivedAt: e.archivedAt,
      query: query,
    ),
  };
  final real = !e.id.startsWith('tmp_');
  return ReportRow(
    cells: [for (final id in kExpenseTaxColumnIds) cells[id]!],
    // Not a link before the expense reaches the server — but its lines still
    // share an id, so its net and amount are counted once either way.
    recordWire: real ? 'expense' : null,
    recordId: e.id,
    currencyId: currency?.id,
  );
}
