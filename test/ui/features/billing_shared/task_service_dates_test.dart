import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/project_api_model.dart';
import 'package:admin/data/models/api/task_api_model.dart';
import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/domain/project.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/billing/service_dates.dart';
import 'package:admin/ui/features/billing_shared/add_unbilled/task_service_dates.dart';
import 'package:admin/ui/features/billing_shared/line_item_picker/line_item_picker_invoke.dart';
import 'package:admin/ui/features/projects/widgets/project_actions.dart';
import 'package:admin/ui/features/tasks/widgets/task_actions.dart';

import '../shell/_shell_test_helpers.dart';

/// Noon UTC on a day in March 2026: the same local day from UTC-11 to UTC+10.
int _noon(int day) =>
    DateTime.utc(2026, 3, day, 12).millisecondsSinceEpoch ~/ 1000;

List<Object> _worked(int day, {bool billable = true}) => [
  _noon(day),
  _noon(day) + 3600,
  '',
  billable,
];

Task _task(String id, List<List<Object>> log, {int? estimate}) => Task.fromApi(
  TaskApi(id: id, timeLog: jsonEncode(log), estimatedDuration: estimate),
);

ServiceDates _days(int from, [int? to]) => ServiceDates(
  from: Date(2026, 3, from),
  to: to == null ? null : Date(2026, 3, to),
);

final _now = DateTime.utc(2026, 4, 1, 12);

LineItem _line(String taskId) => emptyLineItem().copyWith(taskId: taskId);

/// The task dates an invoice is filled in with (invoiceninja/app#274).
void main() {
  group('serviceDatesOfTasks', () {
    test('the first and last day worked, whatever the order', () {
      expect(
        serviceDatesOfTasks([
          _task('a', [_worked(9), _worked(20)]),
          _task('b', [_worked(3)]),
        ], now: _now),
        _days(3, 20),
      );
    });

    test('one day is one date, not a period', () {
      expect(
        serviceDatesOfTasks([
          _task('a', [_worked(9)]),
        ], now: _now),
        _days(9),
      );
    });

    test('time that is not billed, and an estimate, name no day', () {
      expect(
        serviceDatesOfTasks([
          _task('a', [_worked(2, billable: false), _worked(9)]),
          _task('b', const [], estimate: 7200),
        ], now: _now),
        _days(9),
      );
    });
  });

  group('nextServiceDates', () {
    final early = _task('a', [_worked(3)]);
    final late = _task('b', [_worked(20)]);

    test('blank: filled from every task, the ones already there too', () {
      expect(
        nextServiceDates(
          stored: ServiceDates.empty,
          before: [early],
          added: [late],
          now: _now,
        ),
        _days(3, 20),
      );
    });

    test('the date the earlier tasks gave grows with the new ones', () {
      expect(
        nextServiceDates(
          stored: _days(3),
          before: [early],
          added: [late],
          now: _now,
        ),
        _days(3, 20),
      );
    });

    test('a date somebody typed stays', () {
      expect(
        nextServiceDates(
          stored: _days(1, 31),
          before: [early],
          added: [late],
          now: _now,
        ),
        isNull,
      );
      expect(
        nextServiceDates(
          stored: _days(1),
          before: const [],
          added: [late],
          now: _now,
        ),
        isNull,
      );
    });

    test('a task already there that cannot be read: nothing is claimed', () {
      expect(
        nextServiceDates(
          stored: ServiceDates.empty,
          before: null,
          added: [late],
          now: _now,
        ),
        isNull,
      );
    });
  });

  test('the envelope keeps what else it holds, and its source', () {
    final stored = <String, dynamic>{
      'Invoice': {
        'BuyerReference': 'x',
        'Delivery': [
          {'ActualDeliveryDate': '2026-03-03'},
        ],
      },
      'invoice_period_start': '2026-01-01',
    };
    final before = jsonEncode(stored);
    final out = eInvoiceWithServiceDates(stored, _days(3, 20))!;
    expect(readServiceDates(out), _days(3, 20));
    expect((out['Invoice'] as Map)['BuyerReference'], 'x');
    expect((out['Invoice'] as Map).containsKey('Delivery'), isFalse);
    expect(out.containsKey('invoice_period_start'), isFalse);
    expect(jsonEncode(stored), before);
  });

  Future<ShellFixture> fixtureFor(Map<String, dynamic> settings) async {
    final fixture = await buildFixture(
      companies: [FakeCompany(id: 'co1', name: 'Co', settings: settings)],
      online: true,
      httpClient: MockClient(
        (request) async =>
            request.url.queryParameters.containsKey('client_status')
            ? http.Response(
                '{"data":[],"meta":{"pagination":{"total":0,"count":0,'
                '"per_page":50,"current_page":1,"total_pages":1}}}',
                200,
                headers: {'content-type': 'application/json'},
              )
            : throw http.ClientException('offline (test fixture)'),
      ),
    );
    addTearDown(fixture.dispose);
    await fixture.db.taskDao.upsertAll([
      _row('t1', 'Early work', 3),
      _row('t2', 'Late work', 20),
    ]);
    return fixture;
  }

  Future<ServiceDates> filled(
    ShellFixture fixture, {
    List<LineItem> before = const [],
    List<LineItem>? added,
  }) async => readServiceDates(
    await eInvoiceForAddedTasks(
      fixture.services,
      companyId: 'co1',
      eInvoice: null,
      before: before,
      added: added ?? [_line('t2')],
    ),
  );

  // 276 is Germany, 840 the United States.
  testWidgets('a German company gets the dates, an American one none', (
    tester,
  ) async {
    final german = await fixtureFor({'country_id': '276'});
    expect(await filled(german), _days(20));
    expect(await filled(german, before: [_line('t1')]), _days(3, 20));
    expect(await filled(german, before: [_line('gone')]), ServiceDates.empty);
    expect(await filled(german, added: [emptyLineItem()]), ServiceDates.empty);

    final american = await fixtureFor({'country_id': '840'});
    expect(await filled(american), ServiceDates.empty);
  });

  // What the action stages is what the invoice editor opens on.
  for (final (name, run)
      in <(String, Future<void> Function(BuildContext, Services))>[
        (
          'Invoice task',
          (context, services) =>
              TaskActions.invoiceTasks(context, services, 'co1', [
                _task('t1', [_worked(3)]),
                _task('t2', [_worked(20)]),
              ]),
        ),
        (
          'Invoice project',
          (context, services) =>
              ProjectActions.invoiceProjects(context, services, 'co1', [
                Project.fromApi(
                  const ProjectApi(id: 'p1', name: 'P', clientId: 'c1'),
                ),
              ]),
        ),
      ]) {
    testWidgets('$name opens an invoice with the dates', (tester) async {
      final fixture = await fixtureFor({'country_id': '276'});
      late BuildContext context;
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (c, _) {
              context = c;
              return const Scaffold();
            },
          ),
          GoRoute(path: '/invoices/new', builder: (_, _) => const Scaffold()),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        wrapWithShell(fixture.services, const SizedBox(), router: router),
      );
      await _settle(tester);
      var finished = false;
      unawaited(run(context, fixture.services).then((_) => finished = true));
      await _settle(tester);
      expect(finished, isTrue);
      final draft = fixture.services.takeCreateDraft<Invoice>('/invoices')!;
      expect(draft.lineItems.map((l) => l.taskId), ['t1', 't2']);
      expect(readServiceDates(draft.eInvoice), _days(3, 20));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    });
  }

  testWidgets('the Add items sheet fills them in the open editor', (
    tester,
  ) async {
    final fixture = await fixtureFor({'country_id': '276'});
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late BuildContext context;
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        Scaffold(
          body: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    var lines = <LineItem>[];
    Map<String, dynamic>? eInvoice;
    final done = openLineItemPicker(
      context,
      companyId: 'co1',
      clientId: '',
      showTasksAndExpenses: true,
      invoiceInclusive: false,
      readLineItems: () => lines,
      readProjectId: () => '',
      readClientId: () => '',
      isCreate: true,
      replaceLineItems: (next) => lines = next,
      setProjectId: (_) {},
      setClientId: (_) {},
      registerSourceClientIds: (_, _) {},
      readEInvoice: () => eInvoice,
      setEInvoice: (e) => eInvoice = e,
    );
    await _settle(tester);
    await tester.tap(find.textContaining('Tasks').first);
    await _settle(tester);
    await tester.tap(find.text('Early work'));
    await tester.tap(find.text('Late work'));
    await _settle(tester);
    await tester.tap(find.byType(FilledButton).last);
    await _settle(tester);
    await done;
    expect(lines.map((l) => l.taskId), ['t1', 't2']);
    expect(readServiceDates(eInvoice), _days(3, 20));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}

TasksCompanion _row(String id, String description, int day) =>
    TasksCompanion.insert(
      id: id,
      companyId: 'co1',
      updatedAt: 1000,
      description: Value(description),
      projectId: const Value('p1'),
      payload: jsonEncode({
        'id': id,
        'description': description,
        'project_id': 'p1',
        'updated_at': 1000,
        'time_log': jsonEncode([_worked(day)]),
      }),
    );

/// `pumpAndSettle` never settles over a live Drift watch stream.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}
