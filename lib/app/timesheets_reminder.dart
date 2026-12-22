import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/prefs/device_pref.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';
import 'package:admin/domain/tasks/timesheet_review_reminder.dart';

final _log = Logger('TimesheetsReminder');

/// Shows "Your day is ready to review" at the time the user picked, on a day
/// with time left to review (docs/automatic-timesheets.md § The evening
/// reminder shows only when time is left to review).
///
/// Looked for once a minute by the clock on the wall, not handed to the system
/// ahead, nor held in one long timer: only at the time itself is it known
/// whether anything is left, nothing is recorded while the app is closed, and
/// a timer stands still while the Mac sleeps. A Mac asleep at the time shows
/// it on waking, the same day only.
class TimesheetsReminder {
  TimesheetsReminder({
    required this.at,
    required this.shown,
    required this.active,
    required this.changes,
    required this.leftOn,
    required this.show,
    required this.withdraw,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// The time (`reviewReminderOf`), blank while off.
  final DevicePref<String> at;

  /// The day it was last shown on, so a restart shows it no second time.
  final DevicePref<String> shown;

  /// Whether anything may show: the feature on this device, consented to, and
  /// somebody signed in.
  final bool Function() active;

  /// What [active] goes by. A refresh tells of a change too, and is none.
  final Listenable changes;

  /// The time left to review on a day, or on an earlier one that is about to
  /// be deleted.
  final Future<TimeToReview?> Function(Date day) leftOn;

  /// Whether it could be shown.
  final Future<bool> Function(TimeToReview left) show;

  /// Takes one still in the notification list away: it was the user's who
  /// signed out.
  final Future<void> Function() withdraw;
  final DateTime Function() _now;

  static const _look = Duration(minutes: 1);

  Timer? _timer;
  bool _attached = false;
  bool _active = false;

  /// The day that is done with: shown, nothing left, or the time had already
  /// passed when the reminder was turned on or the app started.
  Date? _done;

  /// A reading of the day from before the time or the user changed is void.
  int _turn = 0;
  bool _reading = false;

  @visibleForTesting
  bool get waiting => _timer != null;

  void attach() {
    if (_attached) return;
    _attached = true;
    at.addListener(_begin);
    changes.addListener(_onChanges);
    _active = active();
    _begin();
  }

  void dispose() {
    if (!_attached) return;
    _attached = false;
    at.removeListener(_begin);
    changes.removeListener(_onChanges);
    _begin();
  }

  void _onChanges() {
    final now = active();
    if (now == _active) return;
    _active = now;
    if (!now) unawaited(withdraw());
    _begin();
  }

  void _begin() {
    _turn++;
    _timer?.cancel();
    _timer = null;
    _done = null;
    final minutes = reviewReminderOf(at.value);
    if (!_attached || !_active || minutes == null) return;
    final now = _now().toLocal();
    if (reviewReminderPast(minutes, now)) _done = _dayOf(now);
    _timer = Timer.periodic(_look, (_) => unawaited(_lookNow(minutes)));
  }

  static Date _dayOf(DateTime at) => Date(at.year, at.month, at.day);

  Future<void> _lookNow(int minutes) async {
    final now = _now().toLocal();
    final day = _dayOf(now);
    if (_reading ||
        day == _done ||
        !reviewReminderPast(minutes, now) ||
        shown.value == day.toIso()) {
      return;
    }
    final turn = _turn;
    _reading = true;
    try {
      final left = await leftOn(day);
      // Signed out, switched off or set to another time while that was read.
      if (turn != _turn) return;
      _done = day;
      if (left == null || left.time < kReviewReopensAfter) return;
      if (await show(left)) await shown.set(day.toIso());
    } catch (e) {
      if (turn == _turn) _done = day;
      _log.fine('review reminder not shown: ${e.runtimeType}');
    } finally {
      _reading = false;
    }
  }
}
