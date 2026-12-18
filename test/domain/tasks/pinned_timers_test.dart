import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/tasks/pinned_timers.dart';

PinnedTimer _pin(
  String id, {
  String co = 'a',
  String task = 't1',
  String d = '',
}) => PinnedTimer(id: id, companyId: co, taskId: task, description: d);

void main() {
  test('reads back what it wrote; junk is dropped, never fatal', () {
    final pins = PinnedTimers()
      ..pin(
        const PinnedTimer(
          id: '1',
          companyId: 'a',
          taskId: 't1',
          description: 'Standup',
          billable: false,
          label: 'Daily',
        ),
      );
    final back = PinnedTimers.decode(pins.encode()).all.single;
    expect(back.description, 'Standup');
    expect(back.billable, isFalse);
    expect(back.label, 'Daily');
    expect(PinnedTimers.decode('not json').all, isEmpty);
    expect(PinnedTimers.decode('[{"id":"x"},3,null]').all, isEmpty);
  });

  test('the same task and description is pinned once; a company keeps at '
      'most eight', () {
    final pins = PinnedTimers();
    expect(pins.pin(_pin('1', d: 'Standup')), isTrue);
    expect(pins.pin(_pin('2', d: ' Standup ')), isFalse);
    expect(pins.pin(_pin('3', d: 'Review')), isTrue);
    for (var i = 0; i < 6; i++) {
      pins.pin(_pin('x$i', task: 'task$i'));
    }
    expect(pins.forCompany('a'), hasLength(PinnedTimers.maxPerCompany));
    expect(pins.pin(_pin('9', task: 'one more')), isFalse);
    expect(pins.pin(_pin('10', co: 'b')), isTrue, reason: 'per company');
  });

  test('a start names a pin only while it is still that task\'s', () {
    final pins = PinnedTimers()
      ..pin(_pin('1', d: 'Standup'))
      ..pin(_pin('2', co: 'b', task: 't9'));
    expect(
      pins.named('1', companyId: 'a', taskId: 't1')?.description,
      'Standup',
    );
    expect(pins.named('1', companyId: 'a', taskId: 't2'), isNull);
    expect(pins.named('2', companyId: 'a', taskId: 't9'), isNull);
    expect(pins.named('gone', companyId: 'a', taskId: 't1'), isNull);
    expect(pins.named('', companyId: 'a', taskId: 't1'), isNull);
  });

  test('reordering moves within one company, others keep their places', () {
    final pins = PinnedTimers([
      _pin('a1', task: '1'),
      _pin('b1', co: 'b', task: '1'),
      _pin('a2', task: '2'),
      _pin('a3', task: '3'),
    ])..reorder('a', 2, 0);
    expect(pins.all.map((p) => p.id), ['a3', 'b1', 'a1', 'a2']);
  });

  test('a task created offline takes its pins to its real id; gone tasks '
      'lose theirs', () {
    final pins = PinnedTimers([
      _pin('1', task: 'tmp_1'),
      _pin('2', task: 'gone'),
      _pin('3', co: 'b', task: 'tmp_1'),
    ]);
    expect(pins.renameTask('a', 'tmp_1', 'real'), isTrue);
    expect(pins.all.map((p) => p.taskId), ['real', 'gone', 'tmp_1']);
    expect(pins.keepTasks('a', (id) => id != 'gone'), isTrue);
    expect(pins.all.map((p) => p.id), ['1', '3']);
  });
}
