// Pure computation — no database, no widgets: the work behind an invoice's
// totals, a report, a notes field, the payload a cold start parses, and the
// AI assistant's stream and tool results.
//
// docs/performance-tracking.md. Run through `dart tools/perf/main.dart run`.

import 'dart:convert';
import 'dart:io';
import 'dart:math' show min;

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/models/api/login_response_api_model.dart';
import 'package:admin/data/models/domain/search_result.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/services/assistant/assistant_turn_stream.dart';
import 'package:admin/domain/assistant/assistant_stream_assembler.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_transcript.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/domain/billing/totals_calculator.dart';
import 'package:admin/domain/expenses/receipt_parser.dart';
import 'package:admin/domain/reports/local_report_source.dart';
import 'package:admin/domain/reports/report_engine.dart';
import 'package:admin/domain/reports/task_items_source.dart';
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
  benchmark(
    'reports.task_items_build',
    title: 'Task Items — "this month" from 600 tasks of 15 time entries',
    setUp: () => expect(
      buildTaskItemsPreview(tasks: tasks, query: thisMonth).rows,
      isNotEmpty,
    ),
    run: () =>
        buildTaskItemsPreview(tasks: tasks, query: thisMonth).rows.length,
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

  // One model turn of the AI assistant as the server broadcasts it
  // (docs/ai-assistant.md § Streaming): socket frames of batched events,
  // each decoded as the Pusher client and the turn reader do, through the
  // stream assembler, then stored in the transcript and re-encoded for the
  // next request — everything between the socket and the tool call, minus
  // the widgets. (The id predates the socket: the turn was an SSE response.)
  final sseChunks = _assistantTurnFrames();
  benchmark(
    'compute.assistant_sse_parse',
    title:
        'AI assistant — one turn (300 text deltas, a thinking block and a '
        'tool call) decoded from its socket frames and assembled',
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

/// One assistant turn as the server broadcasts Anthropic's stream: a
/// thinking block, a 300-delta answer and a `find_invoices` call whose input
/// arrives in pieces, batched into `assistant.turn` messages of at most 8 KB
/// and wrapped in Pusher frames (the message JSON-encoded again as the
/// frame's `data`), the way the socket hands them over.
List<String> _assistantTurnFrames() {
  final out = <Map<String, Object?>>[];
  void event(Map<String, Object?> data) =>
      out.add({'event': data['type'], 'data': jsonEncode(data)});
  void delta(int index, Map<String, Object?> d) =>
      event({'type': 'content_block_delta', 'index': index, 'delta': d});

  event({
    'type': 'message_start',
    'message': {
      'id': 'msg_01XFDUDYJgAACzvnptvVoYEL',
      'type': 'message',
      'role': 'assistant',
      'model': 'claude-opus-5-5',
      'content': <Object?>[],
      'stop_reason': null,
      'stop_sequence': null,
      'usage': {
        'input_tokens': 4210,
        'cache_read_input_tokens': 3900,
        'output_tokens': 1,
      },
    },
  });
  event({
    'type': 'content_block_start',
    'index': 0,
    'content_block': {'type': 'thinking', 'thinking': '', 'signature': ''},
  });
  for (var i = 0; i < 40; i++) {
    delta(0, {
      'type': 'thinking_delta',
      'thinking': 'The user wants overdue invoices, step $i; ',
    });
  }
  delta(0, {
    'type': 'signature_delta',
    'signature': base64Encode(List.generate(256, (i) => (i * 37) % 256)),
  });
  event({'type': 'content_block_stop', 'index': 0});

  event({
    'type': 'content_block_start',
    'index': 1,
    'content_block': {'type': 'text', 'text': ''},
  });
  const words = [
    'Here ',
    'are ',
    'the ',
    'invoices ',
    'that ',
    'are ',
    'past ',
    'due — ',
    'the ',
    'oldest ',
    'first. ',
    'Pinecrest ',
    'Hotels ',
    'owes ',
    '€1.520,00 ',
    'across ',
    'three ',
    'of ',
    'them; ',
    'Lumen ',
    'GmbH ',
    'has ',
    'one ',
    'from ',
    'März. ',
    '\n\n- ',
    'Invoice ',
    '[[invoice:inv_1]] ',
    'is ',
    '[[money:1520.00|3]] ',
    'and ',
    'was ',
    'due ',
    '[[date:2026-10-25]]. ',
  ];
  for (var i = 0; i < 300; i++) {
    if (i % 50 == 0) event({'type': 'ping'});
    // Two tokens a delta, as the API sends them.
    delta(1, {
      'type': 'text_delta',
      'text': '${words[i % words.length]}${words[(i * 7 + 3) % words.length]}',
    });
  }
  event({'type': 'content_block_stop', 'index': 1});

  event({
    'type': 'content_block_start',
    'index': 2,
    'content_block': {
      'type': 'tool_use',
      'id': 'toolu_01A09q90qw90lq917835lq9',
      'name': 'find_invoices',
      'input': <String, Object?>{},
    },
  });
  final input = jsonEncode({
    'status': 'overdue',
    'sort': 'due_date_asc',
    'date_field': 'due_date',
    'search': 'Pinecrest Hotels',
  });
  for (var i = 0; i < input.length; i += 6) {
    delta(2, {
      'type': 'input_json_delta',
      'partial_json': input.substring(i, min(i + 6, input.length)),
    });
  }
  event({'type': 'content_block_stop', 'index': 2});
  event({
    'type': 'message_delta',
    'delta': {'stop_reason': 'tool_use', 'stop_sequence': null},
    'usage': {'output_tokens': 912},
  });
  event({'type': 'message_stop'});

  final frames = <String>[];
  var batch = <Map<String, Object?>>[];
  var size = 0;
  void flush({bool done = false}) {
    final message = {
      'turn_id': '6f1c2d4e-0b7a-4c39-9d2e-5a8b1f0c3e77',
      'seq': frames.length + 1,
      'events': batch,
      'done': done,
      if (done) ...{'status': 'completed', 'error_type': null},
    };
    frames.add(
      jsonEncode({
        'event': kAssistantTurnEvent,
        'channel': 'private-user-acc-u1',
        'data': jsonEncode(message),
      }),
    );
    batch = [];
    size = 0;
  }

  for (final e in out) {
    final length = jsonEncode(e).length;
    if (size + length > 7800 && batch.isNotEmpty) flush();
    batch.add(e);
    size += length;
  }
  flush(done: true);
  return frames;
}

/// What the app does with one turn's socket frames: decode each (the frame,
/// then its message), assemble (counting the text the UI is shown as it
/// streams), store the finished turn and encode the transcript for the next
/// request.
Future<({List<AssistantToolUse> toolUses, int textLength})>
_assembleAssistantTurn(List<String> frames) async {
  final assembler = AssistantStreamAssembler();
  var shown = 0;
  for (final frame in frames) {
    final data = (jsonDecode(frame) as Map)['data'] as String;
    final message = AssistantTurnMessage.fromJson(jsonDecode(data))!;
    for (final e in message.events) {
      if (assembler.add(e.event, e.data) case AssistantTextDelta(
        :final delta,
      )) {
        shown += delta.length;
      }
    }
  }
  final transcript = AssistantTranscript()
    ..addUserTurn(text: 'Which invoices are overdue, and by how much?');
  final turn = transcript.addAssistantTurn(
    assembler.blocks,
    stopReason: assembler.stopReason,
  );
  return (
    toolUses: turn.toolUses,
    textLength: shown + transcript.encodeMessages().length,
  );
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
