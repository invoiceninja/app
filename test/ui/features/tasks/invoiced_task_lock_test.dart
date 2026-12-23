// An invoiced task is read-only only while the company locks invoiced tasks
// (Settings > Task Settings > Lock Invoiced Tasks), as on the server and in
// React (invoiceninja/app#266). Its timer never starts, and its client is the
// invoice's.

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/task_api_model.dart';
import 'package:admin/ui/core/detail/entity_detail_actions_row.dart';
import 'package:admin/ui/features/tasks/views/task_edit_screen.dart';
import 'package:admin/ui/features/tasks/widgets/task_actions.dart';

import '../../../_support/record_screen_harness.dart';

const _banner = 'This task has been invoiced. Fields are read-only.';

Future<void> _lock(Services services, bool on) => services.db
    .update(services.db.companies)
    .write(CompaniesCompanion(invoiceTaskLock: Value(on)));

Future<void> _seed(
  Services services, {
  required bool lock,
  String clientId = 'c1',
}) async {
  await _lock(services, lock);
  await services.tasks.applyUpdateResponse(
    companyId: 'co1',
    serverResponse: TaskApi(
      id: 't1',
      number: '0001',
      description: 'Fix the boiler',
      clientId: clientId,
      invoiceId: 'inv1',
      timeLog: '[[1790000000,1790003600,"",true]]',
      updatedAt: 1790003600,
    ),
  );
}

Finder _description() => find.widgetWithText(TextField, 'Fix the boiler');

/// Whether the control [finder] finds can take the caret.
bool _reachable(Finder finder) => find
    .ancestor(
      of: finder,
      matching: find.byWidgetPredicate((w) => w is ExcludeFocus && w.excluding),
    )
    .evaluate()
    .isEmpty;

void main() {
  for (final width in const [1000.0, 1300.0]) {
    recordScreenTest(
      'not locked, at $width: the form can be edited, with no timer and the '
      'client fixed',
      seed: (services) => _seed(services, lock: false),
      size: Size(width, 1600),
      // A save leaves for the record.
      routed: true,
      screen: () => const TaskEditScreen(existingId: 't1'),
      ready: _description,
      body: (tester, screen) async {
        await screen.quiet();
        expect(find.text(_banner), findsNothing);
        expect(tester.widget<TextField>(_description()).enabled, isTrue);
        expect(find.text('Add time'), findsOneWidget);
        for (final timer in ['Start', 'Resume', 'Stop']) {
          expect(find.text(timer), findsNothing);
        }
        expect(
          _reachable(find.widgetWithText(TextField, 'Client').first),
          isFalse,
        );

        await tester.enterText(_description(), 'Fixed the boiler');
        await tester.pump();
        await tester.tap(find.text('Save').first);
        await screen.quiet();
        final saved = (await tester.runAsync(
          () => screen.fixture.services.tasks
              .watch(companyId: 'co1', id: 't1')
              .first,
        ))!;
        expect(saved.description, 'Fixed the boiler');
        expect(saved.invoiceId, 'inv1');
      },
    );
  }

  recordScreenTest(
    'a task invoiced with no client of its own can be given one',
    seed: (services) => _seed(services, lock: false, clientId: ''),
    size: const Size(1000, 1600),
    screen: () => const TaskEditScreen(existingId: 't1'),
    ready: _description,
    body: (tester, screen) async {
      await screen.quiet();
      expect(
        _reachable(find.widgetWithText(TextField, 'Client').first),
        isTrue,
      );
    },
  );

  recordScreenTest(
    'locked: the form is read-only, and opens when the lock is turned off',
    seed: (services) => _seed(services, lock: true),
    size: const Size(1000, 1600),
    screen: () => const TaskEditScreen(existingId: 't1'),
    ready: _description,
    body: (tester, screen) async {
      await screen.quiet();
      expect(find.text(_banner), findsOneWidget);
      expect(tester.widget<TextField>(_description()).enabled, isFalse);
      expect(find.text('Add time'), findsNothing);

      await tester.runAsync(() => _lock(screen.fixture.services, false));
      await screen.quiet();
      expect(find.text(_banner), findsNothing);
      expect(tester.widget<TextField>(_description()).enabled, isTrue);
      expect(find.text('Add time'), findsOneWidget);
    },
  );

  for (final lock in [true, false]) {
    recordScreenTest(
      'the menu offers Change Status ${lock ? 'not while locked' : 'when not '
                'locked'}, and never a timer or an invoice',
      seed: (services) => _seed(services, lock: lock),
      screen: () => const _Menu(),
      ready: () => find.byType(_Menu),
      body: (tester, screen) async {
        final services = screen.fixture.services;
        await screen.quiet();
        final task = (await tester.runAsync(
          () => services.tasks.watch(companyId: 'co1', id: 't1').first,
        ))!;
        Set<TaskAction> offers() {
          final List<EntityActionItem<TaskAction>> items = TaskActions.itemsFor(
            tester.element(find.byType(_Menu)),
            task,
            (_) {},
          );
          return {
            for (final i in items)
              if (i.enabled) i.kind,
          };
        }

        final offered = offers();
        expect(offered.contains(TaskAction.changeStatus), !lock);
        expect(
          offered.intersection({
            TaskAction.start,
            TaskAction.resume,
            TaskAction.moveTime,
            TaskAction.newInvoice,
            TaskAction.addToInvoice,
          }),
          isEmpty,
        );

        // The menu follows the setting, not the value it had at sign-in.
        await tester.runAsync(() => _lock(services, !lock));
        await screen.quiet();
        expect(offers().contains(TaskAction.changeStatus), lock);
      },
    );
  }
}

class _Menu extends StatelessWidget {
  const _Menu();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
