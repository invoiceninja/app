import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/domain/menu_bar/menu_bar_state.dart';

final _now = DateTime.utc(2026, 12, 16, 12);

Task _task(String id, List<TimeEntry> log) => Task(
  id: id,
  number: id,
  description: id,
  rate: Decimal.zero,
  invoiceId: '',
  clientId: '',
  projectId: '',
  statusId: '',
  statusOrder: 0,
  assignedUserId: '',
  userId: 'me',
  timeLog: log,
  customValue1: '',
  customValue2: '',
  customValue3: '',
  customValue4: '',
  updatedAt: _now,
  createdAt: _now,
  archivedAt: null,
  isDeleted: false,
);

/// The menu's Resume and the Start or stop the timer shortcut start the same
/// task: the one last worked, never one booked ahead (docs/global-hotkeys.md).
void main() {
  test('a booking ahead does not make a task the most recent', () {
    final worked = _task('worked', [
      TimeEntry(
        start: _now.subtract(const Duration(hours: 2)),
        stop: _now.subtract(const Duration(hours: 1)),
      ),
    ]);
    final booked = _task('booked', [
      TimeEntry(
        start: _now.add(const Duration(hours: 21)),
        stop: _now.add(const Duration(hours: 22)),
      ),
    ]);
    expect(recentlyTimed([booked, worked], now: _now).map((t) => t.id), [
      'worked',
      'booked',
    ]);
    expect(
      lastWorked(booked, now: _now),
      DateTime.fromMillisecondsSinceEpoch(0),
    );
  });
}
