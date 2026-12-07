import 'dart:async';
import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/hours_format_controller.dart';
import 'package:admin/app/nav_history_controller.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/report_payload.dart';
import 'package:admin/data/models/domain/report_preview.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/repositories/client_repository.dart';
import 'package:admin/data/repositories/company_repository.dart';
import 'package:admin/data/repositories/reports_repository.dart';
import 'package:admin/data/repositories/statics_repository.dart';
import 'package:admin/data/services/reports_api.dart';
import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_device_tools.dart';
import 'package:admin/domain/assistant/assistant_links_answer.dart';
import 'package:admin/domain/assistant/assistant_report_answer.dart';
import 'package:admin/domain/assistant/assistant_reports.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/domain/plan_gate.dart';
import 'package:admin/ui/core/charts/bar_list.dart';
import 'package:admin/ui/features/assistant/answers/assistant_answer_view.dart';
import 'package:admin/ui/features/assistant/answers/report_answer.dart';
import 'package:admin/ui/features/assistant/tools/report_tool.dart';
import 'package:admin/ui/features/dashboard/widgets/delta_chip.dart';
import 'package:admin/ui/features/reports/state/report_handoff_controller.dart';
import 'package:admin/ui/features/reports/widgets/charts/report_series_plot.dart';
import 'package:admin/utils/formatting.dart';

import '../../../_localization_helper.dart';
import '../reports/_report_screen_harness.dart';

const _allModules = 0xFFFFFF;

/// Answers a run with [preview], or with [error], or never.
class _Repo implements ReportsRepository {
  _Repo(this.preview);
  ReportPreview preview;
  ReportError? error;
  bool hangs = false;
  VoidCallback? onPoll;

  /// How many runs to answer before it hangs.
  int answersFirst = 0;
  ReportPreview? earlier;
  final payloads = <ReportPayload>[];
  final companies = <String?>[];
  ReportPollingCancellation? isCancelled;

  @override
  dynamic noSuchMethod(Invocation i) {
    if (i.memberName != #runPreview) {
      throw UnimplementedError('${i.memberName}');
    }
    final payload = i.namedArguments[#payload] as ReportPayload;
    payloads.add(payload);
    companies.add(i.namedArguments[#companyId] as String?);
    isCancelled = i.namedArguments[#isCancelled] as ReportPollingCancellation?;
    if (hangs && payloads.length > answersFirst) {
      onPoll?.call();
      return Completer<ReportPreview>().future;
    }
    if (error case final e?) return Future<ReportPreview>.error(e);
    return Future.value(
      payloads.length > 1 && earlier != null ? earlier! : preview,
    );
  }
}

class _Auth implements AuthRepository {
  @override
  final ValueNotifier<AuthSession?> session = ValueNotifier(null);
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}

class _Client implements Client {
  _Client(this.displayName);
  @override
  final String displayName;
  // One with no name of its own goes by its contact's.
  @override
  String get name => displayName == 'Jane Doe' ? '' : displayName;
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}

class _Clients implements ClientRepository {
  final held = <String, String>{};
  final fetched = <String>[];
  @override
  Future<List<Client>> getByIds({
    required String companyId,
    required Iterable<String> ids,
  }) async => [
    for (final id in ids)
      if (held[id] case final name?) _Client(name),
  ];
  @override
  Future<void> refreshByIds({
    required String companyId,
    required Iterable<String> ids,
  }) async {
    fetched.addAll(ids);
    await fetches?.future;
    if (ids.contains('remote1')) held['remote1'] = 'Remote Co';
  }

  /// Holds the fetch up.
  Completer<void>? fetches;

  /// The names clients have of their own.
  Set<String> names = {};
  @override
  Future<Set<String>> namesAmong({
    required String companyId,
    required Set<String> names,
  }) async => names.intersection(this.names);

  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}

class _Company implements CompanyRepository {
  @override
  dynamic noSuchMethod(Invocation i) => i.memberName == #get
      ? Future<Null>.value()
      : throw UnimplementedError('${i.memberName}');
}

class _NoStatics implements StaticsRepository {
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}

class _Services implements Services {
  _Services(this.reports, this.statics);
  @override
  final _Repo reports;
  @override
  final StaticsRepository statics;
  @override
  final _Auth auth = _Auth();
  @override
  final _Clients clients = _Clients();
  @override
  final CompanyRepository company = _Company();
  @override
  final FakeSavedViews savedViews = FakeSavedViews();
  @override
  final HoursFormatController hoursFormat = HoursFormatController(
    prefs: DevicePrefsStore(null),
  );
  @override
  Future<Formatter> formatterFor(String companyId) async =>
      reportTestFormatter();
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}

AuthSession _session({
  bool admin = true,
  String permissions = '',
  String plan = 'pro',
  int modules = _allModules,
}) => AuthSession(
  baseUrl: 'https://example.com',
  isHosted: true,
  accountId: 'acc',
  userId: 'u1',
  currentCompanyId: 'co1',
  plan: plan,
  planExpires: '2099-01-01',
  companies: [
    AuthCompany(
      id: 'co1',
      name: 'Co',
      displayName: 'Co',
      permissions: permissions,
      isAdmin: admin,
      isOwner: false,
      enabledModules: modules,
    ),
  ],
);

ReportPreview _payments() => ReportPreview(
  columns: [
    reportTestColumn('client.name', 'Client'),
    reportTestColumn('payment.date', 'Date'),
    reportTestColumn('payment.amount', 'Amount'),
    reportTestColumn('payment.refunded', 'Refunded'),
  ],
  rows: [
    ReportRow(
      cells: [
        const ReportStringCell(value: 'Acme', displayValue: 'Acme'),
        const ReportDateCell(value: Date(2026, 3, 1)),
        ReportNumberCell(value: Decimal.fromInt(100), isMoney: true),
        ReportNumberCell(value: Decimal.fromInt(40), isMoney: true),
      ],
    ),
  ],
);

/// Items sold: (product, quantity, currency).
ReportPreview _items(List<(String, int, String)> sold, {int month = 3}) =>
    ReportPreview(
      columns: [
        reportTestColumn('client.name', 'Client'),
        reportTestColumn('invoice.date', 'Date'),
        reportTestColumn('item.product_key', 'Product'),
        reportTestColumn('item.quantity', 'Quantity'),
        reportTestColumn('item.line_total', 'Line Total'),
        reportTestColumn('client.currency_id', 'Currency'),
      ],
      rows: [
        for (final (product, quantity, currency) in sold)
          ReportRow(
            cells: [
              const ReportStringCell(value: 'Acme', displayValue: 'Acme'),
              ReportDateCell(value: Date(2026, month, 1)),
              ReportStringCell(value: product, displayValue: product),
              ReportNumberCell(value: Decimal.fromInt(quantity)),
              ReportNumberCell(
                value: Decimal.fromInt(quantity * 10),
                isMoney: true,
              ),
              ReportStringCell(value: currency, displayValue: currency),
            ],
          ),
      ],
    );

void main() {
  setUpAll(loadReportTestFonts);
  final l10n = bundledLocalization();

  /// A report tool over [preview], and how to ask it.
  Future<
    ({
      _Services services,
      Future<AssistantDeviceOutcome> Function(
        Map<String, Object?> input, {
        bool stopsOncePolled,
      })
      ask,
    })
  >
  tool(
    WidgetTester tester, {
    ReportPreview? preview,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final statics = StaticsRepository(db: db, service: NullStaticsService());
    await tester.runAsync(
      () => statics.applyStatic({
        'currencies': [
          for (final c in reportTestFormatter().currencies.values)
            {
              'id': c.id,
              'name': c.name,
              'code': c.code,
              'precision': 2,
              'thousand_separator': c.thousandSeparator,
              'decimal_separator': c.decimalSeparator,
            },
        ],
      }),
    );
    final services = _Services(
      _Repo(preview ?? invoiceReportFixture()),
      statics,
    );
    services.auth.session.value = _session();
    final root = GlobalKey();
    await tester.pumpWidget(
      Provider<Services>.value(
        value: services,
        child: MaterialApp(
          localizationsDelegates: kTestLocalizationsDelegates,
          home: SizedBox(key: root),
        ),
      ),
    );
    final handler = assistantReportTools(
      () => root.currentContext,
      timeout: timeout,
    )['build_report']!;
    return (
      services: services,
      ask: (Map<String, Object?> input, {bool stopsOncePolled = false}) async {
        final call = mapAssistantDeviceCall(
          'build_report',
          input,
          phase: AssistantPhase.readOnly,
        );
        return (await tester.runAsync(() {
          // Made here, in the zone whose microtasks run.
          final polled = Completer<void>();
          services.reports.onPoll = polled.complete;
          return handler(
            'co1',
            call,
            stopped: stopsOncePolled ? polled.future : Completer<void>().future,
          );
        }))!;
      },
    );
  }

  AssistantReportAnswer reportOf(AssistantDeviceOutcome outcome) =>
      (outcome as AssistantDeviceAnswered).answer as AssistantReportAnswer;
  AssistantLinksAnswer linksOf(AssistantDeviceOutcome outcome) =>
      (outcome as AssistantDeviceAnswered).answer as AssistantLinksAnswer;
  Map<String, dynamic> modelReads(AssistantAnswer answer) =>
      jsonDecode(
            AssistantResultProjector(
              clientLookup: (_) => null,
            ).projectAnswer(answer).modelJson,
          )
          as Map<String, dynamic>;

  Decimal sum(Iterable<Decimal> values) =>
      values.fold(Decimal.zero, (a, b) => a + b);

  /// The fixture's own column, added up by hand: what the engine must say.
  Decimal expected(ReportPreview preview, int column, {String? client}) => sum([
    for (final row in preview.rows)
      if (client == null || row.cells.first.displayValue == client)
        (row.cells[column] as ReportNumberCell).value!,
  ]);

  group('a report', () {
    testWidgets('revenue by client this year: the engine\'s figures, what was '
        'billed, and no email', (tester) async {
      final preview = invoiceReportFixture();
      final t = await tool(tester, preview: preview);
      final answer = reportOf(
        await t.ask({
          'report': 'invoice',
          'group_by': 'client',
          'range': 'this_year',
        }),
      );
      expect(answer.title, 'Invoices');
      expect(answer.subtitle, 'Amount by Client · This Year · Paid, Unpaid');
      expect(answer.overTime, isFalse);
      expect(answer.total, expected(preview, 5));
      expect(answer.currencyId, '1');
      expect(answer.rowCount, 214);
      // The largest first, the rest of them as one line; nothing is lost.
      expect(answer.lines, hasLength(11));
      expect(answer.lines.last.isOther, isTrue);
      expect(sum([for (final l in answer.lines) l.value]), answer.total);
      expect(
        answer.lines.first.value,
        expected(preview, 5, client: answer.lines.first.label),
      );
      for (var i = 1; i < 10; i++) {
        expect(
          answer.lines[i].value,
          lessThanOrEqualTo(answer.lines[i - 1].value),
        );
      }

      final sent = t.services.reports.payloads.single;
      expect(sent.datePreset, ReportDatePreset.thisYear);
      expect(sent.status, 'paid,unpaid');
      expect(sent.sendEmail, isFalse);
      expect(sent.toJson(reportIdentifier: 'invoice')['send_email'], isFalse);
      // Kept, so that the full report has it at once.
      expect(t.services.reports.companies, ['co1']);
    });

    testWidgets('by month: every period in order, short on the axis', (
      tester,
    ) async {
      final preview = invoiceReportFixture();
      final t = await tool(tester, preview: preview);
      final answer = reportOf(
        await t.ask({
          'report': 'invoice',
          'group_by': 'month',
          'measure': 'balance',
          'date_from': '2026-01-01',
          'date_to': '2026-12-31',
        }),
      );
      expect(answer.overTime, isTrue);
      expect(answer.lines.first.label, 'January 2026');
      expect(answer.lines.first.axisLabel, 'Jan 2026');
      expect(answer.lines[1].axisLabel, 'Feb');
      expect(answer.measure, 'Balance');
      expect(answer.subtitle, startsWith('Balance by Month · '));
      expect(answer.total, expected(preview, 6));
      // Money still owed is no good news.
      expect(answer.lowerIsBetter, isTrue);
      final sent = t.services.reports.payloads.single;
      expect(sent.startDate, const Date(2026, 1, 1));
      expect(sent.endDate, const Date(2026, 12, 31));

      final quarters = reportOf(
        await t.ask({'report': 'invoice', 'group_by': 'quarter'}),
      );
      expect(quarters.lines.length, inInclusiveRange(2, 4));
      expect(quarters.total, expected(preview, 5));
    });

    testWidgets('how many, by status: no status is left out of those', (
      tester,
    ) async {
      final t = await tool(tester);
      final answer = reportOf(
        await t.ask({
          'report': 'invoice',
          'group_by': 'status',
          'measure': 'count',
        }),
      );
      expect(t.services.reports.payloads.single.status, isNull);
      expect(answer.unit, AssistantReportUnit.count);
      expect(answer.total, Decimal.fromInt(214));
      expect([for (final l in answer.lines) l.label], contains('Draft'));
      expect(answer.text(answer.total!), '214');
    });

    testWidgets('two currencies are never added up', (tester) async {
      final t = await tool(
        tester,
        preview: invoiceReportFixture(twoCurrencies: true),
      );
      final answer = reportOf(
        await t.ask({'report': 'invoice', 'group_by': 'client'}),
      );
      expect(answer.otherTotals.keys, ['3']);
      expect(
        answer.total! + answer.otherTotals['3']!,
        expected(invoiceReportFixture(twoCurrencies: true), 5),
      );
      final meta = modelReads(answer)['meta'] as Map;
      expect(meta['currency_id'], '1');
      expect(
        meta['other_currencies'],
        '${answer.otherTotals['3']} in currency_id 3',
      );
    });

    testWidgets('what is no money is added up whatever it was sold in', (
      tester,
    ) async {
      final sold = _items([
        ('Widget', 3, 'USD'),
        ('Widget', 97, 'EUR'),
        ('Gadget', 10, 'EUR'),
      ]);
      final t = await tool(tester, preview: sold);
      t.services.reports.earlier = _items([
        ('Widget', 1, 'USD'),
        ('Widget', 5, 'EUR'),
      ], month: 2);
      final answer = reportOf(
        await t.ask({
          'report': 'invoice_item',
          'group_by': 'product',
          'measure': 'quantity',
          'compare': true,
        }),
      );
      expect(answer.unit, AssistantReportUnit.number);
      expect(answer.total, Decimal.fromInt(110));
      expect(answer.previousTotal, Decimal.fromInt(6));
      expect(
        [for (final l in answer.lines) (l.label, l.value, l.previous)],
        [
          ('Widget', Decimal.fromInt(100), Decimal.fromInt(6)),
          ('Gadget', Decimal.fromInt(10), null),
        ],
      );
      final read = modelReads(answer);
      expect((read['meta'] as Map)['report_total'], '110');
      expect((read['meta'] as Map)['previous_report_total'], '6');
      expect((read['meta'] as Map).containsKey('other_currencies'), isFalse);
      expect(
        [for (final r in read['rows'] as List) (r as Map)['total']],
        ['100', '10'],
      );

      // Over time, and a row at a time.
      for (final group in ['month', null]) {
        t.services.reports.payloads.clear();
        final lines = reportOf(
          await t.ask({
            'report': 'invoice_item',
            'group_by': ?group,
            'measure': 'quantity',
          }),
        ).lines;
        expect(
          sum([for (final l in lines) l.value]),
          Decimal.fromInt(110),
          reason: group,
        );
      }

      // Money still isn't.
      t.services.reports.payloads.clear();
      final money = reportOf(
        await t.ask({'report': 'invoice_item', 'group_by': 'product'}),
      );
      expect(money.total, Decimal.fromInt(30));
      expect(money.otherTotals, {'3': Decimal.fromInt(1070)});
    });

    testWidgets('set against the period before', (tester) async {
      final t = await tool(tester);
      t.services.reports.earlier = invoiceReportFixture(rows: 90, year: 2025);
      final answer = reportOf(
        await t.ask({
          'report': 'invoice',
          'group_by': 'client',
          'compare': true,
        }),
      );
      expect(t.services.reports.payloads, hasLength(2));
      expect(
        answer.previousTotal,
        expected(invoiceReportFixture(rows: 90, year: 2025), 5),
      );
      expect(answer.comparison, isNotEmpty);
      expect(
        (modelReads(answer)['meta'] as Map)['previous_report_total'],
        isA<String>(),
      );
    });

    testWidgets('a client, by name: one the app doesn\'t hold is fetched, and '
        'one that is none is not everybody\'s report', (tester) async {
      final t = await tool(tester);
      t.services.clients.held['here1'] = 'Acme';
      final answer = reportOf(
        await t.ask({'report': 'invoice', 'client_id': 'here1'}),
      );
      expect(answer.heading, endsWith(' · Acme'));
      expect(t.services.reports.payloads.single.clientId, 'here1');
      expect(
        reportOf(
          await t.ask({'report': 'invoice', 'client_id': 'remote1'}),
        ).heading,
        contains('Remote Co'),
      );
      final none = await t.ask({'report': 'invoice', 'client_id': 'gone1'});
      expect(
        none,
        isA<AssistantDeviceRefused>().having(
          (r) => r.message,
          'message',
          contains('find_clients'),
        ),
      );
      expect(t.services.reports.payloads, hasLength(2));
      // The expense report's filter has another name on the wire.
      await t.ask({'report': 'expense', 'client_id': 'here1'});
      expect(t.services.reports.payloads.last.clients, 'here1');
      expect(t.services.reports.payloads.last.clientId, isNull);
    });

    testWidgets('nothing found says so, and still opens', (tester) async {
      final t = await tool(tester, preview: invoiceReportFixture(rows: 0));
      final answer = reportOf(await t.ask({'report': 'invoice'}));
      expect(answer.rowCount, 0);
      expect(answer.isEmpty, isFalse);
      expect(
        (modelReads(answer)['meta'] as Map)['note'],
        contains('Nothing was found'),
      );
    });

    testWidgets('what the report can\'t be cut by is not run', (tester) async {
      final t = await tool(tester);
      expect(
        await t.ask({'report': 'invoice', 'group_by': 'vendor'}),
        isA<AssistantDeviceRefused>().having(
          (r) => r.message,
          'message',
          contains('can be grouped by'),
        ),
      );
      expect(t.services.reports.payloads, isEmpty);
    });
  });

  group('whose names the model hears', () {
    testWidgets('a client by its own name, never its contact\'s', (
      tester,
    ) async {
      final t = await tool(tester);
      t.services.clients.held
        ..['named1'] = 'Acme'
        ..['unnamed1'] = 'Jane Doe';
      final acme = reportOf(
        await t.ask({'report': 'invoice', 'client_id': 'named1'}),
      );
      expect((modelReads(acme)['meta'] as Map)['client'], 'Acme');
      final jane = reportOf(
        await t.ask({'report': 'invoice', 'client_id': 'unnamed1'}),
      );
      expect(jane.heading, contains('Jane Doe'));
      expect(jsonEncode(modelReads(jane)), isNot(contains('Jane')));
    });

    testWidgets('by client: only those this device knows are called that', (
      tester,
    ) async {
      final t = await tool(tester);
      final ask = {'report': 'invoice', 'group_by': 'client'};
      final all = reportOf(await t.ask(ask));
      final known = all.lines.first.label;
      t.services.clients.names = {known};
      final answer = reportOf(await t.ask(ask));
      // The screen has them all, as it did.
      expect(
        [for (final l in answer.lines) l.label],
        [for (final l in all.lines) l.label],
      );
      final rows = modelReads(answer)['rows'] as List;
      expect((rows.first as Map)['group'], known);
      for (final l in answer.lines.skip(1)) {
        if (l.isOther) continue;
        expect(jsonEncode(rows), isNot(contains(l.label)));
      }
    });

    testWidgets('whatever is typed on a row: none of an ungrouped report\'s', (
      tester,
    ) async {
      final t = await tool(tester);
      final answer = reportOf(await t.ask({'report': 'product'}));
      expect(answer.lines, isNotEmpty);
      final json = modelReads(answer);
      expect(json['rows'], isEmpty);
      expect(jsonEncode(json), isNot(contains('INV-')));
      expect((json['meta'] as Map)['report_total'], isNotNull);
    });

    test('a person, and a bank account, which is often its number', () {
      bool stays(String? groupBy, {bool rows = false}) =>
          assistantReportNamesStayOnScreen(groupBy: groupBy, ofRows: rows);
      expect(stays('user'), isTrue);
      expect(stays('bank_account'), isTrue);
      expect(stays(null, rows: true), isTrue);
      expect(stays('project'), isFalse);
      expect(stays(null), isFalse);
    });
  });

  testWidgets('payments are said to be before refunds', (tester) async {
    final t = await tool(tester, preview: _payments());
    final answer = reportOf(await t.ask({'report': 'payment'}));
    expect(answer.beforeRefunds, isTrue);
    expect(
      (modelReads(answer)['meta'] as Map)['note'],
      contains('before refunds'),
    );
    final refunded = reportOf(
      await t.ask({'report': 'payment', 'measure': 'refunded'}),
    );
    expect(refunded.beforeRefunds, isFalse);
  });

  testWidgets('a comparison that can\'t be had is not silently left out', (
    tester,
  ) async {
    final t = await tool(tester);
    final answer = reportOf(
      await t.ask({'report': 'invoice', 'compare': true, 'range': 'all_time'}),
    );
    expect(answer.comparisonMissing, isTrue);
    expect(
      (modelReads(answer)['meta'] as Map)['note'],
      contains('no period before'),
    );
    final plain = reportOf(await t.ask({'report': 'invoice'}));
    expect(plain.comparisonMissing, isFalse);
  });

  testWidgets('a client that is slow to be found costs no more than its time', (
    tester,
  ) async {
    final t = await tool(tester, timeout: const Duration(milliseconds: 50));
    t.services.clients.fetches = Completer<void>();
    expect(
      await t.ask({'report': 'invoice', 'client_id': 'remote1'}),
      isA<AssistantDeviceRefused>(),
    );
    expect(t.services.reports.payloads, isEmpty);
  });

  testWidgets('how clients or stock stand is not how the year\'s new ones do', (
    tester,
  ) async {
    final t = await tool(tester);
    for (final bad in [
      {'report': 'client', 'range': 'this_year'},
      {'report': 'product', 'date_from': '2026-01-01', 'date_to': '2026-12-31'},
    ]) {
      expect(
        await t.ask(bad),
        isA<AssistantDeviceRefused>().having(
          (r) => r.message,
          'message',
          contains('no period'),
        ),
      );
    }
    expect(t.services.reports.payloads, isEmpty);
    expect(
      await t.ask({'report': 'client', 'range': 'all_time'}),
      isA<AssistantDeviceAnswered>(),
    );
  });

  testWidgets('a report\'s one-time address is left behind: the report opens '
      'once, and no Back comes back to it', (tester) async {
    final reported = <(String, bool)>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.navigation,
      (call) async {
        if (call.method == 'routeInformationUpdated') {
          final args = call.arguments as Map;
          reported.add(('${args['uri']}', args['replace'] as bool));
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.navigation,
        null,
      ),
    );
    final handoff = ReportHandoffController();
    final screen = await pumpReports(
      tester,
      preview: invoiceReportFixture(),
      location: '/reports',
      handoff: handoff,
      services: (services) => unawaited(
        services.savedViews.createReportView(
          companyId: 'company',
          name: 'Mine',
          reportIdentifier: 'invoice',
          state: const {},
        ),
      ),
    );
    final session = ValueNotifier<AuthSession?>(_session());
    final history = NavHistoryController.fromRouter(
      router: screen.router,
      session: session,
    );
    addTearDown(history.dispose);
    String here() =>
        screen.router.routerDelegate.currentConfiguration.uri.toString();

    for (final query in ['handoff=1', 'starter=1', 'saved=view0']) {
      screen.router.go('/clients/$query');
      await settleReports(tester);
      if (query == 'handoff=1') {
        handoff.offer('invoice', screen.vm.reportViewState());
      }
      reported.clear();
      final before = screen.repo.requests.length;
      final opens = screen.repo.cacheReads;
      // Still opening when its address is settled, as off a real disk.
      screen.repo.cacheHold = Completer<void>();
      screen.router.go('/reports/invoice?$query');
      await settleReports(tester);
      screen.repo.cacheHold!.complete();
      await settleReports(tester);
      expect(here(), '/reports/invoice');
      // The browser's entry for it is replaced, not left to come back to.
      expect(reported.last, ('/reports/invoice', true), reason: query);
      // Opened once: one run, and its rows' ids.
      expect(screen.repo.cacheReads - opens, lessThanOrEqualTo(1));
      expect(
        screen.repo.requests.length - before,
        lessThanOrEqualTo(2),
        reason: query,
      );
      history.back();
      await settleReports(tester);
      expect(here(), '/clients/$query', reason: query);
    }
    await tester.pumpWidget(const SizedBox());
  });

  group('what the model reads of it', () {
    AssistantReportAnswer answer({
      List<AssistantReportLine> lines = const [],
      bool people = false,
      bool overTime = false,
      AssistantReportUnit unit = AssistantReportUnit.money,
    }) => AssistantReportAnswer(
      companyId: 'co1',
      report: 'invoice',
      title: 'Invoices',
      subtitle: 'Amount by Client',
      measure: 'Amount',
      unit: unit,
      currencyId: '1',
      lines: lines,
      overTime: overTime,
      rowCount: 3,
      total: Decimal.fromInt(7200),
      text: (v, {currencyId}) => '$v',
      axisText: (v) => '$v',
      namesStayOnScreen: people,
      view: const AssistantReportView('invoice', {'secret': 'state'}),
    );
    AssistantReportLine line(String label) =>
        AssistantReportLine(label, Decimal.parse('1.005'));

    test('an email for a client\'s name is hidden; the view never sent', () {
      final json = modelReads(
        answer(lines: [line('Acme'), line('jane@acme.com')]),
      );
      expect(
        [for (final r in json['rows'] as List) (r as Map)['group']],
        ['Acme', '(hidden)'],
      );
      expect(jsonEncode(json), isNot(contains('jane')));
      expect(jsonEncode(json), isNot(contains('secret')));
    });

    test('the company\'s own people stay on screen', () {
      final json = modelReads(
        answer(lines: [line('Dana Smith')], people: true),
      );
      expect(json['rows'], isEmpty);
      expect(jsonEncode(json), isNot(contains('Dana')));
      expect((json['meta'] as Map)['note'], contains('only on the user'));
    });

    test('twelve rows at most, the last of a trend, and it knows', () {
      final lines = [for (var i = 0; i < 30; i++) line('p$i')];
      final ranked = modelReads(answer(lines: lines))['rows'] as List;
      expect(ranked, hasLength(12));
      expect((ranked.first as Map)['group'], 'p0');
      final trend = modelReads(answer(lines: lines, overTime: true));
      expect(
        (trend['rows'] as List).map((r) => (r as Map)['group']).last,
        'p29',
      );
      expect((trend['meta'] as Map)['note'], contains('last 12 of 30'));
    });

    test('time is in hours', () {
      final meta =
          modelReads(answer(unit: AssistantReportUnit.hours))['meta'] as Map;
      expect(meta['report_total'], '2');
      expect(meta['unit'], 'hours');
    });
  });

  group('who may have it', () {
    testWidgets('as the Reports screen: a permission, a module, a plan', (
      tester,
    ) async {
      final t = await tool(tester);
      Future<AssistantLinksAnswer> as(AuthSession session) async {
        t.services.auth.session.value = session;
        return linksOf(await t.ask({'report': 'invoice'}));
      }

      // Without it the server would email the report instead.
      final staff = await as(
        _session(admin: false, permissions: 'view_invoice'),
      );
      expect(staff.links, isEmpty);
      expect(staff.note, contains('may not see'));
      final other = await as(
        _session(admin: false, permissions: 'view_reports'),
      );
      expect(other.note, contains('may not see'));
      final off = await as(_session(modules: 0));
      expect(off.note, contains('turned off'));
      final free = await as(_session(plan: ''));
      expect(free.links.single.plan, PlanTier.pro);
      expect(free.isFallback, isTrue);
      expect(t.services.reports.payloads, isEmpty);

      t.services.auth.session.value = _session(
        admin: false,
        permissions: 'view_reports,view_invoice',
      );
      expect(
        (await t.ask({'report': 'invoice'}) as AssistantDeviceAnswered).answer,
        isA<AssistantReportAnswer>(),
      );
    });
  });

  group('when it can\'t be had', () {
    testWidgets('a report that is only a file: its page, on the period asked '
        'for', (tester) async {
      final t = await tool(tester);
      final answer = linksOf(
        await t.ask({'report': 'profitloss', 'range': 'last_year'}),
      );
      expect(t.services.reports.payloads, isEmpty);
      expect(answer.isFallback, isFalse);
      final link = answer.links.single;
      expect(link.route, '/reports/profitloss');
      expect(link.title, 'Profit and Loss');
      expect(
        (link.report!.state['payload'] as Map)['datePreset'],
        ReportDatePreset.lastYear.name,
      );
      expect(answer.note, contains('no figures'));
    });

    testWidgets('one that takes too long is given up, with a link it finishes '
        'behind, and no longer polled', (tester) async {
      final t = await tool(tester, timeout: const Duration(milliseconds: 50));
      t.services.reports.hangs = true;
      final answer = linksOf(
        await t.ask({'report': 'invoice', 'group_by': 'client'}),
      );
      expect(answer.links.single.route, '/reports/invoice');
      expect(answer.links.single.report!.state['group'], 'client.name');
      expect(answer.note, contains('longer than usual'));
      expect(t.services.reports.isCancelled!(), isTrue);
    });

    testWidgets('the comparison alone being slow loses only that', (
      tester,
    ) async {
      final t = await tool(tester, timeout: const Duration(milliseconds: 80));
      t.services.reports
        ..hangs = true
        ..answersFirst = 1;
      final answer = reportOf(
        await t.ask({'report': 'invoice', 'compare': true}),
      );
      expect(answer.total, isNotNull);
      expect(answer.previousTotal, isNull);
    });

    testWidgets('stopped, it is dropped at once', (tester) async {
      final t = await tool(tester, timeout: const Duration(minutes: 5));
      t.services.reports.hangs = true;
      await t.ask({'report': 'invoice'}, stopsOncePolled: true);
      expect(t.services.reports.isCancelled!(), isTrue);
    });

    testWidgets('a failed run has a way on; a throttled one says so', (
      tester,
    ) async {
      final t = await tool(tester);
      Future<AssistantDeviceOutcome> failing(ReportErrorKind kind) {
        t.services.reports.error = ReportError(
          kind: kind,
          message: 'SQLSTATE jane@acme.com',
        );
        return t.ask({'report': 'invoice'});
      }

      for (final kind in [
        ReportErrorKind.network,
        ReportErrorKind.serverError,
        ReportErrorKind.timeout,
      ]) {
        final answer = linksOf(await failing(kind));
        expect(answer.links.single.route, '/reports/invoice');
        expect('${answer.note}', isNot(contains('SQLSTATE')));
      }
      expect(
        await failing(ReportErrorKind.rateLimited),
        isA<AssistantDeviceRefused>(),
      );
      expect(
        (await failing(ReportErrorKind.emailedInstead)
                as AssistantDeviceRefused)
            .message,
        contains('emailed'),
      );
    });
  });

  testWidgets('Open full report shows exactly what the chat did, without '
      'running the report as it was left first', (tester) async {
    final t = await tool(tester);
    final answer = reportOf(
      await t.ask({
        'report': 'invoice',
        'group_by': 'quarter',
        'measure': 'balance',
        'date_from': '2026-01-01',
        'date_to': '2026-12-31',
        'status': ['unpaid'],
      }),
    );
    await tester.pumpWidget(const SizedBox());

    final handoff = ReportHandoffController();
    final seq = handoff.offer('invoice', answer.view.state);
    final screen = await pumpReports(
      tester,
      preview: invoiceReportFixture(),
      location: '/reports',
      handoff: handoff,
    );
    screen.router.go('/reports/invoice?handoff=$seq');
    await settleReports(tester);

    final vm = screen.vm;
    expect(vm.group, 'invoice.date');
    expect(vm.subgroup?.name, 'quarter');
    expect(vm.chartColumn, 'invoice.balance');
    expect(vm.payload.status, 'unpaid');
    expect(vm.payload.startDate, const Date(2026, 1, 1));
    expect(vm.differsFromView(answer.view.state), isFalse);
    expect(vm.viewId, isNull);
    // One run of it, and the rows' ids: never the year it would open on.
    expect(screen.repo.requests.length, lessThanOrEqualTo(2));
    expect(
      screen.router.routerDelegate.currentConfiguration.uri.toString(),
      '/reports/invoice',
    );

    // Gone back to, it is the report as it now is.
    vm.setGroup(null);
    screen.router.go('/reports/invoice?handoff=$seq');
    await settleReports(tester);
    expect(vm.group, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  test('a handoff is taken once, by its own report, the newest only', () {
    final handoff = ReportHandoffController();
    final first = handoff.offer('invoice', {'a': 1});
    final second = handoff.offer('payment', {'b': 2});
    expect(handoff.take(first, 'invoice'), isNull);
    expect(handoff.take(second, 'invoice'), isNull);
    expect(handoff.take(second, 'payment'), {'b': 2});
    expect(handoff.take(second, 'payment'), isNull);
  });

  group('on screen', () {
    AssistantReportAnswer answer({
      int lines = 8,
      bool overTime = false,
      bool compare = false,
      int rows = 20,
      Map<String, Decimal> others = const {},
    }) {
      final formatter = reportTestFormatter();
      return AssistantReportAnswer(
        companyId: 'co1',
        report: 'invoice',
        title: 'Invoices',
        subtitle: 'Amount by Client · This Year',
        measure: 'Amount',
        unit: AssistantReportUnit.money,
        currencyId: '1',
        lines: [
          for (var i = 0; i < lines; i++)
            AssistantReportLine(
              'Client number $i of this company',
              Decimal.fromInt((lines - i) * 1234),
              axisLabel: 'M$i',
              previous: compare ? Decimal.fromInt(900) : null,
              isOther: !overTime && i == lines - 1,
            ),
        ],
        overTime: overTime,
        rowCount: rows,
        total: Decimal.parse('123456.78'),
        previousTotal: compare ? Decimal.fromInt(100000) : null,
        comparison: compare ? 'Jan 1 – Dec 5, 2025' : '',
        otherTotals: others,
        text: (v, {currencyId}) =>
            formatter.money(v, currencyId: currencyId ?? '1'),
        axisText: (v) => '$v',
        view: const AssistantReportView('invoice', {'group': 'client.name'}),
      );
    }

    final opened = <AssistantLink>[];
    late _Services services;

    Future<void> pump(
      WidgetTester tester,
      AssistantReportAnswer answer, {
      double width = 336,
      double scale = 1,
      InTheme? theme,
      TextDirection direction = TextDirection.ltr,
    }) async {
      opened.clear();
      services = _Services(_Repo(invoiceReportFixture()), _NoStatics());
      await tester.pumpWidget(
        Provider<Services>.value(
          value: services,
          child: MaterialApp(
            theme: buildInTheme(theme ?? InTheme.light),
            localizationsDelegates: kTestLocalizationsDelegates,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: Directionality(textDirection: direction, child: child!),
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                child: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: width,
                    child: AssistantAnswerView(
                      answer: answer,
                      scope: AssistantAnswerScope(onOpenLink: opened.add),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('the five largest, then all of them; its total', (
      tester,
    ) async {
      await pump(tester, answer());
      expect(find.text(r'$123,456.78'), findsOneWidget);
      expect(tester.widget<BarList>(find.byType(BarList)).items, hasLength(5));
      await tester.tap(find.text('Show all 8'));
      await tester.pumpAndSettle();
      expect(tester.widget<BarList>(find.byType(BarList)).items, hasLength(8));
      expect(
        tester.widget<BarList>(find.byType(BarList)).items.last.muted,
        isTrue,
      );
      expect(find.byType(ReportSeriesPlot), findsNothing);
    });

    testWidgets('a trend is drawn, and its figures are one tap away', (
      tester,
    ) async {
      await pump(tester, answer(overTime: true, compare: true));
      expect(find.byType(ReportSeriesPlot), findsOneWidget);
      expect(find.byType(DeltaChip), findsOneWidget);
      expect(find.textContaining('Jan 1 – Dec 5, 2025'), findsOneWidget);
      expect(find.textContaining('Client number 3'), findsNothing);
      await tester.tap(find.text('Show all 8'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Client number 3'), findsOneWidget);
    });

    testWidgets('opened as it is; nothing opens by itself', (tester) async {
      await pump(tester, answer());
      expect(opened, isEmpty);
      await tester.tap(find.text('Open full report'));
      expect(opened.single.route, '/reports/invoice');
      expect(opened.single.report!.state, {'group': 'client.name'});
    });

    testWidgets('saved under a name, once', (tester) async {
      final report = answer();
      await pump(tester, report);
      await tester.tap(find.text('Save this view'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(services.savedViews.views, isEmpty);

      await tester.tap(find.text('Save this view'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('report-view-name')),
        'By client',
      );
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      final saved = services.savedViews.views.single;
      expect(saved.name, 'By client');
      expect(saved.reportIdentifier, 'invoice');
      expect(saved.state, {'group': 'client.name'});
      expect(find.text('View saved'), findsOneWidget);
      expect(find.text('Save this view'), findsNothing);
      // Scrolled away and back, it is still saved.
      await pump(tester, report);
      expect(find.text('View saved'), findsOneWidget);
    });

    testWidgets('nothing found', (tester) async {
      await pump(tester, answer(lines: 0, rows: 0));
      expect(find.text('No records found'), findsOneWidget);
      expect(find.text('Open full report'), findsOneWidget);
      expect(find.text('Save this view'), findsNothing);
      expect(find.byType(BarList), findsNothing);
    });

    for (final overTime in [true, false]) {
      testWidgets('a phone at 200 %, dark, right to left '
          '(${overTime ? 'a trend' : 'a ranking'})', (tester) async {
        await pump(
          tester,
          answer(
            overTime: overTime,
            compare: true,
            others: {'3': Decimal.fromInt(1500), '2': Decimal.fromInt(99)},
          ),
          width: 328,
          scale: 2,
          theme: InTheme.dark,
          direction: TextDirection.rtl,
        );
        expect(tester.takeException(), isNull);
        expect(find.textContaining('Also'), findsOneWidget);
        // The heading starts at the right.
        expect(
          tester.getTopRight(find.byIcon(Icons.bar_chart_outlined)).dx,
          greaterThan(tester.getCenter(find.byType(AssistantReportCard)).dx),
        );
        await tester.ensureVisible(find.textContaining('Show all'));
        await tester.tap(find.textContaining('Show all'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('touch buttons are a finger tall', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await pump(tester, answer());
      final height = tester
          .getSize(find.widgetWithText(TextButton, 'Open full report'))
          .height;
      debugDefaultTargetPlatformOverride = null;
      expect(height, greaterThanOrEqualTo(44));
    });

    test('copied a line each, read aloud in a sentence', () {
      final report = answer(lines: 2, others: {'3': Decimal.fromInt(1500)});
      expect(
        kAssistantReportSpec.copyText(l10n, report, null),
        'Invoices, Amount by Client · This Year\n'
        'Client number 0 of this company: \$2,468.00\n'
        'Client number 1 of this company: \$1,234.00\n'
        'Total: \$123,456.78, €1.500,00',
      );
      expect(
        kAssistantReportSpec.announce(l10n, report, null),
        'Report: Invoices, Amount by Client · This Year. '
        'Total: \$123,456.78, €1.500,00',
      );
    });
  });
}
