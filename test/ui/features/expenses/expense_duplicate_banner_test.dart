// "This may be a duplicate" on the expense record screen, against a real
// `Services` graph and local database (`test/_support/record_screen_harness`).

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/api/vendor_api_model.dart';
import 'package:admin/domain/expenses/duplicate_expenses.dart';
import 'package:admin/ui/core/detail/standing_card.dart';
import 'package:admin/ui/features/expenses/views/expense_detail_screen.dart';
import 'package:admin/ui/features/expenses/widgets/detail/expense_duplicate_banner.dart';

import '../../../_support/record_screen_harness.dart';

/// The expense entered by hand: the older of the pair.
ExpenseApi _older({String receipt = 'adobe.pdf', int size = 100}) =>
    ExpenseApi.fromJson({
      'id': 'e425',
      'number': '0425',
      'vendor_id': 'v1',
      'currency_id': '1',
      'date': '2026-12-12',
      'amount': '59.99',
      'created_at': 1765500000,
      'updated_at': 1765500000,
      'documents': [
        {'id': 'd0', 'name': receipt, 'type': 'pdf', 'size': size},
      ],
    });

/// The older one, already holding the receipt the mailbox brought in again:
/// matched by the same file, as a mailbox expense (amount 0) usually is.
ExpenseApi _olderWithReceipt() =>
    _older(receipt: 'Invoice_88412.pdf', size: 4200);

/// The one the mailbox made two days later: the newer.
ExpenseApi _newer({String invoiceId = '', String transactionId = ''}) =>
    ExpenseApi.fromJson(
      _newerJson(invoiceId: invoiceId, transactionId: transactionId),
    );

Map<String, Object?> _newerJson({
  String invoiceId = '',
  String transactionId = '',
}) => {
  'id': 'e431',
  'number': '0431',
  'vendor_id': 'v1',
  'currency_id': '1',
  'date': '2026-12-14',
  'amount': '59.99',
  'invoice_id': invoiceId,
  'transaction_id': transactionId,
  'created_at': 1765700000,
  'updated_at': 1765700000,
  'documents': [
    {'id': 'd1', 'name': 'Invoice_88412.pdf', 'type': 'pdf', 'size': 4200},
    {'id': 'd2', 'name': 'E-Mail.html', 'type': 'html', 'size': 900},
  ],
};

http.Client get _offlineServer =>
    MockClient((_) async => throw http.ClientException('offline (test)'));

void _bannerTest(
  String description, {
  required String open,
  http.Client? server,
  ExpenseApi? older,
  ExpenseApi? newer,
  bool online = false,
  bool routed = false,
  // Documents are an Enterprise feature on hosted, and Move attaches one.
  String plan = 'enterprise',
  required Future<void> Function(WidgetTester tester, RecordScreen screen) body,
}) => recordScreenTest(
  description,
  seed: (Services s) async {
    await s.vendors.applyUpdateResponse(
      companyId: 'co1',
      serverResponse: const VendorApi(id: 'v1', name: 'Adobe'),
    );
    await s.expenses.applyUpdateResponse(
      companyId: 'co1',
      serverResponse: older ?? _older(),
    );
    await s.expenses.applyUpdateResponse(
      companyId: 'co1',
      serverResponse: newer ?? _newer(),
    );
  },
  screen: () => ExpenseDetailScreen(id: open),
  ready: () => find.byType(StandingCard),
  httpClient: server ?? (online ? _offlineServer : null),
  online: online,
  plan: plan,
  routed: routed,
  size: const Size(800, 2400),
  body: body,
);

final _title = find.text('This may be a duplicate');
final _move = find.text('Move receipt to #0425');
final _keepBoth = find.text('Keep both');
const _needsConnection = 'Moving a receipt needs a connection.';

OutlinedButton _moveButton(WidgetTester tester) =>
    tester.widget<OutlinedButton>(
      find.ancestor(of: _move, matching: find.byType(OutlinedButton)),
    );

void main() {
  _bannerTest(
    'the newer expense names the older, why, and offers Open, Move and Keep '
    'both, in that order',
    open: 'e431',
    online: true,
    body: (tester, screen) async {
      await screen.untilFound(_title, 'the duplicate banner');
      // The mailbox left its email body on the expense, so it says so.
      expect(
        find.text(
          'Came in by email. Same vendor and amount as #0425, 2 days apart.',
        ),
        findsOneWidget,
      );
      final open = tester.getTopLeft(find.text('Open #0425'));
      final move = tester.getTopLeft(_move);
      final keep = tester.getTopLeft(_keepBoth);
      expect(open.dx < move.dx && move.dx < keep.dx, isTrue);
      expect(_moveButton(tester).onPressed, isNotNull);
      expect(find.text(_needsConnection), findsNothing);

      // Move asks first, naming the file and both expenses; Cancel does
      // nothing.
      await tester.tap(_move);
      await screen.untilFound(
        find.text('Move the receipt to #0425?'),
        'the confirm dialog',
      );
      expect(
        find.textContaining('Invoice_88412.pdf is added to #0425, then this '),
        findsOneWidget,
      );
      expect(find.text('Move and delete'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await screen.quiet();
      final db = screen.services.db;
      expect(await tester.runAsync(() => db.select(db.outbox).get()), isEmpty);
    },
  );

  _bannerTest(
    'the older expense has no banner',
    open: 'e425',
    body: (tester, screen) async {
      await screen.quiet();
      expect(_title, findsNothing);
      expect(find.byType(ExpenseDuplicateBanner), findsOneWidget);
    },
  );

  _bannerTest(
    'Keep both hides the banner and remembers the pair on this device',
    open: 'e431',
    body: (tester, screen) async {
      await screen.untilFound(_title, 'the duplicate banner');
      await tester.tap(_keepBoth);
      await screen.until(() => _title.evaluate().isEmpty, 'the banner to go');
      expect(
        keptBothWith(
          screen.services.expenseDuplicatesKept.value,
          'co1',
          'e431',
        ),
        {'e425'},
      );
    },
  );

  _bannerTest(
    'offline, Move is disabled and says why',
    open: 'e431',
    body: (tester, screen) async {
      await screen.untilFound(_move, 'the Move button');
      expect(_moveButton(tester).onPressed, isNull);
      expect(find.text(_needsConnection), findsOneWidget);
    },
  );

  _bannerTest(
    'an invoiced expense is not offered Move',
    open: 'e431',
    newer: _newer(invoiceId: 'i1'),
    online: true,
    body: (tester, screen) async {
      await screen.untilFound(_title, 'the duplicate banner');
      expect(_move, findsNothing);
      expect(_keepBoth, findsOneWidget);
    },
  );

  _bannerTest(
    'an expense linked to a bank transaction is not offered Move',
    open: 'e431',
    newer: _newer(transactionId: 't1'),
    online: true,
    body: (tester, screen) async {
      await screen.untilFound(_title, 'the duplicate banner');
      expect(_move, findsNothing);
      expect(find.text(_needsConnection), findsNothing);
    },
  );

  _bannerTest(
    'without attachments on the plan, Move is not offered',
    open: 'e431',
    online: true,
    plan: 'pro',
    body: (tester, screen) async {
      await screen.untilFound(_title, 'the duplicate banner');
      expect(_move, findsNothing);
      expect(find.text('Open #0425'), findsOneWidget);
    },
  );

  _bannerTest(
    'when the older expense already holds the receipt, Move is the delete '
    'alone, offline too, and goes to the older expense',
    open: 'e431',
    older: _olderWithReceipt(),
    routed: true,
    body: (tester, screen) async {
      final delete = find.text('Delete this duplicate');
      await screen.untilFound(delete, 'the delete button');
      expect(_move, findsNothing);
      expect(find.text(_needsConnection), findsNothing);
      expect(
        tester
            .widget<OutlinedButton>(
              find.ancestor(of: delete, matching: find.byType(OutlinedButton)),
            )
            .onPressed,
        isNotNull,
        reason: 'nothing to fetch, so no connection is needed',
      );

      await tester.tap(delete);
      await screen.untilFound(
        find.text('Delete this duplicate?'),
        'the confirm dialog',
      );
      expect(
        find.textContaining('#0425 already has the receipt, so this expense'),
        findsOneWidget,
      );
      await tester.tap(find.text('Delete'));
      await screen.until(
        () => screen.location == '/expenses/e425',
        'the jump to the older expense',
      );
      await screen.quiet();
      final db = screen.services.db;
      final rows = await tester.runAsync(() => db.select(db.outbox).get());
      expect(
        [for (final r in rows!) '${r.mutationKind} ${r.entityId}'],
        ['delete e431'],
      );
    },
  );

  final download = Completer<void>();
  _bannerTest(
    'the jump to the older expense does not need the banner still there '
    'when the move ends',
    open: 'e431',
    online: true,
    routed: true,
    // The receipt's bytes arrive when the test says; nothing else answers.
    server: MockClient((request) async {
      if (request.url.path.endsWith('/documents/d1/download')) {
        await download.future;
        return http.Response.bytes([1, 2, 3], 200);
      }
      throw http.ClientException('offline (test)');
    }),
    body: (tester, screen) async {
      await screen.untilFound(_move, 'the Move button');
      await tester.tap(_move);
      await screen.untilFound(find.text('Move and delete'), 'the confirm');
      await tester.tap(find.text('Move and delete'));
      await screen.quiet();
      // While the receipt downloads, this expense goes (here a sync says it
      // was deleted; on a device, the move's own delete re-renders the
      // screen before the move's last await returns), and the banner with
      // it.
      await tester.runAsync(
        () => screen.services.expenses.applyUpdateResponse(
          companyId: 'co1',
          serverResponse: ExpenseApi.fromJson({
            ..._newerJson(),
            'is_deleted': true,
            'updated_at': 1765800000,
          }),
        ),
      );
      await screen.until(
        () => find.byType(ExpenseDuplicateBanner).evaluate().isEmpty,
        'the banner to go',
      );
      download.complete();
      await screen.until(
        () => screen.location == '/expenses/e425',
        'the jump to the older expense',
      );
      await screen.quiet();
    },
  );

  final slowDownload = Completer<void>();
  _bannerTest(
    'a move that ends after the user went elsewhere does not pull them back',
    open: 'e431',
    online: true,
    routed: true,
    server: MockClient((request) async {
      if (request.url.path.endsWith('/documents/d1/download')) {
        await slowDownload.future;
        return http.Response.bytes([1, 2, 3], 200);
      }
      throw http.ClientException('offline (test)');
    }),
    body: (tester, screen) async {
      await screen.untilFound(_move, 'the Move button');
      await tester.tap(_move);
      await screen.untilFound(find.text('Move and delete'), 'the confirm');
      await tester.tap(find.text('Move and delete'));
      await screen.quiet();
      // While the receipt downloads, the user opens something else.
      screen.router!.go('/invoices');
      await screen.until(
        () => screen.location == '/invoices',
        'the user going elsewhere',
      );
      slowDownload.complete();
      final db = screen.services.db;
      await screen.quiet();
      expect(screen.location, '/invoices');
      final rows = await tester.runAsync(() => db.select(db.outbox).get());
      expect(
        [for (final r in rows!) r.mutationKind],
        contains('delete'),
        reason: 'the move went through; only the jump was skipped',
      );
    },
  );
}
