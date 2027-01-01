// Pure computation — no database, no widgets: the work behind an invoice's
// totals, a report, a notes field, the payload a cold start parses, and the
// AI assistant's stream and tool results.
//
// docs/performance-tracking.md. Run through `dart tools/perf/main.dart run`.

import 'package:decimal/decimal.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/models/api/login_response_api_model.dart';
import 'package:admin/data/models/domain/search_result.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/services/assistant/assistant_api.dart';
import 'package:admin/data/services/assistant/assistant_turn_stream.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_transcript.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/domain/billing/totals_calculator.dart';
import 'package:admin/domain/expenses/receipt_parser.dart';
import 'package:admin/domain/expenses/review_inbox.dart';
import 'package:admin/domain/reports/local_report_source.dart';
import 'package:admin/domain/reports/report_engine.dart';
import 'package:admin/domain/reports/task_items_source.dart';
import 'package:admin/domain/tasks/quick_entry.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';
import 'package:admin/domain/tasks/time_audit.dart';
import 'package:admin/domain/tasks/timeline_lane.dart';
import 'package:admin/domain/tasks/timesheet_drafts.dart';
import 'package:admin/ui/features/shell/widgets/search_palette_results.dart';
import 'package:admin/utils/legacy_html_markdown.dart';
import 'package:admin/utils/notes_html.dart';

import '../workloads.dart';
import '_perf.dart';

void main() {
  perfCalibration();

  final totals = totalsInputs();
  var next = 0;
  benchmark(
    'billing.invoice_totals',
    title: 'Invoice totals — one 50-line invoice with taxes and discounts',
    // The five inputs differ (inclusive / exclusive tax, amount / percent
    // discount), so a sample takes one of each.
    batch: totals.length,
    run: () => computeTotals(totals[next++ % totals.length], 2).total,
  );

  // The Week timeline's first draw (docs/timeline-lane.md): every active
  // task of a busy company, the seven days' blocks and their columns. A drag
  // redraws from the lane's memo, not from here.
  final laneTasks = taskItemsTasks();
  final weekEnd = Date(taskItemsNow.year, taskItemsNow.month, taskItemsNow.day);
  final week = [for (var i = 6; i >= 0; i--) weekEnd.addDays(-i)];
  benchmark(
    'tasks.week_lane_blocks',
    title:
        'Week timeline — 600 tasks, 9,000 entries, a week of blocks laid out',
    run: () {
      final near = tasksNearDays(laneTasks, week, now: taskItemsNow);
      var blocks = 0;
      for (final day in week) {
        blocks += layoutLane(
          laneBlocks(near, day, now: taskItemsNow),
          maxColumns: 2,
          minMinutes: 15,
        ).placed.length;
      }
      return blocks;
    },
  );

  // Quick entry reads the field on every keystroke (docs/quick-entry.md):
  // a long line against a large account's names.
  final qeClients = [
    for (var i = 0; i < 2000; i++)
      QuickEntryName(id: 'c$i', name: 'Client number $i Holdings'),
  ];
  final qeProjects = [
    for (var i = 0; i < 300; i++)
      QuickEntryName(id: 'p$i', name: 'Project $i', clientId: 'c$i'),
  ];
  final qeTasks = [
    for (var i = 0; i < 200; i++)
      QuickEntryName(id: 't$i', name: 'Task $i redesign', clientId: 'c$i'),
  ];
  final qeTime = parseQuickEntry(
    '2h acme homepage redesign review with the whole design team about the '
    'launch plan for next quarter',
    today: const Date(2026, 12, 16),
    dayFirst: false,
  );
  benchmark(
    'tasks.quick_entry_match',
    title:
        'Quick entry — 20 words against 2,000 clients, 300 projects, '
        '200 tasks',
    run: () => matchQuickEntry(
      qeTime,
      clients: qeClients,
      projects: qeProjects,
      tasks: qeTasks,
    ).leftover,
  );

  // The time audit reads every entry the device holds for the user each time
  // the Day view's panel or the issues list rebuilds (docs/time-audit.md).
  final auditTasks = timeAuditTasks();
  benchmark(
    'tasks.time_audit',
    title: 'Time audit — one user\'s 12,500 entries of 75,000, overlaps found',
    setUp: () => expect(
      auditTimeLogs(auditTasks, userId: 'u0', now: taskItemsNow).issues,
      isNotEmpty,
    ),
    run: () => auditTimeLogs(
      auditTasks,
      userId: 'u0',
      now: taskItemsNow,
    ).issues.length,
  );

  // One pass of automatic timesheets' drafts (docs/automatic-timesheets.md),
  // run again on every change to the day while the Day view shows it.
  final sheet = timesheetDayInputs();
  benchmark(
    'tasks.timesheet_drafts',
    title:
        'Automatic timesheets - a day of 200 records drafted against 5,000 '
        'clients, 2,000 projects and 1,500 tasks, 30 days of history',
    setUp: () => expect(_drafted(sheet), greaterThan(20)),
    run: () => _drafted(sheet),
  );

  // The expense review inbox's matcher (docs/expense-review-inbox.md § The
  // matcher): every card for 5,000 expenses and 2,000 transactions in one
  // 60-day window. The controller reruns it on each change it watches.
  final inbox = reviewInboxInputs();
  benchmark(
    'expenses.review_inbox_match',
    title:
        'Review inbox — cards for 5,000 expenses and 2,000 transactions, '
        'pairs found',
    setUp: () => expect(
      reviewCards(inbox).where((c) => c.kind == ReviewCardKind.pair),
      isNotEmpty,
    ),
    run: () => reviewCards(inbox).length,
  );

  final preview = reportPreview();
  benchmark(
    'reports.group_and_sort',
    title: 'Report engine — 5,000 rows grouped by client, sorted by amount',
    batch: 2,
    run: () => const ReportEngine()
        .compute(
          preview: preview,
          ui: const ReportUiState(
            group: 'client.name',
            sortField: 'invoice.amount',
            sortAscending: false,
          ),
          exchangeRates: const {},
          companyCurrencyId: '1',
        )
        .totalRowCount,
  );

  // Task Items is built on the device from every task the company holds:
  // each entry of each task tested against the range, the survivors sorted.
  final tasks = taskItemsTasks();
  final thisMonth = ReportQuery(
    companyId: 'co',
    now: taskItemsNow,
    label: (key) => key,
    start: Date(2026, 10, 1),
    end: Date(2026, 10, 31),
  );
  final priced = TaskItemNames(rateOf: (_) => Decimal.fromInt(95));
  benchmark(
    'reports.task_items_build',
    title: 'Task Items — "this month" from 600 tasks of 15 time entries',
    setUp: () => expect(
      buildTaskItemsPreview(tasks: tasks, query: thisMonth).rows,
      isNotEmpty,
    ),
    run: () => buildTaskItemsPreview(
      tasks: tasks,
      query: thisMonth,
      names: priced,
    ).rows.length,
  );

  final html = legacyHtml();
  benchmark(
    'rich_text.legacy_html_to_markdown',
    title: 'Notes field — 40 KB of legacy HTML folded to markdown',
    batch: 5,
    run: () => markdownFromLegacyHtml(html).length,
  );
  benchmark(
    'rich_text.notes_plain_text',
    title: 'Notes field — 40 KB of HTML rendered as plain text',
    batch: 5,
    run: () => plainTextFromHtml(html).length,
  );

  // A cold start's `/refresh?first_load=true`: two companies, every
  // browsable array populated. `fromFullSnapshot` drops those arrays before
  // typing anything, so nearly all of this is `jsonDecode` — SDK work the
  // calibration scales away. What it guards is the app's half: if the full
  // snapshot ever types its 4,200 browsable rows again (the cost
  // docs/startup-responsiveness.md removed), this jumps.
  final snapshotText = jsonEncode(_snapshot(rowsPerKey: 150));
  benchmark(
    'startup.snapshot_load',
    title:
        'Cold start — decode the full /refresh snapshot '
        '(${(snapshotText.length / 1024 / 1024).toStringAsFixed(1)} MB) and type '
        'what it keeps',
    setUp: () {
      final parsed = LoginResponseApi.fromFullSnapshot(
        jsonDecode(snapshotText) as Map<String, dynamic>,
      );
      expect(parsed.data, hasLength(2));
      expect(parsed.data.first.company.taskStatuses, hasLength(4));
    },
    samples: 9,
    run: () => LoginResponseApi.fromFullSnapshot(
      jsonDecode(snapshotText) as Map<String, dynamic>,
    ).data.length,
  );

  // A delta `/refresh` after the app was closed for a day: every browsable
  // array carries changed rows, and all of them are typed.
  late Map<String, dynamic> delta;
  benchmark(
    'sync.refresh_delta_parse',
    title: 'Delta /refresh — typing 50 changed rows of each of 14 entities',
    setUp: () {
      delta =
          jsonDecode(jsonEncode(_snapshot(rowsPerKey: 50, companies: 1)))
              as Map<String, dynamic>;
      final company = LoginResponseApi.fromJson(delta).data.single.company;
      expect(company.invoices, hasLength(50));
      expect(company.invoices.first.lineItems, hasLength(8));
      expect(company.clients.first.contacts, hasLength(2));
      expect(company.bankTransactions, hasLength(50));
    },
    batch: 2,
    run: () => LoginResponseApi.fromJson(delta).data.length,
  );

  // A receipt read waits on this after the engine: the slowest real-world
  // shape — a German supermarket bon, rows rebuilt from Vision's fragments.
  late List<OcrFragment> receipt;
  const receiptContext = ReceiptParseContext(
    today: Date(2026, 10, 25),
    dateOrder: DateOrder.dmy,
  );
  benchmark(
    'expenses.receipt_parse',
    title: 'Receipt OCR — rows rebuilt and parsed from one engine read',
    setUp: () {
      final fixture =
          jsonDecode(
                File(
                  'test/fixtures/receipts/vision/de_supermarket.json',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>;
      receipt = [
        for (final f in fixture['fragments'] as List) ?OcrFragment.fromMap(f),
      ];
      expect(
        parseReceiptText(receipt, receiptContext).total?.value.toString(),
        '23.47',
      );
    },
    batch: 20,
    run: () => parseReceiptText(receipt, receiptContext).taxes.length,
  );

  // The search palette on a server without Elasticsearch: the answer
  // ignores the query and carries the whole company up to its caps, so the
  // palette keeps it and re-ranks all of it on every keystroke
  // (docs/search-palette.md). The rows' parse and fold are cached on first
  // use (setUp), as they are after the first keystroke in the app.
  late List<SearchResult> answer;
  benchmark(
    'search.palette_rank_fallback',
    title:
        'Search palette — one keystroke re-ranking the largest fallback '
        'answer (1,000 clients, 2,000 contacts, 3,000 invoices, 3,000 projects)',
    setUp: () {
      answer = _fallbackSearchAnswer();
      expect(answerIgnoresQuery(answer, 'acme 12'), isTrue);
      final r = buildPaletteResults(
        query: 'acme 12',
        hits: answer,
        serverFiltered: false,
        cappedScopes: fallbackCappedScopes(answer),
      );
      expect(r.total, greaterThan(0));
    },
    samples: 9,
    run: () => buildPaletteResults(
      query: 'acme 12',
      hits: answer,
      serverFiltered: false,
    ).total,
  );

  // The first keystroke's answer from the same fallback: every hit parsed
  // and folded for the first time (a fresh answer each sample, as a new
  // search response is), then ranked and grouped.
  benchmark(
    'search.palette_first_answer',
    title:
        'Search palette — the first answer to a search: the largest fallback '
        'answer parsed, folded, ranked and grouped (9,000 hits)',
    samples: 9,
    run: () => buildPaletteResults(
      query: 'acme 12',
      hits: _fallbackSearchAnswer(),
      serverFiltered: false,
    ).total,
  );

  // One reply of the AI assistant as the server delivers it
  // (docs/ai-assistant.md § Streaming): socket frames of its text, each
  // decoded as the Pusher client and the reply reader do, then the fetch of
  // the whole reply — everything between the socket and the tool call, minus
  // the widgets. (The id predates the socket: the reply was an SSE response.)
  final sseChunks = _assistantTurnFrames();
  benchmark(
    'compute.assistant_sse_parse',
    title:
        'AI assistant — one reply (300 parts of its text and a tool call) '
        'decoded from its socket frames and read',
    setUp: () async {
      final turn = await _assembleAssistantTurn(sseChunks);
      expect(turn.toolUses, hasLength(1));
      expect(turn.toolUses.single.name, 'find_invoices');
      expect((turn.toolUses.single.input as Map)['status'], 'overdue');
      expect(turn.textLength, greaterThan(2000));
    },
    batch: 5,
    run: () async => (await _assembleAssistantTurn(sseChunks)).textLength,
  );

  // A `find_invoices` answer: the server's 25-row page of full invoices
  // (invitations with portal links, line items, documents), cut to the
  // allowlist, named from the client cache, and — 25 rows being more than
  // 8 KB — dropped from the end until it fits.
  late Object? invoicesIndex;
  late AssistantResultProjector projector;
  const findInvoices = McpCall(tool: 'invoices', operation: 'index');
  benchmark(
    'compute.assistant_project_index',
    title:
        'AI assistant — a 25-row invoices.index result projected for the '
        'model, through the 8 KB cap',
    setUp: () {
      invoicesIndex = jsonDecode(jsonEncode(_assistantInvoicesIndex()));
      projector = _assistantProjector();
      final p = projector.project(findInvoices, invoicesIndex);
      expect(p.truncated, isTrue, reason: 'the 8 KB cap path must run');
      expect(p.rows.length, inInclusiveRange(10, 24));
      expect(
        utf8.encode(p.modelJson).length,
        lessThanOrEqualTo(AssistantResultProjector.maxBytes),
      );
      expect(p.modelJson, isNot(contains('invitations')));
      expect(p.rows.first['client_name'], isNotNull);
    },
    batch: 10,
    run: () => projector.project(findInvoices, invoicesIndex).rows.length,
  );

  late Map<String, dynamic> page;
  benchmark(
    'sync.invoice_page_parse',
    title: 'List page — typing one page of 50 invoices (8 lines each)',
    setUp: () {
      page =
          jsonDecode(
                jsonEncode({
                  'data': [for (var i = 0; i < 50; i++) invoiceJson(i)],
                }),
              )
              as Map<String, dynamic>;
      final parsed = InvoiceListApi.fromJson(page).data;
      expect(parsed, hasLength(50));
      expect(parsed.last.lineItems, hasLength(8));
    },
    batch: 10,
    run: () => InvoiceListApi.fromJson(page).data.length,
  );
}

/// The `/login` / `/refresh` envelope: [companies] companies, each carrying
/// [rowsPerKey] rows of every browsable entity. Invoices and clients are
/// realistic; the other twelve are every field their DTO has, at its default
/// (a row parsed from a stub and re-encoded), which is what the per-field
/// parse cost depends on.
Map<String, dynamic> _snapshot({required int rowsPerKey, int companies = 2}) {
  final stubs = _fullRows();
  return {
    'data': [
      for (var c = 0; c < companies; c++)
        {
          'company': {
            'id': 'co_$c',
            'name': 'Company $c',
            'settings': {'currency_id': '1', 'name': 'Company $c'},
            'task_statuses': [
              for (final name in ['Backlog', 'Ready', 'In progress', 'Done'])
                {'id': 'ts_${c}_$name', 'name': name},
            ],
            'tax_rates': [
              {'id': 'tr_$c', 'name': 'VAT', 'rate': 20},
            ],
            for (final key in kBrowsableDeltaJsonKeys)
              key: [
                for (var i = 0; i < rowsPerKey; i++)
                  switch (key) {
                    'invoices' => invoiceJson(i),
                    'clients' => clientJson(i),
                    _ => {...stubs[key]!, 'id': '${key}_${c}_$i'},
                  },
              ],
          },
          'token': {'token': 'tok_$c', 'name': 'web'},
          'account': {'id': 'acc_1', 'plan': 'pro'},
          'user': {
            'id': 'u_1',
            'first_name': 'Pat',
            'last_name': 'Admin',
            'email': 'pat@example.com',
          },
        },
    ],
    'static': {
      'currencies': [
        for (var i = 1; i <= 160; i++)
          {
            'id': '$i',
            'name': 'Currency $i',
            'code': 'C$i',
            'symbol': r'$',
            'precision': 2,
            'thousand_separator': ',',
            'decimal_separator': '.',
            'exchange_rate': 1,
          },
      ],
    },
  };
}

/// Every browsable DTO with all of its fields: a one-field stub parsed and
/// re-encoded (the trick `login_response_full_snapshot_test` uses).
Map<String, Map<String, dynamic>> _fullRows() {
  final parsed = LoginResponseApi.fromJson({
    'data': [
      {
        'company': {
          'id': 'stub',
          for (final key in kBrowsableDeltaJsonKeys)
            key: [
              {'id': 'row', 'updated_at': 1},
            ],
        },
        'token': {'token': 't', 'name': 't'},
        'account': {'id': 'a'},
      },
    ],
  });
  final encoded = jsonDecode(jsonEncode(parsed.toJson())) as Map;
  final company = ((encoded['data'] as List).single as Map)['company'] as Map;
  return {
    for (final key in kBrowsableDeltaJsonKeys)
      key: Map<String, dynamic>.from((company[key] as List).single as Map),
  };
}

/// `POST /api/v1/search` as a server without Elasticsearch answers it at its
/// limits (`SearchController::clientMap` / `invoiceMap` / `projectMap`).
List<SearchResult> _fallbackSearchAnswer() {
  const names = ['Acme', 'Globex', 'Initech', 'Umbrella', 'Stark', 'Wayne'];
  String client(int i) => '${names[i % names.length]} Holdings $i';
  return [
    for (var i = 0; i < 1000; i++)
      SearchResult(
        group: 'clients',
        name: client(i),
        id: 'c$i',
        path: '/clients/c$i',
      ),
    for (var i = 0; i < 2000; i++)
      SearchResult(
        group: 'client_contacts',
        name: 'Contact $i <contact$i@example.test>',
        id: 'c${i ~/ 2}',
        path: '/clients/c${i ~/ 2}',
      ),
    for (var i = 0; i < 3000; i++)
      SearchResult(
        group: 'invoices',
        name: '${client(i % 1000)} - ${i.toString().padLeft(4, '0')}',
        id: 'i$i',
        path: '/invoices/i$i/edit',
      ),
    for (var i = 0; i < 3000; i++)
      SearchResult(
        group: 'projects',
        name: 'Project $i - ${i.toString().padLeft(4, '0')}',
        id: 'p$i',
        path: '/projects/p$i',
      ),
  ];
}

/// One assistant reply as the server delivers it: 300 `assistant.turn` parts
/// of its text, each wrapped in a Pusher frame (the part JSON-encoded again as
/// the frame's `data`), the way the socket hands them over; then what the
/// fetch answers, with the `find_invoices` call it ends in.
List<String> _assistantTurnFrames() {
  String frame(Map<String, Object?> part) => jsonEncode({
    'event': kAssistantTurnEvent,
    'channel': 'private-user-acc-u1',
    'data': jsonEncode({'message_id': 'VolejRejNm', ...part}),
  });
  final text = StringBuffer();
  final frames = <String>[];
  for (var i = 0; i < 300; i++) {
    final part = i % 7 == 0
        ? ' [[invoice:${_hashId(1000 + i)}]] for €1,2$i.00,'
        : ' is $i days late';
    frames.add(
      frame({'offset': '$text'.runes.length, 'text': part, 'done': false}),
    );
    text.write(part);
  }
  frames.add(
    frame({
      'offset': '$text'.runes.length,
      'text': '',
      'done': true,
      'status': 'done',
    }),
  );
  return [
    ...frames,
    jsonEncode({
      'status': 'done',
      'stop_reason': 'tool_use',
      'error_type': null,
      'retry_after': null,
      'text': '$text',
      'tool_calls': [
        {
          'id': 'toolu_01A09q90qw90lq917835lq9',
          'name': 'find_invoices',
          'input': {'status': 'overdue', 'sort': 'due_date'},
        },
      ],
    }),
  ];
}

/// What the app does with one reply: decode each frame (then its part), hand
/// on the text it adds, and read the whole reply once it ended.
Future<({List<AssistantToolUse> toolUses, int textLength})>
_assembleAssistantTurn(List<String> frames) async {
  final socket = StreamController<AssistantReplyPart>(sync: true);
  final stream = AssistantTurnStream(
    messageId: 'VolejRejNm',
    fetch: () async => AssistantReplyState.fromJson(jsonDecode(frames.last))!,
    stop: () async {},
    inbox: AssistantTurnInbox(socket.stream),
    socketLive: true,
  );
  var shown = 0;
  final read = stream.text.forEach((text) => shown += text.length);
  for (final frame in frames.take(frames.length - 1)) {
    final data = (jsonDecode(frame) as Map)['data'] as String;
    socket.add(AssistantReplyPart.fromJson(jsonDecode(data))!);
  }
  await read;
  return (toolUses: (await stream.reply).toolUses, textLength: shown);
}

/// `GET /api/v1/invoices?per_page=25` as the server returns it to MCP: full
/// invoices, each with its invitation, eight lines, two documents and the
/// fields the projector drops.
Map<String, dynamic> _assistantInvoicesIndex() => {
  'data': [
    for (var i = 0; i < 25; i++)
      {
        ...invoiceJson(i, clients: 12),
        // The server's ids are ten-character hashids.
        'id': _hashId(1000 + i),
        'client_id': _hashId(i % 12),
        'po_number': i.isEven
            ? 'PO-2026-${(i * 37).toString().padLeft(4, '0')}'
            : '',
        'user_id': _hashId(9000),
        'assigned_user_id': '',
        'vendor_id': '',
        'project_id': '',
        'design_id': 'Wpmbk5ezJn',
        'recurring_id': '',
        'partial': 0,
        'partial_due_date': '',
        'last_sent_date': '2026-10-10',
        'next_send_date': '',
        'reminder1_sent': '',
        'reminder_last_sent': '',
        'exchange_rate': 1,
        'is_amount_discount': false,
        'custom_surcharge1': 0,
        'custom_surcharge2': 0,
        'tax_info': <String, Object?>{},
        'e_invoice': <String, Object?>{},
        'documents': [
          for (var d = 0; d < 2; d++)
            {
              'id': 'doc_${i}_$d',
              'name': 'timesheet-$i-$d.pdf',
              'url': 'https://files.example.com/documents/doc_${i}_$d.pdf',
              'hash': 'h${i}abcdef0123456789$d',
              'type': 'pdf',
              'size': 48211 + i * 13,
              'is_public': true,
              'created_at': 1700000000 + i,
            },
        ],
      },
  ],
  'meta': {
    'pagination': {
      'total': 25,
      'count': 25,
      'per_page': 25,
      'current_page': 1,
      'total_pages': 1,
    },
  },
};

/// The loop's projector over a client cache that holds every client the page
/// names; some bill in their own currency.
AssistantResultProjector _assistantProjector() {
  const names = [
    'Pinecrest Hotels & Resorts Ltd',
    'Lumen Lichtplanung GmbH',
    'Northwind Traders Pty',
    'Café Société SARL',
  ];
  final cache = {
    for (var n = 0; n < 12; n++)
      _hashId(n): AssistantClientInfo(
        name: '${names[n % names.length]} $n',
        currencyId: n % 3 == 0 ? '3' : null,
      ),
  };
  return AssistantResultProjector(
    clientLookup: (id) => cache[id],
    companyCurrencyId: '1',
  );
}

/// A stable ten-character id, the shape of the server's hashids.
String _hashId(int n) {
  const alphabet =
      'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
  var x = n * 2654435761 + 97;
  return String.fromCharCodes([
    for (var i = 0; i < 10; i++)
      alphabet.codeUnitAt((x = (x * 1103515245 + 12345) & 0x7fffffff) % 62),
  ]);
}

int _drafted(
  ({
    Date day,
    DateTime now,
    List<ActivityRecord> activity,
    List<ActivityRecord> history,
    List<Task> tasks,
    List<TimesheetProject> projects,
    List<TimesheetClient> clients,
  })
  s,
) => draftTimesheet(
  day: s.day,
  now: s.now,
  companyId: 'co',
  activity: s.activity,
  history: s.history,
  tasks: s.tasks,
  projects: s.projects,
  clients: s.clients,
).drafts.length;
