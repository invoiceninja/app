import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/models/api/task_api_model.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/entry_edits.dart';
import 'package:admin/domain/tasks/timeline_lane.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_edits.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_lane.dart';

import '../../shell/_shell_test_helpers.dart';

const _day = Date(2026, 3, 17);
DateTime _at(int h, [int m = 0]) => DateTime(2026, 3, 17, h, m).toUtc();
int _s(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

/// The lane's saves, for a company that rounds task time up to a quarter hour
/// (or [settings]).
Future<(ShellFixture, TimelineEdits, BuildContext)> _open(
  WidgetTester tester, {
  Map<String, dynamic> settings = const {
    'task_round_to_nearest': 900,
    'task_round_up': true,
  },
}) async {
  final fixture = await buildFixture(
    companies: [
      FakeCompany(
        id: 'co1',
        name: 'Co',
        isAdmin: true,
        isOwner: true,
        settings: settings,
      ),
    ],
    online: true,
    httpClient: MockClient((_) async => throw http.ClientException('x')),
  );
  addTearDown(fixture.dispose);
  await tester.pump();
  await tester.runAsync(() => fixture.services.auth.restore());
  late BuildContext context;
  await tester.pumpWidget(
    wrapWithShell(
      fixture.services,
      Builder(
        builder: (c) {
          context = c;
          return const SizedBox();
        },
      ),
    ),
  );
  await tester.pump();
  final edits = TimelineEdits(services: fixture.services, companyId: 'co1');
  return (fixture, edits, context);
}

/// What the server answers a save with.
Future<void> _store(
  WidgetTester tester,
  ShellFixture fixture,
  List<TimeEntry> log,
) => tester.runAsync(
  () => fixture.services.tasks.applyUpdateResponse(
    companyId: 'co1',
    serverResponse: TaskApi(
      id: 't1',
      description: 'Design',
      updatedAt: 2000000000,
      timeLog: jsonEncode([
        for (final e in log)
          [_s(e.start!), _s(e.stop!), e.description, e.billable],
      ]),
    ),
  ),
);

Future<List<TimeEntry>> _log(WidgetTester tester, ShellFixture fixture) async =>
    (await tester.runAsync(
      () => fixture.services.tasks.getByIds(companyId: 'co1', ids: ['t1']),
    ))!.single.timeLog;

Future<LaneBlock> _block(WidgetTester tester, ShellFixture fixture) async {
  final tasks = await tester.runAsync(
    () => fixture.services.tasks.getByIds(companyId: 'co1', ids: ['t1']),
  );
  return laneBlocks(tasks!, _day, now: _at(20)).first;
}

Future<void> _splitAt(
  WidgetTester tester,
  (ShellFixture, TimelineEdits, BuildContext) o,
  DateTime at,
) async {
  final (fixture, edits, context) = o;
  final block = await _block(tester, fixture);
  final edit = splitEntry([block.entry], 0, at)!;
  await tester.runAsync(
    () => edits.commit(context, block, (
      log: edit.log,
      problem: null,
      dueDate: null,
    ), LaneChange.split),
  );
  await tester.pump();
}

/// Past a toast's entrance: its first frame only starts the clock.
Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _done(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 10));
}

void main() {
  testWidgets('with task time rounded, the line\'s split lands on a step', (
    tester,
  ) async {
    final o = await _open(tester);
    await _store(tester, o.$1, [
      TimeEntry(start: _at(9, 7), stop: _at(10, 37)),
    ]);
    await _splitAt(tester, o, _at(9, 45));
    final log = await _log(tester, o.$1);
    expect(log.map((e) => (e.start, e.stop)), [
      (_at(9, 7), _at(9, 52)),
      (_at(9, 52), _at(10, 37)),
    ]);
    expect(o.$1.services.toasts.toasts.single.message, contains('9:52 AM'));
    await _done(tester);
  });

  testWidgets('without rounding it is where the line stood', (tester) async {
    final o = await _open(tester, settings: const {});
    await _store(tester, o.$1, [
      TimeEntry(start: _at(9, 7), stop: _at(10, 37)),
    ]);
    await _splitAt(tester, o, _at(9, 45));
    expect((await _log(tester, o.$1)).last.start, _at(9, 45));
    await _done(tester);
  });

  testWidgets('one step long, it is not split and says why', (tester) async {
    final o = await _open(tester);
    await _store(tester, o.$1, [TimeEntry(start: _at(9, 7), stop: _at(9, 22))]);
    await _splitAt(tester, o, _at(9, 15));
    expect(await _log(tester, o.$1), hasLength(1));
    expect(
      o.$1.services.toasts.toasts.single.message,
      'Too short to split: task time is rounded',
    );
    await _done(tester);
  });

  testWidgets('Undo still puts a change back once the server has rounded it; '
      'not over someone else\'s change', (tester) async {
    final o = await _open(tester);
    final (fixture, edits, context) = o;
    final before = TimeEntry(start: _at(9), stop: _at(10));
    Future<void> resize() async {
      await _store(tester, fixture, [before]);
      final block = await _block(tester, fixture);
      await tester.runAsync(
        () => edits.commit(context, block, (
          log: [before.copyWith(stop: _at(10, 20))],
          problem: null,
          dueDate: null,
        ), LaneChange.resize),
      );
      await _frames(tester);
      expect((await _log(tester, fixture)).single.stop, _at(10, 20));
    }

    Future<void> undo() async {
      await tester.runAsync(() => edits.undoLast(context));
      await _frames(tester);
    }

    await resize();
    // Its save drained; the answer is what the server rounded it to.
    await tester.runAsync(
      () => fixture.db.customStatement('DELETE FROM outbox'),
    );
    await _store(tester, fixture, [before.copyWith(stop: _at(10, 30))]);
    expect((await _log(tester, fixture)).single.stop, _at(10, 30));
    await undo();
    expect((await _log(tester, fixture)).single.stop, _at(10));

    await tester.runAsync(
      () => fixture.db.customStatement('DELETE FROM outbox'),
    );
    await resize();
    await tester.runAsync(
      () => fixture.db.customStatement('DELETE FROM outbox'),
    );
    await _store(tester, fixture, [before.copyWith(stop: _at(12))]);
    await undo();
    expect((await _log(tester, fixture)).single.stop, _at(12));
    await _done(tester);
  });
}
