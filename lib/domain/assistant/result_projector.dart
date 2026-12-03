import 'dart:convert';

import 'package:decimal/decimal.dart';

import 'package:admin/domain/assistant/assistant_tools.dart';

/// Turns an MCP result into what the model is allowed to read and what the
/// transcript's result rows draw (docs/ai-assistant.md § Result projection).
///
/// * **Allowlist, not denylist.** Each entity keeps a fixed set of fields;
///   everything else — invitation links and keys (bearer portal access),
///   documents, gateway tokens, phone numbers, addresses, private notes,
///   custom values — never reaches the model.
/// * **Names the server leaves out.** Invoice and payment rows carry only a
///   `client_id` and no currency; the caller fills `client_name` and
///   `currency_id` from the local client cache ([clientLookup]), because
///   `include=client` is refused (it drags in contacts and tokens).
/// * **Totals the model must not compute.** A list whose rows were all read
///   carries per-currency totals in `meta`; a partial read carries none, and
///   says so.
/// * **8 KB cap.** Rows are dropped from the end until the JSON fits; the
///   result is then marked partial with a note to narrow the query.
class AssistantResultProjector {
  AssistantResultProjector({
    required this.clientLookup,
    this.companyCurrencyId,
  });

  /// The local cache's view of a client, or null when it isn't cached.
  final AssistantClientInfo? Function(String clientId) clientLookup;

  /// The company's currency: a client without its own (most clients) bills
  /// in it.
  final String? companyCurrencyId;

  static const int maxBytes = 8 * 1024;

  int _nextRef = 1;

  /// Projects [body] (the REST body inside MCP's `structuredContent`) for
  /// [call]. Throws [FormatException] on a shape it doesn't recognise.
  AssistantProjection project(McpCall call, Object? body) {
    final key = '${call.tool}.${call.operation}';
    final ref = 'r${_nextRef++}';
    switch (key) {
      case 'invoices.index':
      case 'clients.index':
      case 'payments.index':
      case 'products.index':
      case 'tax_rates.index':
      case 'payment_terms.index':
        return _list(ref, call.tool, body);
      case 'invoices.show':
      case 'clients.show':
        final data = _data(body);
        if (data is! Map) throw const FormatException('Expected one record');
        final row = _fitLineItems(
          _row(call.tool, Map<String, dynamic>.from(data), full: true),
        );
        return AssistantProjection._fit(
          ref: ref,
          entity: call.tool,
          rows: [row],
          total: 1,
          complete: true,
          totals: null,
        );
      case 'charts.analytics_totals':
        return _aging(ref, body);
    }
    throw FormatException('No projection for $key');
  }

  AssistantProjection _list(String ref, String entity, Object? body) {
    final data = _data(body);
    if (data is! List) throw const FormatException('Expected a list');
    final rows = [
      for (final r in data)
        if (r is Map) _row(entity, Map<String, dynamic>.from(r), full: false),
    ];
    final meta = body is Map ? body['meta'] : null;
    final pagination = meta is Map ? meta['pagination'] : null;
    final total = pagination is Map && pagination['total'] is int
        ? pagination['total'] as int
        : rows.length;
    final page = pagination is Map && pagination['current_page'] is int
        ? pagination['current_page'] as int
        : 1;
    final complete = page == 1 && total <= rows.length;
    final sums = complete ? _totals(entity, rows) : null;
    return AssistantProjection._fit(
      ref: ref,
      entity: entity,
      rows: rows,
      total: total,
      complete: complete,
      totals: sums?.totals,
      totalsNote: sums?.note,
    );
  }

  Map<String, Object?> _row(
    String entity,
    Map<String, dynamic> r, {
    required bool full,
  }) {
    final fields = _fields[entity]!;
    final row = <String, Object?>{
      for (final f in fields)
        if (r.containsKey(f)) f: r[f],
    };
    switch (entity) {
      case 'invoices':
        _addClient(row, r['client_id']);
        if (full) {
          row['line_items'] = [
            for (final li in (r['line_items'] as List? ?? const []))
              if (li is Map)
                {
                  for (final f in _lineItemFields)
                    if (li.containsKey(f)) f: li[f],
                },
          ];
        }
      case 'payments':
        final currency = row['currency_id'];
        _addClient(row, r['client_id']);
        // A payment knows its own currency; keep it over the client's.
        if (currency is String && currency.isNotEmpty) {
          row['currency_id'] = currency;
        }
      case 'clients':
        final settings = r['settings'];
        final currency = settings is Map ? settings['currency_id'] : null;
        if (currency != null && '$currency'.isNotEmpty) {
          row['currency_id'] = '$currency';
        } else if (companyCurrencyId != null) {
          row['currency_id'] = companyCurrencyId;
        }
    }
    return row;
  }

  void _addClient(Map<String, Object?> row, Object? clientId) {
    if (clientId is! String || clientId.isEmpty) return;
    final info = clientLookup(clientId);
    if (info == null) return;
    row['client_name'] = info.name;
    final own = info.currencyId;
    final currency = own == null || own.isEmpty ? companyCurrencyId : own;
    if (currency != null && currency.isNotEmpty) row['currency_id'] = currency;
  }

  /// One record too large for the cap keeps its fields and loses line items
  /// from the end, saying so — dropping the record would leave the model
  /// with nothing.
  Map<String, Object?> _fitLineItems(Map<String, Object?> row) {
    final lines = row['line_items'];
    if (lines is! List || lines.isEmpty) return row;
    final all = lines.length;
    // Sized once each, then cut: re-encoding the row per dropped line was
    // quadratic on a long invoice.
    var budget =
        maxBytes -
        512 -
        utf8
            .encode(jsonEncode({...row, 'line_items': const <Object?>[]}))
            .length;
    var count = 0;
    for (final line in lines) {
      budget -= utf8.encode(jsonEncode(line)).length + 1;
      if (budget < 0) break;
      count++;
    }
    if (count == all) return row;
    final kept = lines.sublist(0, count);
    return {
      ...row,
      'line_items': kept,
      'line_items_note': 'Showing ${kept.length} of $all line items.',
    };
  }

  /// Per-currency totals of a complete read, and a note for the model when
  /// some rows are left out or no total can be given — a complete read with
  /// no totals and no note invited the model to add the figures up itself.
  ///
  /// Invoices leave out cancelled and reversed ones, and drafts unless every
  /// row is a draft (a read filtered to drafts). Payments count only those
  /// that went through (completed, partially refunded, refunded): `status`
  /// filters the archive state, not whether a charge failed.
  ({Map<String, Map<String, String>>? totals, String? note})? _totals(
    String entity,
    List<Map<String, Object?>> rows,
  ) {
    final fields = switch (entity) {
      'invoices' => const ['amount', 'balance'],
      'payments' => const ['net'],
      'clients' => const ['balance'],
      _ => const <String>[],
    };
    if (fields.isEmpty || rows.isEmpty) return null;
    String status(Map<String, Object?> r) => '${r['status_id'] ?? ''}';
    final allDrafts = rows.every((r) => status(r) == '1');
    final counted = switch (entity) {
      'invoices' => [
        for (final r in rows)
          if (!const {'5', '6'}.contains(status(r)) &&
              (allDrafts || status(r) != '1'))
            r,
      ],
      'payments' => [
        for (final r in rows)
          if (const {'4', '5', '6'}.contains(status(r))) r,
      ],
      _ => rows,
    };
    final leftOut = rows.length - counted.length;
    final scope = entity == 'payments'
        ? 'completed payments only'
        : 'sent, partial and paid invoices only';
    if (counted.isEmpty) {
      return (totals: null, note: 'No totals: no row here counts ($scope).');
    }
    final sums = <String, Map<String, Decimal>>{};
    for (final row in counted) {
      final currency = row['currency_id'];
      // Without a currency a row can't be totalled without mixing currencies.
      if (currency is! String || currency.isEmpty) {
        return (
          totals: null,
          note:
              'No totals: the currency of some rows is unknown. Do not total.',
        );
      }
      final bucket = sums.putIfAbsent(currency, () => {});
      for (final f in fields) {
        final value = f == 'net'
            ? _dec(row['amount']) - _dec(row['refunded'])
            : _dec(row[f]);
        bucket[f] = (bucket[f] ?? Decimal.zero) + value;
      }
    }
    return (
      totals: {
        for (final e in sums.entries)
          e.key: {for (final f in e.value.entries) f.key: f.value.toString()},
      },
      note: leftOut == 0
          ? null
          : 'Totals leave out $leftOut of ${rows.length} rows: $scope.',
    );
  }

  AssistantProjection _aging(String ref, Object? body) {
    if (body is! Map) throw const FormatException('Expected aging totals');
    final rows = <Map<String, Object?>>[];
    for (final e in body.entries) {
      // `999` is the exchange-converted aggregate of the others; `currencies`
      // and the date keys are not currencies.
      if (e.key == '999' || e.value is! Map) continue;
      final aging = (e.value as Map)['aging'];
      if (aging is! Map || aging.isEmpty) continue;
      final total = _dec(aging['total']);
      final current = _dec(aging['current_amount']);
      rows.add({
        'currency_id': '${e.key}',
        'total': total.toString(),
        'current': current.toString(),
        'overdue': (total - current).toString(),
        for (final b in _agingBuckets) b: _dec(aging[b]).toString(),
        'outstanding_count': aging['outstanding_count'],
      });
    }
    return AssistantProjection._fit(
      ref: ref,
      entity: 'aging',
      rows: rows,
      total: rows.length,
      complete: true,
      totals: null,
    );
  }

  static Object? _data(Object? body) => body is Map ? body['data'] : null;
}

class AssistantClientInfo {
  const AssistantClientInfo({
    required this.name,
    this.currencyId,
    this.displayName,
  });

  /// The client's own name, which the model reads (never its display name,
  /// which can fall back to a contact's name or email).
  final String name;
  final String? currencyId;

  /// What this user's own screen calls the client (cards, receipts): the
  /// display name, for a client with no name of its own.
  final String? displayName;

  String get label => name.isNotEmpty ? name : (displayName ?? '');
}

/// A projected MCP result: [modelJson] is the `tool_result` content; the
/// rest feeds the UI's result rows and partial-read notice.
class AssistantProjection {
  const AssistantProjection._({
    required this.ref,
    required this.entity,
    required this.rows,
    required this.total,
    required this.complete,
    required this.totals,
    required this.truncated,
    required this.modelJson,
    this.totalsNote,
  });

  factory AssistantProjection._fit({
    required String ref,
    required String entity,
    required List<Map<String, Object?>> rows,
    required int total,
    required bool complete,
    required Map<String, Map<String, String>>? totals,
    String? totalsNote,
  }) {
    var kept = rows;
    var truncated = false;
    while (true) {
      final isComplete = complete && !truncated;
      final json = jsonEncode({
        'ref': ref,
        'entity': entity,
        'meta': {
          'total': total,
          'returned': kept.length,
          'complete': isComplete,
          if (isComplete && totals != null) 'totals_by_currency': totals,
          if (isComplete && totalsNote != null) 'note': totalsNote,
          if (!isComplete)
            'note': truncated
                ? 'Truncated: ${kept.length} of $total shown. Narrow the query.'
                : 'Partial: ${kept.length} of $total shown. Do not total.',
        },
        'rows': kept,
      });
      if (utf8.encode(json).length <= AssistantResultProjector.maxBytes ||
          kept.isEmpty) {
        return AssistantProjection._(
          ref: ref,
          entity: entity,
          rows: kept,
          total: total,
          complete: isComplete,
          totals: isComplete ? totals : null,
          truncated: truncated,
          modelJson: json,
          totalsNote: isComplete ? totalsNote : null,
        );
      }
      truncated = true;
      kept = kept.sublist(0, kept.length - 1);
    }
  }

  final String ref;
  final String entity;
  final List<Map<String, Object?>> rows;
  final int total;
  final bool complete;
  final Map<String, Map<String, String>>? totals;
  final bool truncated;
  final String modelJson;

  /// Why [totals] leave rows out, or are absent; null when they cover every
  /// row — the only case the UI draws them under the rows.
  final String? totalsNote;

  /// [totals] cover every row shown.
  bool get totalsCoverRows => totals != null && totalsNote == null;
}

const Map<String, List<String>> _fields = {
  'invoices': [
    'id',
    'number',
    'client_id',
    'status_id',
    'date',
    'due_date',
    'partial',
    'partial_due_date',
    'amount',
    'balance',
    'paid_to_date',
    'po_number',
    'archived_at',
    'is_deleted',
  ],
  'clients': [
    'id',
    'name',
    'number',
    'balance',
    'paid_to_date',
    'credit_balance',
    'archived_at',
    'is_deleted',
  ],
  'payments': [
    'id',
    'number',
    'client_id',
    'date',
    'amount',
    'refunded',
    'applied',
    'status_id',
    'currency_id',
    'archived_at',
    'is_deleted',
  ],
  // `price` is what the user charges; `cost` is what they pay and is never
  // shown to the model, so it can't put the wrong one on an invoice.
  'products': [
    'id',
    'product_key',
    'notes',
    'price',
    'tax_name1',
    'tax_rate1',
    'tax_name2',
    'tax_rate2',
    'tax_name3',
    'tax_rate3',
  ],
  'tax_rates': ['id', 'name', 'rate'],
  'payment_terms': ['id', 'name', 'num_days'],
};

const List<String> _lineItemFields = [
  'product_key',
  'notes',
  'cost',
  'quantity',
  'discount',
  'is_amount_discount',
  'line_total',
  'type_id',
  'tax_name1',
  'tax_rate1',
  'tax_name2',
  'tax_rate2',
  'tax_name3',
  'tax_rate3',
];

const List<String> _agingBuckets = [
  'age_0_30',
  'age_31_60',
  'age_61_90',
  'age_91_120',
  'age_120_plus',
];

Decimal _dec(Object? v) {
  if (v == null) return Decimal.zero;
  return Decimal.tryParse('$v') ?? Decimal.zero;
}
