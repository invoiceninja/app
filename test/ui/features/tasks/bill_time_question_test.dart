import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/task_api_model.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/domain/sync/mutation.dart';
import 'package:admin/ui/core/detail/standing_card.dart';
import 'package:admin/ui/features/tasks/views/task_detail_screen.dart';
import 'package:admin/ui/features/tasks/widgets/task_actions.dart';

import '../../../_support/record_screen_harness.dart';
import '../shell/_shell_test_helpers.dart';

/// The tasks on a server, whose answers the app's own sync and API read.
class _Server {
  final Map<String, Map<String, dynamic>> tasks = {};
  final List<String> received = [];

  /// Refuses a change to the old task.
  bool refusesOld = false;

  Future<http.Response> answer(http.Request request) async {
    final parts = request.url.path.split('/');
    if (!parts.contains('tasks')) throw http.ClientException('offline');
    final id = parts.last;
    if (request.method == 'GET') {
      return tasks.containsKey(id) ? jsonOk({'data': tasks[id]}) : countOf(0);
    }
    received.add('${request.method} $id');
    if (request.method == 'DELETE') {
      tasks[id]!['is_deleted'] = true;
      return jsonOk({'data': tasks[id]});
    }
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    if (request.method == 'PUT' && refusesOld) {
      return http.Response(
        jsonEncode({
          'message': 'Refused',
          'errors': {
            'time_log': ['Refused'],
          },
        }),
        422,
        headers: {'content-type': 'application/json'},
      );
    }
    final to = id == 'tasks' ? 'new1' : id;
    tasks[to] = {...body, 'id': to, 'updated_at': 2};
    return jsonOk({'data': tasks[to]});
  }

  /// The hours on each task not deleted.
  Map<String, int> get entries => {
    for (final MapEntry(:key, :value) in tasks.entries)
      if (value['is_deleted'] != true)
        key: (jsonDecode(value['time_log'] as String) as List).length,
  };
}

/// Invoicing a task with time on both sides of the month's end asks which goes
/// on the invoice, and an invoiced one offers to go on in a new task
/// (docs/invoice-task-lines.md § Billing a task up to the month's end).
void main() {
  setUpAll(() => initializeDateFormatting('en'));

  final now = DateTime.now();
  int at(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;
  List<Object> entry(DateTime start, int minutes) => [
    at(start),
    at(start.add(Duration(minutes: minutes))),
    '',
    true,
  ];
  // Two hours last month, and this month's first minute: over whatever the
  // day this runs on, but for that minute.
  final earlier = entry(DateTime(now.year, now.month - 1, 10, 12), 120);
  final later = [
    at(DateTime(now.year, now.month)),
    at(DateTime(now.year, now.month)) + 60,
    '',
    true,
  ];

  FakeCompany company({Map<String, dynamic> settings = const {}}) =>
      FakeCompany(
        id: 'co1',
        name: 'Co',
        isAdmin: true,
        isOwner: true,
        settings: {'currency_id': '1', ...settings},
      );

  var server = _Server();

  Future<void> Function(Services) seed({
    required List<List<Object>> log,
    String invoiceId = '',
  }) => (s) async {
    await s.clients.applyUpdateResponse(
      companyId: 'co1',
      serverResponse: const ClientApi(
        id: 'c1',
        name: 'Acme',
        displayName: 'Acme',
        updatedAt: 1,
      ),
    );
    final task = TaskApi(
      id: 't1',
      number: '0044',
      description: 'Support',
      clientId: 'c1',
      rate: '95',
      invoiceId: invoiceId,
      timeLog: jsonEncode(log),
      updatedAt: 1,
    );
    server.tasks['t1'] = task.toJson();
    await s.tasks.applyUpdateResponse(companyId: 'co1', serverResponse: task);
  };

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> invoice(WidgetTester tester, Services s) async {
    final task = (await tester.runAsync(
      () => s.tasks.getByIds(companyId: 'co1', ids: ['t1']),
    ))!.single;
    TaskActions.dispatch(
      tester.element(find.byType(StandingCard)),
      s,
      'co1',
      task,
      TaskAction.newInvoice,
    ).ignore();
    await settle(tester);
  }

  void question(
    String name, {
    required List<List<Object>> log,
    Map<String, dynamic> settings = const {},
    bool online = true,
    bool refusesOld = false,
    required Future<void> Function(WidgetTester tester, RecordScreen screen)
    body,
  }) => recordScreenTest(
    name,
    company: company(settings: settings),
    online: online,
    httpClient: MockClient((r) => server.answer(r)),
    seed: (s) async {
      server = _Server()..refusesOld = refusesOld;
      await seed(log: log)(s);
    },
    routed: true,
    screen: () => const TaskDetailScreen(id: 't1'),
    ready: () => find.byType(StandingCard),
    body: (tester, screen) async {
      await screen.quiet();
      await invoice(tester, screen.services);
      await body(tester, screen);
    },
  );

  final asked = find.byKey(const Key('bill_time_up_to'));
  final go = find.widgetWithText(FilledButton, 'New Invoice');

  question(
    'up to the month\'s end bills last month on a task of its own',
    log: [earlier, later],
    body: (tester, screen) async {
      expect(asked, findsOneWidget);
      expect(find.textContaining(r'2h · $190.00'), findsOneWidget);
      expect(server.received, isEmpty);
      await tester.tap(asked);
      await tester.pump();
      await tester.tap(go);
      await settle(tester);
      await settle(tester);
      expect(server.received, ['POST tasks', 'PUT t1']);
      expect(server.entries, {'t1': 1, 'new1': 1});
      final draft = screen.services.takeCreateDraft<Invoice>('/invoices')!;
      expect(draft.lineItems.single.taskId, 'new1');
      expect('${draft.lineItems.single.quantity}', '2');
    },
  );

  question(
    'the time that cannot leave the old task is not invoiced',
    log: [earlier, later],
    refusesOld: true,
    body: (tester, screen) async {
      await tester.tap(asked);
      await tester.pump();
      await tester.tap(go);
      await settle(tester);
      await settle(tester);
      expect(server.received, ['POST tasks', 'PUT t1', 'DELETE new1']);
      expect(server.entries, {'t1': 2});
      final s = screen.services;
      expect(s.takeCreateDraft<Invoice>('/invoices'), isNull);
      expect(
        s.toasts.toasts.single.message,
        startsWith("The time couldn't be"),
      );
      expect(
        await tester.runAsync(() => s.db.select(s.db.outbox).get()),
        isEmpty,
      );
      s.toasts.clearAll();
      await tester.pump();
    },
  );

  question(
    'nothing is asked offline: the whole task, as before',
    log: [earlier, later],
    online: false,
    body: (tester, screen) async {
      expect(asked, findsNothing);
      final draft = screen.services.takeCreateDraft<Invoice>('/invoices')!;
      expect(draft.lineItems.single.taskId, 't1');
    },
  );

  question(
    'all of it bills the task itself, as it is picked first',
    log: [earlier, later],
    body: (tester, screen) async {
      await tester.tap(go);
      await settle(tester);
      final draft = screen.services.takeCreateDraft<Invoice>('/invoices')!;
      expect(draft.lineItems.single.taskId, 't1');
    },
  );

  question(
    'Cancel opens no invoice',
    log: [earlier, later],
    body: (tester, screen) async {
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await settle(tester);
      expect(screen.services.takeCreateDraft<Invoice>('/invoices'), isNull);
    },
  );

  question(
    'nothing is asked with time on one side only',
    log: [earlier],
    body: (tester, screen) async {
      expect(asked, findsNothing);
      final draft = screen.services.takeCreateDraft<Invoice>('/invoices')!;
      expect(draft.lineItems.single.taskId, 't1');
    },
  );

  question(
    'nor where the company rounds task time',
    log: [earlier, later],
    settings: const {'task_round_up': true, 'task_round_to_nearest': 900},
    body: (tester, screen) async {
      expect(asked, findsNothing);
    },
  );

  recordScreenTest(
    'an invoiced task continues on a new one like it, its timer running',
    company: company(),
    seed: seed(log: [earlier], invoiceId: 'i1'),
    routed: true,
    screen: () => const TaskDetailScreen(id: 't1'),
    ready: () => find.byType(StandingCard),
    body: (tester, screen) async {
      await screen.quiet();
      await tester.tap(find.text('Start timer on a new task').first);
      await settle(tester);
      final s = screen.services;
      final rows = (await tester.runAsync(
        () => s.db.select(s.db.outbox).get(),
      ))!;
      expect(rows.single.mutationKind, MutationKind.create.wireName);
      final made = (await tester.runAsync(
        () => s.tasks.getByIds(companyId: 'co1', ids: [rows.single.entityId]),
      ))!.single;
      expect((made.description, made.clientId), ('Support', 'c1'));
      expect((made.invoiceId, made.timeLog.single.stop == null), ('', true));
      expect(made.timeLog, hasLength(1));
      final old = (await tester.runAsync(
        () => s.tasks.getByIds(companyId: 'co1', ids: ['t1']),
      ))!.single;
      expect(old.timeLog.single.stop, isNotNull);
      final toast = s.toasts.toasts.single;
      expect(toast.message, 'Timer started on a new task');
      toast.action!.onPressed();
      s.toasts.clearAll();
      await settle(tester);
      expect(find.text('Went to /tasks/${made.id}'), findsOneWidget);
    },
  );

  recordScreenTest(
    'a task not invoiced resumes itself: no second way on',
    company: company(),
    seed: seed(log: [earlier]),
    screen: () => const TaskDetailScreen(id: 't1'),
    ready: () => find.byType(StandingCard),
    body: (tester, screen) async {
      await screen.quiet();
      expect(find.text('Start timer on a new task'), findsNothing);
    },
  );
}
