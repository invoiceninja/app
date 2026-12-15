import 'package:decimal/decimal.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/ui/features/tasks/widgets/calendar/task_calendar_day_cell.dart';

final _epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
const tue = Date(2026, 3, 17);
const thu = Date(2026, 3, 19);

Task _t(String id, List<TimeEntry> log, {String invoiceId = ''}) => Task(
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

void main() {
  testWidgets('a task chip dragged to another day moves that day\'s entries; '
      'one the user may not move stays put', (tester) async {
    final moves = <(String, Date, Date)>[];
    final design = _t('Design', [
      TimeEntry(
        start: DateTime(2026, 3, 17, 9).toUtc(),
        stop: DateTime(2026, 3, 17, 10).toUtc(),
      ),
    ]);
    final billed = _t('Billed', [
      TimeEntry(
        start: DateTime(2026, 3, 17, 11).toUtc(),
        stop: DateTime(2026, 3, 17, 12).toUtc(),
      ),
    ], invoiceId: 'i');
    Widget cell(Date day, List<Task> tasks) => Expanded(
      child: TaskCalendarDayCell(
        day: day,
        tasks: tasks,
        inMonth: true,
        isToday: false,
        canMove: (t) => !t.isInvoiced,
        onMoveDay: (task, from, to) async => moves.add((task.id, from, to)),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          platform: TargetPlatform.macOS,
          extensions: [InTheme.lightSand],
        ),
        home: Scaffold(
          body: SizedBox(
            height: 160,
            child: Row(
              children: [
                cell(tue, [design, billed]),
                cell(thu, const []),
              ],
            ),
          ),
        ),
      ),
    );
    final to = tester.getCenter(find.byType(TaskCalendarDayCell).last);
    for (final name in ['Design', 'Billed']) {
      final g = await tester.startGesture(
        tester.getCenter(find.text(name)),
        kind: PointerDeviceKind.mouse,
      );
      await g.moveTo(to - const Offset(0, 10));
      await tester.pump();
      await g.moveTo(to);
      await tester.pump();
      await g.up();
      await tester.pump();
    }
    expect(moves, [('Design', tue, thu)]);
  });
}
