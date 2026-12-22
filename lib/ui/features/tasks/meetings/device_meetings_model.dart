import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:admin/data/models/api/calendar_connection_api_model.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/prefs/device_pref.dart';
import 'package:admin/data/services/device_calendar.dart';
import 'package:admin/domain/tasks/device_meetings.dart';
import 'package:admin/domain/tasks/device_meetings_prefs.dart';

/// What the meeting screens show for the day in view (docs/device-meetings.md).
enum MeetingsPhase {
  /// Nothing: no calendar on this platform, access restricted, the switch
  /// off, or a dismissed teaser or refused line.
  none,

  /// Never asked: "See meetings to log", with Show meetings.
  teaser,

  /// Refused: "Calendar access is off", with Open settings.
  denied,

  /// Allowed: the day's meetings.
  meetings,
}

/// The device's calendar for the Tasks views: where access stands, the
/// calendars, the day's events in memory (never Drift), and the screens'
/// choices (docs/device-meetings.md). One per screen; the screen passes the
/// day in view to [load].
class DeviceMeetingsModel extends ChangeNotifier {
  DeviceMeetingsModel({
    required this.source,
    required this.prefs,
    required this.record,
    required this.serverCalendar,
    this.listenForResume = true,
    this.resolveTaskId,
    this.loadServerStatus,
    this.lookUpTasks,
    this.watchOwnTasks,
    DateTime Function() now = DateTime.now,
  }) : _now = now {
    prefs.addListener(_onPrefs);
    record.addListener(_onRecord);
    serverCalendar.addListener(_onServer);
    if (listenForResume && source.isAvailable) {
      // Back from the system settings: access may have changed there.
      _lifecycle = AppLifecycleListener(onResume: refresh);
    }
    _onServer();
    unawaited(loadServerStatus?.call());
    unawaited(_checkAccess());
  }

  final DeviceCalendarSource source;
  final DevicePref<String> prefs;
  final DevicePref<String> record;

  /// The server calendar connection: with one connected, the switch starts
  /// off and its account's calendars start off.
  final ValueListenable<CalendarConnection?> serverCalendar;
  final bool listenForResume;

  /// The real id a `tmp_` task id became once its create synced (the
  /// repository's id remap), so a meeting logged to a new task offline still
  /// reads "Logged to …" after the sync.
  final Future<String> Function(String id)? resolveTaskId;

  /// Reads the server calendar's status again (unknown until it answers);
  /// called when the model is built and on every resume.
  final Future<void> Function()? loadServerStatus;

  /// The tasks a record names, in any state, from the cache: an archived one
  /// keeps its meeting logged, a deleted one offers it again.
  final Future<List<Task>> Function(String companyId, Iterable<String> ids)?
  lookUpTasks;

  /// The user's own tasks, archived ones too, that can hold time since
  /// [since]: their time covers a meeting whatever the views list.
  final Stream<List<Task>> Function({
    required String companyId,
    required DateTime since,
    required String userId,
  })?
  watchOwnTasks;
  final DateTime Function() _now;

  /// [watchOwnTasks]'s latest, and what it is for.
  List<Task> _own = const [];
  (String, String, Date)? _ownKey;
  StreamSubscription<List<Task>>? _ownSub;

  /// [lookUpTasks]'s latest, by id, for the recorded ids the views' tasks
  /// lack ([_recordKey] names the ids asked; one asked and not returned is
  /// gone: deleted or purged, as archived tasks are still returned).
  Map<String, Task> _recordTasks = const {};
  String _recordKey = '';
  Set<String> _recordAsked = const {};

  /// One [_resolveTempIds] at a time; `tmp_` ids already asked about this
  /// session (asked again after a resume).
  Future<void>? _resolving;
  final Set<String> _askedTemp = {};

  /// [suggestions]'s last answer, for the same inputs.
  int _rev = 0;
  ({int rev, Object tasks, String user, String company})? _memoKey;
  List<MeetingSuggestion> _memo = const [];

  AppLifecycleListener? _lifecycle;
  bool _disposed = false;

  DeviceCalendarAccess? _access;
  List<DeviceCalendar> _calendars = const [];
  List<DeviceEvent> _events = const [];
  Date? _day;
  int _days = 1;
  Date? _loadedDay;
  int _loadedDays = 0;
  int _epoch = 0;

  /// Set when access was just granted: the screen opens Choose calendars
  /// once, then clears it.
  bool justGranted = false;

  /// Null until the first answer.
  DeviceCalendarAccess? get access => _access;
  bool get available => source.isAvailable;
  List<DeviceCalendar> get calendars => _calendars;

  /// The events that start in the days last [load]ed, once read: a meeting
  /// across midnight is listed, counted and drawn on its start day only.
  List<DeviceEvent> get events {
    final day = _day;
    if (day == null || _loadedDay != day || _loadedDays != _days) {
      return const <DeviceEvent>[];
    }
    final from = DateTime(day.year, day.month, day.day);
    final to = DateTime(day.year, day.month, day.day + _days);
    return [
      for (final e in _events)
        if (!e.start.isBefore(from) && e.start.isBefore(to)) e,
    ];
  }

  /// Those of [day] for its drafts (docs/automatic-timesheets.md), one still
  /// on too: not hidden, nor logged, as [suggestions] has it, unless it was
  /// logged by approving a draft ([handled]), which may be only part of it.
  List<DeviceEvent> toDraft(
    Date day,
    List<MeetingSuggestion> suggestions, {
    bool Function(DeviceEvent event)? handled,
  }) {
    if (phase != MeetingsPhase.meetings || _day != day) return const [];
    final hidden = meetingsRecord.hiddenSet;
    final logged = {
      for (final s in suggestions)
        if (s.state == MeetingState.logged) s.event.logKey,
    };
    return [
      for (final e in events)
        if (!hidden.contains(e.logKey) &&
            (!logged.contains(e.logKey) || (handled?.call(e) ?? false)))
          e,
    ];
  }

  DeviceMeetingsPrefs get settings => DeviceMeetingsPrefs.decode(prefs.value);
  MeetingsRecord get meetingsRecord => MeetingsRecord.decode(record.value);

  /// Whether the server calendar's status is known, read now or last time
  /// (kept with the account for when the server can't be asked): until it
  /// is, a connected one can't be told from none, so nothing shows and no
  /// default is picked.
  bool get serverCalendarKnown =>
      serverCalendar.value != null || meetingsRecord.serverConnected != null;

  bool get serverCalendarConnected =>
      serverCalendar.value?.connected ??
      meetingsRecord.serverConnected ??
      false;

  String get _serverEmail =>
      (serverCalendar.value?.email ?? meetingsRecord.serverEmail).toLowerCase();

  /// The server's answer is kept with the account for the next time it
  /// can't be asked.
  void _onServer() {
    final c = serverCalendar.value;
    if (c != null) {
      final r = meetingsRecord;
      final email = c.email ?? '';
      if (r.serverConnected != c.connected || r.serverEmail != email) {
        unawaited(record.set(r.withServer(c.connected, email).encode()));
      }
    }
    _onPrefs();
  }

  bool get shown =>
      meetingsShown(settings, serverCalendarConnected: serverCalendarConnected);

  Set<String> get calendarsOn => settings.calendarsOn ?? const {};

  MeetingsPhase get phase {
    if (!available || !serverCalendarKnown || !shown) {
      return MeetingsPhase.none;
    }
    return switch (_access) {
      DeviceCalendarAccess.notAsked =>
        settings.teaserDismissed ? MeetingsPhase.none : MeetingsPhase.teaser,
      DeviceCalendarAccess.denied =>
        settings.deniedDismissed ? MeetingsPhase.none : MeetingsPhase.denied,
      DeviceCalendarAccess.granted => MeetingsPhase.meetings,
      _ => MeetingsPhase.none,
    };
  }

  /// The meetings for the days in view, by start. [tasks] are the
  /// company's tasks, unfiltered (a Day-view filter never un-logs a
  /// meeting): only [userId]'s own count towards covering one, and only
  /// those they created can tick one by `meta`; the device's record names
  /// any task it was logged to.
  List<MeetingSuggestion> suggestions({
    required List<Task> tasks,
    required String userId,
    required String companyId,
  }) {
    if (phase != MeetingsPhase.meetings) return const [];
    // Keyed on the minute too, so a meeting that ended while the screen was
    // open is offered at the next rebuild after it ends (nothing ticks).
    final minute = _now().millisecondsSinceEpoch ~/ 60000;
    final key = (
      rev: _rev * 100000000 + minute,
      tasks: tasks,
      user: userId,
      company: companyId,
    );
    final memo = _memoKey;
    if (memo != null &&
        memo.rev == key.rev &&
        identical(memo.tasks, tasks) &&
        memo.user == userId &&
        memo.company == companyId) {
      return _memo;
    }
    final r = meetingsRecord;
    final logged = r.loggedIn(companyId);
    // A recorded task the views don't list (archived, deleted, purged) is
    // looked up in any state; until it answers the record stands.
    final viewIds = {for (final t in tasks) t.id};
    final missing = {
      for (final e in events)
        if (logged[e.logKey] case final id? when !viewIds.contains(id)) id,
    };
    final askKey = '$companyId|${(missing.toList()..sort()).join(',')}';
    if (missing.isNotEmpty && askKey != _recordKey) {
      scheduleMicrotask(() => _lookUpRecorded(companyId, missing, askKey));
    }
    final answered = askKey == _recordKey;
    // The views' tasks, then the user's own archived ones and the record's,
    // each once.
    final all = <String, Task>{
      for (final t in tasks) t.id: t,
      if (_ownKey?.$1 == companyId)
        for (final t in _own) t.id: t,
      if (answered)
        for (final t in _recordTasks.values) t.id: t,
    };
    // Asked and not returned: gone, so its meeting is offered again.
    final gone = answered
        ? {
            for (final id in _recordAsked)
              if (!_recordTasks.containsKey(id)) id,
          }
        : const <String>{};
    final own = ownTasks(all.values, userId).toList();
    final out = meetingsToLog(
      events,
      now: _now(),
      calendarsOn: calendarsOn,
      entries: [
        for (final t in own)
          if (!t.isDeleted) ...t.timeLog,
      ],
      // Every task, for the record (a meeting may be logged to a task the
      // user may edit but did not make); `meta` counts only theirs.
      tasks: all.values,
      logged: {
        for (final MapEntry(:key, :value) in logged.entries)
          if (!gone.contains(value)) key: value,
      },
      hidden: r.hiddenSet,
      userId: userId,
    );
    _memoKey = key;
    _memo = out;
    return out;
  }

  /// [userId]'s tasks: assigned to them, or theirs when assigned to no one.
  static Iterable<Task> ownTasks(Iterable<Task> tasks, String userId) =>
      tasks.where((t) => _isOwn(t, userId));

  static bool _isOwn(Task t, String userId) {
    final assigned = t.assignedUserId;
    return assigned.isNotEmpty ? assigned == userId : t.userId == userId;
  }

  /// The rows on tasks that are [userId]'s: assigned to them, or theirs when
  /// assigned to no one.
  static Iterable<({Task task, TimeEntry entry})> ownRows(
    Iterable<({Task task, TimeEntry entry})> rows,
    String userId,
  ) => rows.where((r) => _isOwn(r.task, userId));

  /// Reads the events of [days] days from [day] (one for the Day view,
  /// seven for the Week), once access is granted, for [companyId]'s
  /// [userId], whose own tasks (archived too) are watched for the time that
  /// covers a meeting.
  Future<void> load(
    Date day, {
    int days = 1,
    String? companyId,
    String? userId,
  }) async {
    _day = day;
    _days = days;
    if (companyId != null && userId != null) _watchOwn(companyId, userId, day);
    await _read();
  }

  void _watchOwn(String companyId, String userId, Date day) {
    final watch = watchOwnTasks;
    if (watch == null) return;
    final key = (companyId, userId, day);
    if (_ownKey == key) return;
    _ownKey = key;
    unawaited(_ownSub?.cancel());
    _own = const [];
    _ownSub = watch(
      companyId: companyId,
      since: DateTime(day.year, day.month, day.day),
      userId: userId,
    ).listen((tasks) => _set(() => _own = tasks));
  }

  /// Asks again where access stands, and the server calendar's status, and
  /// reads the day again (back from the system settings, or a pull).
  Future<void> refresh() async {
    _askedTemp.clear();
    // The recorded tasks are looked up again.
    _recordKey = '';
    _recordAsking = '';
    unawaited(loadServerStatus?.call());
    await _checkAccess();
  }

  /// Looks up the recorded tasks the views don't list, in any state.
  String _recordAsking = '';
  Future<void> _lookUpRecorded(
    String companyId,
    Set<String> ids,
    String key,
  ) async {
    final look = lookUpTasks;
    if (look == null || _disposed || key == _recordAsking) return;
    _recordAsking = key;
    final found = await look(companyId, ids);
    if (_disposed || key != _recordAsking) return;
    _set(() {
      _recordKey = key;
      _recordAsked = ids;
      _recordTasks = {for (final t in found) t.id: t};
    });
  }

  Future<void> _checkAccess() async {
    if (!available) {
      _set(() => _access = DeviceCalendarAccess.unavailable);
      return;
    }
    final a = await source.access();
    if (_disposed) return;
    _set(() => _access = a);
    if (a == DeviceCalendarAccess.granted) {
      await _loadCalendars();
      await _read();
    }
  }

  Future<void> _loadCalendars() async {
    final list = await source.calendars();
    if (_disposed) return;
    _set(() => _calendars = list);
  }

  Future<void> _read() async {
    final day = _day;
    if (day == null ||
        _access != DeviceCalendarAccess.granted ||
        !shown ||
        calendarsOn.isEmpty) {
      if (_loadedDay != null || _events.isNotEmpty) {
        _set(() {
          _events = const [];
          _loadedDay = null;
        });
      }
      return;
    }
    unawaited(_resolveTempIds());
    final epoch = ++_epoch;
    final from = DateTime(day.year, day.month, day.day);
    final to = DateTime(day.year, day.month, day.day + _days);
    final days = _days;
    final events = await source.events(
      from: from,
      to: to,
      calendarIds: calendarsOn,
    );
    if (_disposed || epoch != _epoch) return;
    _set(() {
      _events = events;
      _loadedDay = day;
      _loadedDays = days;
    });
  }

  /// A record of a meeting logged to a task made offline names its `tmp_`
  /// id; once the create synced, the record is moved to the real id.
  ///
  /// One run at a time; each `tmp_` id is asked about once a session (again
  /// after a resume), and one whose task is gone from the cache altogether
  /// (its create discarded) is dropped. The record is read again just before
  /// the write, and only the swaps are applied to it.
  Future<void> _resolveTempIds() =>
      _resolving ??= _resolveOnce().whenComplete(() => _resolving = null);

  Future<void> _resolveOnce() async {
    final resolve = resolveTaskId;
    if (resolve == null) return;
    final swaps = <String, String?>{};
    for (final MapEntry(key: key, value: id) in meetingsRecord.logged.entries) {
      if (!id.startsWith('tmp_') || !_askedTemp.add(id)) continue;
      final real = await resolve(id);
      if (_disposed) return;
      if (real != id && real.isNotEmpty) {
        swaps[key] = real;
        continue;
      }
      final look = lookUpTasks;
      final company = key.split('|').first;
      if (look != null && (await look(company, [id])).isEmpty) {
        if (_disposed) return;
        swaps[key] = null;
      }
    }
    if (swaps.isEmpty) return;
    var r = meetingsRecord;
    for (final MapEntry(:key, :value) in swaps.entries) {
      final now = r.logged[key];
      if (now == null || !now.startsWith('tmp_')) continue;
      r = value == null ? r.withoutRawLogged(key) : r.withRawLogged(key, value);
    }
    await record.set(r.encode());
  }

  /// The teaser's Show meetings, after the explanation: the system prompt.
  /// On a grant, turns Show meetings on (the user asked for them), picks the
  /// calendars that start on, and flags [justGranted].
  Future<DeviceCalendarAccess> requestAccess() async {
    final a = await source.request();
    if (_disposed) return a;
    _set(() => _access = a);
    if (a != DeviceCalendarAccess.granted) return a;
    await _saveSettings(settings.copyWith(enabled: true));
    await _loadCalendars();
    if (settings.calendarsOn == null) {
      await _pickDefaultCalendars();
    }
    justGranted = true;
    await _read();
    return a;
  }

  /// Work and shared calendars, and personal ones with meetings; a
  /// connected server calendar's account starts off, or its meetings show
  /// twice.
  Future<void> _pickDefaultCalendars() async {
    final now = _now();
    final recent = await source.events(
      from: now.subtract(const Duration(days: 30)),
      to: now,
      calendarIds: {for (final c in _calendars) c.id},
    );
    final serverEmail = serverCalendarConnected ? _serverEmail : '';
    final on = {
      for (final id in defaultCalendarsOn(_calendars, recent))
        if (serverEmail.isEmpty ||
            _calendars.firstWhere((c) => c.id == id).account.toLowerCase() !=
                serverEmail)
          id,
    };
    await _saveSettings(settings.copyWith(calendarsOn: on));
  }

  Future<void> setShown(bool on) async {
    await _saveSettings(settings.copyWith(enabled: on));
    if (on) {
      // Turned back on: the teaser and the refused line come back too.
      await _saveSettings(
        settings.copyWith(teaserDismissed: false, deniedDismissed: false),
      );
      await _checkAccess();
    }
  }

  Future<void> dismissTeaser() =>
      _saveSettings(settings.copyWith(teaserDismissed: true));

  Future<void> dismissDenied() =>
      _saveSettings(settings.copyWith(deniedDismissed: true));

  Future<void> setCalendarOn(String id, bool on) async {
    final next = {...calendarsOn};
    on ? next.add(id) : next.remove(id);
    await _saveSettings(settings.copyWith(calendarsOn: next));
    await _read();
  }

  Future<void> hide(String key) =>
      record.set(meetingsRecord.withHidden(key).encode());

  Future<void> unhide(String key) =>
      record.set(meetingsRecord.withoutHidden(key).encode());

  /// Calendars → Hidden meetings → Show: every hidden meeting comes back.
  Future<void> unhideAll() =>
      record.set(meetingsRecord.withoutAllHidden().encode());

  Future<void> markLogged(String companyId, String key, String taskId) =>
      record.set(meetingsRecord.withLogged(companyId, key, taskId).encode());

  Future<void> unmarkLogged(String companyId, String key) =>
      record.set(meetingsRecord.withoutLogged(companyId, key).encode());

  Future<void> _saveSettings(DeviceMeetingsPrefs next) =>
      prefs.set(next.encode());

  void _onPrefs() {
    _set(() {});
    // Turned on from another screen, which may just have been given access.
    if (shown && _access == DeviceCalendarAccess.notAsked) {
      unawaited(_checkAccess());
      return;
    }
    unawaited(_read());
  }

  void _onRecord() => _set(() {});

  void _set(VoidCallback change) {
    if (_disposed) return;
    change();
    _rev++;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    prefs.removeListener(_onPrefs);
    record.removeListener(_onRecord);
    serverCalendar.removeListener(_onServer);
    unawaited(_ownSub?.cancel());
    _lifecycle?.dispose();
    super.dispose();
  }
}
