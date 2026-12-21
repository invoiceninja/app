import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import 'package:admin/data/db/dao/activity_records_dao.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/task_repository.dart'
    show TimeLogReplaceResult;
import 'package:admin/domain/tasks/auto_timesheets.dart';
import 'package:admin/domain/tasks/device_meetings.dart';
import 'package:admin/domain/tasks/handled_time.dart';
import 'package:admin/domain/tasks/timesheet_drafts.dart';
import 'package:admin/domain/tasks/timesheet_learning.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/timesheet_approvals.dart';

final _log = Logger('TimesheetDrafts');

/// A draft as the column shows it: the engine's, with what the user changed.
/// Approving takes these, so what is saved is what was on screen.
class DraftRow {
  const DraftRow({
    required this.companyId,
    required this.day,
    required this.key,
    required this.draft,
    required this.spans,
    required this.destination,
    required this.chosen,
  });

  /// What it was drafted for: a row held past a change of either is refused.
  final String companyId;
  final Date day;

  /// Its start as drafted: what stays while time is still being recorded onto
  /// its end.
  final int key;
  final TimesheetDraft draft;

  /// Its time, resized or not.
  final List<TimeSpan> spans;
  final TimesheetDestination? destination;

  /// The user picked [destination].
  final bool chosen;

  /// Has somewhere to go: a new task needs a name.
  bool get ready => switch (destination) {
    null => false,
    ExistingTaskDestination() => true,
    NewTaskDestination(:final name) => name.trim().isNotEmpty,
  };

  /// What Approve-all takes: matched surely, or picked by the user.
  bool get sure =>
      ready && (chosen || draft.confidence == DraftConfidence.sure);

  Duration get length =>
      spans.fold(Duration.zero, (sum, s) => sum + s.end.difference(s.start));
}

/// What an approval did, and what its Undo needs.
class DraftsApproved {
  const DraftsApproved({
    required this.companyId,
    required this.day,
    required this.outcome,
    required this.learnedBefore,
    required this.learnedAfter,
  });

  final String companyId;
  final Date day;
  final ApprovalOutcome outcome;
  final String learnedBefore;
  final String learnedAfter;
}

/// One day's drafts for one company, live: drafted again whenever the record,
/// the user's tasks, the meetings, the rules or the time dealt with change
/// (docs/automatic-timesheets.md § The day's drafts are worked out, never
/// stored). Everything it reads is on this device.
class TimesheetDraftsModel extends ChangeNotifier {
  TimesheetDraftsModel({
    required this.records,
    required this.approvals,
    required this.learning,
    required this.setLearning,
    required this.handled,
    required this.setHandled,
    required this.watchTasks,
    required this.loadClients,
    required this.loadProjects,
    required this.resolveTaskId,
    this.loadLoggedElsewhere,
    this.meetings,
    this.meetingEvents,
    this.ownDomains = const {},
    this.recordEvery = const Duration(seconds: 15),
    DateTime Function() now = DateTime.now,
  }) : _now = now {
    for (final l in _listened) {
      l.addListener(_schedule);
    }
    _recordSub = records.changes().listen((_) => _onRecord());
  }

  final ActivityRecordsDao records;
  final TimesheetApprovals approvals;
  final ValueListenable<String> learning;
  final Future<void> Function(String) setLearning;

  /// The time already dealt with ([HandledTime]).
  final ValueListenable<String> handled;
  final Future<void> Function(String) setHandled;

  /// The user's own tasks in the company, with the time they hold since a day.
  final Stream<List<Task>> Function(String companyId, DateTime since)
  watchTasks;
  final Future<List<TimesheetClient>> Function(String companyId) loadClients;
  final Future<List<TimesheetProject>> Function(String companyId) loadProjects;

  /// The real id of a task made offline, once it synced.
  final Future<String> Function(String taskId) resolveTaskId;

  /// The time the user logged on a day in the other companies.
  final Future<List<TimeSpan>> Function(String companyId, Date day)?
  loadLoggedElsewhere;

  /// The device's calendar, and its meetings for the day while Show meetings
  /// to log is on, less hidden ones and calendars that are off. Read each
  /// time and never stored with the record.
  final Listenable? meetings;
  final List<DeviceEvent> Function(Date day)? meetingEvents;
  final Set<String> ownDomains;

  /// How often, at most, the recorder's writes draft again.
  final Duration recordEvery;
  final DateTime Function() _now;

  List<Listenable> get _listened => [learning, handled, ?meetings];

  StreamSubscription<void>? _recordSub;
  StreamSubscription<List<Task>>? _taskSub;
  Timer? _recordTimer;
  bool _disposed = false;
  bool _scheduled = false;
  int _epoch = 0;

  String _companyId = '';
  Date? _day;
  List<Task>? _tasks;
  List<TimesheetClient> _clients = const [];
  List<TimesheetProject> _projects = const [];
  List<ActivityRecord>? _history;
  List<DeviceEvent> _events = const [];
  TimesheetDay _result = _none;
  bool _loaded = false;
  bool _approving = false;

  static const _none = TimesheetDay(drafts: [], away: [], notWork: []);

  final Map<int, TimesheetDestination> _destinations = {};
  final Map<int, TimeSpan> _bounds = {};

  /// Where a draft ended when the user said something about it: what is
  /// recorded after is a draft of its own.
  final Set<DateTime> _cuts = {};

  /// Rows being approved or marked: off the screen until that is done.
  final Set<int> _leaving = {};

  /// Meetings marked Not work while still on. In memory: after a restart the
  /// rest of one is a draft again, seen and not lost.
  final Set<String> _notWorkMeetings = {};
  DateTime _draftedAt = DateTime.fromMillisecondsSinceEpoch(0);

  Date? get day => _day;
  String get companyId => _companyId;

  /// Whether the day has been drafted once: before it, nothing is known, which
  /// is not the same as no drafts.
  bool get loaded => _loaded;
  bool get approving => _approving;

  /// The day could not be drafted, so [loaded] stays false: offer [retry].
  bool get failed => _failed;
  bool _failed = false;
  List<AwaySpan> get away => _result.away;

  List<DraftRow> get rows => [
    for (final d in _result.drafts)
      if (!_leaving.contains(_keyOf(d))) _row(d),
  ];

  /// What Approve-all takes.
  List<DraftRow> get sureRows => [
    for (final r in rows)
      if (r.sure) r,
  ];

  Duration get total => rows.fold(Duration.zero, (sum, r) => sum + r.length);

  static int _keyOf(TimesheetDraft d) => d.start.millisecondsSinceEpoch;

  DraftRow _row(TimesheetDraft d) {
    final key = _keyOf(d);
    final chosen = _destinations[key];
    var to = chosen ?? d.destination;
    if (to is NewTaskDestination && to.name.trim().isEmpty) {
      to = to.named(d.suggestedName);
    }
    return DraftRow(
      companyId: _companyId,
      day: _day!,
      key: key,
      draft: d,
      spans: _resized(d, _bounds[key]),
      destination: to,
      chosen: chosen != null,
    );
  }

  /// [d]'s spans with its ends moved to [bounds]: its first and last are
  /// stretched or cut, the breaks between them kept.
  static List<TimeSpan> _resized(TimesheetDraft d, TimeSpan? bounds) {
    if (bounds == null) return d.spans;
    final inside = [
      for (final s in d.spans)
        if (s.end.isAfter(bounds.start) && s.start.isBefore(bounds.end)) s,
    ];
    if (inside.isEmpty) return d.spans;
    return [
      for (final (i, s) in inside.indexed)
        (
          start: i == 0 ? bounds.start : s.start,
          end: i == inside.length - 1 ? bounds.end : s.end,
        ),
    ];
  }

  /// Shows [day] of [companyId].
  void show({required String companyId, required Date day}) {
    if (companyId == _companyId && day == _day) return;
    final company = companyId != _companyId;
    // A pass under way is for what was shown before.
    _epoch++;
    _companyId = companyId;
    _day = day;
    _loaded = false;
    _failed = false;
    _result = _none;
    _events = const [];
    _history = null;
    _destinations.clear();
    _bounds.clear();
    _cuts.clear();
    _leaving.clear();
    _tasks = null;
    if (company) {
      _clients = const [];
      _projects = const [];
      unawaited(_loadNames(companyId));
    }
    _listen(companyId, day);
    notifyListeners();
  }

  void _listen(String companyId, Date day) {
    unawaited(_taskSub?.cancel());
    // The history rule reads what past time went to.
    final since = DateTime(day.year, day.month, day.day - _historyDays);
    _taskSub = watchTasks(companyId, since).listen((tasks) {
      _tasks = tasks;
      _schedule();
    }, onError: (Object e, StackTrace st) => _fail('reading tasks', e, st));
  }

  void retry() {
    final day = _day;
    if (day == null) return;
    _failed = false;
    _listen(_companyId, day);
    _schedule();
    notifyListeners();
  }

  void _fail(String what, Object e, StackTrace st) {
    _log.warning('$what failed: ${e.runtimeType}', null, st);
    if (_disposed || _loaded) return;
    _failed = true;
    notifyListeners();
  }

  static const _historyDays = 30;

  Future<void> _loadNames(String companyId) async {
    try {
      final (clients, projects) = await (
        loadClients(companyId),
        loadProjects(companyId),
      ).wait;
      if (_disposed || companyId != _companyId) return;
      _clients = clients;
      _projects = projects;
      _schedule();
    } catch (e, st) {
      // Drafts still come, matched to tasks alone.
      _log.warning('reading client names failed: ${e.runtimeType}', null, st);
    }
  }

  /// The recorder writes at every change of app or title: drafted at the
  /// first, then at most every [recordEvery].
  void _onRecord() {
    if (_disposed || _recordTimer != null) return;
    _schedule();
    _recordTimer = Timer(recordEvery, () {
      _recordTimer = null;
      _schedule();
    });
  }

  /// Drafts again, once for a burst of changes.
  void _schedule() {
    if (_disposed || _scheduled) return;
    _scheduled = true;
    scheduleMicrotask(() {
      _scheduled = false;
      unawaited(_draft());
    });
  }

  Future<void> _draft() async {
    final day = _day;
    final tasks = _tasks;
    if (_disposed || day == null || tasks == null) return;
    final epoch = ++_epoch;
    final companyId = _companyId;
    try {
      // The past is read once per day shown; only the day itself changes.
      final history = _history ?? await records.retained(companyId: companyId);
      final rows = await records.recordsOn(day, companyId: companyId);
      final elsewhere =
          await loadLoggedElsewhere?.call(companyId, day) ?? const <TimeSpan>[];
      final learned = await _resolvedLearning(companyId);
      if (_disposed || epoch != _epoch) return;
      _history = history;
      _events = meetingEvents?.call(day) ?? const [];
      final now = _draftedAt = _now();
      _result = draftTimesheet(
        day: day,
        now: now,
        companyId: companyId,
        activity: [
          ...rows,
          // Meetings count only on a day this device recorded: the calendar
          // alone is the Day view's own meetings to log.
          if (rows.isNotEmpty)
            for (final e in _events)
              if (!_notWorkMeetings.contains(e.logKey)) ?_meeting(e, day, rows),
        ],
        history: history,
        tasks: tasks,
        projects: _projects,
        clients: _clients,
        learning: learned,
        ownDomains: ownDomains,
        loggedElsewhere: [...elsewhere, ..._handledNear(day)],
        cuts: _cuts.toList(),
      );
    } catch (e, st) {
      if (epoch == _epoch) _fail('drafting the day', e, st);
      return;
    }
    final keys = {for (final d in _result.drafts) _keyOf(d)};
    _destinations.removeWhere((k, _) => !keys.contains(k));
    _bounds.removeWhere((k, _) => !keys.contains(k));
    _loaded = true;
    _failed = false;
    notifyListeners();
  }

  /// [companyId]'s rules and choices, a task made offline by its real id.
  Future<TimesheetLearning> _resolvedLearning(String companyId) async {
    final l = TimesheetLearningStore.decode(learning.value).of(companyId);
    if (!l.learned.any((c) => _tempTask(c.destination) != null)) return l;
    return TimesheetLearning(
      rules: l.rules,
      learned: [
        for (final c in l.learned)
          if (_tempTask(c.destination) case final id?)
            LearnedChoice(
              appId: c.appId,
              titleKey: c.titleKey,
              destination: ExistingTaskDestination(await resolveTaskId(id)),
              count: c.count,
              lastUsed: c.lastUsed,
            )
          else
            c,
      ],
    );
  }

  static String? _tempTask(TimesheetDestination d) => switch (d) {
    ExistingTaskDestination(:final taskId) when taskId.startsWith('tmp_') =>
      taskId,
    _ => null,
  };

  /// [e] as the engine takes it: the part on [day], less when the user was
  /// away or idle (that is offered as Away, with the meeting's name).
  static ActivityRecord? _meeting(
    DeviceEvent e,
    Date day,
    List<ActivityRecord> rows,
  ) {
    if (e.allDay || e.free || e.cancelled) return null;
    if (e.response == MeetingResponse.declined) return null;
    if (e.end.difference(e.start) > kMeetingMaxLength) return null;
    final midnight = DateTime(day.year, day.month, day.day);
    final next = DateTime(day.year, day.month, day.day + 1);
    final start = e.start.isBefore(midnight) ? midnight : e.start;
    final end = e.end.isAfter(next) ? next : e.end;
    if (!start.isBefore(end)) return null;
    return ActivityRecord(
      appId: kCalendarAppId,
      appName: '',
      event: ActivityEvent(
        key: e.logKey,
        title: e.title,
        attendeeDomains: {
          for (final a in e.attendeeEmails) ?emailDomain(a),
        }.toList(),
      ),
      start: start,
      end: end,
      gaps: [
        for (final r in rows)
          for (final g in r.gaps)
            if (g.start.isBefore(end) && g.end.isAfter(start)) g,
      ],
    );
  }

  /// Where the user says [row]'s time goes: the time they saw, not what is
  /// recorded after it.
  void assign(DraftRow row, TimesheetDestination destination) {
    if (!_current(row)) return;
    _destinations[row.key] = destination;
    _cutAfter(row);
  }

  /// Moves the ends of [row]; the lane that asks keeps them off other drafts,
  /// logged time and the future.
  void resize(DraftRow row, TimeSpan bounds) {
    if (!_current(row) || !bounds.start.isBefore(bounds.end)) return;
    if (!row.draft.spans.any((s) => spansOverlap(s, bounds))) return;
    _bounds[row.key] = bounds;
    _cutAfter(row);
  }

  void _cutAfter(DraftRow row) {
    _cuts.add(row.draft.end);
    notifyListeners();
  }

  /// Best effort where it follows a write: the value is held at once, and
  /// what is logged is covered by its entry too.
  Future<void> _setHandled(HandledTime Function(HandledTime) change) async {
    try {
      await setHandled(change(HandledTime.decode(handled.value)).encode());
    } catch (e, st) {
      _log.warning('keeping handled time failed: ${e.runtimeType}', null, st);
    }
  }

  /// Approve, Undo and Not work one after another: each reads a log or the
  /// time dealt with and writes it back whole, so two at once lose one.
  Future<T> _inTurn<T>(Future<T> Function() job) {
    final done = _tail.then((_) => job());
    _tail = done.then((_) {}, onError: (_) {});
    return done;
  }

  Future<void> _tail = Future.value();

  /// Whether [row] is of what is shown now, and not being dealt with already:
  /// a dialog can hold one past a change of day or company.
  bool _current(DraftRow row) =>
      row.companyId == _companyId &&
      row.day == _day &&
      !_leaving.contains(row.key);

  /// Takes [keys] off the screen until the next pass, which finds their time
  /// dealt with.
  void _drop(Iterable<int> keys) {
    final gone = keys.toSet();
    _epoch++;
    _result = TimesheetDay(
      drafts: [
        for (final d in _result.drafts)
          if (!gone.contains(_keyOf(d))) d,
      ],
      away: _result.away,
      notWork: _result.notWork,
    );
    _destinations.removeWhere((k, _) => gone.contains(k));
    _bounds.removeWhere((k, _) => gone.contains(k));
    _schedule();
  }

  /// Marks the time of [rows] "Not work", for this day and in every company:
  /// it is the time that wasn't work. Only the time shown, so nothing unseen
  /// is ever hidden; a meeting still on is left out from here on as well, but
  /// not what else is recorded during it. The returned call takes it back.
  Future<Future<void> Function()> markNotWork(List<DraftRow> rows) {
    final day = _day;
    final mine = rows.where(_current).toList();
    if (day == null || mine.isEmpty) return Future.value(() async {});
    final companyId = _companyId;
    final now = _now();
    final meetings = {
      for (final r in mine)
        for (final e in _events)
          if (e.logKey == r.draft.evidence.first.eventKey &&
              e.end.isAfter(now) &&
              !r.draft.end.isBefore(_draftedAt))
            e.logKey,
    };
    final keys = [for (final r in mine) r.key];
    _notWorkMeetings.addAll(meetings);
    _leaving.addAll(keys);
    notifyListeners();
    return _inTurn(() async {
      // Less what is marked already, so one Undo is enough.
      final spans = subtractSpans([
        for (final r in mine) ...r.spans.map(handledSpan),
      ], _handledNear(day));
      await _setHandled((h) => h.plus(day, spans));
      _leaving.removeAll(keys);
      if (_shows(companyId, day)) _drop(keys);
      if (!_disposed) notifyListeners();
      return () => _inTurn(() async {
        _notWorkMeetings.removeAll(meetings);
        await _setHandled((h) => h.minus(day, spans));
        await _release(companyId, day);
        _schedule();
      });
    });
  }

  bool _shows(String companyId, Date day) =>
      companyId == _companyId && day == _day;

  List<TimeSpan> _handledNear(Date day) =>
      HandledTime.decode(handled.value).near(day);

  /// Approves [rows] as they were shown: that time, to that place, under that
  /// name, whatever has been recorded since. Time logged meanwhile (a sync, a
  /// timer, another approval) is refused, never logged twice. Learns the
  /// places the user picked. Null when there is nothing to approve or an
  /// approval is under way; throws only before anything was written.
  Future<DraftsApproved?> approve(List<DraftRow> rows) async {
    final day = _day;
    final picked = [
      for (final r in rows)
        if (r.ready && _current(r)) r,
    ];
    if (_approving || day == null || picked.isEmpty) return null;
    final companyId = _companyId;
    final keys = [for (final r in picked) r.key];
    _approving = true;
    _leaving.addAll(keys);
    notifyListeners();
    try {
      return await _inTurn(() => _approve(companyId, day, picked));
    } finally {
      _approving = false;
      _leaving.removeAll(keys);
      if (!_disposed) notifyListeners();
    }
  }

  Future<DraftsApproved> _approve(
    String companyId,
    Date day,
    List<DraftRow> picked,
  ) async {
    final own = await watchTasks(
      companyId,
      DateTime(day.year, day.month, day.day),
    ).first;
    final logged = [
      ...loggedSpansOf(own, now: _now()),
      ...await loadLoggedElsewhere?.call(companyId, day) ?? const <TimeSpan>[],
      ..._handledNear(day),
    ];
    final byDraft = <DraftApproval, DraftRow>{};
    final late = <({DraftApproval draft, TimeLogReplaceResult? why})>[];
    for (final r in picked) {
      final draft = DraftApproval(
        spans: r.spans,
        destination: r.destination!,
        eventKey: r.draft.evidence.first.eventKey,
      );
      if (r.spans.any((s) => logged.any((l) => spansOverlap(s, l)))) {
        late.add((draft: draft, why: TimeLogReplaceResult.changedElsewhere));
        continue;
      }
      byDraft[draft] = r;
      logged.addAll(r.spans);
    }
    final done = await approvals.approve(
      companyId: companyId,
      drafts: byDraft.keys.toList(),
      takenEvents: {
        for (final t in own)
          if (t.meta?.calendarEventId case final id?) unscopedEventId(id),
      },
    );
    final outcome = ApprovalOutcome(
      changes: done.changes,
      refused: [...late, ...done.refused],
    );
    final spans = [for (final c in outcome.changes) ...c.spans];
    await _setHandled((h) => h.plus(day, spans));
    await _claim(companyId, day, spans);
    final before = learning.value;
    final after = await _learn(companyId, outcome, byDraft);
    if (_shows(companyId, day)) {
      _drop([for (final d in outcome.approved) byDraft[d]!.key]);
    }
    return DraftsApproved(
      companyId: companyId,
      day: day,
      outcome: outcome,
      learnedBefore: before,
      learnedAfter: after,
    );
  }

  /// Whether nothing is left of [r] to draft, so it can be one company's.
  /// Until then every company is offered the rest.
  static bool _finished(ActivityRecord r, List<TimeSpan> dealtWith) =>
      subtractSpans(
        [(start: r.start, end: r.end)],
        [for (final g in r.gaps) (start: g.start, end: g.end), ...dealtWith],
      ).every((s) => s.end.difference(s.start) < kDraftMinLength);

  /// The record rows [approved] finished are [companyId]'s from now on.
  Future<void> _claim(
    String companyId,
    Date day,
    List<TimeSpan> approved,
  ) async {
    try {
      final dealtWith = _handledNear(day);
      await records.claim(
        companyId: companyId,
        ids: [
          for (final r in await records.recordsOn(day, companyId: companyId))
            if (r.id case final id?
                when approved.any(
                      (s) => spansOverlap((start: r.start, end: r.end), s),
                    ) &&
                    _finished(r, dealtWith))
              id,
        ],
      );
    } catch (e, st) {
      // The time is logged and dealt with either way.
      _log.warning('claiming the record failed: ${e.runtimeType}', null, st);
    }
  }

  /// Gives back the rows [companyId] claimed that have time left again.
  Future<void> _release(String companyId, Date day) async {
    try {
      final dealtWith = _handledNear(day);
      await records.release(
        companyId: companyId,
        ids: [
          for (final r in await records.recordsOn(day, companyId: companyId))
            if (r.id case final id? when !_finished(r, dealtWith)) id,
        ],
      );
    } catch (e, st) {
      _log.warning('releasing the record failed: ${e.runtimeType}', null, st);
    }
  }

  /// Remembers where the user sent what each picked draft mostly was: a
  /// document, or a meeting's series. Best effort: the time is logged.
  Future<String> _learn(
    String companyId,
    ApprovalOutcome outcome,
    Map<DraftApproval, DraftRow> byDraft,
  ) async {
    final before = learning.value;
    try {
      final store = TimesheetLearningStore.decode(before);
      var learned = store.of(companyId);
      for (final c in outcome.changes) {
        for (final d in c.drafts) {
          final row = byDraft[d]!;
          if (!row.chosen) continue;
          final main = row.draft.evidence.first;
          final meeting = main.eventKey.isNotEmpty;
          final titleKey = meeting
              ? ActivityEvent(key: main.eventKey, title: '').seriesKey
              : activityTitleKey(main.title);
          if (titleKey.isEmpty) continue;
          learned = learned.learn(
            appId: meeting ? kCalendarAppId : main.appId,
            titleKey: titleKey,
            destination: ExistingTaskDestination(c.taskId),
            at: _now().toUtc(),
          );
        }
      }
      final after = store.withCompany(companyId, learned).encode();
      if (learned.learned.equals(store.of(companyId).learned)) return before;
      await setLearning(after);
      return after;
    } catch (e, st) {
      _log.warning('remembering a choice failed: ${e.runtimeType}', null, st);
      return learning.value;
    }
  }

  /// Takes [approval] back: its entries, the time dealt with, the record rows
  /// that have time left again, and what it taught, unless something else was
  /// learned since. False when a task could not be put back.
  Future<bool> undo(DraftsApproved approval) => _inTurn(() async {
    final undone = await approvals.undo(
      companyId: approval.companyId,
      outcome: approval.outcome,
    );
    await _setHandled(
      (h) => h.minus(approval.day, [for (final c in undone) ...c.spans]),
    );
    await _release(approval.companyId, approval.day);
    final all = undone.length == approval.outcome.changes.length;
    if (all &&
        learning.value == approval.learnedAfter &&
        approval.learnedAfter != approval.learnedBefore) {
      await setLearning(approval.learnedBefore);
    }
    return all;
  });

  @override
  void dispose() {
    _disposed = true;
    for (final l in _listened) {
      l.removeListener(_schedule);
    }
    _recordTimer?.cancel();
    unawaited(_recordSub?.cancel());
    unawaited(_taskSub?.cancel());
    super.dispose();
  }
}
