import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/domain/project.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/data/models/value/currency.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/models/value/datetime_format.dart';
import 'package:admin/domain/assistant/assistant_device_records.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_project_invoice.dart';
import 'package:admin/domain/assistant/assistant_record.dart';
import 'package:admin/domain/assistant/assistant_suggestions.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/ui/features/assistant/assistant_reply.dart';
import 'package:admin/ui/features/assistant/assistant_view_model.dart';
import 'package:admin/ui/features/assistant/assistant_write_card.dart';
import 'package:admin/utils/formatting.dart';

import '../../../_localization_helper.dart';

/// Around noon, on this device's clock, so its day is the same wherever the
/// tests run.
final _now = DateTime(2026, 12, 4, 12, 30);

int _s(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

Currency _currency(String id, String code, String symbol) => Currency(
  id: id,
  name: code,
  code: code,
  symbol: symbol,
  precision: 2,
  thousandSeparator: ',',
  decimalSeparator: '.',
  swapCurrencySymbol: false,
  exchangeRate: Decimal.one,
);

final _formatter = Formatter(
  settings: const CompanyFormatSettings(
    currencyId: '1',
    countryId: '840',
    dateFormatId: 'X',
    useCommaAsDecimalPlace: false,
    showCurrencyCode: false,
    enableMilitaryTime: false,
    locale: '',
  ),
  currencies: {
    '1': _currency('1', 'USD', r'$'),
    '3': _currency('3', 'EUR', '€'),
  },
  countries: const {},
  dateFormats: const {'X': DatetimeFormat(id: 'X', format: 'yyyy-MM-dd')},
);

AssistantWriteCard _write(String tool, Map<String, Object?> input) =>
    AssistantWriteCard(
      AssistantPendingWrite(
        toolUseId: 'tu_1',
        name: tool,
        call: mapAssistantToolCall(
          tool,
          input,
          phase: AssistantPhase.pitchWrites,
          today: const Date(2026, 12, 4),
        ),
        input: input,
        tainted: const {},
      ),
    );

/// A task or a project to add.
AssistantWriteCard _adds(
  String tool,
  Map<String, Object?> input, {
  Map<String, Map<Object?, Object?>> refs = const {},
  AssistantTaskDefaults task = const AssistantTaskDefaults(
    userId: 'u1',
    people: {'u1': 'Sam', 'u2': 'Jane Doe'},
    statuses: {'S1': 'Backlog'},
    rate: '60',
    currencyId: '3',
  ),
}) {
  final card = _write(tool, input);
  return card
    ..data = AssistantCardData(
      record: planRecord(
        kAssistantRecords[tool]!,
        AssistantRecordInputs(
          data: card.write.call.data,
          today: const Date(2026, 12, 4),
          defaults: const AssistantRecordDefaults(currencyId: '1'),
          refs: refs,
          now: _now,
          task: task,
        ),
      ),
    );
}

/// A change to several [records].
AssistantWriteCard _bulk(
  String tool,
  Map<String, Object?> input,
  List<Map<String, Object?>> records, {
  bool mayEdit = true,
}) {
  final card = _write(tool, input);
  final (:doc, :kind) = assistantBulkOf(tool, card.write.call)!;
  return card
    ..data = AssistantCardData(
      plan: planBulk(
        kind,
        [for (final id in card.write.call.data['ids']! as List) '$id'],
        {for (final r in records) '${r['id']}': AssistantDocFacts.fromJson(r)},
        AssistantPlanChecks(
          mayEdit: (_) => mayEdit,
          filesEInvoices: false,
          isVerifactu: false,
        ),
        doc: doc,
        now: _now,
      ),
      clients: const {
        'A': AssistantClientInfo(name: 'Acme', currencyId: '3'),
        'C1': AssistantClientInfo(name: 'Acme', currencyId: '3'),
      },
    );
}

Future<({List<String> opened, List<Object> edited, List<String?> approved})>
_pump(
  WidgetTester tester,
  AssistantWriteCard card, {
  Future<AssistantUndone?> Function()? onUndo,
  VoidCallback? onChanged,
}) async {
  final opened = <String>[];
  final edited = <Object>[];
  final approved = <String?>[];
  await tester.pumpWidget(
    MaterialApp(
      theme: buildInTheme(InTheme.light),
      localizationsDelegates: kTestLocalizationsDelegates,
      supportedLocales: kTestSupportedLocales,
      home: Scaffold(
        body: SingleChildScrollView(
          child: StatefulBuilder(
            builder: (context, setState) => AssistantWriteCardView(
              key: ValueKey(card),
              card: card,
              formatter: _formatter,
              onOpenRecord: (path, id) => opened.add('$path/$id'),
              onApprove: approved.add,
              onDecline: () {},
              onEditInForm: edited.add,
              onUndo: onUndo,
              onChanged: () => setState(() => onChanged?.call()),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return (opened: opened, edited: edited, approved: approved);
}

void _has(List<String> texts) {
  for (final text in texts) {
    expect(find.text(text), findsOneWidget, reason: text);
  }
}

bool _enabled(WidgetTester tester, String label) =>
    tester
        .widget<FilledButton>(find.widgetWithText(FilledButton, label))
        .onPressed !=
    null;

Future<T> _edit<T>(WidgetTester tester, AssistantWriteCard card) async {
  final r = await _pump(tester, card);
  await tester.ensureVisible(find.text('Edit in form'));
  await tester.tap(find.text('Edit in form'));
  return r.edited.single as T;
}

void main() {
  const refs = {
    'project_id': {'id': 'P1', 'name': 'Airship', 'client_id': 'C1'},
    'client_id': {'id': 'C1', 'name': 'Acme'},
  };

  group('a new task', () {
    AssistantWriteCard worked(Map<String, Object?> time) =>
        _adds('create_task', {
          'description': 'Logo sketches',
          'project_id': 'P1',
          'client_id': 'C1',
          'status': 'backlog',
          'assigned_to': 'Jane',
          'due_date': '2026-12-31',
          ...time,
        }, refs: refs);

    testWidgets('shows its time as the task itself will, and that no timer '
        'runs', (tester) async {
      await _pump(
        tester,
        worked({
          'time_date': '2026-12-03',
          'start_time': '09:00',
          'end_time': '11:30',
        }),
      );
      _has([
        'Logo sketches',
        'Acme',
        'Airship',
        '2:30 · 2026-12-03 9:00 AM – 11:30 AM',
        '€60.00',
        'Backlog',
        'Jane Doe',
        '2026-12-31',
        'No timer is started.',
        'Jane Doe may be emailed about it',
        'Only changes your account. To undo: archive or delete the task from '
            'its own screen.',
      ]);
      expect(find.text('Timer'), findsNothing);
      expect(_enabled(tester, 'Create Task'), isTrue);
    });

    testWidgets('past midnight names both days', (tester) async {
      await _pump(
        tester,
        worked({
          'time_date': '2026-12-02',
          'start_time': '22:00',
          'end_time': '01:15',
        }),
      );
      _has(['3:15 · 2026-12-02 10:00 PM – 2026-12-03 1:15 AM']);
    });

    testWidgets('says when its timer starts', (tester) async {
      await _pump(tester, worked({'start_timer': true}));
      _has(['Timer', 'Starts when you approve']);
      expect(find.text('No timer is started.'), findsNothing);
    });

    testWidgets('that can\'t be logged says why, and can\'t be approved', (
      tester,
    ) async {
      final card = worked({'start_time': '12:00', 'end_time': '20:00'});
      await _pump(tester, card);
      _has(["That time can't be logged"]);
      expect(card.approvable, isFalse);
      expect(card.blockedText, contains('not over yet'));
      expect(_enabled(tester, 'Create Task'), isFalse);
      expect(find.text('Edit in form'), findsNothing);
    });

    testWidgets('opens in its form as the card shows it', (tester) async {
      final task = await _edit<Task>(
        tester,
        worked({
          'time_date': '2026-12-03',
          'start_time': '09:00',
          'end_time': '11:30',
          'billable': false,
        }),
      );
      expect(
        (task.description, task.clientId, task.projectId, task.statusId),
        ('Logo sketches', 'C1', 'P1', 'S1'),
      );
      expect(
        (task.assignedUserId, task.dueDate),
        ('u2', const Date(2026, 12, 31)),
      );
      final entry = task.timeLog.single;
      expect(
        (_s(entry.start!), _s(entry.stop!), entry.billable),
        (
          _s(DateTime(2026, 12, 3, 9)),
          _s(DateTime(2026, 12, 3, 11, 30)),
          false,
        ),
      );

      final running = await _edit<Task>(tester, worked({'start_timer': true}));
      expect(running.isRunning, isTrue);
    });

    testWidgets('a timer runs in its form from the tap, not from when its card '
        'was drawn', (tester) async {
      final r = await _pump(tester, worked({'start_timer': true}));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      final tapped = DateTime.now();
      await tester.ensureVisible(find.text('Edit in form'));
      await tester.tap(find.text('Edit in form'));
      final start = (r.edited.single as Task).timeLog.single.start!;
      expect(start.isBefore(tapped), isFalse);
    });
  });

  group('a new project', () {
    final input = {
      'name': 'Website',
      'client_id': 'C1',
      'due_date': '2026-12-31',
      'budgeted_hours': 40,
      'task_rate': 95.5,
      'notes': 'Quietly',
    };

    testWidgets('shows all it is saved with', (tester) async {
      await _pump(tester, _adds('create_project', input, refs: refs));
      _has(['Website', 'Acme', '2026-12-31', '40', r'$95.50', 'Quietly']);
    });

    testWidgets('opens in its form as the card shows it', (tester) async {
      final project = await _edit<Project>(
        tester,
        _adds('create_project', input, refs: refs),
      );
      expect((project.name, project.clientId), ('Website', 'C1'));
      expect((project.budgetedHours, '${project.taskRate}'), (40, '95.5'));
      expect((project.privateNotes, project.publicNotes), ('Quietly', ''));
    });
  });

  group('timers', () {
    Map<String, Object?> task(String id, {DateTime? since, int? minutes}) => {
      'id': id,
      'number': '00$id',
      'description': 'Rigging',
      'client_id': 'C1',
      'time_log': jsonEncode([
        if (minutes != null)
          [_s(_now) - 36000, _s(_now) - 36000 + minutes * 60, '', true],
        if (since != null) [_s(since), 0, '', true],
      ]),
    };

    testWidgets('a start names each task, and the time on it', (tester) async {
      await _pump(
        tester,
        _bulk(
          'start_tasks',
          {
            'task_ids': ['1', '2', '3'],
          },
          [
            task('1'),
            task('2', minutes: 80),
            task('3', since: _now.subtract(const Duration(minutes: 5))),
          ],
        ),
      );
      _has([
        '2 tasks',
        'Starts the clock now. Other timers keep running.',
        '001 · Rigging · Acme',
        '0:00',
        '1:20',
        'Skipped: Already running',
        'Start 2 timers',
      ]);
    });

    testWidgets('a stop shows the time so far, and that it goes on', (
      tester,
    ) async {
      final card = _bulk(
        'stop_tasks',
        {
          'task_ids': ['1'],
        },
        [
          task(
            '1',
            minutes: 600 ~/ 10,
            since: _now.subtract(const Duration(minutes: 83)),
          ),
        ],
      );
      await _pump(tester, card);
      // This run of it, not the hour before.
      _has(['1:23', 'The clock runs until you approve.']);

      card
        ..state = AssistantWriteState.done
        ..outcome = const AssistantWriteOutcome(
          status: AssistantWriteStatus.done,
          modelText: '',
          recordIds: ['1'],
          numbers: {'1': '001'},
          times: {'1': Duration(minutes: 90)},
        );
      final r = await _pump(tester, card);
      await tester.pumpAndSettle();
      _has([
        'Stopped the timer for 1 task',
        '001 · Acme · 1:30',
        'To undo: start it again, or change the time on the task.',
      ]);
      await tester.tap(find.text('001 · Acme · 1:30'));
      expect(r.opened, ['tasks/1']);
    });
  });

  group('billing a project', () {
    AssistantWriteCard card({
      List<Map<String, Object?>>? lines,
      List<AssistantUnbilledWork> leftOut = const [],
      Set<AssistantDoc> ownOnly = const {},
      bool portal = false,
    }) => _write('invoice_project', {'project_id': 'P1'})
      ..data = AssistantCardData(
        project: planProjectInvoice(
          const {'id': 'P1', 'name': 'Airship', 'client_id': 'C1'},
          lines:
              lines ??
              [
                {
                  'notes': 'Taxi',
                  'cost': '40',
                  'quantity': '1',
                  'expense_id': 'E1',
                  'product_key': 'Travel',
                },
                {
                  'notes': '<div class="project-header">Airship</div>Rigging',
                  'cost': '100',
                  'quantity': '1.5',
                  'type_id': '2',
                  'task_id': 'T1',
                },
              ],
          leftOut: leftOut,
          ownOnly: ownOnly,
        ),
        create: AssistantCreateDefaults(
          clientName: 'Acme',
          clientCurrencyId: '3',
          taxTiers: const [('VAT', '10')],
          updatesProducts: true,
          portalTasks: portal,
        ),
        clients: const {
          'C1': AssistantClientInfo(name: 'Acme', currencyId: '3'),
        },
      );

    testWidgets('lists what is billed and its total', (tester) async {
      final c = card(
        leftOut: [
          (
            doc: AssistantDoc.task,
            id: 'T2',
            label: '0042',
            reasonKey: 'assistant_task_stop_first',
          ),
        ],
      );
      final r = await _pump(tester, c);
      _has([
        'INVOICE PROJECT',
        'Airship',
        'Taxi',
        '€40.00',
        '1.5 × €100.00',
        '€150.00',
        // Its taxes, and all of it.
        '€19.00',
        '€209.00',
        'Task 0042',
        'Skipped: Its timer is running. Stop it first.',
        'Marks its time and expenses as billed. To undo: delete the draft, '
            'and its time and expenses can be billed again.',
      ]);
      // The record's own text, never its markup.
      expect(find.textContaining('<div'), findsNothing);
      expect(find.textContaining('Rigging'), findsOneWidget);
      expect(find.textContaining('Acme ·'), findsOneWidget);
      // The server updates no products from work billed.
      expect(find.textContaining('also updates'), findsNothing);
      expect(find.textContaining('portal'), findsNothing);
      expect(find.text('Edit in form'), findsNothing);
      await tester.ensureVisible(find.text('Create invoice'));
      await tester.tap(find.text('Create invoice'));
      expect(r.approved, ['209']);
      expect(c.doc, AssistantDoc.invoice);
    });

    testWidgets('a client who sees it in their portal is flagged', (
      tester,
    ) async {
      await _pump(tester, card(portal: true));
      _has([
        "Your client's portal lists tasks, so they can open and pay this draft "
            'there',
      ]);
    });

    testWidgets('of a user who sees only their own work says so', (
      tester,
    ) async {
      await _pump(tester, card(ownOnly: {AssistantDoc.task}));
      _has([
        "You can see only your own tasks, so nobody else's time is billed",
      ]);
    });

    testWidgets('that has nothing to bill says so, and can\'t be approved', (
      tester,
    ) async {
      final c = card(lines: const []);
      await _pump(tester, c);
      _has([
        'Nothing to bill: no unbilled time, and no expenses marked to be billed',
      ]);
      expect(_enabled(tester, 'Create invoice'), isFalse);
      expect(c.approvable, isFalse);
      expect(c.blockedText, contains('nothing to bill'));
    });

    testWidgets('its receipt opens the invoice and deletes the draft', (
      tester,
    ) async {
      final c = card()
        ..state = AssistantWriteState.done
        ..outcome = const AssistantWriteOutcome(
          status: AssistantWriteStatus.done,
          modelText: '',
          recordIds: ['I9'],
          numbers: {'I9': '0044'},
          createdAmount: '209',
        );
      final r = await _pump(tester, c);
      await tester.pumpAndSettle();
      _has(['Invoice saved as a draft', 'Saved with a total of €209.00']);
      await tester.tap(find.textContaining('Invoice 0044'));
      expect(r.opened, ['invoices/I9']);
    });
  });

  group('archives', () {
    AssistantWriteCard card(
      String type, {
      String tool = 'archive_records',
      Map<String, Object?> more = const {},
      List<String> ids = const ['A', 'B'],
    }) => _bulk(
      tool,
      {'record_type': type, 'record_ids': ids},
      [
        for (final id in ids)
          {
            'id': id,
            'name': 'Acme $id',
            'number': '00$id',
            'balance': '100',
            'amount': '100',
            'status_id': '2',
            if (tool == 'restore_records') 'archived_at': 5,
            ...more,
          },
      ],
    );

    testWidgets('are named for what they take, each record by name', (
      tester,
    ) async {
      await _pump(tester, card('client'));
      _has([
        '2 clients',
        'Archive 2 clients',
        '00A · Acme A',
        // What it owes, in its own currency.
        '€100.00',
        'Takes it out of your lists. Nothing is deleted.',
        'Its reminders and recurring invoices stop while it is archived. What '
            'it owes stays owed, and its invoices on auto-bill can still '
            'charge its card.',
        // Undo is refused where that could charge one.
        'Only changes your account. To undo: restore it from its own screen.',
      ]);

      await _pump(tester, card('vendor', ids: const ['A']));
      _has(['1 vendor']);
      expect(find.widgetWithText(FilledButton, 'Archive'), findsOneWidget);
      expect(find.textContaining('reminders'), findsNothing);
      _has(['Only changes your account. You can undo it.']);
    });

    testWidgets('a restore that starts emails again says so', (tester) async {
      await _pump(tester, card('client', tool: 'restore_records'));
      _has([
        'Restore 2 clients',
        'Its reminders and recurring invoices start again, so emails may go out',
        'Automatic emails to your clients can start again. You can undo it.',
      ]);
      expect(
        find.text('Only changes your account. You can undo it.'),
        findsNothing,
      );
      await _pump(tester, card('project', tool: 'restore_records'));
      _has(['Only changes your account. You can undo it.']);
    });

    testWidgets('are undone from their receipt, once', (tester) async {
      final c = card('client')
        ..state = AssistantWriteState.done
        ..outcome = const AssistantWriteOutcome(
          status: AssistantWriteStatus.done,
          modelText: '',
          recordIds: ['A', 'B'],
          numbers: {'A': 'Acme A', 'B': 'Acme B'},
        );
      var answers = <AssistantUndone?>[
        null,
        (ids: ['A', 'B'], left: {}),
      ];
      var asked = 0;
      await _pump(
        tester,
        c,
        onUndo: () async {
          asked++;
          return answers.removeAt(0);
        },
      );
      await tester.pumpAndSettle();
      _has(['Archived 2 clients', 'Acme A', 'Undo']);
      // It couldn't be: still there to try.
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(c.undone, isFalse);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      _has(['Undone.']);
      expect(find.text('Undo'), findsNothing);
      expect(find.text('Acme A'), findsNothing);
      expect((asked, c.undone), (2, true));
      answers = [];
    });

    testWidgets('undone for some says how many, and which were left', (
      tester,
    ) async {
      final c = card('client')
        ..state = AssistantWriteState.done
        ..outcome = const AssistantWriteOutcome(
          status: AssistantWriteStatus.done,
          modelText: '',
          recordIds: ['A', 'B'],
          numbers: {'A': 'Acme A', 'B': 'Acme B'},
        );
      final r = await _pump(
        tester,
        c,
        onUndo: () async =>
            (ids: ['A'], left: {'B': 'assistant_restore_charges'}),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      _has([
        'Undone for 1 of 2.',
        "Not undone: Restoring it could charge your client's card. Do it from "
            'its own screen.',
      ]);
      expect(find.text('Undone.'), findsNothing);
      expect(find.text('Acme A'), findsNothing);
      await tester.tap(find.text('Acme B'));
      expect(r.opened, ['clients/B']);
    });

    testWidgets('of an invoice on auto-bill say it isn\'t charged', (
      tester,
    ) async {
      const note =
          "It isn't auto-billed while it is archived. To auto-bill it again, "
          'restore it from its own screen.';
      await _pump(
        tester,
        card('invoice', more: const {'auto_bill_enabled': true}),
      );
      _has([
        note,
        'Only changes your account. To undo: restore it from its own screen.',
      ]);
      await _pump(tester, card('invoice'));
      expect(find.text(note), findsNothing);
      _has(['Only changes your account. You can undo it.']);
    });
  });

  testWidgets('sending a draft on auto-bill says whose card it can charge', (
    tester,
  ) async {
    for (final on in [true, false]) {
      await _pump(
        tester,
        _bulk(
          'mark_invoices_sent',
          {
            'invoice_ids': ['A'],
          },
          [
            {
              'id': 'A',
              'number': '0042',
              'client_id': 'C1',
              'status_id': '1',
              'amount': '100',
              'balance': '0',
              'auto_bill_enabled': on,
            },
          ],
        ),
      );
      final note = find.textContaining(
        "Auto-bill is on: the client's saved card can be charged when it's due",
      );
      expect(note, on ? findsOneWidget : findsNothing);
      if (!on) continue;
      // Amber: money is taken without another tap.
      expect(tester.widget<Text>(note).style!.color, InTheme.light.warning);
    }
  });

  group('the model reads of a task', () {
    Map<String, Object?> row(Map<String, Object?> task) {
      final p =
          AssistantResultProjector(
            clientLookup: (_) => const AssistantClientInfo(name: 'Acme'),
            nameLookup: (type, id) => type == 'task_status' ? 'Doing' : null,
            companyCurrencyId: '1',
            userId: 'u1',
            now: () => _now,
          ).project(const McpCall(tool: 'tasks', operation: 'index'), {
            'data': [task],
          });
      final out = (jsonDecode(p.modelJson) as Map)['rows'] as List;
      expect(out.single, p.rows.single);
      return p.rows.single;
    }

    final json = {
      'id': 'T1',
      'number': '0042',
      'description': 'Rigging',
      'client_id': 'C1',
      'project_id': 'P1',
      'project': {'name': 'Airship', 'private_notes': 'hush'},
      'status_id': 'S1',
      'user_id': 'u1',
      'assigned_user_id': '',
      'invoice_id': '',
      'rate': 60,
      'archived_at': 0,
      'custom_value1': 'secret',
      'time_log': jsonEncode([
        [_s(_now) - 7200, _s(_now) - 3600, 'lunch with Bob', true],
        [_s(_now) - 1800, 0, '', true],
      ]),
    };

    test('its time, status and whether it runs, and nobody\'s name', () {
      expect(row(json), {
        'id': 'T1',
        'number': '0042',
        'client_id': 'C1',
        'project_id': 'P1',
        'rate': 60,
        'client_name': 'Acme',
        'currency_id': '1',
        'project_name': 'Airship',
        'status': 'Doing',
        'description': 'Rigging',
        'time': '1:30',
        'running': true,
        'mine': true,
      });
    });

    test('whose it is, only where it is the user\'s', () {
      expect(row({...json, 'assigned_user_id': 'u2'}), isNot(contains('mine')));
      expect(
        row({...json, 'assigned_user_id': 'u1', 'user_id': 'u2'}),
        containsPair('mine', true),
      );
      expect(row({...json, 'invoice_id': 'I1'}), containsPair('billed', true));
      // Booked ahead is not worked.
      expect(
        row({
          ...json,
          'time_log': jsonEncode([
            [_s(_now) + 3600, _s(_now) + 7200, '', true],
          ]),
        })['time'],
        '0:00',
      );
    });

    testWidgets('and the reply lists it', (tester) async {
      final opened = <String>[];
      final projection =
          AssistantResultProjector(
            clientLookup: (_) => const AssistantClientInfo(name: 'Acme'),
            now: () => _now,
          ).project(const McpCall(tool: 'tasks', operation: 'index'), {
            'data': [json],
          });
      await tester.pumpWidget(
        MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          home: Scaffold(
            body: AssistantResultRows(
              projection: projection,
              formatter: _formatter,
              onOpenRecord: (path, id) => opened.add('$path/$id'),
            ),
          ),
        ),
      );
      _has(['1:30']);
      expect(find.textContaining('Running · Acme · Airship'), findsOneWidget);
      await tester.tap(find.text('1:30'));
      expect(opened, ['tasks/T1']);
    });
  });

  group('what is offered next', () {
    const can = AssistantAbilities(
      changes: true,
      createTasks: true,
      editTasks: true,
      billProjects: true,
      createInvoices: true,
      editInvoices: true,
      sendEmails: true,
    );
    List<String> receipt(
      String tool, {
      AssistantAbilities abilities = can,
      bool timer = false,
    }) => [
      for (final s in assistantReceiptFollowUps(
        tool: tool,
        outcome: const AssistantWriteOutcome(
          status: AssistantWriteStatus.done,
          modelText: '',
          recordIds: ['A'],
        ),
        can: abilities,
        clientName: 'Airship',
        timerStarted: timer,
      ))
        s.labelKey,
    ];

    test('after a change', () {
      expect(receipt('create_task'), ['assistant_next_start_it']);
      expect(receipt('create_task', timer: true), ['assistant_next_stop_it']);
      expect(receipt('start_tasks'), ['assistant_next_stop_it']);
      expect(receipt('stop_tasks'), ['assistant_next_start_it']);
      expect(receipt('create_project'), ['assistant_next_project_task']);
      expect(receipt('invoice_project'), [
        'assistant_next_email_client',
        'assistant_next_sent_it',
      ]);
      expect(receipt('archive_records'), isEmpty);
      expect(
        receipt('create_task', abilities: const AssistantAbilities()),
        isEmpty,
      );
    });

    List<String> starters(
      AssistantRecordRef ref, {
      AssistantRecordInfo info = const AssistantRecordInfo(label: 'x'),
      AssistantAbilities abilities = can,
    }) => [
      for (final s in assistantStarters(
        can: abilities,
        today: const Date(2026, 12, 4),
        record: ref,
        recordInfo: info,
      ))
        s.labelKey,
    ];

    test('on a project or a task', () {
      expect(starters((type: 'project', id: 'P1')), [
        'assistant_starter_bill_project',
        'assistant_starter_project_tasks',
      ]);
      expect(
        starters((
          type: 'project',
          id: 'P1',
        ), abilities: const AssistantAbilities()),
        ['assistant_starter_project_tasks'],
      );
      const task = (type: 'task', id: 'T1');
      expect(starters(task), ['assistant_starter_start_task']);
      expect(
        starters(
          task,
          info: const AssistantRecordInfo(label: 'x', running: true),
        ),
        ['assistant_starter_stop_task'],
      );
      // One billed has no timer to offer.
      expect(
        starters(
          task,
          info: const AssistantRecordInfo(label: 'x', billed: true),
        ),
        isNot(contains('assistant_starter_start_task')),
      );
    });
  });
}
