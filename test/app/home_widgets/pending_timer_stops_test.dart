import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/home_widgets/pending_timer_stops.dart';

/// The stops applied before the timer panel existed: handed only to the
/// user they were applied for, oldest first, and every one forgotten once
/// handed over (docs/mobile-timer-panel.md).
void main() {
  PendingTimerStop stop(String user, String task) => PendingTimerStop(
    userId: user,
    companyId: 'co1',
    taskId: task,
    since: DateTime.utc(2026, 12, 19, 9),
    stoppedAt: DateTime.utc(2026, 12, 19, 10),
  );

  test("only the signed-in user's, in order; the rest are dropped", () {
    final pending = PendingTimerStops()
      ..add(stop('ann', 't1'))
      ..add(stop('me', 't2'))
      ..add(stop('me', 't3'));
    expect(pending.takeFor('me').map((s) => s.taskId), ['t2', 't3']);
    expect(pending.length, 0);
  });

  test('no one signed in: none handed over, all dropped', () {
    final pending = PendingTimerStops()..add(stop('me', 't1'));
    expect(pending.takeFor(null), isEmpty);
    expect(pending.length, 0);
  });
}
