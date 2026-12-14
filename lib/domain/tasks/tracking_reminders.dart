/// Reminders to keep time: "Start tracking?" during work hours when no timer
/// runs, and "Log today's time" at a chosen hour when today has little
/// logged (docs/tracking-reminders.md). Pure: when each should next fire,
/// given what the device knows now. The app schedules them as local
/// notifications and reschedules whenever what it knows changes.
library;

import 'dart:convert';

/// Device Settings → Time Tracking → Reminders. Both off by default.
class ReminderPrefs {
  const ReminderPrefs({
    this.startOn = false,
    this.workDays = const {1, 2, 3, 4, 5},
    this.workStart = 9 * 60,
    this.workEnd = 17 * 60,
    this.afterMinutes = 15,
    this.logOn = false,
    this.logAt = 17 * 60 + 30,
    this.lessThanMinutes = 6 * 60,
  });

  /// "Remind me to start a timer".
  final bool startOn;

  /// ISO weekdays, Monday 1 to Sunday 7.
  final Set<int> workDays;

  /// Minutes after midnight.
  final int workStart;
  final int workEnd;

  /// How long without a timer, inside work hours, before the reminder.
  final int afterMinutes;

  /// "Remind me to log my time".
  final bool logOn;

  /// Minutes after midnight.
  final int logAt;

  /// The reminder fires when today has less than this logged.
  final int lessThanMinutes;

  /// The "after no timer for" choices, in minutes.
  static const afterChoices = [15, 30, 60];

  bool get anyOn => startOn || logOn;

  factory ReminderPrefs.decode(String? raw) {
    if (raw == null || raw.isEmpty) return const ReminderPrefs();
    try {
      final m = jsonDecode(raw);
      if (m is! Map) return const ReminderPrefs();
      int minutes(String key, int fallback) {
        final v = m[key];
        return v is num && v >= 0 && v < 24 * 60 ? v.toInt() : fallback;
      }

      final days = m['workDays'];
      const d = ReminderPrefs();
      return ReminderPrefs(
        startOn: m['startOn'] == true,
        workDays: days is List
            ? {
                for (final x in days)
                  if (x is num && x >= 1 && x <= 7) x.toInt(),
              }
            : d.workDays,
        workStart: minutes('workStart', d.workStart),
        workEnd: minutes('workEnd', d.workEnd),
        afterMinutes: afterChoices.contains(m['afterMinutes'])
            ? (m['afterMinutes'] as num).toInt()
            : d.afterMinutes,
        logOn: m['logOn'] == true,
        logAt: minutes('logAt', d.logAt),
        lessThanMinutes: switch (m['lessThanMinutes']) {
          final num v when v > 0 => v.toInt(),
          _ => d.lessThanMinutes,
        },
      );
    } on FormatException {
      return const ReminderPrefs();
    }
  }

  String encode() => jsonEncode({
    'startOn': startOn,
    'workDays': (workDays.toList()..sort()),
    'workStart': workStart,
    'workEnd': workEnd,
    'afterMinutes': afterMinutes,
    'logOn': logOn,
    'logAt': logAt,
    'lessThanMinutes': lessThanMinutes,
  });

  ReminderPrefs copyWith({
    bool? startOn,
    Set<int>? workDays,
    int? workStart,
    int? workEnd,
    int? afterMinutes,
    bool? logOn,
    int? logAt,
    int? lessThanMinutes,
  }) => ReminderPrefs(
    startOn: startOn ?? this.startOn,
    workDays: workDays ?? this.workDays,
    workStart: workStart ?? this.workStart,
    workEnd: workEnd ?? this.workEnd,
    afterMinutes: afterMinutes ?? this.afterMinutes,
    logOn: logOn ?? this.logOn,
    logAt: logAt ?? this.logAt,
    lessThanMinutes: lessThanMinutes ?? this.lessThanMinutes,
  );
}

/// What the reminders have done today, kept on the device so a restart
/// doesn't repeat them. Keyed by the local day it belongs to.
class ReminderLog {
  const ReminderLog({
    this.day = '',
    this.startsFired = 0,
    this.silenced = false,
    this.snoozedUntil,
    this.logFired = false,
    this.pendingStart,
    this.pendingLog,
    this.pendingGap,
    this.remindedGap,
    this.logSnoozedUntil,
  });

  /// The start of the gap [pendingStart] was scheduled for.
  final DateTime? pendingGap;

  /// The start of the gap a "Start tracking?" already went off for: that gap
  /// is not reminded again (once per gap), unless Later asked for it.
  final DateTime? remindedGap;

  /// Later on "Log today's time": not before this.
  final DateTime? logSnoozedUntil;

  /// When the scheduled "Start tracking?" goes off: once it has passed, it
  /// counts towards the day's limit. Kept across days, unlike the counts.
  final DateTime? pendingStart;

  /// The same, for "Log today's time".
  final DateTime? pendingLog;

  /// `YYYY-MM-DD`, the local day these counts are for.
  final String day;

  /// "Start tracking?" reminders scheduled to fire today.
  final int startsFired;

  /// Not today: no more start reminders until tomorrow.
  final bool silenced;

  /// Later: no start reminder before this.
  final DateTime? snoozedUntil;

  /// "Log today's time" already went off today.
  final bool logFired;

  /// At most this many start reminders a day.
  static const maxStartsPerDay = 3;

  /// The log as it stands on [now]'s day: a new day starts clean.
  ReminderLog on(DateTime now) => day == dayKey(now)
      ? this
      : ReminderLog(
          day: dayKey(now),
          pendingStart: pendingStart,
          pendingLog: pendingLog,
          pendingGap: pendingGap,
        );

  static String dayKey(DateTime t) =>
      '${t.year.toString().padLeft(4, '0')}-'
      '${t.month.toString().padLeft(2, '0')}-'
      '${t.day.toString().padLeft(2, '0')}';

  factory ReminderLog.decode(String? raw) {
    if (raw == null || raw.isEmpty) return const ReminderLog();
    try {
      final m = jsonDecode(raw);
      if (m is! Map) return const ReminderLog();
      final snooze = m['snoozedUntil'];
      DateTime? at(String key) => m[key] is num
          ? DateTime.fromMillisecondsSinceEpoch((m[key] as num).toInt())
          : null;
      return ReminderLog(
        day: m['day'] is String ? m['day'] as String : '',
        startsFired: m['startsFired'] is num
            ? (m['startsFired'] as num).toInt()
            : 0,
        silenced: m['silenced'] == true,
        snoozedUntil: snooze is num
            ? DateTime.fromMillisecondsSinceEpoch(snooze.toInt())
            : null,
        logFired: m['logFired'] == true,
        pendingStart: at('pendingStart'),
        pendingLog: at('pendingLog'),
        pendingGap: at('pendingGap'),
        remindedGap: at('remindedGap'),
        logSnoozedUntil: at('logSnoozedUntil'),
      );
    } on FormatException {
      return const ReminderLog();
    }
  }

  String encode() => jsonEncode({
    'day': day,
    'startsFired': startsFired,
    'silenced': silenced,
    if (snoozedUntil != null)
      'snoozedUntil': snoozedUntil!.millisecondsSinceEpoch,
    'logFired': logFired,
    if (pendingStart != null)
      'pendingStart': pendingStart!.millisecondsSinceEpoch,
    if (pendingLog != null) 'pendingLog': pendingLog!.millisecondsSinceEpoch,
    if (pendingGap != null) 'pendingGap': pendingGap!.millisecondsSinceEpoch,
    if (remindedGap != null) 'remindedGap': remindedGap!.millisecondsSinceEpoch,
    if (logSnoozedUntil != null)
      'logSnoozedUntil': logSnoozedUntil!.millisecondsSinceEpoch,
  });

  ReminderLog copyWith({
    int? startsFired,
    bool? silenced,
    DateTime? snoozedUntil,
    bool? logFired,
    DateTime? pendingStart,
    bool clearPendingStart = false,
    DateTime? pendingLog,
    bool clearPendingLog = false,
    DateTime? pendingGap,
    DateTime? remindedGap,
    DateTime? logSnoozedUntil,
  }) => ReminderLog(
    day: day,
    startsFired: startsFired ?? this.startsFired,
    silenced: silenced ?? this.silenced,
    snoozedUntil: snoozedUntil ?? this.snoozedUntil,
    logFired: logFired ?? this.logFired,
    pendingStart: clearPendingStart ? null : pendingStart ?? this.pendingStart,
    pendingLog: clearPendingLog ? null : pendingLog ?? this.pendingLog,
    pendingGap: clearPendingStart ? null : pendingGap ?? this.pendingGap,
    remindedGap: remindedGap ?? this.remindedGap,
    logSnoozedUntil: logSnoozedUntil ?? this.logSnoozedUntil,
  );
}

DateTime _at(DateTime day, int minutes) =>
    DateTime(day.year, day.month, day.day, minutes ~/ 60, minutes % 60);

/// Where today's gap without a timer begins: the later of the work day's
/// start and the last stop ([idleSince]).
DateTime startGapFrom({
  required ReminderPrefs prefs,
  required DateTime now,
  DateTime? idleSince,
}) {
  final start = _at(now, prefs.workStart);
  return idleSince == null || idleSince.isBefore(start) ? start : idleSince;
}

/// When "Start tracking?" should next go off, or null for not today.
///
/// Only today: the gap is measured from the moment no timer ran
/// ([idleSince], the last stop, or null when nothing was tracked today), and
/// tomorrow's first gap is scheduled when tomorrow's app run (or a later
/// reschedule) gets there. Once per gap: the caller asks again after the
/// next stop, so a running [timerRunning] means none.
DateTime? nextStartReminder({
  required ReminderPrefs prefs,
  required ReminderLog log,
  required DateTime now,
  required bool timerRunning,
  DateTime? idleSince,
}) {
  if (!prefs.startOn || timerRunning) return null;
  final today = log.on(now);
  if (today.silenced || today.startsFired >= ReminderLog.maxStartsPerDay) {
    return null;
  }
  if (!prefs.workDays.contains(now.weekday)) return null;
  final start = _at(now, prefs.workStart);
  final end = _at(now, prefs.workEnd);
  if (!end.isAfter(start)) return null;
  final from = startGapFrom(prefs: prefs, now: now, idleSince: idleSince);
  final snooze = today.snoozedUntil;
  final snoozed = snooze != null && snooze.isAfter(now);
  // Once per gap: this one already went off, and Later didn't ask again.
  if (today.remindedGap == from && !snoozed) return null;
  var fire = from.add(Duration(minutes: prefs.afterMinutes));
  if (snooze != null && snooze.isAfter(fire)) fire = snooze;
  // A gap that already ran its length while the app was closed: now, not in
  // the past (which a scheduler would drop or fire at once, unreadably).
  if (fire.isBefore(now)) fire = now.add(const Duration(minutes: 1));
  if (fire.isAfter(end)) return null;
  return fire;
}

/// When "Log today's time" should next go off, or null.
///
/// Today's, when its hour hasn't passed, it hasn't gone off, and today has
/// less than the chosen time logged; else the next work day's. The next
/// day's can't know that day's log, so it is scheduled anyway and rechecked
/// whenever the app runs before it.
DateTime? nextLogReminder({
  required ReminderPrefs prefs,
  required ReminderLog log,
  required DateTime now,
  required Duration loggedToday,
}) {
  if (!prefs.logOn || prefs.workDays.isEmpty) return null;
  final today = log.on(now);
  final snooze = today.logSnoozedUntil;
  if (snooze != null &&
      snooze.isAfter(now) &&
      ReminderLog.dayKey(snooze) == today.day &&
      loggedToday.inMinutes < prefs.lessThanMinutes) {
    return snooze;
  }
  final todays = _at(now, prefs.logAt);
  if (prefs.workDays.contains(now.weekday) &&
      todays.isAfter(now) &&
      !today.logFired &&
      loggedToday.inMinutes < prefs.lessThanMinutes) {
    return todays;
  }
  for (var i = 1; i <= 7; i++) {
    final day = DateTime(now.year, now.month, now.day + i);
    if (prefs.workDays.contains(day.weekday)) return _at(day, prefs.logAt);
  }
  return null;
}
