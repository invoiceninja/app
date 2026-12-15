import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/ui/features/tasks/widgets/daily/day_entry_selection.dart';
import 'package:admin/ui/features/tasks/widgets/daily/day_selection_bar.dart';

final _epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

Task _t(String id, List<TimeEntry> log) => Task(
  id: id,
  number: id,
  description: id,
  rate: Decimal.zero,
  invoiceId: '',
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

TimeEntry _e(int h) => TimeEntry(
  start: DateTime.utc(2026, 3, 17, h),
  stop: DateTime.utc(2026, 3, 17, h, 30),
);

void main() {
  test('chosen entries group by task as indices into each sorted log; one '
      'changed since it was chosen drops out', () {
    final a = _t('a', [_e(14), _e(9)]);
    final b = _t('b', [_e(11)]);
    final sel = DayEntrySelection();
    addTearDown(sel.dispose);
    sel.toggle('a', _e(14));
    sel.toggle('b', _e(11));
    final groups = sel.groups([a, b]);
    expect(groups.map((g) => '${g.task.id} ${g.chosen.toList()}'), [
      'a [1]',
      'b [0]',
    ]);
    // b's entry was edited elsewhere: no longer the one chosen.
    final edited = _t('b', [_e(12)]);
    expect(sel.groups([a, edited]).map((g) => g.task.id), ['a']);
    sel.toggle('a', _e(14));
    expect(sel.groups([a, b]).map((g) => g.task.id), ['b']);
    sel.clear();
    expect(sel.isEmpty, isTrue);
  });

  test('an entry changed since it was chosen is dropped, so no empty bar '
      'stays up', () {
    final sel = DayEntrySelection();
    addTearDown(sel.dispose);
    sel.toggle('b', _e(11));
    // Stopped, dragged or synced: the entry is no longer the one chosen.
    sel.retainOnly([
      _t('b', [_e(12)]),
    ]);
    expect(sel.isEmpty, isTrue);
  });

  test('the split line fits one finished entry within a day, two minutes '
      'or more', () {
    expect(splitLineFits(_e(9)), isTrue);
    expect(
      splitLineFits(
        TimeEntry(
          start: DateTime(2026, 3, 17, 23),
          stop: DateTime(2026, 3, 18, 1),
        ),
      ),
      isFalse,
    );
    expect(
      splitLineFits(
        TimeEntry(
          start: DateTime(2026, 3, 17, 22),
          stop: DateTime(2026, 3, 18),
        ),
      ),
      isTrue,
      reason: 'ending at midnight is within the day',
    );
    expect(
      splitLineFits(
        TimeEntry(
          start: DateTime(2026, 3, 17, 9),
          stop: DateTime(2026, 3, 17, 9, 1),
        ),
      ),
      isFalse,
    );
    expect(
      splitLineFits(TimeEntry(start: DateTime(2026, 3, 17, 9), stop: null)),
      isFalse,
    );
  });
}
