import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/ui/core/widgets/sync_first_banner.dart';

import '../../../_localization_helper.dart';
import '../../features/shell/_shell_test_helpers.dart';

/// The "not synced yet" strip shows only when a record really has not synced:
/// online, every new record is a `tmp_` placeholder for about a second, and the
/// strip used to flash over each create.
void main() {
  Widget host(String? id) => MaterialApp(
    theme: buildInTheme(InTheme.light),
    localizationsDelegates: kTestLocalizationsDelegates,
    home: Scaffold(body: SyncFirstBanner(entityId: id)),
  );

  testWidgets('a new record shows nothing at first, and the strip only once '
      'it has stayed unsynced', (tester) async {
    await tester.pumpWidget(host('tmp_1'));
    expect(find.byIcon(Icons.cloud_upload_outlined), findsNothing);

    await tester.pump(
      SyncFirstBanner.appearAfter - const Duration(milliseconds: 100),
    );
    expect(find.byIcon(Icons.cloud_upload_outlined), findsNothing);

    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byIcon(Icons.cloud_upload_outlined), findsOneWidget);
  });

  testWidgets('the server id arriving first means it never shows', (
    tester,
  ) async {
    await tester.pumpWidget(host('tmp_1'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(host('Wpmbk5ezJn'));
    await tester.pump(SyncFirstBanner.appearAfter);
    expect(find.byIcon(Icons.cloud_upload_outlined), findsNothing);
  });

  testWidgets('another unsynced record starts its own wait', (tester) async {
    await tester.pumpWidget(host('tmp_1'));
    await tester.pump(SyncFirstBanner.appearAfter);
    expect(find.byIcon(Icons.cloud_upload_outlined), findsOneWidget);

    await tester.pumpWidget(host('tmp_2'));
    expect(find.byIcon(Icons.cloud_upload_outlined), findsNothing);
    await tester.pump(SyncFirstBanner.appearAfter);
    expect(find.byIcon(Icons.cloud_upload_outlined), findsOneWidget);
  });

  // invoiceninja/app#246: an editor still on a new invoice's `tmp_` id after
  // its create landed (the user was in the form) said it had not synced, over
  // a Sync now with nothing to send.
  testWidgets('a record whose create already landed says nothing', (
    tester,
  ) async {
    final fixture = await buildFixture(
      companies: [const FakeCompany(id: 'co1', name: 'Co')],
      closeStreamsSynchronously: true,
    );
    addTearDown(fixture.dispose);
    await tester.runAsync(
      () => fixture.services.db.idRemapDao.remember(
        entityType: 'invoice',
        tempId: 'tmp_1',
        realId: 'Wpmbk5ezJn',
        now: 0,
      ),
    );
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        const Scaffold(body: SyncFirstBanner(entityId: 'tmp_1')),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pump(SyncFirstBanner.appearAfter);
    expect(find.byIcon(Icons.cloud_upload_outlined), findsNothing);
    expect(find.text('Sync now'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  group('says what is happening to the record', () {
    Future<(ShellFixture, int)> queued(WidgetTester tester) async {
      final fixture = await buildFixture(
        companies: [const FakeCompany(id: 'co1', name: 'Co')],
        closeStreamsSynchronously: true,
      );
      addTearDown(fixture.dispose);
      final id = await tester.runAsync(
        () => fixture.services.db
            .into(fixture.services.db.outbox)
            .insert(
              OutboxCompanion.insert(
                companyId: 'co1',
                entityType: 'invoice',
                entityId: 'tmp_1',
                mutationKind: 'create',
                payload: '{}',
                idempotencyKey: 'k1',
                createdAt: 0,
                nextAttemptAt: DateTime.now().millisecondsSinceEpoch,
              ),
            ),
      );
      return (fixture, id!);
    }

    Future<void> show(WidgetTester tester, ShellFixture fixture) async {
      await tester.pumpWidget(
        wrapWithShell(
          fixture.services,
          const Scaffold(body: SyncFirstBanner(entityId: 'tmp_1')),
        ),
      );
      await tester.pump(SyncFirstBanner.appearAfter);
    }

    Future<void> set(
      WidgetTester tester,
      ShellFixture fixture,
      int id, {
      required String state,
      Duration due = Duration.zero,
    }) async {
      final db = fixture.services.db;
      await tester.runAsync(
        () => (db.update(db.outbox)..where((o) => o.id.equals(id))).write(
          OutboxCompanion(
            state: Value(state),
            nextAttemptAt: Value(
              DateTime.now().add(due).millisecondsSinceEpoch,
            ),
          ),
        ),
      );
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
    }

    testWidgets('no Sync button over one already on its way', (tester) async {
      final (fixture, id) = await queued(tester);
      await show(tester, fixture);
      await set(tester, fixture, id, state: 'in_flight');
      expect(find.text('Saving to the server…'), findsOneWidget);
      expect(find.byType(TextButton), findsNothing);

      await set(
        tester,
        fixture,
        id,
        state: 'pending',
        due: const Duration(minutes: 1),
      );
      expect(find.text('Sync now'), findsOneWidget);
      expect(find.textContaining('sent again shortly'), findsOneWidget);

      await set(tester, fixture, id, state: 'unconfirmed');
      expect(find.text('Outbox'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
