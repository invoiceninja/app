// Run Template on a record with a change the server hasn't accepted
// (invoiceninja/app#249). It used to refuse with "This record hasn't synced
// to the server yet. Sync before continuing" whatever held it, and a sync
// could not clear a change that waits on the user, or a local flag that
// outlived its change. Here: one that waits on the user says which and
// offers the Outbox, and nothing queued runs at once. The wait for a change
// on its way is `awaitRunTemplateHold`, tested with real time in
// run_template_dialog_test.dart (a widget test's fake clock and a real sync
// pass don't mix).
//
// Against a real `Services` graph and local database; the harness is
// `test/_support/record_screen_harness.dart`.

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/domain/run_template.dart';
import 'package:admin/ui/core/widgets/toast_host.dart';
import 'package:admin/ui/features/invoices/widgets/detail/run_template_dialog.dart';

import '../../../../../_support/record_screen_harness.dart';

const _saving = 'Saving your changes first';
const _toCheck = 'A change to this record may already have reached the server';
const _refused = 'The server refused a change to this record';

Future<int> _queue(Services services, {String state = 'pending'}) =>
    services.db.outboxDao.enqueue(
      OutboxCompanion.insert(
        companyId: 'co1',
        entityType: 'invoice',
        entityId: 'i1',
        mutationKind: 'update',
        payload: '{}',
        idempotencyKey: 'k_$state',
        // Far ahead, so no drain in the test sends it: only the test lands it.
        nextAttemptAt: DateTime.utc(2099).millisecondsSinceEpoch,
        createdAt: 0,
        state: Value(state),
      ),
    );

/// The button, with the app's toasts drawn over it as the shell draws them.
Widget _button() => Builder(
  builder: (context) => Stack(
    children: [
      Scaffold(
        body: TextButton(
          onPressed: () => runTemplate(
            context,
            entity: RunTemplateEntity.invoice,
            ids: const ['i1'],
            syncWait: const Duration(milliseconds: 400),
            syncPoll: const Duration(milliseconds: 20),
          ),
          child: const Text('run'),
        ),
      ),
      Positioned.fill(
        child: ToastHost(controller: context.read<Services>().toasts),
      ),
    ],
  ),
);

Finder _textContaining(String s) => find.textContaining(s);

void main() {
  recordScreenTest(
    'a change that may already have reached the server is not waited for: '
    'the Outbox, at once',
    seed: (services) => _queue(services, state: 'unconfirmed'),
    screen: _button,
    ready: () => find.text('run'),
    routed: true,
    body: (tester, screen) async {
      await tester.tap(find.text('run'));
      await screen.untilFound(_textContaining(_toCheck), 'the message');
      expect(_textContaining(_saving), findsNothing);
      expect(find.byType(Dialog), findsNothing);
      // The toast slides in from below; tap it once it has.
      await screen.quiet();
      await tester.tap(find.text('OUTBOX'));
      await screen.untilFound(find.text('Went to /sync/outbox'), 'the Outbox');
    },
  );

  recordScreenTest(
    'a change the server refused says so, with the Outbox',
    seed: (services) => _queue(services, state: 'dead'),
    screen: _button,
    ready: () => find.text('run'),
    body: (tester, screen) async {
      await tester.tap(find.text('run'));
      await screen.untilFound(_textContaining(_refused), 'the message');
      expect(find.text('OUTBOX'), findsOneWidget);
      expect(find.byType(Dialog), findsNothing);
    },
  );

  recordScreenTest(
    'nothing queued runs at once, whatever the local flag says',
    seed: (_) async {},
    screen: _button,
    ready: () => find.text('run'),
    body: (tester, screen) async {
      await tester.tap(find.text('run'));
      await screen.untilFound(find.byType(Dialog), 'the template picker');
      expect(_textContaining(_saving), findsNothing);
    },
  );
}
