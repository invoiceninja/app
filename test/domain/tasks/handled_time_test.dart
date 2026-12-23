import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/handled_time.dart';
import 'package:admin/domain/tasks/timesheet_drafts.dart';

const _day = Date(2027, 3, 16);
DateTime _at(int h, [int m = 0]) => DateTime.utc(2027, 3, 16, h, m);
TimeSpan _s(DateTime a, DateTime b) => (start: a, end: b);

/// Approved 9:00-9:50; the server stores 9:00-10:00.
RoundedMark _mark([String taskId = 't1']) => (
  taskId: taskId,
  start: _at(9).millisecondsSinceEpoch,
  end: _at(9, 50).millisecondsSinceEpoch,
  stored: _at(10).millisecondsSinceEpoch,
  seen: RoundedSeen.not,
);

Task _task(String id, DateTime? stop, {bool dirty = false}) => Task(
  id: id,
  number: id,
  description: '',
  rate: Decimal.zero,
  invoiceId: '',
  clientId: '',
  projectId: '',
  statusId: '',
  statusOrder: 0,
  assignedUserId: '',
  timeLog: [if (stop != null) TimeEntry(start: _at(9), stop: stop)],
  customValue1: '',
  customValue2: '',
  customValue3: '',
  customValue4: '',
  updatedAt: _at(9),
  createdAt: _at(9),
  archivedAt: null,
  isDeleted: false,
  isDirty: dirty,
);

/// docs/automatic-timesheets.md § Approving writes only what the user saw.
void main() {
  final spans = [_s(_at(9), _at(9, 50))];
  HandledTime approved([String taskId = 't1']) =>
      const HandledTime().plus(_day, spans, rounded: [_mark(taskId)]);
  DateTime ends(HandledTime h, Task t) =>
      loggedSpansOf([t], now: _at(20), rounded: h.roundedUp).single.end;

  test('what an approval saved is kept with its task, and goes with its '
      'time', () {
    final ApprovedMark mark = (
      companyId: 'co',
      taskId: 't1',
      entries: [_s(_at(9), _at(9, 45))],
      spans: spans,
      lost: false,
    );
    List<(String, String, List<TimeSpan>, List<TimeSpan>, bool)> on(
      HandledTime h,
    ) => [
      for (final m in h.approvedOn(_day))
        (m.companyId, m.taskId, m.entries, m.spans, m.lost),
    ];
    final h = const HandledTime().plus(_day, spans, approved: [mark]);
    final kept = HandledTime.decode(h.encode());
    expect(on(kept).single.toString(), on(h).single.toString());
    expect(kept.approvedOn(_day).single.entries, mark.entries);
    expect(kept.on(_day), spans);
    expect(kept.roundedUp, isEmpty);
    expect(kept.settled(const []).approvedOn(_day), hasLength(1));
    expect(kept.minus(_day, spans, approved: [mark]).encode(), isEmpty);
    final asked = HandledTime.decode(
      kept
          .released(
            _day,
            kept.approvedOn(_day).single,
            gone: mark.entries,
            spans: spans,
          )
          .encode(),
    );
    expect(asked.on(_day), isEmpty);
    expect(asked.approvedOn(_day).single.lost, isTrue);
    expect(kept.since(_day.addDays(1)).encode(), isEmpty);
    // Not work of the same day has no task, and stays.
    final both = kept.plus(_day, [_s(_at(12), _at(13))]);
    expect(
      both
          .released(
            _day,
            both.approvedOn(_day).single,
            gone: mark.entries,
            spans: spans,
          )
          .on(_day),
      [_s(_at(12), _at(13))],
    );
    // Undone once part of it is lost, what was left of it goes.
    final ApprovedMark two = (
      companyId: 'co',
      taskId: 't1',
      entries: [spans.single, _s(_at(12), _at(13))],
      spans: [spans.single, _s(_at(12), _at(13))],
      lost: false,
    );
    final part = const HandledTime()
        .plus(_day, two.spans, approved: [two])
        .released(_day, two, gone: [two.entries.last], spans: [two.spans.last]);
    expect(part.on(_day), spans);
    expect(
      [
        for (final m in part.approvedOn(_day))
          (m.lost, m.entries.single.start, m.spans.single.start),
      ],
      [(false, _at(9), _at(9)), (true, _at(12), _at(12))],
    );
    final undone = part.minus(_day, two.spans, approved: [two]);
    expect(undone.on(_day), isEmpty);
    expect(undone.approvedOn(_day).single.lost, isTrue);
  });

  test('kept with the time dealt with, and gone with it', () {
    final kept = HandledTime.decode(approved().encode());
    expect(kept.on(_day), spans);
    expect(kept.roundedUp, approved().roundedUp);
    expect(kept.roundedUp, hasLength(1));
    expect(kept.since(_day.addDays(1)).encode(), isEmpty);
    expect(kept.minus(_day, spans, rounded: [_mark()]).encode(), isEmpty);
    expect(
      HandledTime.decode('{"2027-03-16":[[1],[1,2,3],"x"]}').roundedUp,
      isEmpty,
    );
  });

  test('its entry is as long as was approved; the same times on another task '
      'are the user\'s, and as long as they say', () {
    final h = approved().settled([_task('t1', _at(10))]);
    expect(ends(h, _task('t1', _at(10))), _at(9, 50));
    expect(ends(h, _task('t2', _at(10))), _at(10));
  });

  test('it is dropped once the entry is gone or has another end', () {
    final stored = approved().settled([_task('t1', _at(10))]);
    for (final now in [
      _task('t1', null),
      _task('t1', _at(10, 30)),
      _task('t1', _at(9, 55), dirty: true),
    ]) {
      final h = stored.settled([now]);
      expect(h.roundedUp, isEmpty);
      expect(h.on(_day), spans, reason: 'still dealt with');
    }
    // Another company's task, or tasks from before the approval, say nothing.
    expect(stored.settled([_task('t2', null)]).roundedUp, hasLength(1));
    expect(approved().settled([_task('t1', null)]).roundedUp, hasLength(1));
  });

  test('stretched to just the stored end before the server had it, it is the '
      'user\'s; another change once stored takes nothing', () {
    final before = approved().settled([_task('t1', _at(9, 50), dirty: true)]);
    expect(before.roundedUp, hasLength(1));
    expect(
      before.settled([_task('t1', _at(10), dirty: true)]).roundedUp,
      isEmpty,
    );
    final stored = HandledTime.decode(
      before.settled([_task('t1', _at(10))]).encode(),
    );
    expect(
      stored.settled([_task('t1', _at(10), dirty: true)]).roundedUp,
      hasLength(1),
    );
  });

  test('made offline, it is any task\'s until its real id is known, and an '
      'Undo still finds it', () {
    final offline = approved('tmp_a');
    expect(offline.unsyncedTasks, {'tmp_a'});
    expect(ends(offline, _task('t1', _at(10))), _at(9, 50));
    final h = offline.settled([_task('t1', _at(10))], ids: {'tmp_a': 't1'});
    expect(h.unsyncedTasks, isEmpty);
    expect(ends(h, _task('t1', _at(10))), _at(9, 50));
    expect(ends(h, _task('t2', _at(10))), _at(10));
    expect(h.minus(_day, spans, rounded: [_mark('tmp_a')]).encode(), isEmpty);
  });
}
