import 'dart:convert';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/domain/tasks/device_meetings.dart';

/// What the meeting screens remember: [DeviceMeetingsPrefs] about this
/// device's calendars, [MeetingsRecord] about the user's account.
/// docs/device-meetings.md § The meeting screens keep their choices as device preferences

/// The most meetings kept as hidden, and as logged: the oldest go first.
const int kMeetingsRecordMax = 500;

/// Device Settings → Time Tracking → Meetings from your calendar, and the
/// teaser's and the refused line's ×.
///
/// A device preference: calendar ids are this device's, and so is the access
/// the system granted.
class DeviceMeetingsPrefs {
  const DeviceMeetingsPrefs({
    this.enabled,
    this.teaserDismissed = false,
    this.deniedDismissed = false,
    this.calendarsOn,
  });

  /// "Show meetings to log". Null until the user chooses: then on, unless a
  /// server calendar is connected ([meetingsShown]).
  final bool? enabled;

  /// The teaser's × (Dismiss): hidden for good; Device Settings brings it
  /// back.
  final bool teaserDismissed;

  /// The "Calendar access is off" line's ×.
  final bool deniedDismissed;

  /// The calendars that suggest meetings. Null until access is first
  /// granted, when [defaultCalendarsOn] picks them.
  final Set<String>? calendarsOn;

  DeviceMeetingsPrefs copyWith({
    bool? enabled,
    bool? teaserDismissed,
    bool? deniedDismissed,
    Set<String>? calendarsOn,
  }) => DeviceMeetingsPrefs(
    enabled: enabled ?? this.enabled,
    teaserDismissed: teaserDismissed ?? this.teaserDismissed,
    deniedDismissed: deniedDismissed ?? this.deniedDismissed,
    calendarsOn: calendarsOn ?? this.calendarsOn,
  );

  /// Lenient: a missing or broken value is the defaults.
  factory DeviceMeetingsPrefs.decode(String? raw) {
    if (raw == null || raw.isEmpty) return const DeviceMeetingsPrefs();
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return const DeviceMeetingsPrefs();
      final on = map['calendars_on'];
      return DeviceMeetingsPrefs(
        enabled: map['enabled'] is bool ? map['enabled'] as bool : null,
        teaserDismissed: map['teaser_dismissed'] == true,
        deniedDismissed: map['denied_dismissed'] == true,
        calendarsOn: on is List
            ? {
                for (final id in on)
                  if (id is String && id.isNotEmpty) id,
              }
            : null,
      );
    } on FormatException {
      return const DeviceMeetingsPrefs();
    }
  }

  String encode() => jsonEncode({
    if (enabled != null) 'enabled': enabled,
    if (teaserDismissed) 'teaser_dismissed': true,
    if (deniedDismissed) 'denied_dismissed': true,
    if (calendarsOn != null) 'calendars_on': (calendarsOn!.toList()..sort()),
  });
}

/// Whether meetings show at all: the user's choice, else on unless a server
/// calendar is connected — its meetings already show on the Tasks calendar,
/// and the same Google meeting would show twice.
bool meetingsShown(
  DeviceMeetingsPrefs prefs, {
  required bool serverCalendarConnected,
}) => prefs.enabled ?? !serverCalendarConnected;

/// The meetings the user hid and logged on this device, kept with the
/// account (a sign-out by someone else forgets them; the same user coming
/// back keeps them).
class MeetingsRecord {
  const MeetingsRecord({
    this.logged = const {},
    this.hidden = const [],
    this.serverConnected,
    this.serverEmail = '',
  });

  /// Whether this user's server calendar was connected when last read, and
  /// its account: the answer the meeting screens fall back on when the server
  /// can't be asked (offline). Null until first read. With the account, as
  /// it is this user's.
  final bool? serverConnected;
  final String serverEmail;

  MeetingsRecord withServer(bool connected, String email) => MeetingsRecord(
    logged: logged,
    hidden: hidden,
    serverConnected: connected,
    serverEmail: email,
  );

  /// `<company id>|<DeviceEvent.logKey>` → the task it was logged to, so a
  /// meeting logged in one company is still offered in another. It outlives
  /// a server that drops `meta`, and is the only record when a meeting is
  /// logged to an existing task.
  final Map<String, String> logged;

  /// `DeviceEvent.logKey`s the user hid, oldest first.
  final List<String> hidden;

  Set<String> get hiddenSet => hidden.toSet();

  static String _key(String companyId, String logKey) => '$companyId|$logKey';

  /// [companyId]'s logged meetings, `logKey` → task id.
  Map<String, String> loggedIn(String companyId) {
    final prefix = '$companyId|';
    return {
      for (final MapEntry(:key, :value) in logged.entries)
        if (key.startsWith(prefix)) key.substring(prefix.length): value,
    };
  }

  MeetingsRecord withLogged(String companyId, String logKey, String taskId) =>
      withRawLogged(_key(companyId, logKey), taskId);

  /// [key] as stored (company and event) logged to [taskId].
  MeetingsRecord withRawLogged(String key, String taskId) {
    final next = {...logged}..remove(key);
    next[key] = taskId;
    return _with(logged: _cap(next));
  }

  /// [key] as stored dropped.
  MeetingsRecord withoutRawLogged(String key) =>
      _with(logged: {...logged}..remove(key));

  MeetingsRecord _with({Map<String, String>? logged, List<String>? hidden}) =>
      MeetingsRecord(
        logged: logged ?? this.logged,
        hidden: hidden ?? this.hidden,
        serverConnected: serverConnected,
        serverEmail: serverEmail,
      );

  MeetingsRecord withoutLogged(String companyId, String logKey) =>
      withoutRawLogged(_key(companyId, logKey));

  MeetingsRecord withHidden(String key) => _with(
    hidden: [
      for (final k in hidden)
        if (k != key) k,
      key,
    ].reversed.take(kMeetingsRecordMax).toList().reversed.toList(),
  );

  MeetingsRecord withoutHidden(String key) => _with(
    hidden: [
      for (final k in hidden)
        if (k != key) k,
    ],
  );

  MeetingsRecord withoutAllHidden() => _with(hidden: const []);

  static Map<String, String> _cap(Map<String, String> m) {
    if (m.length <= kMeetingsRecordMax) return m;
    final keys = m.keys.toList();
    return {
      for (final k in keys.skip(keys.length - kMeetingsRecordMax)) k: m[k]!,
    };
  }

  factory MeetingsRecord.decode(String? raw) {
    if (raw == null || raw.isEmpty) return const MeetingsRecord();
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return const MeetingsRecord();
      final logged = map['logged'];
      final hidden = map['hidden'];
      return MeetingsRecord(
        logged: {
          if (logged is Map)
            for (final e in logged.entries)
              if (e.key case final String k)
                if (e.value case final String v) k: v,
        },
        hidden: [
          if (hidden is List)
            for (final k in hidden)
              if (k is String && k.isNotEmpty) k,
        ],
        serverConnected: map['server_connected'] is bool
            ? map['server_connected'] as bool
            : null,
        serverEmail: map['server_email'] is String
            ? map['server_email'] as String
            : '',
      );
    } on FormatException {
      return const MeetingsRecord();
    }
  }

  String encode() => jsonEncode({
    if (logged.isNotEmpty) 'logged': logged,
    if (hidden.isNotEmpty) 'hidden': hidden,
    if (serverConnected != null) 'server_connected': serverConnected,
    if (serverEmail.isNotEmpty) 'server_email': serverEmail,
  });
}

/// Who attended, without names or emails: how many people, and the domain
/// most of them share (not a public provider), for "3 people from
/// acme.com". [domain] is null when none stands out.
({int people, String? domain}) meetingAttendees(DeviceEvent e) {
  final byDomain = <String, int>{};
  for (final email in e.attendeeEmails) {
    final d = emailDomain(email);
    if (d == null || isPublicEmailDomain(d)) continue;
    byDomain[d] = (byDomain[d] ?? 0) + 1;
  }
  String? best;
  for (final MapEntry(key: d, value: n) in byDomain.entries) {
    if (best == null ||
        n > byDomain[best]! ||
        (n == byDomain[best]! && d.compareTo(best) < 0)) {
      best = d;
    }
  }
  return (people: e.attendeeEmails.length, domain: best);
}

/// The task whose entries cover most of [e] (for a covered meeting's "Logged
/// to Weekly sync · 25m"), with how long those entries overlap it. Null when
/// no entry overlaps it.
({Task task, Duration overlap})? coveringTask(
  DeviceEvent e,
  Iterable<({Task task, TimeEntry entry})> rows, {
  required DateTime now,
}) {
  final byTask = <String, (Task, Duration)>{};
  for (final r in rows) {
    final s = r.entry.start;
    if (s == null) continue;
    final stop = r.entry.stop ?? now;
    final from = s.isAfter(e.start) ? s : e.start;
    final to = stop.isBefore(e.end) ? stop : e.end;
    if (!to.isAfter(from)) continue;
    final prev = byTask[r.task.id];
    byTask[r.task.id] = (
      r.task,
      (prev?.$2 ?? Duration.zero) + to.difference(from),
    );
  }
  (Task, Duration)? best;
  for (final v in byTask.values) {
    if (best == null || v.$2 > best.$2) best = v;
  }
  return best == null ? null : (task: best.$1, overlap: best.$2);
}

/// Whether a time entry is the one that holds a meeting, for the lane's
/// "Meeting logged" mark: for a logged meeting, the entry at exactly its
/// times (the one a log made); for a covered one, any entry overlapping it.
bool entryMatchesMeeting(TimeEntry entry, MeetingSuggestion s) {
  final start = entry.start, stop = entry.stop;
  if (start == null || stop == null) return false;
  return switch (s.state) {
    MeetingState.logged =>
      _second(start) == _second(s.event.start) &&
          _second(stop) == _second(s.event.end),
    MeetingState.covered =>
      start.isBefore(s.event.end) && stop.isAfter(s.event.start),
    _ => false,
  };
}

int _second(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;
