import 'package:decimal/decimal.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/timeline_lane.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_lane.dart';

const day = Date(2026, 3, 17);
final _epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

DateTime at(int h, [int m = 0]) =>
    DateTime(day.year, day.month, day.day, h, m).toUtc();

Task task(String id, List<TimeEntry> log, {String invoiceId = ''}) => Task(
  id: id,
  number: id,
  description: id,
  rate: Decimal.zero,
  invoiceId: invoiceId,
  clientId: '',
  projectId: '',
  statusId: 's1',
  statusOrder: 0,
  assignedUserId: '',
  timeLog: log,
  customValue1: '',
  customValue2: '',
  customValue3: '',
  customValue4: '',
  updatedAt: _epoch,
  createdAt: _epoch,
  archivedAt: null,
  isDeleted: false,
);

typedef Commit = ({LaneBlock block, LaneEdit edit, LaneChange change});

void main() {
  late List<Commit> commits;
  late List<(Date, int, int)> creates;
  late List<String> opened;
  late List<String> chosen;
  late int undos;
  late ValueNotifier<({String taskId, TimeEntry entry})?> splitRequest;

  Future<void> pumpLane(
    WidgetTester tester,
    List<Task> tasks, {
    TextDirection direction = TextDirection.ltr,
    List<Date> days = const [day],
  }) async {
    commits = [];
    creates = [];
    opened = [];
    chosen = [];
    undos = 0;
    splitRequest = ValueNotifier(null);
    addTearDown(splitRequest.dispose);
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          platform: TargetPlatform.macOS,
          extensions: [InTheme.lightSand],
        ),
        home: Scaffold(
          body: Directionality(
            textDirection: direction,
            child: SizedBox(
              width: 760,
              child: TimelineLane(
                days: days,
                tasks: tasks,
                canEdit: (_) => true,
                now: () => at(14, 40),
                onCommit: (block, edit, change) async =>
                    commits.add((block: block, edit: edit, change: change)),
                onOpen: (t) => opened.add(t.id),
                onChoose: (b) => chosen.add(b.task.id),
                isChosen: (b) => chosen.contains(b.task.id),
                splitRequest: splitRequest,
                onUndo: () => undos++,
                onCreate: (d, start, stop, _) async =>
                    creates.add((d, start, stop)),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// Where minute [m] of the day is on screen, in [x]'s column.
  Offset point(WidgetTester tester, double x, int m) {
    final lane = tester.getRect(find.byType(SingleChildScrollView));
    final scroll = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position
        .pixels;
    return Offset(x, lane.top - scroll + m / 60 * 48);
  }

  testWidgets('dragging a block with the mouse moves it, snapped to the '
      'quarter hour', (tester) async {
    await pumpLane(tester, [
      task('Design', [TimeEntry(start: at(9), stop: at(10))]),
    ]);
    final from = point(tester, 300, 9 * 60 + 30);
    await tester.dragFrom(
      from,
      const Offset(0, 48 + 5), // an hour and six minutes
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    expect(commits, hasLength(1));
    expect(commits.single.change, LaneChange.move);
    expect(commits.single.edit.log.single.start, at(10));
    expect(commits.single.edit.log.single.stop, at(11));
  });

  testWidgets('after a drag, Cmd+Z undoes it: the drag gives the lane the '
      'keys', (tester) async {
    await pumpLane(tester, [
      task('Design', [TimeEntry(start: at(9), stop: at(10))]),
    ]);
    await tester.dragFrom(
      point(tester, 300, 9 * 60 + 30),
      const Offset(0, 48),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    expect(commits, hasLength(1));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    expect(undos, 1);
  });

  testWidgets('a drop onto the task\'s own time springs back, after the '
      'ghost names the clash', (tester) async {
    await pumpLane(tester, [
      task('Design', [
        TimeEntry(start: at(9), stop: at(10)),
        TimeEntry(start: at(12), stop: at(13)),
      ]),
    ]);
    final g = await tester.startGesture(
      point(tester, 300, 9 * 60 + 30),
      kind: PointerDeviceKind.mouse,
    );
    await g.moveBy(const Offset(0, 20));
    await g.moveBy(const Offset(0, 3 * 48 - 20 + 24)); // to 12:30
    await tester.pump();
    expect(find.textContaining('timeline_overlaps'), findsOneWidget);
    await g.up();
    await tester.pump();
    expect(commits, isEmpty);
  });

  testWidgets('the bottom edge resizes; the top of a running block is the '
      'only edge it has', (tester) async {
    await pumpLane(tester, [
      task('Design', [TimeEntry(start: at(9), stop: at(10))]),
    ]);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: point(tester, 300, 9 * 60 + 30));
    await tester.pump();
    final edge = point(tester, 300, 10 * 60) - const Offset(0, 3);
    await tester.dragFrom(
      edge,
      const Offset(0, 24),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    expect(commits.single.change, LaneChange.resize);
    expect(commits.single.edit.log.single.stop, at(10, 30));
    await mouse.removePointer();
  });

  testWidgets('an invoiced block never moves', (tester) async {
    await pumpLane(tester, [
      task('Billed', [TimeEntry(start: at(9), stop: at(10))], invoiceId: 'i'),
    ]);
    expect(find.byIcon(Icons.lock_outline), findsOneWidget);
    await tester.dragFrom(
      point(tester, 300, 9 * 60 + 30),
      const Offset(0, 96),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    expect(commits, isEmpty);
  });

  testWidgets('a click on empty space offers an hour from that quarter; a '
      'drag draws the range', (tester) async {
    await pumpLane(tester, []);
    await tester.tapAt(
      point(tester, 300, 11 * 60 + 20),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    expect(creates.single, (day, 11 * 60 + 15, 12 * 60 + 15));
    await tester.dragFrom(
      point(tester, 300, 13 * 60),
      const Offset(0, 72), // an hour and a half
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    expect(creates.last, (day, 13 * 60, 14 * 60 + 30));
  });

  testWidgets('a focused block takes the arrows: move, and Shift to resize', (
    tester,
  ) async {
    await pumpLane(tester, [
      task('Design', [TimeEntry(start: at(9), stop: at(10))]),
    ]);
    // Tab to the block.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(commits.single.edit.log.single.start, at(9, 15));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(commits.last.change, LaneChange.resize);
    expect(commits.last.edit.log.single.stop, at(10, 15));
  });

  testWidgets('overlapping blocks of different tasks sit side by side', (
    tester,
  ) async {
    await pumpLane(tester, [
      task('One', [TimeEntry(start: at(12), stop: at(13, 30))]),
      task('Two', [TimeEntry(start: at(12, 30), stop: at(13, 45))]),
    ]);
    final one = tester.getRect(find.text('One'));
    final two = tester.getRect(find.text('Two'));
    expect(two.left, greaterThan(one.left + 200));
  });

  testWidgets('a week lane draws an entry past midnight on both days', (
    tester,
  ) async {
    // Every day is one Stack: the two halves once shared a key and threw.
    await pumpLane(
      tester,
      [
        task('Late', [TimeEntry(start: at(18), stop: at(33, 40))]),
      ],
      days: const [
        day,
        Date(2026, 3, 18),
        Date(2026, 3, 19),
        Date(2026, 3, 20),
      ],
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Late'), findsNWidgets(2));
  });

  testWidgets('a 45 minute block in a narrow week column clips, never '
      'overflows', (tester) async {
    await pumpLane(
      tester,
      [
        task('Inbox and admin', [TimeEntry(start: at(8), stop: at(8, 45))]),
      ],
      days: const [
        day,
        Date(2026, 3, 18),
        Date(2026, 3, 19),
        Date(2026, 3, 20),
        Date(2026, 3, 21),
      ],
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('right to left: the hours sit at the start (right) edge and a '
      'drag still moves the block', (tester) async {
    await pumpLane(tester, [
      task('Design', [TimeEntry(start: at(9), stop: at(10))]),
    ], direction: TextDirection.rtl);
    final hour = tester.getRect(find.text('9 AM'));
    final block = tester.getRect(find.text('Design'));
    expect(block.right, lessThan(hour.left));
    await tester.dragFrom(
      point(tester, block.center.dx, 9 * 60 + 30),
      const Offset(0, 48),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    expect(commits.single.edit.log.single.start, at(10));
  });

  testWidgets('a wobble on a timer\'s entry, off the quarter hour, saves '
      'nothing', (tester) async {
    final start = at(9, 7).add(const Duration(seconds: 23));
    await pumpLane(tester, [
      task('Timer', [TimeEntry(start: start, stop: at(9, 52))]),
    ]);
    await tester.dragFrom(
      point(tester, 300, 9 * 60 + 30),
      const Offset(0, 3),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    expect(commits, isEmpty);
  });

  testWidgets('a Shift click chooses a block for the selection bar; a plain '
      'click opens its task', (tester) async {
    await pumpLane(tester, [
      task('Design', [TimeEntry(start: at(9), stop: at(10))]),
    ]);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tapAt(
      point(tester, 300, 9 * 60 + 30),
      kind: PointerDeviceKind.mouse,
    );
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(chosen, ['Design']);
    expect(opened, isEmpty);
    await tester.tapAt(
      point(tester, 300, 9 * 60 + 30),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    expect(opened, ['Design']);
  });

  testWidgets('Split shows a line across the block at its middle; dragged and '
      'confirmed, it splits the entry there', (tester) async {
    final entry = TimeEntry(start: at(9), stop: at(11));
    await pumpLane(tester, [
      task('Design', [entry]),
    ]);
    splitRequest.value = (taskId: 'Design', entry: entry);
    await tester.pump();
    expect(splitRequest.value, isNull, reason: 'the lane took it');
    expect(find.text('entries_split'), findsOneWidget);
    // From the middle (10:00) to 10:30.
    await tester.dragFrom(
      point(tester, 300, 10 * 60),
      const Offset(0, 24),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await tester.tap(find.text('entries_split'));
    await tester.pump();
    expect(commits.single.change, LaneChange.split);
    expect(commits.single.edit.log.map((e) => (e.start, e.stop)), [
      (at(9), at(10, 30)),
      (at(10, 30), at(11)),
    ]);
  });
}
