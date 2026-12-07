import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/assistant_work.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/services/assistant/assistant_device_records.dart';
import 'package:admin/data/services/connectivity_watcher.dart';
import 'package:admin/data/services/token_storage.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_project_invoice.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_write_runner.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';

/// What the assistant's task, project and archive changes take from the app
/// itself.
void main() {
  late AppDatabase db;
  late Services services;

  Future<void> company(Map<String, Object?> settings) =>
      db.companiesDao.upsertAll([
        CompaniesCompanion.insert(
          id: 'co',
          name: 'Co',
          displayName: const Value('Co'),
          settings: jsonEncode({'name': 'Co', 'currency_id': '1', ...settings}),
          permissions: '',
          accountId: 'acct',
          token: 'tok',
          updatedAt: 1700000000,
        ),
      ]);

  Future<void> client(
    String id, {
    Map<String, Object?> settings = const {},
    int? archivedAt,
    bool deleted = false,
  }) => db.clientDao.upsert(
    ClientsCompanion.insert(
      id: id,
      companyId: 'co',
      updatedAt: 1,
      payload: jsonEncode({'id': id, 'name': 'Acme', 'settings': settings}),
      name: 'Acme',
      number: id,
      email: '',
      displayName: 'Acme',
      balance: '0',
      archivedAt: Value(archivedAt),
      isDeleted: Value(deleted),
    ),
  );

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    services = Services.build(
      db: db,
      tokenStorage: InMemoryTokenStorage(),
      connectivityWatcher: ConnectivityWatcher.fixed(online: false),
    );
  });
  tearDown(() async {
    await services.auth.dispose();
    await db.close();
  });

  group('a new task', () {
    test(
      'is rated and rounded as its client is, else as the company',
      () async {
        await company({
          'default_task_rate': 60,
          'task_round_to_nearest': 900,
          'task_round_up': false,
        });
        await client(
          'C1',
          settings: {'default_task_rate': 80, 'currency_id': '3'},
        );
        await db.taskStatusDao.upsert(
          TaskStatusesCompanion.insert(
            id: 'S1',
            companyId: 'co',
            updatedAt: 1,
            payload: '{}',
            name: const Value('Backlog'),
          ),
        );

        final none = await assistantTaskDefaults(
          services,
          companyId: 'co',
          clientId: '',
        );
        expect((num.parse(none.rate), none.currencyId), (60, '1'));
        expect((none.roundSeconds, none.roundUp), (900, false));
        expect(none.statuses, {'S1': 'Backlog'});

        final own = await assistantTaskDefaults(
          services,
          companyId: 'co',
          clientId: 'C1',
        );
        expect((num.parse(own.rate), own.currencyId), (80, '3'));
        expect((own.roundSeconds, own.roundUp), (900, false));
      },
    );

    test('with no settings is not rounded', () async {
      await company({});
      final d = await assistantTaskDefaults(
        services,
        companyId: 'co',
        clientId: '',
      );
      expect((d.roundSeconds, d.roundUp), (1, true));
    });
  });

  test(
    'a client\'s setting is its own, its group\'s or the company\'s, and not '
    'known where this device can\'t tell',
    () async {
      Future<bool?> on(String clientId) => assistantClientSetting(
        services,
        companyId: 'co',
        clientId: clientId,
        key: 'send_email_on_mark_paid',
      );
      Future<void> grouped(String id) => db.clientDao.upsert(
        ClientsCompanion.insert(
          id: id,
          companyId: 'co',
          groupSettingsId: const Value('G1'),
          updatedAt: 1,
          payload: jsonEncode({'id': id, 'group_settings_id': 'G1'}),
          name: 'Acme',
          number: id,
          email: '',
          displayName: 'Acme',
          balance: '0',
        ),
      );
      await company({'send_email_on_mark_paid': false});
      await client('C1');
      await client('C2', settings: {'send_email_on_mark_paid': true});
      await grouped('C3');
      expect((await on('C1'), await on('C2')), (false, true));
      // A client, then a group, this device doesn't hold.
      expect((await on('NONE'), await on('C3')), (null, null));

      await db.groupSettingDao.upsertAll([
        GroupSettingsCompanion.insert(
          id: 'G1',
          companyId: 'co',
          name: 'Retail',
          updatedAt: 1,
          payload: jsonEncode({
            'id': 'G1',
            'settings': {'send_email_on_mark_paid': true},
          }),
        ),
      ]);
      expect(await on('C3'), isTrue);
    },
  );

  group('a project\'s lines', () {
    const start = 1796288400;
    final project = {
      'id': 'P1',
      'name': 'Airship',
      'client_id': 'C1',
      'task_rate': 0,
    };
    Map<String, Object?> task(String id, {num rate = 0, int seconds = 5400}) =>
        {
          'id': id,
          'number': '00$id',
          'description': 'Rigging',
          'client_id': 'C1',
          'project_id': 'P1',
          'rate': rate,
          'time_log': jsonEncode([
            [start, start + seconds, '', true],
          ]),
        };
    const expense = {
      'id': 'E1',
      'number': '0001',
      'client_id': 'C1',
      'project_id': 'P1',
      'amount': 40,
      'should_be_invoiced': true,
      'public_notes': 'Taxi',
      'tax_name1': 'VAT',
      'tax_rate1': 10,
    };

    Future<List<Map<String, Object?>>> lines({
      List<Map<String, Object?>>? tasks,
      List<Map<String, Object?>> expenses = const [],
    }) => assistantProjectLines(
      services,
      companyId: 'co',
      project: project,
      tasks: tasks ?? [task('T1')],
      expenses: expenses,
    );

    test('are the ones its own Invoice Project makes, and what is sent of them '
        'may be', () async {
      await company({'default_task_rate': 60});
      await client('C1', settings: {'default_task_rate': 80});
      final made = await lines(
        tasks: [task('T1'), task('T2', rate: 100, seconds: 3600)],
        expenses: [expense],
      );
      expect(
        [
          for (final l in made)
            (
              l['expense_id'] ?? l['task_id'],
              num.parse('${l['quantity']}'),
              num.parse('${l['cost']}'),
              l['notes'],
              l['type_id'],
            ),
        ],
        [
          ('E1', 1, 40, 'Taxi', '1'),
          // At the client's rate, and its own.
          ('T1', 1.5, 80, 'Rigging', '2'),
          ('T2', 1, 100, 'Rigging', '2'),
        ],
      );
      expect((made.first['tax_name1'], made.first['tax_rate1']), ('VAT', '10'));

      final plan = planProjectInvoice(project, lines: made);
      expect(plan.problem, isNull);
      expect(checkMcpFloor(plan.call(), tool: 'invoice_project'), isNull);
      expect((plan.taskIds, plan.expenseIds).toString(), '([T1, T2], [E1])');
    });

    test('are no guess, for a client this device doesn\'t hold', () async {
      await company({});
      await expectLater(lines(), throwsA(isA<AssistantReadFailed>()));
    });
  });

  test(
    'many records are brought up to date by a list, not one by one',
    () async {
      Future<(List<String>, List<int>)> run(int count, {int pages = 9}) async {
        final byId = <String>[];
        final listed = <int>[];
        await assistantRefresh(
          [for (var i = 0; i < count; i++) 'T$i'],
          byId: (ids) async => byId.addAll(ids),
          page: (page) async {
            listed.add(page);
            if (pages == 0) throw Exception('Offline.');
            return page < pages;
          },
        );
        return (byId, listed);
      }

      expect((await run(0)).toString(), '([], [])');
      final few = await run(10);
      expect((few.$1.length, few.$2.length), (10, 0));
      // A page is fifty.
      expect((await run(11)).toString(), '([], [1])');
      expect((await run(50)).toString(), '([], [1])');
      expect((await run(100)).toString(), '([], [1, 2])');
      expect((await run(100, pages: 1)).toString(), '([], [1])');
      expect((await run(100, pages: 0)).toString(), '([], [1])');
    },
  );

  group('undoing an archive', () {
    Future<AssistantUndone> undo(
      List<String> ids, {
      bool restore = true,
      Set<String> keep = const {},
    }) => undoAssistantArchive(
      services,
      AssistantDeviceRecords(db),
      companyId: 'co',
      doc: AssistantDoc.client,
      ids: ids,
      restore: restore,
      keep: keep,
    );

    Future<List<String>> queued() async => [
      for (final row in await db.select(db.outbox).get())
        '${row.mutationKind} ${row.entityType} ${row.entityId}',
    ];

    test('restores what is still archived, and nothing else', () async {
      await company({});
      await client('A', archivedAt: 5);
      await client('B');
      // Deleted since: a restore would bring it back.
      await client('C', archivedAt: 5, deleted: true);
      // To restore it could charge its card.
      await client('D', archivedAt: 5);
      final undone = await undo(['A', 'B', 'C', 'D', 'GONE'], keep: {'D'});
      expect(undone.ids, ['A']);
      expect(undone.left, {
        'B': 'assistant_skip_not_archived',
        'C': 'assistant_skip_deleted',
        'D': 'assistant_restore_charges',
        'GONE': 'assistant_skip_not_found',
      });
      expect(await queued(), ['restore client A']);
      expect(
        await AssistantDeviceRecords(
          db,
        ).states('co', AssistantDoc.client, ['A']),
        {'A': (archived: false, deleted: false)},
      );
      // Once.
      expect((await undo(['A', 'B', 'C'])).ids, isEmpty);
    });

    test('of a restore archives it again', () async {
      await company({});
      await client('A');
      await client('B', archivedAt: 5);
      final undone = await undo(['A', 'B'], restore: false);
      expect(undone.ids, ['A']);
      expect(undone.left, {'B': 'assistant_skip_archived'});
      expect(await queued(), ['archive client A']);
    });
  });
}
