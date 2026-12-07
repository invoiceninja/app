import 'dart:convert';

import 'package:decimal/decimal.dart';

import 'package:admin/data/models/domain/recurring_invoice_status.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_breakdown_answer.dart';
import 'package:admin/domain/assistant/assistant_cashflow_answer.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_findings_answer.dart';
import 'package:admin/domain/assistant/assistant_links_answer.dart';
import 'package:admin/domain/assistant/assistant_list_link.dart';
import 'package:admin/domain/assistant/assistant_payers_answer.dart';
import 'package:admin/domain/assistant/assistant_quote_row.dart';
import 'package:admin/domain/assistant/assistant_record.dart';
import 'package:admin/domain/assistant/assistant_recurring.dart';
import 'package:admin/domain/assistant/assistant_report_answer.dart';
import 'package:admin/domain/assistant/assistant_settings_answer.dart';
import 'package:admin/domain/assistant/assistant_task_time.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';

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
///   result is then marked partial, saying no other page has them, with a note
///   to narrow the query.
/// * **Text is cleaned and capped.** A client can rename itself in the
///   portal, so a projected string reaches the model unreviewed: control,
///   bidi and invisible characters go, a one-line field (a name, a number, a
///   product key) has its line breaks folded to spaces and is capped at
///   [maxLineLength], notes at [maxNotesLength], each cut marked `…`.
class AssistantResultProjector {
  AssistantResultProjector({
    required this.clientLookup,
    this.nameLookup,
    this.companyCurrencyId,
    this.userId = '',
    this.precisionOf,
    this.surchargeLabels,
    this.ownRecordsOnly,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// The user themselves: which tasks are theirs is all the model learns of
  /// whose one is.
  final String userId;

  /// What this device calls an expense's `vendor` or `expense_category`, or a
  /// `task_status`; null when it doesn't hold it.
  final String? Function(String type, String id)? nameLookup;

  /// The local cache's view of a client, or null when it isn't cached.
  final AssistantClientInfo? Function(String clientId) clientLookup;

  /// The company's currency: a client without its own (most clients) bills
  /// in it.
  final String? companyCurrencyId;

  /// A currency's decimals (null is the company's); two where not told.
  final int Function(String? currencyId)? precisionOf;

  /// What the company calls its four surcharges, '' for one it doesn't.
  final List<String> Function()? surchargeLabels;

  /// The server's figures are only of what this user created
  /// (`ChartController`: no admin, `view_all` or `edit_all`).
  final bool Function()? ownRecordsOnly;

  final DateTime Function() _now;

  static const int maxBytes = 8 * 1024;

  /// The longest a one-line string (a name, a number, a key) is projected.
  static const int maxLineLength = 100;

  /// The longest a notes field is projected: long enough that the notes the
  /// model copies into a line item arrive whole (the 8 KB cap on the result
  /// still bounds the total), short enough that one planted essay can't
  /// fill it.
  static const int maxNotesLength = 2000;

  /// The longest what a task is about is projected: enough to tell it by.
  static const int maxTaskLength = 200;

  int _nextRef = 1;

  /// Projects [body] (the REST body inside MCP's `structuredContent`) for
  /// [call], which the curated [tool] made: one read can stand for two tools,
  /// and some are drawn by the app as an answer. Throws [FormatException] on a
  /// shape it doesn't recognise.
  AssistantProjection project(McpCall call, Object? body, {String? tool}) {
    final answer = _answerOf(call, body, tool);
    if (answer != null) return projectAnswer(answer);
    final key = '${call.tool}.${call.operation}';
    final ref = 'r${_nextRef++}';
    switch (key) {
      case 'invoices.index':
      case 'quotes.index':
      case 'recurring_invoices.index':
      case 'clients.index':
      case 'payments.index':
      case 'products.index':
      case 'vendors.index':
      case 'expenses.index':
      case 'projects.index':
      case 'tasks.index':
      case 'expense_categories.index':
      case 'tax_rates.index':
      case 'payment_terms.index':
        return _list(ref, call, body);
      case 'invoices.show':
      case 'quotes.show':
      case 'recurring_invoices.show':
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

  /// What the app draws for [call], where its result is an answer rather than
  /// rows.
  AssistantAnswer? _answerOf(McpCall call, Object? body, String? tool) {
    final own = ownRecordsOnly?.call() ?? false;
    switch (tool) {
      case 'cashflow_outlook':
        final now = _now();
        Date day(DateTime at) => Date(at.year, at.month, at.day);
        return AssistantCashflowAnswer.read(
          body,
          today: day(now.toLocal()),
          utcToday: day(now.toUtc()),
          currencyId: companyCurrencyId,
          ownRecordsOnly: own,
        );
      case 'late_payers':
        return AssistantPayersAnswer.read(
          body,
          client: call.onlyClient,
          ownRecordsOnly: own,
          nameOf: (id) => switch (clientLookup(id)) {
            null => null,
            final info => (name: info.name, label: info.label),
          },
        );
      case 'explain_invoice' || 'explain_quote':
        final data = _data(body);
        if (data is! Map) throw const FormatException('Expected one record');
        final info = switch (data['client_id']) {
          final String id when id.isNotEmpty => clientLookup(id),
          _ => null,
        };
        final currency = info == null ? null : _currencyOf(info);
        return AssistantBreakdownAnswer.read(
          AssistantDoc.ofTool(call.tool)!,
          Map<String, dynamic>.from(data),
          precision: precisionOf?.call(currency) ?? 2,
          surcharges: surchargeLabels?.call() ?? const [],
          clientName: info?.name ?? '',
          clientLabel: info?.label ?? '',
          currencyId: currency,
          currencyKnown: info != null && !info.currencyUnknown,
        );
    }
    return null;
  }

  /// The longest a sentence of an answer's meta is projected.
  static const int maxMetaLength = 500;

  /// Projects what the app answered itself ([answer]): its rows and meta for
  /// the model, past two gates of their own — the kind's fields
  /// ([kAssistantAnswerFields], each a plain value, so nothing is sent that
  /// nobody listed) and a scrub, where a string holding an email, a link or an
  /// IBAN is hidden whole (a label can be one: a group of a report, a
  /// company's own words). Throws [FormatException] on a kind it doesn't know
  /// and on a field that holds more than one value.
  AssistantProjection projectAnswer(AssistantAnswer answer) {
    final fields = kAssistantAnswerFields[answer.kind];
    if (fields == null) {
      throw FormatException('No projection for ${answer.kind}');
    }
    Map<String, Object?> keep(
      Map<String, Object?> values,
      Set<String> allowed,
      int max,
    ) => {
      for (final e in values.entries)
        if (allowed.contains(e.key)) e.key: _scrub(e.value, max),
    };

    final rows = [
      for (final row in answer.modelRows) keep(row, fields.row, maxLineLength),
    ];
    var meta = keep(answer.modelMeta, fields.meta, maxMetaLength);
    // Never what keeps the answer from fitting.
    if (utf8.encode(jsonEncode(meta)).length > maxBytes ~/ 2) meta = const {};
    final coverage = answer.coverage;
    final partial = coverage != null && !coverage.complete;
    // Nothing is drawn of an empty one: never say something was.
    final drawn = !answer.isEmpty;
    final note = [
      if (drawn) fields.note,
      if (partial)
        'Worked out from the ${coverage.checked} invoices on this device, '
            'which may not be all. Say so.',
      if (meta['note'] case final String note) note,
    ].join(' ');
    return AssistantProjection._fit(
      ref: 'r${_nextRef++}',
      entity: answer.kind,
      rows: rows,
      total: rows.length,
      complete: true,
      totals: null,
      answer: answer,
      answerMeta: {
        ...meta,
        if (partial) 'complete': false,
        if (drawn) 'shown_by_app': true,
        if (note.isNotEmpty) 'note': note,
      },
    );
  }

  AssistantProjection _list(String ref, McpCall call, Object? body) {
    final entity = call.tool;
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
      first: (page - 1) * _pageSize + 1,
      list: assistantListOf(call),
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
        if (r.containsKey(f)) f: _cleanField(f, r[f]),
    };
    switch (entity) {
      case 'invoices' || 'quotes' || 'recurring_invoices':
        _addClient(row, r['client_id']);
        if (entity == 'quotes') {
          final status = assistantQuoteStatus(r['status_id']);
          if (status != null) row['status'] = status;
          // A quote's due date is the day it expires.
          if (r.containsKey('due_date')) {
            row['valid_until'] = _cleanField('valid_until', r['due_date']);
          }
        }
        if (entity == 'recurring_invoices') _addSchedule(row, r);
        if (full) {
          row['line_items'] = [
            for (final li in (r['line_items'] as List? ?? const []))
              if (li is Map)
                {
                  for (final f in _lineItemFields)
                    if (li.containsKey(f)) f: _cleanField(f, li[f]),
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
        final status = _paymentStatuses['${r['status_id']}'];
        if (status != null) row['status'] = status;
        // What it paid: the model finds a payment by its invoice, and the
        // invoice by it.
        final invoices = [
          if (r['paymentables'] case final List<Object?> paid)
            for (final p in paid)
              if (p is Map && '${p['invoice_id'] ?? ''}'.isNotEmpty)
                '${p['invoice_id']}',
        ];
        if (invoices.isNotEmpty) row['invoice_ids'] = [...invoices.take(10)];
      case 'expenses':
        // Its own currency, never its client's.
        final currency = row['currency_id'];
        _addClient(row, r['client_id']);
        row['currency_id'] = currency;
        _addName(row, 'vendor', r['vendor_id'], 'vendor_name');
        _addName(row, 'expense_category', r['category_id'], 'category_name');
        row['total'] = assistantExpenseTotal(r).toString();
        row.removeWhere(_isBlank);
      case 'tasks':
        _addClient(row, r['client_id']);
        final project = r['project'];
        if (project is Map && project['name'] is String) {
          final name = _cleanLine(project['name'] as String);
          if (name.isNotEmpty) row['project_name'] = name;
        }
        _addName(row, 'task_status', r['status_id'], 'status');
        row['description'] = assistantCleanText(
          '${r['description'] ?? ''}',
          max: maxTaskLength,
        );
        final task = AssistantDocFacts.fromJson(r.cast<String, Object?>());
        row['time'] = assistantHours(task.workedBy(_now()));
        if (task.isRunning) row['running'] = true;
        if (task.invoiceId.isNotEmpty) row['billed'] = true;
        // Whom it is for, or, for nobody, who added it.
        final owner = task.assignedUserId.isEmpty
            ? task.userId
            : task.assignedUserId;
        if (userId.isNotEmpty && owner == userId) row['mine'] = true;
        row.removeWhere(_isBlank);
      case 'vendors' || 'projects':
        if (entity == 'projects') _addClient(row, r['client_id']);
        // A project is in no currency.
        if (entity == 'projects') row.remove('currency_id');
        row.removeWhere(_isBlank);
      case 'clients':
        final settings = r['settings'];
        final own = settings is Map ? '${settings['currency_id'] ?? ''}' : '';
        final id = r['id'];
        final info = id is String && id.isNotEmpty ? clientLookup(id) : null;
        final group = '${r['group_settings_id'] ?? ''}';
        final String? currency;
        if (own.isNotEmpty) {
          currency = own;
        } else if (info != null) {
          // This device's cascade: client → group → company.
          currency = _currencyOf(info);
        } else {
          // A client in a group this device hasn't resolved bills in the
          // group's currency, which only the group knows.
          currency = group.isEmpty ? companyCurrencyId : null;
        }
        if (currency != null && currency.isNotEmpty) {
          row['currency_id'] = _cleanLine(currency);
        }
    }
    return row;
  }

  /// When a recurring invoice makes its invoices. The day of the next only
  /// where there will be one: a paused or completed one keeps the day it would
  /// have been.
  static void _addSchedule(Map<String, Object?> row, Map<String, dynamic> r) {
    String? day(Object? value) => Date.tryParse('${value ?? ''}')?.toIso();
    final status = assistantRecurringStatus(
      r['status_id'],
      r['remaining_cycles'],
    );
    final left = int.tryParse('${r['remaining_cycles']}');
    // As `SendRecurring` bills the invoice it makes.
    final bills =
        r['auto_bill'] == 'always' ||
        (r['auto_bill'] != 'off' && assistantIsOn(r['auto_bill_enabled']));
    row.addAll({
      'status': status.name,
      'frequency': ?assistantFrequency(r['frequency_id']),
      if (status == RecurringInvoiceStatus.active)
        'next_send_date': ?day(r['next_send_date']),
      if (status == RecurringInvoiceStatus.draft)
        'first_send_date': ?day(r['next_send_date']),
      'last_sent_date': ?day(r['last_sent_date']),
      if (left != null) 'invoices_left': left < 0 ? 'no end' : left,
      'auto_bill': bills ? 'on' : 'off',
    });
  }

  /// Left out of a row that has many fields and few of them filled, so that a
  /// page of them fits.
  static bool _isBlank(String key, Object? value) =>
      value == null || value == '' || value == false || value == 0;

  void _addName(
    Map<String, Object?> row,
    String type,
    Object? id,
    String field,
  ) {
    if (id is! String || id.isEmpty) return;
    final name = _cleanLine(nameLookup?.call(type, id) ?? '');
    if (name.isNotEmpty) row[field] = name;
  }

  void _addClient(Map<String, Object?> row, Object? clientId) {
    if (clientId is! String || clientId.isEmpty) return;
    final info = clientLookup(clientId);
    if (info == null) return;
    row['client_name'] = _cleanLine(info.name);
    final currency = _currencyOf(info);
    if (currency != null && currency.isNotEmpty) {
      row['currency_id'] = _cleanLine(currency);
    }
  }

  /// A client's currency: its resolved one, the company's for a client with
  /// none, and none at all when the device could not resolve it (its group
  /// is not on this device) — so its rows are never totalled with another
  /// currency's.
  String? _currencyOf(AssistantClientInfo info) {
    if (info.currencyUnknown) return null;
    final own = info.currencyId;
    return own == null || own.isEmpty ? companyCurrencyId : own;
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
  /// row is a draft (a read filtered to drafts). Quotes of one status are all
  /// counted; a mix leaves out what is not on offer or agreed (drafts,
  /// rejected, cancelled, expired). Payments count only those
  /// that went through (completed, partially refunded, refunded): `status`
  /// filters the archive state, not whether a charge failed.
  ({Map<String, Map<String, String>>? totals, String? note})? _totals(
    String entity,
    List<Map<String, Object?>> rows,
  ) {
    final fields = switch (entity) {
      'invoices' => const ['amount', 'balance'],
      'quotes' => const ['amount'],
      'payments' => const ['net'],
      'clients' => const ['balance'],
      'expenses' => const ['total'],
      _ => const <String>[],
    };
    if (entity == 'recurring_invoices' && rows.length > 1) {
      return (
        totals: null,
        note:
            'No totals: each makes an invoice as often as its own frequency '
            'says. Do not total.',
      );
    }
    if (fields.isEmpty || rows.isEmpty) return null;
    String status(Map<String, Object?> r) => '${r['status_id'] ?? ''}';
    final allDrafts = rows.every((r) => status(r) == '1');
    final oneStatus = rows.every((r) => r['status'] == rows.first['status']);
    final counted = switch (entity) {
      'invoices' => [
        for (final r in rows)
          if (!const {'5', '6'}.contains(status(r)) &&
              (allDrafts || status(r) != '1'))
            r,
      ],
      'quotes' => [
        for (final r in rows)
          if (oneStatus ||
              const {'sent', 'approved', 'converted'}.contains(r['status']))
            r,
      ],
      'payments' => [
        for (final r in rows)
          if (const {'4', '5', '6'}.contains(status(r))) r,
      ],
      _ => rows,
    };
    final leftOut = rows.length - counted.length;
    final scope = switch (entity) {
      'payments' => 'completed payments only',
      'quotes' => 'sent, approved and converted quotes only',
      _ => 'sent, partial and paid invoices only',
    };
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
    var counted = 0;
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
      counted += _count(aging['outstanding_count']) ?? 0;
    }
    // The same invoices, whatever their currency. The server leaves out a
    // currency of none of its clients, or of none this user created.
    final all = switch (body['999']) {
      {'aging': {'outstanding_count': final Object? n}} => _count(n),
      _ => null,
    };
    final complete = all == null || all == counted;
    final note = [
      if (!complete)
        'Invoices in some currencies are left out: say these totals may be '
            'incomplete.',
      if (ownRecordsOnly?.call() ?? false)
        'Only the invoices this user created are counted: say so.',
    ].join(' ');
    return AssistantProjection._fit(
      ref: ref,
      entity: 'aging',
      rows: rows,
      total: rows.length,
      complete: complete,
      totals: null,
      answerMeta: {if (note.isNotEmpty) 'note': note},
    );
  }

  static int? _count(Object? value) => int.tryParse('$value');

  static Object? _data(Object? body) => body is Map ? body['data'] : null;
}

class AssistantClientInfo {
  const AssistantClientInfo({
    required this.name,
    this.currencyId,
    this.displayName,
    this.currencyUnknown = false,
  });

  /// The client's own name, which the model reads (never its display name,
  /// which can fall back to a contact's name or email).
  final String name;

  /// The client's currency as this device resolves it (client → group →
  /// company); null for the company's.
  final String? currencyId;

  /// The device could not resolve the currency (the client's group is not
  /// on it): the client's rows carry none, and are never totalled.
  final bool currencyUnknown;

  /// What this user's own screen calls the client (cards, receipts): the
  /// display name, for a client with no name of its own.
  final String? displayName;

  String get label => name.isNotEmpty ? name : (displayName ?? '');

  /// A client as this device knows it, its currency by the server's cascade
  /// (client → group → company): its own [currencyId], else its group's,
  /// else null for the company's. A client in a group this device does not
  /// hold ([groupOnDevice] false) has an unknown currency — never the
  /// company's, which would total its rows with another currency.
  factory AssistantClientInfo.resolve({
    required String name,
    String? displayName,
    required String currencyId,
    required String groupId,
    required bool groupOnDevice,
    String? groupCurrencyId,
  }) {
    final own = currencyId.isNotEmpty ? currencyId : null;
    final inGroup = own == null && groupId.isNotEmpty;
    final group = groupCurrencyId == null || groupCurrencyId.isEmpty
        ? null
        : groupCurrencyId;
    return AssistantClientInfo(
      name: name,
      displayName: displayName,
      currencyId: own ?? (inGroup ? group : null),
      currencyUnknown: inGroup && !groupOnDevice,
    );
  }
}

final int _pageSize = int.parse(kAssistantPageSize);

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
    this.answer,
    this.first = 1,
    this.list,
  });

  factory AssistantProjection._fit({
    required String ref,
    required String entity,
    required List<Map<String, Object?>> rows,
    required int total,
    required bool complete,
    required Map<String, Map<String, String>>? totals,
    String? totalsNote,
    AssistantAnswer? answer,
    Map<String, Object?> answerMeta = const {},
    int first = 1,
    AssistantLink? list,
  }) {
    var kept = rows;
    var truncated = false;
    while (true) {
      // The app draws an answer whole, however much of it the model read: it
      // is cut short for the model, never partial.
      final cut = answer != null && truncated;
      final isComplete = complete && (!truncated || cut);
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
                ? 'Truncated: ${kept.length} of $total shown. '
                      '${rows.length - kept.length} of this page are left out '
                      'and no other page has them: narrow the query, or say '
                      'some are missing.'
                : 'Partial: ${kept.length} of $total shown. Do not total.',
          ...answerMeta,
          if (cut)
            'note': [
              'You were given ${kept.length} of its $total rows.',
              if (answerMeta['shown_by_app'] == true) 'The app shows them all.',
              ?answerMeta['note'],
            ].join(' '),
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
          answer: answer,
          first: first,
          list: list,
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

  /// What the app draws for it, when it answered the call itself; [rows] are
  /// then only what the model read of it.
  final AssistantAnswer? answer;

  /// Which of [total] the first of [rows] is, from 1.
  final int first;

  /// The app's own list of all [total]; null where none shows just those.
  final AssistantLink? list;

  /// How many rows its next page has: 0 where there is none, and where some of
  /// this page's were left out, which the next would pass over.
  int get next => complete || truncated
      ? 0
      : (total - (first - 1) - rows.length).clamp(0, _pageSize);

  /// This, drawing [answer] instead: the model has read what it read.
  AssistantProjection showing(AssistantAnswer answer) => AssistantProjection._(
    ref: ref,
    entity: entity,
    rows: rows,
    total: total,
    complete: complete,
    totals: totals,
    truncated: truncated,
    modelJson: modelJson,
    totalsNote: totalsNote,
    answer: answer,
  );

  /// [totals] cover every row shown.
  bool get totalsCoverRows => totals != null && totalsNote == null;
}

/// What the model may read of each kind of answer, and what it is told about
/// how the app shows one. A field not listed here never reaches it.
typedef AssistantAnswerFields = ({
  Set<String> row,
  Set<String> meta,
  String note,
});

const Map<String, AssistantAnswerFields> kAssistantAnswerFields = {
  AssistantLinksAnswer.kKind: (
    row: {'title', 'where', 'needs_plan'},
    meta: {'note'},
    note:
        'The app shows these under your reply as links the user taps to go '
        'there. Say in a sentence where it is; never write a path or a URL, '
        'and never say you opened it.',
  ),
  AssistantReportAnswer.kKind: (
    row: {'group', 'total', 'previous_total'},
    meta: {
      ...{'report', 'showing', 'client', 'measure', 'unit', 'currency_id'},
      ...{'report_total', 'previous_report_total', 'rows_counted'},
      ...{'other_currencies', 'note'},
    },
    note:
        'The app shows this report under your reply: its chart, its largest '
        'groups, its total and a button for the full report. Say what stands '
        'out in a sentence or two. Use only the figures given: never add them '
        'up, work out a percentage or list the groups. Money figures are in '
        'currency_id.',
  ),
  AssistantCashflowAnswer.kKind: (
    row: {'period', 'amount', 'invoices'},
    meta: {
      ...{'currency_id', 'expected_total', 'until', 'note'},
      ...{'recurring_to_send', 'open_quotes', 'planned_expenses'},
    },
    note:
        'The app shows this under your reply: each period, the total and how '
        'it is worked out. Say what stands out in a sentence or two, as an '
        'estimate ("expected", never "will"). Use only the figures given: '
        'never add them up. Money figures are in currency_id.',
  ),
  AssistantPayersAnswer.kKind: (
    row: {
      ...{'client', 'client_id', 'average_days_to_pay'},
      ...{'paid_invoices', 'paid_after_due_date'},
    },
    meta: {'company_average_days', 'note'},
    note:
        'The app lists these under your reply. Say what stands out in a '
        'sentence, as what happened and how often; never call anyone a risk, '
        'unreliable or a bad payer, and never advise whether to trust or bill '
        'them. Average days run from an invoice\'s date to its first payment.',
  ),
  AssistantBreakdownAnswer.kKind: (
    row: {
      ...{'step', 'name', 'percent', 'amount'},
      ...{'quantity', 'price', 'discount'},
    },
    meta: {
      ...{'document', 'number', 'client', 'currency_id'},
      ...{'deposit_due_first', 'deposit_due_date', 'note'},
    },
    note:
        'The app shows these steps under your reply, each with its amount. '
        'Never list them or add them up: explain in a sentence or two only '
        'what is out of the ordinary (a tax already in the prices, a discount, '
        'a fee, an adjustment, a deposit), or that it is simply its items and '
        'tax. Give no tax advice.',
  ),
  AssistantFindingsAnswer.kKind: (
    row: {'section', 'finding', 'count', 'amounts'},
    meta: {'checks_passed', 'checks_not_proven', 'note'},
    note:
        'The app shows this checklist under your reply, each item with why it '
        'matters and a button to deal with it. Write one calm sentence: where '
        'to start, or that all is well. Never list the items, repeat their '
        'figures, give tax or legal advice, or sell a plan.',
  ),
  AssistantSettingsAnswer.kKind: (
    row: {'setting', 'value', 'where'},
    meta: {'note'},
    note:
        'The app shows each of these under your reply with its value and a '
        'link to change it. Answer what was asked in a sentence or two and '
        'never list them. They are the company\'s; a client or a group can '
        'have its own. A value of (hidden), or one only on the user\'s screen: '
        'never guess it.',
  ),
};

/// A field of an answer as the model may read it ([assistantScrubText]). One
/// value: the fields are listed by name, which says nothing of what a map or a
/// list inside one holds.
Object? _scrub(Object? value, int max) => switch (value) {
  null || num() || bool() => value,
  String() => assistantScrubText(value, max: max),
  _ => throw FormatException('Not one value: ${value.runtimeType}'),
};

/// Text the app wrote or read, as the model may read it: cleaned, at most
/// [max] characters, and hidden whole where it holds an email, a link or an
/// IBAN.
String assistantScrubText(String value, {required int max}) {
  // Read whole: a cut could leave half of what it holds.
  if (sensitiveValuesIn(value, strict: true).isNotEmpty) return '(hidden)';
  return assistantCleanText(value, max: max);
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
  // With its `status` in words and its `valid_until` (`_row`). Never its
  // `balance`, which is no money owed.
  'quotes': [
    'id',
    'number',
    'client_id',
    'date',
    'amount',
    'po_number',
    // The invoice it was converted to.
    'invoice_id',
    'archived_at',
    'is_deleted',
  ],
  // With its status and frequency in words, when the next or the first one
  // goes out, how many are left, and whether it bills a saved card (`_row`).
  'recurring_invoices': [
    'id',
    'number',
    'client_id',
    'amount',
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
    'archived_at',
  ],
  // Never a contact, a phone number or an address.
  'vendors': [
    'id',
    'name',
    'number',
    'currency_id',
    'archived_at',
    'is_deleted',
  ],
  // With its vendor's, category's and client's names, and its `total` with
  // taxes (`_row`). Never its notes, its reference or its documents.
  'expenses': [
    'id',
    'number',
    'date',
    'amount',
    'currency_id',
    'vendor_id',
    'category_id',
    'client_id',
    'project_id',
    // The invoice it was billed on.
    'invoice_id',
    'should_be_invoiced',
    'payment_date',
    'archived_at',
  ],
  'projects': ['id', 'name', 'number', 'client_id', 'due_date', 'archived_at'],
  // With its client's and project's names, its status in words, its time, and
  // whether it is running, billed and the user's own (`_row`). Never its time
  // log, whose notes may be private, nor whose it is.
  'tasks': [
    'id',
    'number',
    'client_id',
    'project_id',
    'rate',
    'due_date',
    'archived_at',
  ],
  'expense_categories': ['id', 'name'],
  'tax_rates': ['id', 'name', 'rate'],
  'payment_terms': ['id', 'name', 'num_days'],
};

const Map<String, String> _paymentStatuses = {
  '1': 'pending',
  '2': 'cancelled',
  '3': 'failed',
  '4': 'completed',
  '5': 'partially refunded',
  '6': 'refunded',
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

/// A projected field's value, cleaned: notes keep their line breaks and get
/// [AssistantResultProjector.maxNotesLength]; every other string is one line
/// of at most [AssistantResultProjector.maxLineLength].
Object? _cleanField(String field, Object? value) {
  if (value is! String) return value;
  return field == 'notes'
      ? assistantCleanText(
          value,
          multiline: true,
          max: AssistantResultProjector.maxNotesLength,
        )
      : _cleanLine(value);
}

String _cleanLine(String value) =>
    assistantCleanText(value, max: AssistantResultProjector.maxLineLength);

final RegExp _lineBreaks = RegExp(r'\r\n?|[\u0085\u2028\u2029]');
final RegExp _controlsExceptNewline = RegExp(
  r'[\x00-\x09\x0B-\x1F\x7F-\x84\x86-\x9F]',
);
final RegExp _horizontalRuns = RegExp('[ \t]+');
final RegExp _manyNewlines = RegExp('\n{3,}');
final RegExp _whitespaceRuns = RegExp(r'\s+');

/// What some names and emoji are spelled with: the joiners and U+FE0F.
const Set<String> _spelling = {'\u200C', '\u200D', '\uFE0F'};
final RegExp _emojiSelectors = RegExp(
  r'([\p{S}\p{P}0-9])?\uFE0F+',
  unicode: true,
);
final RegExp _joiners = RegExp(r'([\u200C\u200D])[\u200C\u200D]*');

/// [value] as the model may read it: no control characters (but a notes
/// field's line breaks), no bidi controls or invisible characters
/// ([kAssistantHiddenChars]), one line unless [multiline], and at most [max]
/// characters, a cut marked `…`.
String assistantCleanText(
  String value, {
  bool multiline = false,
  required int max,
}) {
  // Joiners (ZWNJ, ZWJ) and U+FE0F stay: Persian and Indic names and emoji
  // need them to spell right. The taint scan drops them all.
  var s = value.replaceAllMapped(
    kAssistantHiddenChars,
    (m) => _spelling.contains(m[0]) ? m[0]! : '',
  );
  s = s.replaceAll(_lineBreaks, '\n').replaceAll('\t', ' ');
  if (multiline) {
    s = s
        .replaceAll(_controlsExceptNewline, '')
        .replaceAll(_horizontalRuns, ' ')
        .replaceAll(_manyNewlines, '\n\n')
        .trim();
  } else {
    s = s
        .replaceAll('\n', ' ')
        .replaceAll(_controlsExceptNewline, '')
        .replaceAll(_whitespaceRuns, ' ')
        .trim();
  }
  // One at a time: a run of them could spell out text only the model reads.
  s = s
      .replaceAllMapped(
        _emojiSelectors,
        (m) => m[1] == null ? '' : '${m[1]}\uFE0F',
      )
      .replaceAllMapped(_joiners, (m) => m.start == 0 ? '' : m[1]!);
  final runes = s.runes;
  if (runes.length <= max) return s;
  return '${String.fromCharCodes(runes.take(max)).trimRight()}…';
}

Decimal _dec(Object? v) {
  if (v == null) return Decimal.zero;
  return Decimal.tryParse('$v') ?? Decimal.zero;
}
