import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/design.dart';
import 'package:admin/domain/run_template.dart';
import 'package:admin/ui/features/invoices/widgets/detail/run_template_dialog.dart';

import '../../../../../_localization_helper.dart';

Design _design(String id, String name) => Design(
  id: id,
  name: name,
  isCustom: true,
  isActive: true,
  isTemplate: true,
  isFree: false,
  entities: const ['invoice'],
  template: const DesignTemplate(),
  updatedAt: DateTime.utc(2026, 1, 1, 12),
  createdAt: DateTime.utc(2026, 1, 1, 12),
  archivedAt: null,
  isDeleted: false,
);

/// Pumps a button that opens [RunTemplateDialog] and records what it pops.
Future<List<RunTemplateChoice?>> _open(
  WidgetTester tester,
  List<Design> designs, {
  int count = 1,
  RunTemplatePdfBlock? pdfBlock,
}) async {
  final results = <RunTemplateChoice?>[];
  await tester.pumpWidget(
    MaterialApp(
      theme: buildInTheme(InTheme.light),
      localizationsDelegates: kTestLocalizationsDelegates,
      supportedLocales: kTestSupportedLocales,
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              results.add(
                await showDialog<RunTemplateChoice>(
                  context: context,
                  builder: (_) => RunTemplateDialog(
                    designs: designs,
                    count: count,
                    pdfBlock: pdfBlock,
                  ),
                ),
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return results;
}

void main() {
  testWidgets('no template for the record type says so instead of offering '
      'an empty picker', (tester) async {
    await _open(tester, const []);

    expect(
      find.textContaining('There are no templates for this record type'),
      findsOneWidget,
    );
    expect(find.text('Run'), findsNothing);
    expect(find.text('Close'), findsOneWidget);
  });

  testWidgets('a single template is preselected and Run returns it, with '
      'Send Email off by default', (tester) async {
    final only = _design('t1', 'Statement');
    final results = await _open(tester, [only]);

    await tester.tap(find.text('Run'));
    await tester.pumpAndSettle();

    expect(results, hasLength(1));
    expect(results.single?.template, only);
    expect(results.single?.sendEmail, isFalse);
  });

  testWidgets('Send Email is carried in the choice', (tester) async {
    final results = await _open(tester, [_design('t1', 'Statement')]);

    await tester.tap(find.text('Send Email'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Run'));
    await tester.pumpAndSettle();

    expect(results.single?.sendEmail, isTrue);
  });

  testWidgets('a bulk run names how many records it covers', (tester) async {
    await _open(tester, [_design('t1', 'A'), _design('t2', 'B')], count: 3);

    expect(find.text('3 records selected'), findsOneWidget);
  });

  testWidgets('a user who cannot read the PDF back is locked to Send Email, '
      'and told why', (tester) async {
    final results = await _open(tester, [
      _design('t1', 'Statement'),
    ], pdfBlock: RunTemplatePdfBlock.permission);

    expect(
      find.textContaining('needs the View Reports permission'),
      findsOneWidget,
    );
    // Locked: tapping it changes nothing.
    await tester.tap(find.text('Send Email'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Run'));
    await tester.pumpAndSettle();

    expect(results.single?.sendEmail, isTrue);
  });

  // The outbox decides whether a record can be rendered, not the local
  // `is_dirty` flag, which can outlive its change (invoiceninja/app#249).
  group('runTemplateHold', () {
    late AppDatabase db;
    setUp(() => db = AppDatabase(NativeDatabase.memory()));
    tearDown(() => db.close());

    Future<void> queue(
      String entityType,
      String id, {
      String state = 'pending',
      String kind = 'update',
      String payload = '{}',
    }) => db.outboxDao.enqueue(
      OutboxCompanion.insert(
        companyId: 'co',
        entityType: entityType,
        entityId: id,
        mutationKind: kind,
        payload: payload,
        idempotencyKey: 'k_$entityType$id$state$kind',
        nextAttemptAt: 0,
        createdAt: 0,
        state: Value(state),
      ),
    );

    Future<RunTemplateHold> hold(RunTemplateEntity entity, List<String> ids) =>
        runTemplateHold(
          db.outboxDao,
          companyId: 'co',
          entity: entity,
          ids: ids,
        );

    test('nothing queued: nothing holds the run', () async {
      expect(
        await hold(RunTemplateEntity.invoice, ['a']),
        RunTemplateHold.none,
      );
    });

    test('a change on its way can be waited for', () async {
      await queue('invoice', 'p');
      await queue('invoice', 'f', state: 'in_flight');
      expect(
        await hold(RunTemplateEntity.invoice, ['p']),
        RunTemplateHold.saving,
      );
      expect(
        await hold(RunTemplateEntity.invoice, ['f']),
        RunTemplateHold.saving,
      );
    });

    test('an unconfirmed or refused change waits on the user', () async {
      await queue('invoice', 'u', state: 'unconfirmed');
      await queue('invoice', 'd', state: 'dead');
      expect(
        await hold(RunTemplateEntity.invoice, ['u']),
        RunTemplateHold.needsCheck,
      );
      expect(
        await hold(RunTemplateEntity.invoice, ['d']),
        RunTemplateHold.refused,
      );
    });

    test('the worst hold over the selection wins', () async {
      await queue('invoice', 'p');
      await queue('invoice', 'u', state: 'unconfirmed');
      expect(
        await hold(RunTemplateEntity.invoice, ['a', 'p', 'u']),
        RunTemplateHold.needsCheck,
      );
      // A pending change behind an unconfirmed one of the same record can't
      // go either.
      await queue('invoice', 'u');
      expect(
        await hold(RunTemplateEntity.invoice, ['u']),
        RunTemplateHold.needsCheck,
      );
    });

    test('a comment or a document upload changes no field', () async {
      await queue('invoice', 'c', kind: 'add_comment');
      await queue('invoice', 'c', kind: 'document_upload', state: 'dead');
      expect(
        await hold(RunTemplateEntity.invoice, ['c']),
        RunTemplateHold.none,
      );
    });

    test('another record type with the same id is not this one', () async {
      await queue('invoice', 'b');
      expect(await hold(RunTemplateEntity.quote, ['b']), RunTemplateHold.none);
    });

    test(
      'rows are filed under the EntityType name, not the wire name',
      () async {
        await queue('purchaseOrder', 'po');
        expect(
          await hold(RunTemplateEntity.purchaseOrder, ['po']),
          RunTemplateHold.saving,
        );
      },
    );
  });

  // What Run Template does with a change on its way (invoiceninja/app#249):
  // send it and wait, instead of refusing at once.
  group('awaitRunTemplateHold', () {
    Future<RunTemplateHold> run(
      List<RunTemplateHold> answers, {
      Future<void> Function()? flush,
      Duration wait = const Duration(seconds: 2),
    }) {
      var i = 0;
      return awaitRunTemplateHold(
        hold: () async => answers[i < answers.length - 1 ? i++ : i],
        flush: flush ?? () async {},
        wait: wait,
        poll: const Duration(milliseconds: 5),
      );
    }

    test('sends first, then carries on the moment the change lands', () async {
      var flushed = 0;
      expect(
        await run([
          RunTemplateHold.saving,
          RunTemplateHold.saving,
          RunTemplateHold.none,
        ], flush: () async => flushed++),
        RunTemplateHold.none,
      );
      expect(flushed, 1);
    });

    test('a change that never lands ends the wait still saving', () async {
      final watch = Stopwatch()..start();
      expect(
        await run([
          RunTemplateHold.saving,
        ], wait: const Duration(milliseconds: 60)),
        RunTemplateHold.saving,
      );
      expect(
        watch.elapsed,
        greaterThanOrEqualTo(const Duration(milliseconds: 60)),
      );
    });

    test('a change that turns unconfirmed ends the wait at once', () async {
      expect(
        await run([RunTemplateHold.saving, RunTemplateHold.needsCheck]),
        RunTemplateHold.needsCheck,
      );
    });

    test('a flush that fails (offline) still waits on the outbox', () async {
      expect(
        await run([
          RunTemplateHold.saving,
          RunTemplateHold.none,
        ], flush: () async => throw Exception('offline')),
        RunTemplateHold.none,
      );
    });
  });
}
