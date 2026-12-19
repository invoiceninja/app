import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/services/home_widget_bridge.dart';
import 'package:admin/ui/features/tasks/timer_panel/timer_panel.dart';
import 'package:admin/ui/features/tasks/widgets/running_timer_pill.dart';

import '../../../../_localization_helper.dart';
import '../../shell/_shell_test_helpers.dart';

/// The timer panel over a real fixture, whose session names a user ("me") so
/// the own-timers rule has someone to be.
const kMe = 'me';

/// Every Drift read the panel's model makes is answered on a real-async turn
/// and delivered on a pump; the model reads several per change.
Future<void> settle(WidgetTester tester, {int turns = 14}) async {
  for (var i = 0; i < turns; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 8)),
    );
    await tester.pump();
  }
}

/// [companies] (`co1` Acme first, active), signed in as [kMe].
Future<ShellFixture> panelFixture(
  WidgetTester tester, {
  bool globex = false,
  HomeWidgetBridge? homeWidgetBridge,
}) async {
  final f = await buildFixture(
    companies: [
      const FakeCompany(id: 'co1', name: 'Acme'),
      if (globex) const FakeCompany(id: 'co2', name: 'Globex Ltd'),
    ],
    closeStreamsSynchronously: true,
    homeWidgetBridge: homeWidgetBridge,
  );
  addTearDown(f.dispose);
  // A pump first: a write waits on a database turn the fixture's own start
  // left queued in the fake zone.
  await tester.pump();
  await tester.runAsync(() async {
    for (final id in ['co1', if (globex) 'co2']) {
      await f.db.userSettingsDao.upsert(
        UserSettingsCompanion(
          companyId: Value(id),
          userId: const Value(kMe),
          tableColumnsJson: const Value('{}'),
          extraJson: const Value('{}'),
          updatedAt: const Value(0),
        ),
      );
    }
    await f.services.auth.restore();
  });
  f.services.refreshScheduler.stop();
  return f;
}

int _secs(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;

Future<void> seedClient(
  ShellFixture f,
  String id,
  String name, {
  String company = 'co1',
}) => f.db.clientDao.upsert(
  ClientsCompanion.insert(
    id: id,
    companyId: company,
    updatedAt: 1,
    payload: jsonEncode({
      'id': id,
      'name': name,
      'settings': <String, Object?>{},
    }),
    name: name,
    number: '',
    email: '',
    displayName: name,
    balance: '0',
  ),
);

/// A task of [assigned]'s (the user, by default): running from [start] when
/// [stop] is null.
Future<void> seedTask(
  ShellFixture f, {
  required String id,
  required String name,
  required DateTime start,
  DateTime? stop,
  String company = 'co1',
  String assigned = kMe,
  String client = '',
  String project = '',
  int estimate = 0,
  String dueDate = '',
  int updated = 1,
}) => f.db.taskDao.upsert(
  TasksCompanion.insert(
    id: id,
    companyId: company,
    updatedAt: updated,
    isRunning: Value(stop == null),
    // The search reads the column, as a repository save writes it.
    description: Value(name),
    clientId: Value(client),
    projectId: Value(project),
    payload: jsonEncode({
      'id': id,
      'description': name,
      'project_id': project,
      'user_id': assigned,
      'assigned_user_id': assigned,
      'client_id': client,
      'estimated_duration': estimate,
      'due_date': dueDate,
      'time_log': jsonEncode([
        [_secs(start), stop == null ? 0 : _secs(stop), '', true],
      ]),
    }),
  ),
);

/// A project with an hours budget and, optionally, a money one.
Future<void> seedProject(
  ShellFixture f,
  String id,
  String name, {
  double budgetedHours = 0,
  String budgetedAmount = '0',
  String taskRate = '0',
}) => f.db.projectDao.upsert(
  ProjectsCompanion.insert(
    id: id,
    companyId: 'co1',
    updatedAt: 1,
    name: Value(name),
    payload: jsonEncode({
      'id': id,
      'name': name,
      'budgeted_hours': budgetedHours,
      'budgeted_amount': budgetedAmount,
      'task_rate': taskRate,
    }),
  ),
);

/// The context the panel opens from, set by [panelHost].
late BuildContext panelHostContext;

/// A phone screen with the shell's docked bar, under a router (the panel's
/// links go through it).
Widget panelHost(
  Services services, {
  InTheme tokens = InTheme.light,
  TextDirection direction = TextDirection.ltr,
  double textScale = 1,
  bool dock = true,
  Widget? body,
}) {
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => Scaffold(
          backgroundColor: tokens.bg,
          appBar: AppBar(
            title: const Text('Invoices'),
            actions: const [TimersButton()],
          ),
          body: Builder(
            builder: (context) {
              panelHostContext = context;
              final content = body ?? const SizedBox.expand();
              return dock ? RunningTimerDock(child: content) : content;
            },
          ),
        ),
      ),
      GoRoute(
        path: '/tasks',
        builder: (context, state) => const Scaffold(body: Text('All tasks')),
      ),
      GoRoute(
        path: '/tasks/:id/edit',
        builder: (context, state) =>
            Scaffold(body: Text('Editing ${state.pathParameters['id']}')),
      ),
    ],
  );
  return Provider<Services>.value(
    value: services,
    child: MaterialApp.router(
      debugShowCheckedModeBanner: false,
      theme: buildInTheme(tokens),
      localizationsDelegates: kTestLocalizationsDelegates,
      routerConfig: router,
      builder: (context, child) => Directionality(
        textDirection: direction,
        child: MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
      ),
    ),
  );
}

/// A 390 x 844 phone with a 34 px home indicator.
void phoneView(WidgetTester tester, {Size size = const Size(390, 844)}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
  tester.view.viewPadding = const FakeViewPadding(top: 47, bottom: 34);
  addTearDown(tester.view.reset);
}

/// Unmounts the screen and lets the panel's model go: it is the app's for its
/// whole life, and its "Still on it?" timer would outlive the test.
Future<void> unmountPanel(WidgetTester tester, ShellFixture f) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 1));
  f.services.timerPanel.dispose();
}
