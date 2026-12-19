// Verifies the SyncEventListener escalation added for unrecoverable outbox
// failures: when the user is online and no caller is surfacing the failure
// itself, a dead row pops a MODAL (so the user can't miss it); offline it
// stays a non-blocking toast. Uses the real `Services` from the shell test
// helpers so the actual `services.sync` event stream + `connectivity` drive
// the listener, not a stub.

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/models/api/payment_api_model.dart';
import 'package:admin/ui/core/edit/entity_edit_screen_scaffold.dart';
import 'package:admin/ui/features/shell/widgets/sync_event_listener.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '_shell_test_helpers.dart';

void main() {
  // Enqueue a row whose mutation kind can't be parsed: the drain marks it dead
  // and emits a DeadEvent (handledByCaller=false, since no `awaitRow` caller) —
  // the same shape a 400 reactivate-email failure produces, without needing a
  // mock HTTP layer.
  Future<int> enqueueDeadlyRow(
    ShellFixture fixture,
  ) => fixture.services.db.outboxDao.enqueue(
    OutboxCompanion.insert(
      companyId: 'co',
      entityType:
          'client', // registered, so we hit "unknown kind" not "no dispatcher"
      entityId: 'c1',
      mutationKind: 'action:bogus',
      payload: '{}',
      idempotencyKey: 'k1',
      nextAttemptAt: 0,
      createdAt: 0,
    ),
  );

  testWidgets('online + caller-unhandled dead row → modal alert', (
    tester,
  ) async {
    final fixture = await buildFixture(
      companies: const [FakeCompany(id: 'co', name: 'Co')],
      currentCompanyId: 'co',
      online: true,
    );
    addTearDown(fixture.dispose);

    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        const SyncEventListener(child: SizedBox.shrink()),
      ),
    );
    // Let the listener subscribe (it does so in didChangeDependencies) BEFORE
    // the event is produced — the event stream is broadcast and doesn't buffer.
    await tester.pump();

    await enqueueDeadlyRow(fixture);
    await fixture.services.sync.drainOnce(companyId: 'co');
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('Could not save'), findsOneWidget);
    expect(find.text('View'), findsOneWidget);
    expect(find.text('Dismiss'), findsOneWidget);

    // Dismiss closes the modal.
    await tester.tap(find.text('Dismiss'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  // docs/after-saving.md § Save never waits for the server: the failure
  // often reaches the user on another screen, so it says which record.
  testWidgets('a failure names the record its payload carries', (tester) async {
    final fixture = await buildFixture(
      companies: const [FakeCompany(id: 'co', name: 'Co')],
      currentCompanyId: 'co',
      online: true,
    );
    addTearDown(fixture.dispose);

    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        const SyncEventListener(child: SizedBox.shrink()),
      ),
    );
    await tester.pump();

    await fixture.services.db.outboxDao.enqueue(
      OutboxCompanion.insert(
        companyId: 'co',
        entityType: 'client',
        entityId: 'c1',
        mutationKind: 'action:bogus',
        payload: '{"number":"CL-0042","name":"Acme"}',
        idempotencyKey: 'k1',
        nextAttemptAt: 0,
        createdAt: 0,
      ),
    );
    await fixture.services.sync.drainOnce(companyId: 'co');
    await tester.pumpAndSettle();

    expect(find.text('Could not save Client CL-0042'), findsOneWidget);
    await tester.tap(find.text('Dismiss'));
    await tester.pumpAndSettle();
  });

  testWidgets('offline → no modal (stays a toast, never blocks the user)', (
    tester,
  ) async {
    final fixture = await buildFixture(
      companies: const [FakeCompany(id: 'co', name: 'Co')],
      currentCompanyId: 'co',
      online: false,
    );
    addTearDown(fixture.dispose);

    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        const SyncEventListener(child: SizedBox.shrink()),
      ),
    );
    await tester.pump();

    await enqueueDeadlyRow(fixture);
    await fixture.services.sync.drainOnce(companyId: 'co');
    await tester.pumpAndSettle();

    expect(
      find.byType(AlertDialog),
      findsNothing,
      reason: 'offline failures must not pop a blocking modal',
    );
  });

  // A change that may already have gone through is never re-sent on its own,
  // so it escalates exactly like a death. The cheapest honest way to produce
  // one: a create left in flight by a process that died mid-request — the
  // next drain can't know whether it landed.
  Future<void> orphanInFlightCreate(ShellFixture fixture) async {
    final id = await fixture.services.db.outboxDao.enqueue(
      OutboxCompanion.insert(
        companyId: 'co',
        entityType: 'client',
        entityId: 'tmp_c1',
        mutationKind: 'create',
        payload: '{}',
        idempotencyKey: 'k1',
        nextAttemptAt: 0,
        createdAt: 0,
      ),
    );
    await fixture.services.db.outboxDao.markInFlight(id);
  }

  for (final online in [true, false]) {
    testWidgets(
      online
          ? 'online + an unconfirmed change → modal pointing to the Outbox'
          : 'offline + an unconfirmed change → toast, no modal',
      (tester) async {
        final fixture = await buildFixture(
          companies: const [FakeCompany(id: 'co', name: 'Co')],
          currentCompanyId: 'co',
          online: online,
        );
        addTearDown(fixture.dispose);
        await tester.pumpWidget(
          wrapWithShell(
            fixture.services,
            const SyncEventListener(child: SizedBox.shrink()),
          ),
        );
        await tester.pump();

        await orphanInFlightCreate(fixture);
        await fixture.services.sync.drainOnce(companyId: 'co');
        await tester.pumpAndSettle();

        final title = find.text('A change may already have gone through');
        if (online) {
          expect(find.byType(AlertDialog), findsOneWidget);
          expect(title, findsOneWidget);
          expect(find.text('View'), findsOneWidget);
          await tester.tap(find.text('Dismiss'));
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsNothing);
        } else {
          expect(find.byType(AlertDialog), findsNothing);
          expect(title, findsOneWidget, reason: 'the toast');
          fixture.services.toasts.clearAll();
          await tester.pump();
        }
      },
    );
  }

  // Overlapping conflict/password events are DEFERRED and replayed when the
  // current modal closes (neither is re-emitted by the sync engine). For a
  // password event that replay is wrong: `retryPasswordRows` re-arms every
  // parked row in the company at once, so the deferred event is already
  // satisfied — replaying it reopened the sheet the instant the user dismissed
  // it, asking again for the password they had just typed.
  /// Two destructive mutations that both 412 on their first attempt — the
  /// ordinary shape of two offline deletes, and the case that produces a
  /// SECOND `PasswordRequiredEvent` while the first sheet is still open.
  Future<void> enqueueTwo412Rows(ShellFixture fixture) async {
    for (final id in ['c1', 'c2']) {
      await fixture.services.db.outboxDao.enqueue(
        OutboxCompanion.insert(
          companyId: 'co',
          entityType: 'client',
          entityId: id,
          mutationKind: 'delete',
          payload: '{}',
          idempotencyKey: 'k-$id',
          nextAttemptAt: 0,
          createdAt: 0,
        ),
      );
    }
    await fixture.services.sync.drainOnce(companyId: 'co');
  }

  testWidgets('a second 412 row does not re-open the password sheet', (
    tester,
  ) async {
    final fixture = await buildFixture(
      companies: const [FakeCompany(id: 'co', name: 'Co')],
      currentCompanyId: 'co',
      online: true,
      httpClient: MockClient(
        (_) async => http.Response('{"message":"Invalid Password"}', 412),
      ),
    );
    addTearDown(fixture.dispose);

    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        const SyncEventListener(child: SizedBox.shrink()),
      ),
    );
    await tester.pump();

    await enqueueTwo412Rows(fixture);
    await tester.pumpAndSettle();

    expect(
      find.byType(AlertDialog),
      findsOneWidget,
      reason: 'the first 412 must prompt',
    );

    await tester.enterText(find.byType(TextField).first, 'hunter2');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();

    expect(
      find.byType(AlertDialog),
      findsNothing,
      reason: 'the deferred second password event must not re-prompt',
    );
  });

  // The cancel twin of the above. Dropping the deferred event only on the
  // SUCCESS path left this worse than before the deferral existed: the user
  // declines and the sheet reopens instantly, rather than the row simply dying
  // into the Outbox.
  testWidgets('cancelling the password sheet does not re-prompt', (
    tester,
  ) async {
    final fixture = await buildFixture(
      companies: const [FakeCompany(id: 'co', name: 'Co')],
      currentCompanyId: 'co',
      online: true,
      httpClient: MockClient(
        (_) async => http.Response('{"message":"Invalid Password"}', 412),
      ),
    );
    addTearDown(fixture.dispose);

    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        const SyncEventListener(child: SizedBox.shrink()),
      ),
    );
    await tester.pump();

    await enqueueTwo412Rows(fixture);
    await tester.pumpAndSettle();

    expect(
      find.byType(AlertDialog),
      findsOneWidget,
      reason: 'the first 412 must prompt',
    );

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(
      find.byType(AlertDialog),
      findsNothing,
      reason: 'a declined prompt must not immediately re-ask',
    );
  });

  // A payment's invoices and client showed it before the server answered
  // (docs/entering-a-payment.md § A payment shows its effect at once). When
  // it fails for good that is taken back, so the notice names the payment and
  // says why the balances moved.
  testWidgets('a failed payment create says its invoices were put back', (
    tester,
  ) async {
    final fixture = await buildFixture(
      companies: const [FakeCompany(id: 'co', name: 'Co')],
      currentCompanyId: 'co',
      online: true,
      httpClient: MockClient(
        (_) async => http.Response('{"message":"Payment refused"}', 400),
      ),
    );
    addTearDown(fixture.dispose);

    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        const SyncEventListener(child: SizedBox.shrink()),
      ),
    );
    await tester.pump();
    await fixture.services.clients.applyUpdateResponse(
      companyId: 'co',
      serverResponse: const ClientApi(id: 'c1', name: 'Acme'),
    );
    await fixture.services.payments.applyUpdateResponse(
      companyId: 'co',
      serverResponse: const PaymentApi(
        id: 'tmp_p1',
        clientId: 'c1',
        amount: '10',
      ),
    );

    await fixture.services.db.outboxDao.enqueue(
      OutboxCompanion.insert(
        companyId: 'co',
        entityType: 'payment',
        entityId: 'tmp_p1',
        mutationKind: 'create',
        payload: '{"client_id":"c1","amount":"10","invoices":[]}',
        idempotencyKey: 'k1',
        nextAttemptAt: 0,
        createdAt: 0,
      ),
    );
    await fixture.services.sync.drainOnce(companyId: 'co');
    await tester.pumpAndSettle();

    // A save: a toast that stays, never the modal.
    expect(find.byType(AlertDialog), findsNothing);
    final toast = fixture.services.toasts.toasts.single;
    expect(toast.message, 'Could not save Payment for Acme');
    expect(
      toast.detail,
      'Its invoices and client are back to their earlier balances. '
      'Payment refused',
    );
    expect(toast.action?.label, 'View');
    expect(toast.untilDismissed, isTrue);
    fixture.services.toasts.clearAll();
  });

  // docs/sync.md § A failure names its record, once: an open edit form that
  // awaits its row shows the failure itself, so the shell shows nothing.
  testWidgets('a failure the open form is showing gets no shell notice', (
    tester,
  ) async {
    final fixture = await buildFixture(
      companies: const [FakeCompany(id: 'co', name: 'Co')],
      currentCompanyId: 'co',
      online: true,
    );
    addTearDown(fixture.dispose);
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        const SyncEventListener(child: SizedBox.shrink()),
      ),
    );
    await tester.pump();

    final rowId = await enqueueDeadlyRow(fixture);
    final awaited = fixture.services.sync.awaitRow(
      rowId: rowId,
      companyId: 'co',
      pollInterval: const Duration(milliseconds: 5),
    );
    await tester.runAsync(() async {
      await fixture.services.sync.drainOnce(companyId: 'co');
      await awaited.timeout(const Duration(seconds: 5));
    });
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(fixture.services.toasts.toasts, isEmpty);
  });

  // A new record's editor on screen shows its own saves' failures, so the
  // shell leaves those to it — but only those: a Mark Sent queued against
  // the record and failed with its create is not in the form.
  testWidgets('a new record\'s editor silences only its saves\' failures', (
    tester,
  ) async {
    final fixture = await buildFixture(
      companies: const [FakeCompany(id: 'co', name: 'Co')],
      currentCompanyId: 'co',
      online: true,
      httpClient: MockClient(
        (_) async => http.Response('{"message":"Server said no"}', 400),
      ),
    );
    addTearDown(fixture.dispose);
    addTearDown(EntityEditScreenScaffold.debugShowFailuresOf('tmp_i9'));
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        const SyncEventListener(child: SizedBox.shrink()),
      ),
    );
    await tester.pump();

    for (final (kind, key) in const [('create', 'k1'), ('mark_sent', 'k2')]) {
      await fixture.services.db.outboxDao.enqueue(
        OutboxCompanion.insert(
          companyId: 'co',
          entityType: 'invoice',
          entityId: 'tmp_i9',
          mutationKind: kind,
          payload: '{"id":"tmp_i9","number":"0042"}',
          idempotencyKey: key,
          nextAttemptAt: 0,
          createdAt: 0,
        ),
      );
    }
    await fixture.services.sync.drainOnce(companyId: 'co');
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    final toast = fixture.services.toasts.toasts.single;
    expect(toast.message, isNot(contains('save')));
    fixture.services.toasts.clearAll();
  });

  // docs/after-saving.md § Save never waits for the server: a save that dies
  // after its form closed is a toast that stays, with View to the editor —
  // never the modal over whatever the user moved on to.
  testWidgets('a save that dies after its form closed is a lasting toast', (
    tester,
  ) async {
    final fixture = await buildFixture(
      companies: const [FakeCompany(id: 'co', name: 'Co')],
      currentCompanyId: 'co',
      online: true,
      httpClient: MockClient(
        (_) async => http.Response('{"message":"Server said no"}', 400),
      ),
    );
    addTearDown(fixture.dispose);
    await fixture.services.clients.applyUpdateResponse(
      companyId: 'co',
      serverResponse: const ClientApi(id: 'c1', name: 'Acme'),
    );
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        const SyncEventListener(child: SizedBox.shrink()),
      ),
    );
    await tester.pump();

    await fixture.services.db.outboxDao.enqueue(
      OutboxCompanion.insert(
        companyId: 'co',
        entityType: 'client',
        entityId: 'c1',
        mutationKind: 'update',
        payload: '{"id":"c1","name":"Acme"}',
        idempotencyKey: 'k1',
        nextAttemptAt: 0,
        createdAt: 0,
      ),
    );
    await fixture.services.sync.drainOnce(companyId: 'co');
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    final toast = fixture.services.toasts.toasts.single;
    expect(toast.message, 'Could not save Client Acme');
    expect(toast.action?.label, 'View');
    expect(toast.untilDismissed, isTrue);
    fixture.services.toasts.clearAll();
  });

  // A status verb writes its result locally first (docs/sync.md § A status
  // verb writes its result locally first), so a refused one reverts the
  // record — which must never happen silently.
  testWidgets('a refused Mark Sent names the record in a toast with View', (
    tester,
  ) async {
    final fixture = await buildFixture(
      companies: const [FakeCompany(id: 'co', name: 'Co')],
      currentCompanyId: 'co',
      online: true,
      httpClient: MockClient(
        (_) async => http.Response('{"message":"Not allowed"}', 400),
      ),
    );
    addTearDown(fixture.dispose);
    await fixture.services.invoices.applyUpdateResponse(
      companyId: 'co',
      serverResponse: const InvoiceApi(id: 'i1', number: '0042'),
    );

    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        const SyncEventListener(child: SizedBox.shrink()),
      ),
    );
    await tester.pump();

    await fixture.services.invoices.markSent(companyId: 'co', id: 'i1');
    await fixture.services.sync.drainOnce(companyId: 'co');
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    final toast = fixture.services.toasts.toasts.single;
    expect(toast.message, contains('Invoice 0042'));
    expect(toast.detail, 'Not allowed');
    expect(toast.action?.label, 'View');
    fixture.services.toasts.clearAll();
  });

  // A new hosted account's email is refused until its phone is verified
  // (`SendEmailRequest`): the notice says so and opens the dialog that does
  // it, in place of "The given data was invalid." and View. The send stays
  // in the Outbox (docs/sync.md).
  testWidgets('an email refused until the phone is verified offers Verify '
      'Phone Number', (tester) async {
    final fixture = await buildFixture(
      companies: const [FakeCompany(id: 'co', name: 'Co')],
      currentCompanyId: 'co',
      online: true,
      httpClient: MockClient(
        (_) async => http.Response(
          '{"message":"The given data was invalid.","errors":{"error":'
          '["Please verify your account to send emails."]}}',
          422,
        ),
      ),
    );
    addTearDown(fixture.dispose);
    await fixture.services.invoices.applyUpdateResponse(
      companyId: 'co',
      serverResponse: const InvoiceApi(id: 'i1', number: '0042'),
    );

    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        const SyncEventListener(child: SizedBox.shrink()),
      ),
    );
    await tester.pump();

    await fixture.services.invoices.email(
      companyId: 'co',
      id: 'i1',
      template: 'invoice',
    );
    await fixture.services.sync.drainOnce(companyId: 'co');
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    final toast = fixture.services.toasts.toasts.single;
    expect(toast.message, contains('Invoice 0042'));
    expect(toast.detail, 'Please verify your phone number to send emails');
    expect(toast.action?.label, 'Verify Phone Number');
    expect(toast.untilDismissed, isTrue);

    toast.action!.onPressed();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('verify-phone-number')), findsOneWidget);
    final db = fixture.services.db;
    expect(
      (await db.select(db.outbox).get()).single.state,
      'dead',
      reason: 'the refused send stays in the Outbox for Retry or Discard',
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    fixture.services.toasts.clearAll();
  });

  testWidgets('an email refused until the email is confirmed offers Resend '
      'Email', (tester) async {
    final fixture = await buildFixture(
      companies: const [FakeCompany(id: 'co', name: 'Co')],
      currentCompanyId: 'co',
      online: true,
      httpClient: MockClient(
        (_) async => http.Response(
          '{"message":"The given data was invalid.","errors":{"error":['
          '"Please visit the link in the account confirmation email to '
          'verify your email address.",'
          '"Please verify your account to send emails."]}}',
          422,
        ),
      ),
    );
    addTearDown(fixture.dispose);
    await fixture.services.invoices.applyUpdateResponse(
      companyId: 'co',
      serverResponse: const InvoiceApi(id: 'i1', number: '0042'),
    );

    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        const SyncEventListener(child: SizedBox.shrink()),
      ),
    );
    await tester.pump();

    await fixture.services.invoices.email(
      companyId: 'co',
      id: 'i1',
      template: 'invoice',
    );
    await fixture.services.sync.drainOnce(companyId: 'co');
    await tester.pumpAndSettle();

    final toast = fixture.services.toasts.toasts.single;
    expect(
      toast.detail,
      'Please visit the link in the account confirmation email to verify '
      'your email address.',
    );
    expect(toast.action?.label, 'Resend Email');
    fixture.services.toasts.clearAll();
  });

  // docs/expense-review-inbox.md § A refused link is its own settle path:
  // through the app's own wiring, a link the server skipped is one toast
  // with its reason — no modal, nothing left in the Outbox.
  testWidgets('a refused bank link is one toast naming why', (tester) async {
    final fixture = await buildFixture(
      companies: const [FakeCompany(id: 'co', name: 'Co')],
      currentCompanyId: 'co',
      online: true,
      httpClient: MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/bank_transactions/match')) {
          return http.Response('{"data":[]}', 200);
        }
        if (path.endsWith('/bank_transactions/tx_1')) {
          return http.Response(
            '{"data":{"id":"tx_1","base_type":"DEBIT","status_id":"1",'
            '"expense_id":"","amount":12,"updated_at":1700000100}}',
            200,
          );
        }
        if (path.endsWith('/expenses/e_1')) {
          return http.Response(
            '{"data":{"id":"e_1","amount":12,"transaction_id":"tx_9",'
            '"updated_at":1700000100}}',
            200,
          );
        }
        return http.Response('{"message":"unexpected"}', 500);
      }),
    );
    addTearDown(fixture.dispose);

    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        const SyncEventListener(child: SizedBox.shrink()),
      ),
    );
    await tester.pump();

    await tester.runAsync(() async {
      await fixture.services.bankTransactions.linkToExpense(
        companyId: 'co',
        transactionId: 'tx_1',
        expenseId: 'e_1',
      );
      await fixture.services.sync.drainOnce(companyId: 'co');
    });
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Not linked: the expense is already linked to another transaction.',
      ),
      findsOneWidget,
    );
    expect(find.byType(AlertDialog), findsNothing);
    expect(
      await tester.runAsync(
        () => fixture.services.db.select(fixture.services.db.outbox).get(),
      ),
      isEmpty,
    );
  });

  testWidgets('a refused bank link\'s toast names its expense', (tester) async {
    final fixture = await buildFixture(
      companies: const [FakeCompany(id: 'co', name: 'Co')],
      currentCompanyId: 'co',
      online: true,
      httpClient: MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/bank_transactions/match')) {
          return http.Response('{"data":[]}', 200);
        }
        if (path.endsWith('/bank_transactions/tx_1')) {
          return http.Response(
            '{"data":{"id":"tx_1","base_type":"DEBIT","status_id":"1",'
            '"expense_id":"","amount":12,"updated_at":1700000100}}',
            200,
          );
        }
        if (path.endsWith('/expenses/e_1')) {
          return http.Response(
            '{"data":{"id":"e_1","number":"0042","amount":12,"transaction_id":"tx_9",'
            '"updated_at":1700000100}}',
            200,
          );
        }
        return http.Response('{"message":"unexpected"}', 500);
      }),
    );
    addTearDown(fixture.dispose);

    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        const SyncEventListener(child: SizedBox.shrink()),
      ),
    );
    await tester.pump();

    await tester.runAsync(() async {
      await fixture.services.bankTransactions.linkToExpense(
        companyId: 'co',
        transactionId: 'tx_1',
        expenseId: 'e_1',
      );
      await fixture.services.sync.drainOnce(companyId: 'co');
    });
    await tester.pumpAndSettle();

    expect(
      find.text(
        '\u2068#0042\u2069 · '
        'Not linked: the expense is already linked to another transaction.',
      ),
      findsOneWidget,
    );
    expect(find.byType(AlertDialog), findsNothing);
    expect(
      await tester.runAsync(
        () => fixture.services.db.select(fixture.services.db.outbox).get(),
      ),
      isEmpty,
    );
  });
}
