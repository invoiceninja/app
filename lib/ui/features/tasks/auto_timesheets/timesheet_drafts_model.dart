import 'dart:async';
import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import 'package:admin/data/db/dao/activity_records_dao.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/task_repository.dart'
    show TimeLogReplaceResult, TooManyWorkedTasksException;
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';
import 'package:admin/domain/tasks/device_meetings.dart';
import 'package:admin/domain/tasks/logged_here.dart';
import 'package:admin/domain/tasks/draft_approval_queue.dart';
import 'package:admin/domain/tasks/handled_time.dart';
import 'package:admin/domain/tasks/task_day.dart' show taskPrimaryLabel;
import 'package:admin/domain/tasks/task_rounding.dart';
import 'package:admin/domain/tasks/timesheet_drafts.dart';
import 'package:admin/domain/tasks/timesheet_learning.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/other_company_drafts.dart';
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
    this.kept = false,
    this.alsoFor = const [],
    this.maybeLogged,
    this.remember = true,
    this.mayCreate = true,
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

  /// It was sure of [destination] when the user first moved an end, and stays
  /// so whatever else the end now takes in.
  final bool kept;

  /// The other companies as sure of this time as this one: it is nobody's
  /// until the user says so.
  final List<DraftedElsewhere> alsoFor;

  /// Time that may be this, logged already on a task that isn't the user's.
  final PerhapsLogged? maybeLogged;

  /// Its place needs no check: matched surely and here only, or the user's own
  /// word.
  bool get settled =>
      chosen ||
      (alsoFor.isEmpty &&
          maybeLogged == null &&
          (kept || draft.confidence == DraftConfidence.sure));

  /// Approving teaches [destination], where it was picked.
  final bool remember;

  /// The user may make a new task.
  final bool mayCreate;

  /// Has somewhere to go: a new task needs a name, and leave to make one.
  bool get ready => switch (destination) {
    null => false,
    ExistingTaskDestination() => true,
    NewTaskDestination(:final name) => mayCreate && name.trim().isNotEmpty,
  };

  /// The places it could go that the user may send it to.
  List<DraftCandidate> get candidates => [
    for (final c in draft.candidates)
      if (mayCreate || c.destination is! NewTaskDestination) c,
  ];

  /// What Approve-all takes: matched surely, or picked by the user.
  bool get sure => ready && settled;

  Duration get length =>
      spans.fold(Duration.zero, (sum, s) => sum + s.end.difference(s.start));

  DraftRow _contested(
    List<DraftedElsewhere> alsoFor,
    PerhapsLogged? maybeLogged,
  ) => DraftRow(
    companyId: companyId,
    day: day,
    key: key,
    draft: draft,
    spans: spans,
    destination: destination,
    chosen: chosen,
    kept: kept,
    alsoFor: alsoFor,
    maybeLogged: maybeLogged,
    remember: remember,
    mayCreate: mayCreate,
  );

  /// It with the place the user named for it.
  DraftRow on(TimesheetDestination to) => DraftRow(
    companyId: companyId,
    day: day,
    key: key,
    draft: draft,
    spans: spans,
    destination: to,
    chosen: true,
    remember: remember,
    mayCreate: mayCreate,
  );
}

/// Where a draft's time goes, in words. A name not on this device is blank.
class DraftPlace {
  const DraftPlace({
    required this.name,
    required this.isNew,
    required this.clientId,
    required this.client,
    required this.project,
  });

  /// The task, or what the new one will be called.
  final String name;
  final bool isNew;
  final String clientId;
  final String client;
  final String project;
}

/// The ends of a draft the user moved; null for one left alone.
typedef DraftEnds = ({DateTime? start, DateTime? end});

/// What the user said about a draft: where it goes, for this once or not, and
/// the time it was said about.
typedef DraftSaid = ({
  TimesheetDestination? destination,
  TimesheetDestination? kept,
  DraftEnds? ends,
  bool once,
  List<TimeSpan>? held,
});

/// What an approval did, and what its Undo needs.
class DraftsApproved {
  const DraftsApproved({
    required this.companyId,
    required this.day,
    required this.outcome,
    required this.learnedBefore,
    required this.learnedAfter,
    required this.said,
  });

  final String companyId;
  final Date day;
  final ApprovalOutcome outcome;
  final String learnedBefore;
  final String learnedAfter;

  /// By [DraftRow.key], for an Undo to put back.
  final Map<DraftApproval, (int, DraftSaid)> said;
}

/// One day's drafts for one company, live: drafted again whenever the record,
/// the user's tasks, the meetings, the rules or the time dealt with change
/// (docs/automatic-timesheets.md § The day's drafts are worked out, never
/// stored). Everything it drafts from is on this device; [refreshTasks] only
/// brings the shown company's tasks up to date there.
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
    this.mayCreate = _always,
    this.clientName,
    Stream<void>? namesChanged,
    this.namesEvery = const Duration(seconds: 30),
    this.tasksById,
    this.loadLoggedElsewhere,
    this.loggedHere,
    this.meetings,
    this.meetingEvents,
    this.ownDomains,
    this.refreshTasks,
    this.refreshWait = const Duration(seconds: 8),
    this.identity,
    DraftApprovalQueue? queue,
    this.others,
    this.othersEvery = const Duration(minutes: 1),
    this.recordEvery = const Duration(seconds: 15),
    DateTime Function() now = DateTime.now,
  }) : _now = now,
       _queue = queue ?? DraftApprovalQueue() {
    _queue.addListener(_onQueue);
    for (final l in _listened) {
      l.addListener(_schedule);
    }
    records.deletions.addListener(_onDeleted);
    _recordSub = records.changes().listen((_) => _onRecord());
    _namesSub = namesChanged?.listen((_) => _onNames());
  }

  /// Fetches the tasks that can hold time worked since a moment, or throws.
  /// Time logged on the web in a company just switched to is not on this
  /// device yet, and could be drafted and approved a second time.
  final Future<void> Function(String companyId, DateTime since)? refreshTasks;

  /// Who is signed in, to which company, over which store: an approval that
  /// waited writes nothing once this has changed.
  final Object? Function()? identity;

  /// Shared by every model, so a view opened again sees what an earlier one
  /// is still approving.
  final DraftApprovalQueue _queue;

  void _onQueue() {
    if (!_disposed) notifyListeners();
  }

  bool _isLeaving(int key) =>
      _leaving.contains(key) || _queue.holds(_companyId, _day, key);

  /// The longest an approval waits for them.
  final Duration refreshWait;

  /// From which day on the shown company's tasks were fetched, and when.
  ({Date from, DateTime at})? _fresh;

  /// The fetch under way: whether it worked, or null when another took over.
  Future<bool?>? _refreshing;
  Date? _refreshingFrom;
  int _refreshes = 0;
  int _refreshTries = 0;
  Timer? _refreshTimer;

  /// No use asking this company's again: refused.
  bool _refused = false;

  /// Nor from here or further back: too much to read.
  Date? _tooFar;

  /// Completed once another company is shown: what waits for this one stops.
  Completer<void> _left = Completer();

  /// A little further back than the day shown, or each step back would fetch.
  static const _freshDays = 7;

  bool get showsToday => _day == _today();

  bool _mayBeStale = false;

  /// Whether time logged on another device may be missing: the tasks could not
  /// be fetched, or not in time.
  bool get mayBeStale => _mayBeStale;

  void _setStale(bool stale) {
    if (_disposed || _mayBeStale == stale) return;
    _mayBeStale = stale;
    notifyListeners();
  }

  void _forgetFresh() {
    _refreshes++;
    _refreshTries = 0;
    _refreshTimer?.cancel();
    _refreshTimer = null;
    _refreshing = null;
    _fresh = null;
    _refused = false;
    _tooFar = null;
    _mayBeStale = false;
    _left.complete();
    _left = Completer();
  }

  /// Fetches the shown company's tasks, back to [day] at least, unless that
  /// was done [within] so long. Never throws.
  Future<bool?> _refresh(Date day, {required Duration within}) {
    final fetch = refreshTasks;
    if (fetch == null) return Future.value(true);
    final fresh = _fresh;
    if (fresh != null &&
        fresh.from.compareTo(day) <= 0 &&
        _now().difference(fresh.at).abs() < within) {
      // Said about another day, perhaps.
      if (day == _day) _setStale(false);
      return Future.value(true);
    }
    if (_refreshing case final under?
        when _refreshingFrom!.compareTo(day) <= 0) {
      return under;
    }
    final now = _now().toLocal();
    final today = Date(now.year, now.month, now.day);
    final from = (day.compareTo(today) < 0 ? day : today).addDays(-_freshDays);
    final tooFar = _tooFar;
    if (_refused || (tooFar != null && from.compareTo(tooFar) <= 0)) {
      if (day == _day) _setStale(true);
      return Future.value(false);
    }
    _refreshingFrom = from;
    final companyId = _companyId;
    final turn = ++_refreshes;
    _refreshTimer?.cancel();
    return _refreshing = () async {
      // A switch tells its listeners before the token changes: asked at once,
      // the server would answer for the company just left.
      await null;
      if (turn != _refreshes) return null;
      try {
        await fetch(companyId, DateTime(from.year, from.month, from.day));
        if (turn != _refreshes) return null;
        _refreshing = null;
        _fresh = (from: from, at: now);
        _refreshTries = 0;
        _setStale(false);
        return true;
      } catch (e) {
        if (turn != _refreshes) return null;
        _refreshing = null;
        // Offline, most often: approving goes on, as everything does offline.
        _log.fine('tasks not refreshed for the drafts: ${e.runtimeType}');
        _setStale(true);
        if (e is TooManyWorkedTasksException) {
          _tooFar = from;
        } else {
          // Or the next try would take the last fetch for one, and say so.
          _fresh = null;
        }
        if (e is PermissionDeniedException) _refused = true;
        if (_disposed || _refused || _tooFar == from) return false;
        final wait = Duration(minutes: math.min(10, 1 << _refreshTries));
        if (_refreshTries < 4) _refreshTries++;
        _refreshTimer = Timer(wait, _refreshShown);
        return false;
      }
    }();
  }

  /// For the day shown. Not one past the longest retention, which holds no
  /// drafts: it would read months of tasks for nothing.
  void _refreshShown() {
    final day = _day;
    if (day == null || _disposed) return;
    final now = _now().toLocal();
    final oldest = Date(
      now.year,
      now.month,
      now.day,
    ).addDays(-kActivityRetentionChoices.last);
    if (day.compareTo(oldest) < 0) return;
    unawaited(_refresh(day, within: const Duration(minutes: 10)));
  }

  /// Waits, [refreshWait] at most, for [companyId]'s tasks to be known back to
  /// [day] before an approval. It goes on without them, and says so; not once
  /// another company is shown.
  Future<void> _waitForTasks(String companyId, Date day) async {
    Future<void> known() async {
      while (companyId == _companyId) {
        if (await _refresh(day, within: const Duration(minutes: 1)) != null) {
          return;
        }
      }
    }

    await Future.any([known(), _left.future]).timeout(
      refreshWait,
      onTimeout: () {
        if (companyId == _companyId) _setStale(true);
      },
    );
    if (companyId != _companyId) {
      throw StateError('another company is shown');
    }
  }

  /// Some of the record was deleted: what was read of it goes at once, and a
  /// pass or a look under way with it, which would put it back. The next look
  /// waits for nothing.
  void _onDeleted() {
    // The pass below replaces it too, but one about to end would end first.
    _epoch++;
    _history = null;
    others?.forgetRecords();
    _lookedFor++;
    _looked = null;
    _lookTimer?.cancel();
    _lookTimer = null;
    if (_sureThere.isNotEmpty) {
      _sureThere = const [];
      _theirs = const [];
      if (!_disposed) notifyListeners();
    }
    _schedule();
  }

  /// Moved by a deletion or an Undo: a look from before says nothing any more.
  int _lookedFor = 0;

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

  /// Whether the user may make a task in a company: without it a draft for a
  /// new one waits to be put on a task they have.
  final bool Function(String companyId) mayCreate;
  static bool _always(String _) => true;

  /// The name of a client [loadClients] left out: an archived one.
  final Future<String> Function(String companyId, String clientId)? clientName;

  /// Tasks of the company by id, any that are on this device.
  final Future<List<Task>> Function(String companyId, Iterable<String> ids)?
  tasksById;

  /// The time logged on a day in the other companies, and anywhere on tasks
  /// that aren't the user's own. [loggedHere] tells to read it again.
  final Future<LoggedOnOthers> Function(String companyId, Date day)?
  loadLoggedElsewhere;
  final Listenable? loggedHere;

  /// The device's calendar, and its meetings for the day while Show meetings
  /// to log is on, less hidden ones and calendars that are off. Read each
  /// time and never stored with the record.
  final Listenable? meetings;
  final List<DeviceEvent> Function(Date day)? meetingEvents;

  /// The user's own email domains, which name no client.
  final Set<String> Function()? ownDomains;

  /// The day's drafts in the user's other companies, and how often, at most,
  /// they are worked out: each is as much work as this company's.
  final OtherCompanyDrafts? others;
  final Duration othersEvery;

  /// How often, at most, the recorder's writes draft again.
  final Duration recordEvery;
  final DateTime Function() _now;

  List<Listenable> get _listened => [learning, handled, ?meetings, ?loggedHere];

  StreamSubscription<void>? _recordSub;

  /// How long after a client or project changed the names are read again,
  /// once for all that change meanwhile: a new one is matched the same day,
  /// and a sync writes hundreds.
  final Duration namesEvery;
  StreamSubscription<void>? _namesSub;
  Timer? _namesTimer;
  DateTime? _namesSince;

  void _onNames() {
    if (_disposed || _companyId.isEmpty) return;
    // Once it is quiet, or a long sync would read thousands over and over;
    // five minutes at most.
    final since = _namesSince ??= _now();
    if (_namesTimer != null &&
        _now().difference(since) > const Duration(minutes: 5)) {
      return;
    }
    _namesTimer?.cancel();
    _namesTimer = Timer(namesEvery, () {
      _namesSince = null;
      _namesTimer = null;
      others?.forgetNames();
      unawaited(_loadNames(_companyId));
    });
  }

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

  /// The meetings the day's drafts speak for, drafted or dealt with: they are
  /// not offered to log a second time beside them.
  Set<String> get meetingKeys => _failed || !_loaded ? const {} : _meetingKeys;
  Set<String> _meetingKeys = const {};

  /// Those of [meetingKeys] whose time was approved or marked Not work: not to
  /// be offered again where the drafts aren't shown either.
  Set<String> get meetingsHandled =>
      _failed || !_loaded ? const {} : _meetingsHandled;
  Set<String> _meetingsHandled = const {};

  /// The meetings with half or more of their time so far in [spans], less what
  /// is logged of it: Meetings to log takes a meeting whole, so it would log
  /// that twice. One in
  /// neither the drafts nor Away (a short one, away from the Mac) is for the
  /// Day view's own Meetings to log.
  Set<String> _meetingsIn(
    Date day,
    List<TimeSpan> spans,
    List<TimeSpan> logged,
  ) => {
    for (final e in _events)
      if (_meeting(e, day, const []) case final m?)
        if ((
              start: m.start,
              end: m.end.isAfter(_draftedAt) ? _draftedAt : m.end,
            )
            case final s when s.start.isBefore(s.end))
          if (subtractSpans([s], logged) case final left
              when left.isNotEmpty &&
                  _lengthOf(subtractSpans(left, spans)) * 2 <= _lengthOf(left))
            e.logKey,
  };

  /// Approvals made while time logged on another device might not have been
  /// here. In memory: Time check finds the rest, but not two entries that
  /// start on the same second, as the same meeting logged on two devices does.
  final List<DraftsApproved> _unsure = [];

  /// The day's time that was approved here and turned out to be logged on
  /// another task too, until it is put right or [dismissLoggedTwice].
  List<TimeSpan> get loggedTwice => _loggedTwice;
  List<TimeSpan> _loggedTwice = const [];

  void dismissLoggedTwice() {
    _unsure.removeWhere((a) => a.day == _day && a.companyId == _companyId);
    _loggedTwice = const [];
    notifyListeners();
    // A pass under way may have found it already.
    _schedule();
  }

  Future<List<TimeSpan>> _twiceOn(
    String companyId,
    Date day,
    List<Task> tasks,
    List<TimeSpan> elsewhere,
  ) async {
    final out = <TimeSpan>[];
    // A copy: one can be dismissed or undone meanwhile.
    for (final a in [..._unsure]) {
      if (a.companyId != companyId || a.day != day) continue;
      for (final c in a.outcome.changes) {
        // Made offline, it may have synced since.
        final id = await resolveTaskId(c.taskId);
        List<TimeSpan> logged(bool Function(Task) which) =>
            loggedSpansOf(tasks.where(which), now: _now(), rounded: _roundedUp);
        // What was approved, as far as the task still holds it.
        final spans = [...c.spans];
        final ours = subtractSpans(
          spans,
          subtractSpans(spans, logged((t) => t.id == id)),
        );
        final others = [...logged((t) => t.id != id), ...elsewhere];
        out.addAll(subtractSpans(ours, subtractSpans(ours, others)));
      }
    }
    return [
      for (final s in unionSpans(out))
        if (_lengthOf([s]) >= kDraftMinLength) s,
    ];
  }

  /// The meetings of an approval under way: one can be marked logged a moment
  /// before its time is kept.
  Set<String> _loggingMeetings = const {};

  /// Whether some of [e]'s time was approved or marked Not work in the drafts.
  /// Logged from part of it, the rest is still to be drafted.
  bool handledPartOf(DeviceEvent e, Date day) {
    if (_loggingMeetings.contains(e.logKey)) return true;
    final s = [(start: e.start, end: e.end)];
    return _lengthOf(s) - _lengthOf(subtractSpans(s, _handledNear(day))) >=
        kDraftMinLength;
  }

  TimesheetDay _result = _none;
  bool _loaded = false;
  bool _approving = false;

  static const _none = TimesheetDay(drafts: [], away: [], notWork: []);

  final Map<int, TimesheetDestination> _destinations = {};
  final Map<int, DraftEnds> _ends = {};

  /// Where a draft was sure to go when an end of it was first moved.
  final Map<int, TimesheetDestination> _kept = {};

  /// Drafts whose picked place is for this once.
  final Set<int> _once = {};

  /// Tasks named by a draft that are not the user's own recent ones: a
  /// colleague's, or one a rule names from long ago. Null while it is read,
  /// or where this device has none.
  final Map<String, Task?> _others = {};

  /// Names of clients [loadClients] left out; blank while one is read.
  final Map<String, String> _otherClients = {};

  /// The time of each draft the user said something about, as they saw it: it
  /// stays one draft whatever its parts match later (approving another draft
  /// can teach that by itself), and what is recorded after it is another.
  ///
  /// It keeps what was held first, though some of it is logged since: so it
  /// always covers its key, and no other draft starts there.
  final Map<int, List<TimeSpan>> _held = {};

  /// Put back by an Undo, and not yet seen in a pass: one that still finds the
  /// time logged must not forget them.
  final Set<int> _putBack = {};

  /// The draft opened ([DraftRow.key]): one at a time, in the column and on the
  /// timeline alike.
  int? get opened => _opened;
  int? _opened;

  /// Opened on the timeline: the column shows it and takes the focus, once.
  bool takeReveal() {
    // Not before there is a draft to go to.
    if (!_loaded) return false;
    final reveal = _reveal;
    _reveal = false;
    return reveal;
  }

  bool _reveal = false;

  /// What to show then: the draft opened, or the one beside a draft that went.
  int? get revealed => _opened ?? _beside;
  int? _beside;

  /// The keys go back to the column, to the draft beside [gone]: it went while
  /// its end was dragged.
  void refocus(int gone) {
    final keys = [for (final r in rows) r.key];
    _beside = keys.firstWhereOrNull((k) => k > gone) ?? keys.lastOrNull;
    _reveal = true;
    notifyListeners();
  }

  /// The column takes the keys, on the day's first draft.
  void focusColumn() {
    _opened = _beside = null;
    _reveal = true;
    notifyListeners();
  }

  void open(int? key, {bool reveal = false}) {
    _opened = key;
    _beside = null;
    if (key != null) _ticked.clear();
    _reveal = reveal && key != null;
    notifyListeners();
  }

  /// The drafts ticked, to be dealt with together. None is open meanwhile.
  final Set<int> _ticked = {};
  List<DraftRow> get tickedRows => [
    for (final r in rows)
      if (_ticked.contains(r.key)) r,
  ];
  bool isTicked(DraftRow row) => _ticked.contains(row.key);

  void tick(DraftRow row) {
    if (!_current(row)) return;
    if (!_ticked.remove(row.key)) _ticked.add(row.key);
    _opened = null;
    notifyListeners();
  }

  void clearTicks() {
    if (_ticked.isEmpty) return;
    _ticked.clear();
    notifyListeners();
  }

  /// What the pointer is over in the column: a draft, or Approve-all.
  final ValueNotifier<({int? key, bool sure})> lit = ValueNotifier(_unlit);
  static const ({int? key, bool sure}) _unlit = (key: null, sure: false);

  void light({int? key, bool sure = false}) {
    if (!_disposed) lit.value = (key: key, sure: sure);
  }

  /// Time logged in other companies or on tasks not here, at the last pass.
  List<TimeSpan> _elsewhere = const [];

  /// Time on others' tasks that may be the user's, at the last pass.
  List<MaybeLogged> _maybe = const [];

  /// Approved time whose entry is gone, drafted again.
  List<ApprovedMark> _lost = const [];

  /// Named as it is asked for: a task's name can come after the drafts.
  List<MaybeLogged> get _maybeAll => _lost.isEmpty
      ? _maybe
      : [
          ..._maybe,
          for (final m in _lost)
            for (final s in m.spans)
              MaybeLogged(
                span: s,
                task: m.companyId == _companyId
                    ? placeOf(ExistingTaskDestination(m.taskId)).name
                    : '',
                clientId: '',
                here: true,
              ),
        ];

  /// Time other companies are sure of, at the last look: only the companies
  /// that get a line, so what is taken off Unassigned here is always said.
  List<DraftedElsewhere> _theirs = const [];

  /// The same of every company, with a line or not, less nothing.
  List<DraftedElsewhere> _sureThere = const [];

  /// Those of [sure] that have some of [spans] too.
  static List<DraftedElsewhere> _alsoFor(
    List<TimeSpan> spans,
    List<DraftedElsewhere> sure,
  ) => [
    for (final o in sure)
      if (_lengthOf(spans) - _lengthOf(subtractSpans(spans, o.spans)) >=
          kDraftMinLength)
        o,
  ];

  /// The name of the company shown; blank where it is the only one.
  String get companyName =>
      others?.companies().firstWhereOrNull((c) => c.id == _companyId)?.name ??
      '';

  /// What an Undo is bringing back, until the next pass drafts it here.
  final List<TimeSpan> _returning = [];
  bool _looking = false;

  /// The last look at the other companies: which it can speak for, what they
  /// are sure of, and up to when the record was read. None since an Undo,
  /// whose time it took for dealt with.
  ({Set<String> companies, List<DraftedElsewhere> found, DateTime readTo})?
  _looked;
  Timer? _lookTimer;

  /// What waits in the user's other companies, the most time first: less what
  /// has been dealt with since, and what this company is sure of too, which
  /// is here to be checked. Too little to be a draft is not said.
  List<DraftedElsewhere> get draftedElsewhere {
    final day = _day;
    if (day == null || _theirs.isEmpty) return const [];
    return _less(_theirs, day);
  }

  /// The companies of [found] that get a line.
  List<DraftedElsewhere> _withLines(List<DraftedElsewhere> found, Date day) {
    final said = {
      for (final o in _less(found, day).take(kOtherCompanyLines)) o.companyId,
    };
    return [
      for (final o in found)
        if (said.contains(o.companyId)) o,
    ];
  }

  List<DraftedElsewhere> _less(List<DraftedElsewhere> found, Date day) {
    final out = [
      for (final o in found)
        if (subtractSpans(o.spans, [
              ..._dealtWith(day),
              ..._returning,
              // One being approved or marked too: it is still this one's.
              for (final d in _result.drafts)
                if (_row(d) case final r when r.sure || r.alsoFor.isNotEmpty)
                  ...r.spans,
            ])
            case final spans when _lengthOf(spans) >= kDraftMinLength)
          DraftedElsewhere(
            companyId: o.companyId,
            company: o.company,
            spans: spans,
          ),
    ];
    return out
      ..sort((a, b) => _lengthOf(b.spans).compareTo(_lengthOf(a.spans)));
  }

  /// Looks at the other companies once the day's own drafts are shown, which
  /// never wait for it.
  void _look() {
    if (others == null || _disposed || _looking || _lookTimer != null) return;
    unawaited(_lookNow());
  }

  /// What the other companies are sure of on [day] right now, whatever is shown
  /// meanwhile, for an approval nobody looked at row by row: before a look,
  /// their time would pass for this company's. Null where it can't be told in
  /// time.
  Future<List<DraftedElsewhere>?> _sureNow(String companyId, Date day) async {
    final since = _lookedFor;
    final events = _events;
    try {
      final rows = await records.recordsOn(day, companyId: companyId);
      final found = await others!
          .on(
            day,
            except: companyId,
            now: _now(),
            historyDays: _historyDays,
            ownDomains: ownDomains?.call() ?? const {},
            meetings: _meetingsAmong(rows, day, events),
          )
          .timeout(refreshWait);
      if (!_disposed && _shows(companyId, day) && since == _lookedFor) {
        _sureThere = found;
        notifyListeners();
      }
      return found;
    } catch (e, st) {
      _log.warning(
        'asking the other companies failed: ${e.runtimeType}',
        null,
        st,
      );
      return null;
    }
  }

  Future<void> _lookNow() async {
    final day = _day;
    final companyId = _companyId;
    if (day == null) return;
    final since = _lookedFor;
    bool wanted() =>
        !_disposed && _shows(companyId, day) && since == _lookedFor;
    _looking = true;
    try {
      final rows = await records.recordsOn(day, companyId: companyId);
      final companies = await others!.known();
      final found = await others!.on(
        day,
        except: companyId,
        now: _now(),
        historyDays: _historyDays,
        ownDomains: ownDomains?.call() ?? const {},
        meetings: _meetingsAmong(rows, day),
        wanted: wanted,
      );
      if (!wanted()) return;
      if (_endOf(rows) case final readTo?) {
        _looked = (companies: companies, found: found, readTo: readTo);
        unawaited(_reviewOthers(companyId, day));
      }
      final said = _withLines(found, day);
      List<Object> parts(List<DraftedElsewhere> all) => [
        for (final o in all) ...[o.companyId, o.company, ...o.spans],
      ];
      const list = ListEquality<Object>();
      final same = list.equals(parts(said), parts(_theirs));
      if (same && list.equals(parts(found), parts(_sureThere))) return;
      _sureThere = found;
      _theirs = said;
      notifyListeners();
      // What is theirs is not unassigned here.
      if (!same) _schedule();
    } catch (e, st) {
      // The day's own drafts stand without it.
      _log.warning(
        'drafting the other companies failed: ${e.runtimeType}',
        null,
        st,
      );
    } finally {
      _looking = false;
      if (!_disposed) {
        if (wanted()) {
          // Changes meanwhile, and until then, are for the next look.
          _lookTimer = Timer(othersEvery, () {
            _lookTimer = null;
            if (_lookAgain) _look();
            _lookAgain = false;
          });
        } else {
          _look();
        }
      }
    }
  }

  bool _lookAgain = false;

  /// Rows being approved or marked: off the screen until that is done.
  final Set<int> _leaving = {};

  /// Rows just split or merged, still shown as they were until the next pass:
  /// nothing said about one holds for what it becomes.
  final Set<int> _changing = {};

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

  /// The day's last approval, until it is undone or another day is shown.
  DraftsApproved? get receipt => _receipt;
  DraftsApproved? _receipt;

  /// Whether there is anything to show, recording or not.
  bool get hasSomething =>
      _failed ||
      _approving ||
      _receipt != null ||
      (_reviewed && _reviewedNow) ||
      mayFinish ||
      _loggedTwice.isNotEmpty ||
      rows.isNotEmpty ||
      draftedElsewhere.isNotEmpty;

  /// The day could not be drafted, so [loaded] stays false: offer [retry].
  bool get failed => _failed;
  bool _failed = false;

  /// Not what a draft was stretched over: that has a place already.
  List<AwaySpan> get away {
    if (_result.away.isEmpty) return const [];
    final drafted = _ends.isEmpty
        ? const <TimeSpan>[]
        : [for (final d in _result.drafts) ..._row(d).spans];
    return [
      for (final a in _result.away)
        for (final piece in subtractSpans([
          (start: a.start, end: a.end),
        ], drafted))
          if (piece.end.difference(piece.start) >= kAwayMinLength)
            if (AwaySpan(
                  start: piece.start,
                  end: piece.end,
                  event: a.event,
                  wholeEvent:
                      a.wholeEvent &&
                      piece.start == a.start &&
                      piece.end == a.end,
                  destination: a.destination,
                )
                case final left when !_isLeaving(_awayKeyOf(left)))
              left,
    ];
  }

  /// No draft's, which are times.
  static int _awayKeyOf(AwaySpan a) => -a.start.millisecondsSinceEpoch;

  /// [a] as a draft, to say where it goes and [approve]: with the meeting it
  /// overlapped as its name. It teaches nothing: being away is no document,
  /// and the dialog doesn't ask about next time.
  DraftRow awayRow(AwaySpan a) => DraftRow(
    companyId: _companyId,
    day: _day!,
    key: _awayKeyOf(a),
    draft: TimesheetDraft(
      spans: [(start: a.start, end: a.end)],
      candidates: const [],
      confidence: DraftConfidence.unassigned,
      evidence: [
        DraftEvidence(
          appId: '',
          appName: '',
          title: '',
          eventTitle: a.event?.title ?? '',
          eventKey: a.wholeEvent ? a.event!.key : '',
          length: a.length,
        ),
      ],
      suggestedName: a.event?.title.trim() ?? '',
    ),
    spans: [(start: a.start, end: a.end)],
    destination: a.destination,
    chosen: false,
    remember: false,
    mayCreate: mayCreate(_companyId),
  );

  List<DraftRow> get rows => [
    for (final d in _result.drafts)
      if (!_isLeaving(_keyOf(d))) _row(d),
  ];

  DraftPlace placeOf(TimesheetDestination to) {
    final task = switch (to) {
      ExistingTaskDestination(:final taskId) => _taskOf(taskId),
      NewTaskDestination() => null,
    };
    final (clientId, projectId) = switch (to) {
      NewTaskDestination(:final clientId, :final projectId) => (
        clientId,
        projectId,
      ),
      _ => (task?.clientId ?? '', task?.projectId ?? ''),
    };
    return DraftPlace(
      name: switch (to) {
        NewTaskDestination(:final name) => name.trim(),
        _ => task == null ? '' : taskPrimaryLabel(task, max: 80),
      },
      isNew: to is NewTaskDestination,
      clientId: clientId,
      client: _clientOf(clientId),
      project: _projects.firstWhereOrNull((p) => p.id == projectId)?.name ?? '',
    );
  }

  Task? _taskOf(String id) {
    final own = _tasks?.firstWhereOrNull((t) => t.id == id);
    if (own != null) return own;
    if (!_others.containsKey(id)) {
      _others[id] = null;
      unawaited(_readOther(_companyId, id));
    }
    return _others[id];
  }

  Future<void> _readOther(String companyId, String id) async {
    try {
      final task = await approvals.taskOf(companyId, id);
      if (_disposed || companyId != _companyId || task == null) return;
      if (_others[id] == task) return;
      _others[id] = task;
      notifyListeners();
    } catch (e, st) {
      _log.warning('reading a task failed: ${e.runtimeType}', null, st);
    }
  }

  String _clientOf(String id) {
    final known = _clients.firstWhereOrNull((c) => c.id == id)?.name;
    if (known != null || id.isEmpty) return known ?? '';
    if (!_otherClients.containsKey(id)) {
      _otherClients[id] = '';
      unawaited(_readClient(_companyId, id));
    }
    return _otherClients[id]!;
  }

  Future<void> _readClient(String companyId, String id) async {
    try {
      final name = await clientName?.call(companyId, id) ?? '';
      if (_disposed || companyId != _companyId || name.isEmpty) return;
      _otherClients[id] = name;
      notifyListeners();
    } catch (e, st) {
      _log.warning('reading a client failed: ${e.runtimeType}', null, st);
    }
  }

  /// What Approve-all takes.
  List<DraftRow> get sureRows => [
    for (final r in rows)
      if (r.sure) r,
  ];

  Duration get total => rows.fold(Duration.zero, (sum, r) => sum + r.length);

  static int _keyOf(TimesheetDraft d) =>
      d.heldKey ?? d.start.millisecondsSinceEpoch;

  DraftRow _row(TimesheetDraft d) {
    final key = _keyOf(d);
    final chosen = _destinations[key];
    final kept = _kept[key];
    var to = chosen ?? kept ?? d.destination;
    if (to is NewTaskDestination && to.name.trim().isEmpty) {
      to = to.named(d.suggestedName);
    }
    final spans = _resized(d, _ends[key]);
    final row = DraftRow(
      companyId: _companyId,
      day: _day!,
      key: key,
      draft: d,
      spans: spans,
      destination: to,
      chosen: chosen != null,
      kept: kept != null,
      remember: !_once.contains(key),
      mayCreate: mayCreate(_companyId),
    );
    // Said by the user, it is between nothing.
    if (row.chosen) return row;
    final alsoFor = row.sure
        ? _alsoFor(spans, _sureThere)
        : const <DraftedElsewhere>[];
    final possible = _maybeAll;
    final maybe = perhapsLogged(
      possible,
      spans,
      clientIds: possible.isEmpty
          ? const {}
          : {
              if (to != null) placeOf(to).clientId,
              if (!row.sure)
                for (final c in d.candidates) placeOf(c.destination).clientId,
            },
    );
    return alsoFor.isEmpty && maybe == null
        ? row
        : row._contested(alsoFor, maybe);
  }

  /// What [d] would log with its [ends] moved: what was drafted between them,
  /// and all of a stretch past the time it was first said about. An end moved
  /// into a break leaves the break one: another draft can have come back
  /// there. Never time that is logged or dealt with, nor what another draft
  /// shows: an Undo can bring one back under a stretch made meanwhile.
  List<TimeSpan> _resized(TimesheetDraft d, DraftEnds? ends) {
    final from = ends?.start;
    final to = ends?.end;
    if (from == null && to == null) return d.spans;
    TimeSpan within(DateTime a, DateTime b) => (
      start: from != null && from.isAfter(a) ? from : a,
      end: to != null && to.isBefore(b) ? to : b,
    );
    final key = _keyOf(d);
    final own = _held[key] ?? d.spans;
    final stretch = [
      if (from != null && from.isBefore(own.first.start))
        within(from, own.first.start),
      if (to != null && to.isAfter(own.last.end)) within(own.last.end, to),
    ];
    final left = subtractSpans(
      unionSpans([
        for (final s in d.spans) within(s.start, s.end),
        ...stretch.isEmpty
            ? stretch
            : subtractSpans(stretch, _shownByOthers(key)),
      ]),
      _dealtWith(_day!),
    );
    return left.isEmpty ? d.spans : left;
  }

  /// What the held drafts other than [key] show of their own time: not what
  /// was cut off one, which the one beside it can take. Of two stretched over
  /// the same time, the earlier has it.
  List<TimeSpan> _shownByOthers(int key) => [
    for (final MapEntry(key: other, value: spans) in _held.entries)
      if (other != key && spans.isNotEmpty)
        ...subtractSpans(
          [
            ...spans,
            if (other < key) ...[
              if (_ends[other]?.start case final start?
                  when start.isBefore(spans.first.start))
                (start: start, end: spans.first.start),
              if (_ends[other]?.end case final end?
                  when end.isAfter(spans.last.end))
                (start: spans.last.end, end: end),
            ],
          ],
          [
            if (_ends[other]?.start case final start?
                when start.isAfter(spans.first.start))
              (start: spans.first.start, end: start),
            if (_ends[other]?.end case final end?
                when end.isBefore(spans.last.end))
              (start: end, end: spans.last.end),
          ],
        ),
  ];

  /// Time no draft may cover: logged, here or elsewhere, or marked Not work.
  List<TimeSpan> _dealtWith(Date day) => [
    ...loggedSpansOf(_tasks ?? const [], now: _now(), rounded: _roundedUp),
    ..._elsewhere,
    ..._handledNear(day),
  ];

  /// What the engine holds together: [_held], and where an end was moved
  /// outwards the time up to it, or what is recorded there would be drafted
  /// twice.
  Map<int, List<TimeSpan>> _heldWithEnds() {
    // The earlier first, who has it where two reach over the same time, as
    // [_shownByOthers] has it.
    final all = {
      for (final MapEntry(:key, value: spans) in _held.entries.sortedBy<num>(
        (h) => h.key,
      ))
        key: [
          if (_ends[key]?.start case final start?
              when spans.isNotEmpty && start.isBefore(spans.first.start))
            (start: start, end: spans.first.start),
          ...spans,
          if (_ends[key]?.end case final end?
              when spans.isNotEmpty && end.isAfter(spans.last.end))
            (start: spans.last.end, end: end),
        ],
    };
    // A stretch gives way to another draft's own time.
    return {
      for (final MapEntry(:key, value: spans) in all.entries)
        key: subtractSpans(spans, [
          for (final MapEntry(key: other, value: theirs) in _held.entries)
            if (other != key) ...theirs,
        ]),
    };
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
    _meetingKeys = const {};
    _meetingsHandled = const {};
    _loggedTwice = const [];
    _history = null;
    _destinations.clear();
    _ends.clear();
    _kept.clear();
    _once.clear();
    _others.clear();
    _otherClients.clear();
    _receipt = null;
    _held.clear();
    _putBack.clear();
    _leaving.clear();
    _changing.clear();
    _ticked.clear();
    _opened = null;
    _reveal = false;
    light();
    _elsewhere = const [];
    _maybe = const [];
    _lost = const [];
    _theirs = const [];
    _sureThere = const [];
    _looked = null;
    _readTo = null;
    _reviewed = false;
    _dealt = false;
    _takenBack = _reviewedNow = false;
    _returning.clear();
    _lookTimer?.cancel();
    _lookTimer = null;
    _lookAgain = false;
    _tasks = null;
    if (company) {
      _forgetFresh();
      others?.forget();
      _clients = const [];
      _projects = const [];
      unawaited(_loadNames(companyId));
    }
    _listen(companyId, day);
    _refreshShown();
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
    _tries = 0;
    _listen(_companyId, day);
    _schedule();
    notifyListeners();
  }

  void _fail(String what, Object e, StackTrace st) {
    _log.warning('$what failed: ${e.runtimeType}', null, st);
    if (_disposed) return;
    // Rows just split or merged wait for a pass, and nothing else may ask for
    // one.
    if (_changing.isNotEmpty && _tries < 3) {
      _tries++;
      _againTimer = Timer(const Duration(seconds: 1), _schedule);
      return;
    }
    // Then those rows take no key or button: only Try again gets them back.
    if (_loaded && _changing.isEmpty) return;
    _failed = true;
    notifyListeners();
  }

  Timer? _againTimer;
  int _tries = 0;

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
    List<TimeSpan> twice;
    try {
      // The past is read once per day shown; only the day itself changes.
      final history = _history ?? await records.retained(companyId: companyId);
      final rows = await records.recordsOn(day, companyId: companyId);
      final LoggedOnOthers(ours: elsewhere, :maybe) =
          await loadLoggedElsewhere?.call(companyId, day) ??
          const LoggedOnOthers();
      final learned = await _resolvedLearning(companyId);
      final reviewed = await records.reviewedAt(companyId: companyId, day: day);
      twice = await _twiceOn(companyId, day, tasks, elsewhere);
      _settleRounded(tasks);
      _releaseLost(companyId, day);
      if (_disposed || epoch != _epoch) return;
      _readTo = _endOf(rows);
      _worthReview = timeToReview(rows) >= kDraftMinLength;
      _reviewed = reviewed != null;
      _history = history;
      _elsewhere = elsewhere;
      _maybe = maybe;
      _lost = [
        for (final m in HandledTime.decode(handled.value).approvedOn(day))
          // Another company's too: its time is offered to every one again.
          if (m.lost) m,
      ];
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
          ..._meetingsAmong(rows, day),
        ],
        history: history,
        tasks: tasks,
        projects: _projects,
        clients: _clients,
        learning: learned,
        ownDomains: ownDomains?.call() ?? const {},
        loggedElsewhere: [...elsewhere, ..._handledNear(day)],
        // Not what the user said something about here.
        draftedElsewhere: subtractSpans([
          for (final o in _theirs)
            // Too little is not said there, nor what an Undo brings back, so
            // it stays here.
            if (subtractSpans(o.spans, [..._dealtWith(day), ..._returning])
                case final left when _lengthOf(left) >= kDraftMinLength)
              ...left,
        ], _heldWithEnds().values.expand((spans) => spans).toList()),
        held: _heldWithEnds(),
        rounded: _roundedUp,
      );
    } catch (e, st) {
      if (epoch == _epoch) _fail('drafting the day', e, st);
      return;
    }
    _drafted = epoch;
    final handledNow = _handledNear(day);
    // What the drafts logged is handled, not logged beside them.
    final logged = subtractSpans([
      ...loggedSpansOf(tasks, now: _draftedAt, rounded: _roundedUp),
      ..._elsewhere,
    ], handledNow);
    _meetingsHandled = _meetingsIn(day, handledNow, logged);
    _meetingKeys = _meetingsIn(day, [
      ...handledNow,
      for (final d in [..._result.drafts, ..._result.notWork]) ...d.spans,
      for (final a in _result.away) (start: a.start, end: a.end),
      for (final o in _theirs) ...o.spans,
    ], logged);
    _loggedTwice = twice;
    final drafted = {for (final d in _result.drafts) _keyOf(d)};
    _putBack.removeAll(drafted);
    // Not one still logged as this pass saw it: it is on its way back yet.
    // Mostly logged will do, as an entry is cut to whole seconds or rounded.
    final covered = [
      ...loggedSpansOf(tasks, now: _draftedAt, rounded: _roundedUp),
      ..._elsewhere,
      ..._handledNear(day),
    ];
    _returning.removeWhere(
      (s) => _lengthOf(subtractSpans([s], covered)) * 2 >= _lengthOf([s]),
    );
    _changing.clear();
    _tries = 0;
    _ticked.retainAll(drafted);
    if (!drafted.contains(_opened)) _opened = null;
    final keys = drafted.union(_putBack);
    _destinations.removeWhere((k, _) => !keys.contains(k));
    _ends.removeWhere((k, _) => !keys.contains(k));
    _kept.removeWhere((k, _) => !keys.contains(k));
    _once.removeWhere((k) => !keys.contains(k));
    _held.removeWhere((k, _) => !keys.contains(k));
    _loaded = true;
    _failed = false;
    // One missing then, or renamed since.
    _otherClients.removeWhere((_, name) => name.isEmpty);
    for (final id in _others.keys.toList()) {
      unawaited(_readOther(companyId, id));
    }
    notifyListeners();
    _lookAgain = _looking || _lookTimer != null;
    _look();
    if (_dealt) unawaited(_reviewDealt());
  }

  /// The last pass that ended.
  int _drafted = -1;

  /// Up to when the record of the day was read by the last pass.
  DateTime? _readTo;

  static DateTime? _endOf(List<ActivityRecord> rows) =>
      rows.map((r) => r.end).maxOrNull;

  /// Whether the user has reviewed the day shown: its record goes a week
  /// later. No longer once enough was recorded since.
  bool get reviewed => _reviewed;
  bool _reviewed = false;

  /// Whether a draft's worth of the day has nobody's name on it yet.
  bool _worthReview = false;

  /// Reviewed since the day was shown: an earlier one brings no column back.
  bool _reviewedNow = false;

  /// The review was taken back, so it can be said again.
  bool _takenBack = false;

  /// Whether to offer [finishDay]: something is recorded, and there is more to
  /// say than what approving the last draft says by itself.
  bool get mayFinish {
    final day = _day;
    if (day == null || !_loaded || _reviewed || _readTo == null) return false;
    return _result.drafts.isNotEmpty ||
        _takenBack ||
        (_worthReview && day != _today());
  }

  Date _today() => _dateOf(_now());

  static Date _dateOf(DateTime at) {
    final local = at.toLocal();
    return Date(local.year, local.month, local.day);
  }

  /// Drafts of the day were approved or marked: once none is left it is
  /// reviewed.
  bool _dealt = false;

  /// A review of [day], of the record read up to [readTo]: while the day goes
  /// on, not of what is recorded but not drafted yet.
  DateTime _reviewAt(Date day, DateTime readTo) =>
      day == _today() ? readTo : _now();

  /// The last draft is dealt with. In turn, as an Undo would bring one back.
  Future<void> _reviewDealt() {
    final companyId = _companyId;
    final day = _day!;
    return _inTurn(() async {
      final readTo = _readTo;
      if (!_dealt ||
          readTo == null ||
          !_shows(companyId, day) ||
          // Emptied by an approval, not found empty: the next pass knows.
          _drafted != _epoch ||
          _result.drafts.isNotEmpty) {
        return;
      }
      try {
        if (!_reviewed) await _review(companyId, day, readTo);
        if (_shows(companyId, day)) _dealt = false;
      } catch (e, st) {
        // The record is only kept longer.
        _log.warning('reviewing the day failed: ${e.runtimeType}', null, st);
      }
    });
  }

  Future<void> _review(String companyId, Date day, DateTime readTo) async {
    await records.markReviewed(
      companyId: companyId,
      day: day,
      at: _reviewAt(day, readTo),
      readTo: readTo,
    );
    if (_shows(companyId, day)) {
      _reviewed = _reviewedNow = true;
      if (!_disposed) notifyListeners();
      await _reviewOthers(companyId, day);
    }
    // A pass under way read it as it was.
    _schedule();
  }

  /// A record nobody claimed goes once every company has reviewed its day:
  /// one with nothing waiting on it has nothing to say.
  Future<void> _reviewOthers(String companyId, Date day) async {
    final looked = _looked;
    if (looked == null) return;
    // Not less what this company is sure of, as the line is: left here, it
    // waits there too.
    final dealtWith = _dealtWith(day);
    final waiting = {
      for (final o in looked.found)
        if (_lengthOf(subtractSpans(o.spans, dealtWith)) >= kDraftMinLength)
          o.companyId,
    };
    try {
      await records.markReviewedAlong(
        companyId: companyId,
        others: looked.companies.difference(waiting),
        day: day,
        at: _reviewAt(day, looked.readTo),
        readTo: looked.readTo,
      );
    } catch (e, st) {
      _log.warning(
        'reviewing for the other companies failed: ${e.runtimeType}',
        null,
        st,
      );
    }
  }

  /// "Done with this day": it is reviewed, whatever drafts are left, which
  /// stay until the record goes. [takeBackReview] undoes it. Throws when it was
  /// not saved.
  Future<void> finishDay() {
    final day = _day;
    final readTo = _readTo;
    if (day == null || readTo == null || !mayFinish) return Future.value();
    final companyId = _companyId;
    return _inTurn(() => _review(companyId, day, readTo));
  }

  /// Takes the review of [day] back. False when that was not saved.
  Future<bool> takeBackReview(String companyId, Date day) =>
      _inTurn(() => _unreview(companyId, day));

  Future<bool> _unreview(String companyId, Date day) async {
    // A look from before took the time for dealt with, one under way too.
    _looked = null;
    _lookedFor++;
    if (_shows(companyId, day)) {
      _dealt = false;
      _reviewed = false;
      _takenBack = true;
      if (!_disposed) notifyListeners();
    }
    var done = true;
    try {
      await records.takeBackReviews(day);
    } catch (e, st) {
      _log.warning('taking a review back failed: ${e.runtimeType}', null, st);
      done = false;
    }
    _schedule();
    return done;
  }

  /// The day's meetings as the engine takes them, beside the [rows] recorded.
  List<ActivityRecord> _meetingsAmong(
    List<ActivityRecord> rows,
    Date day, [
    List<DeviceEvent>? events,
  ]) => [
    if (rows.isNotEmpty)
      for (final e in events ?? _events)
        if (!_notWorkMeetings.contains(e.logKey)) ?_meeting(e, day, rows),
  ];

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
        maybe: e.response == MeetingResponse.tentative,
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
    // Named as it reads now, not as a later pass would.
    _destinations[row.key] =
        destination is NewTaskDestination && destination.name.trim().isEmpty
        ? destination.named(row.draft.suggestedName)
        : destination;
    _hold(row.key, row.draft.spans);
  }

  /// Puts every one of [chosen] on [destination]: a new task is one task.
  void assignAll(List<DraftRow> chosen, TimesheetDestination destination) {
    if (chosen.isEmpty) return;
    final to =
        destination is NewTaskDestination && destination.name.trim().isEmpty
        ? destination.named(chosen.first.draft.suggestedName)
        : destination;
    _ticked.clear();
    for (final r in chosen) {
      assign(r, to);
      // Not taught by it unless ticked: their "Next time" is out of sight.
      if (chosen.length > 1) _once.add(r.key);
    }
  }

  /// How far the ends of [row] can go: to the time logged, dealt with or
  /// drafted beside it, the day's own ends, and now.
  TimeSpan roomOf(DraftRow row) {
    final day = row.day;
    // Past what is dealt with inside the draft: that is taken out of it.
    final own = (start: row.draft.start, end: row.draft.end);
    final shown = (start: row.spans.first.start, end: row.spans.last.end);
    final now = _now().toUtc();
    var start = DateTime(day.year, day.month, day.day).toUtc();
    var end = DateTime(day.year, day.month, day.day + 1).toUtc();
    if (now.isBefore(end)) end = now;
    void stopAt(TimeSpan s, TimeSpan from) {
      if (!s.end.isAfter(from.start) && s.end.isAfter(start)) start = s.end;
      if (!s.start.isBefore(from.end) && s.start.isBefore(end)) end = s.start;
    }

    for (final s in _dealtWith(day)) {
      stopAt(s, own);
    }
    // One beside it can have been stretched over what was cut off this one.
    for (final r in rows) {
      if (r.key == row.key) continue;
      for (final s in r.spans) {
        stopAt(s, shown);
      }
    }
    return (
      start: start.isAfter(shown.start) ? shown.start : start,
      end: end.isBefore(shown.end) ? shown.end : end,
    );
  }

  /// The ends of [row] with one or both moved.
  DraftEnds _moved(DraftRow row, DateTime? start, DateTime? end) =>
      (start: start ?? _ends[row.key]?.start, end: end ?? _ends[row.key]?.end);

  /// What [row] would log with an end moved.
  Duration lengthWith(DraftRow row, {DateTime? start, DateTime? end}) =>
      _lengthOf(_resized(row.draft, _moved(row, start, end)));

  /// Moves the ends of [row], no further than [roomOf], and not so close that
  /// it would be no draft. An end left out stays as it is.
  void resize(DraftRow row, {DateTime? start, DateTime? end}) {
    if (!_current(row)) return;
    final room = roomOf(row);
    final to = _moved(
      row,
      start != null && start.isBefore(room.start) ? room.start : start,
      end != null && end.isAfter(room.end) ? room.end : end,
    );
    final span = (
      start: to.start ?? row.draft.start,
      end: to.end ?? row.draft.end,
    );
    if (!span.start.isBefore(span.end)) return;
    // Something drafted has to be left in it.
    if (!row.draft.spans.any((s) => spansOverlap(s, span))) return;
    if (_lengthOf(_resized(row.draft, to)) < kDraftMinLength) return;
    _ends[row.key] = to;
    if (row.destination case final place?
        when !row.chosen && !row.kept && row.settled) {
      _kept[row.key] = place;
    }
    _hold(row.key, row.draft.spans);
  }

  /// Moves the end of [row] by [minutes] from where it shows, on past what is
  /// logged inside the draft: a step that changes nothing is no step.
  void nudgeEnd(DraftRow row, int minutes) {
    if (!_current(row)) return;
    final shown = row.spans.last.end;
    final step = Duration(minutes: minutes);
    var end = shown.add(step);
    if (minutes > 0) {
      final limit = roomOf(row).end;
      while (end.isBefore(limit) &&
          !_resized(
            row.draft,
            _moved(row, null, end),
          ).last.end.isAfter(shown)) {
        end = end.add(step);
      }
    }
    resize(row, end: end);
  }

  /// Whether approving [row] teaches its picked place for next time.
  void setRemember(DraftRow row, bool remember) {
    if (!_current(row)) return;
    remember ? _once.remove(row.key) : _once.add(row.key);
    notifyListeners();
  }

  /// Makes [row] two drafts at [at], both for the place it had and holding
  /// every minute it did. False when either would be too short to be a draft,
  /// and so be lost from sight; null when the row is no longer shown as it was.
  bool? split(DraftRow row, DateTime at) {
    if (!_current(row) ||
        !_result.drafts.any(
          (d) => _keyOf(d) == row.key && d.start == row.draft.start,
        )) {
      return null;
    }
    final (first, second) = _parted(row.draft.spans, at);
    final held = _held[row.key] ?? row.draft.spans;
    var (firstHeld, secondHeld) = _parted(held, at);
    final (firstTaken, secondTaken) = _parted(
      _heldWithEnds()[row.key] ?? held,
      at,
    );
    // Split where an end was moved outwards: one half has only what was
    // recorded there, and the other keeps its part of it by its own end.
    final inEnd = secondHeld.isEmpty;
    final inStart = firstHeld.isEmpty;
    if (inEnd) secondHeld = secondTaken;
    if (inStart) firstHeld = firstTaken;
    if (firstHeld.isEmpty || secondHeld.isEmpty) return false;
    final (firstShown, secondShown) = _parted(row.spans, at);
    for (final (drafted, shown) in [
      (first, firstShown),
      (second, secondShown),
    ]) {
      if (_lengthOf(drafted) < kDraftMinLength ||
          _lengthOf(shown) < kDraftMinLength ||
          // Nothing drafted in it: a resize alone is no draft.
          !drafted.any((d) => shown.any((s) => spansOverlap(d, s)))) {
        return false;
      }
    }
    // The half with the time the key stands for keeps it.
    final firstKey = inStart
        ? firstHeld.first.start.millisecondsSinceEpoch
        : row.key;
    final secondKey = inStart
        ? row.key
        : secondHeld.first.start.millisecondsSinceEpoch;
    final ends = _ends.remove(row.key);
    final place = _destinations.remove(row.key);
    final once = _once.remove(row.key);
    _changing.add(row.key);
    // Each half is as sure as its own time makes it.
    _kept.remove(row.key);
    _held.remove(row.key);
    for (final (key, spans, moved) in [
      (firstKey, firstHeld, (start: ends?.start, end: inEnd ? at : null)),
      (secondKey, secondHeld, (start: inStart ? at : null, end: ends?.end)),
    ]) {
      if (moved.start != null || moved.end != null) _ends[key] = moved;
      if (place != null) _destinations[key] = place;
      if (once) _once.add(key);
      _hold(key, spans);
    }
    return true;
  }

  /// Whether [chosen] can be one draft: one after the other in time, with
  /// nothing drafted or logged between them, which could come back inside it,
  /// and no end moved there, which one draft has no place for.
  bool mayMerge(List<DraftRow> chosen) {
    final keys = {for (final r in chosen) r.key};
    if (keys.length < 2 || !chosen.every(_current)) return false;
    final all = rows;
    final from = all.indexWhere((r) => keys.contains(r.key));
    if (from < 0) return false;
    final run = all.skip(from).take(keys.length).toList();
    if (run.length < keys.length || !run.every((r) => keys.contains(r.key))) {
      return false;
    }
    final between = [
      for (final (i, r) in run.skip(1).indexed)
        if (r.draft.start.isAfter(run[i].draft.end))
          (start: run[i].draft.end, end: r.draft.start),
    ];
    final taken = [
      ..._dealtWith(_day!),
      // A rule's, drafted again once the rule goes.
      for (final d in _result.notWork) ...d.spans,
      // Being approved or marked.
      for (final d in _result.drafts)
        if (_isLeaving(_keyOf(d))) ...d.spans,
    ];
    if (between.any((b) => taken.any((s) => spansOverlap(b, s)))) return false;
    return run.skip(1).every((r) => _ends[r.key]?.start == null) &&
        run.take(run.length - 1).every((r) => _ends[r.key]?.end == null);
  }

  /// Makes [chosen] one draft, holding every minute they did, and opens it.
  /// It goes where the user put the longest of those they placed; with none
  /// placed, where all of them were sure to go, or where the whole matches.
  bool merge(List<DraftRow> chosen) {
    if (!mayMerge(chosen)) return false;
    final keys = {for (final r in chosen) r.key};
    final run = [
      for (final r in rows)
        if (keys.contains(r.key)) r,
    ];
    final key = run.first.key;
    final held = [for (final r in run) ...(_held[r.key] ?? r.draft.spans)]
      ..sort((a, b) => a.start.compareTo(b.start));
    final placed = [
      for (final r in run)
        if (r.chosen) r,
    ]..sort((a, b) => b.length.compareTo(a.length));
    final place = placed.firstOrNull?.destination;
    final sureOf = {for (final r in run) r.settled ? r.destination : null};
    // It teaches only what the user said of all of it.
    final once = run.any(
      (r) => !r.chosen || !r.remember || r.destination != place,
    );
    final ends = (start: _ends[key]?.start, end: _ends[run.last.key]?.end);
    for (final k in keys) {
      _destinations.remove(k);
      _ends.remove(k);
      _kept.remove(k);
      _once.remove(k);
      _held.remove(k);
      _putBack.remove(k);
    }
    if (place != null) {
      _destinations[key] = place;
      if (once) _once.add(key);
    } else if (sureOf.length == 1 && sureOf.single != null) {
      _kept[key] = sureOf.single!;
    }
    if (ends.start != null || ends.end != null) _ends[key] = ends;
    _changing.addAll(keys);
    open(key, reveal: true);
    _hold(key, held);
    return true;
  }

  static (List<TimeSpan>, List<TimeSpan>) _parted(
    List<TimeSpan> spans,
    DateTime at,
  ) => (
    [
      for (final s in spans)
        if (s.start.isBefore(at))
          (start: s.start, end: s.end.isBefore(at) ? s.end : at),
    ],
    [
      for (final s in spans)
        if (s.end.isAfter(at))
          (start: s.start.isAfter(at) ? s.start : at, end: s.end),
    ],
  );

  static Duration _lengthOf(List<TimeSpan> spans) =>
      spans.fold(Duration.zero, (sum, s) => sum + s.end.difference(s.start));

  void _hold(int key, List<TimeSpan> spans) {
    _held[key] ??= subtractSpans(spans, [
      for (final theirs in _held.values) ...theirs,
    ]);
    _schedule();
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

  /// What the server rounded up, by how [tasks] have it now
  /// ([HandledTime.settled]). In its turn, as an approval writes it too.
  void _settleRounded(List<Task> tasks) {
    final now = HandledTime.decode(handled.value);
    if (now.roundedUp.isEmpty) return;
    unawaited(
      _inTurn(() async {
        final kept = HandledTime.decode(handled.value);
        final ids = {
          for (final id in kept.unsyncedTasks) id: await resolveTaskId(id),
        };
        if (_disposed ||
            kept.settled(tasks, ids: ids).encode() == handled.value) {
          return;
        }
        await _setHandled((h) => h.settled(tasks, ids: ids));
      }).catchError((Object e) {
        _log.warning('settling rounded time failed: ${e.runtimeType}');
      }),
    );
  }

  static ApprovedMark _markOf(String companyId, ApprovedChange c) => (
    companyId: companyId,
    taskId: c.taskId,
    entries: [
      for (final e in c.entries)
        if ((e.start, e.stop) case (final a?, final b?)) (start: a, end: b),
    ],
    spans: [...c.spans],
    lost: false,
  );

  /// Drafts again the time of [day]'s approvals whose entries are gone, once
  /// their task has nothing unsent: the server refused them and the user
  /// discarded them, or somebody deleted them. By the entries as saved, since
  /// rounding joins and moves them, and what it joined into one entry stays
  /// with it. Asked about, never sure: the entry may have been moved, to
  /// another time, day or task, with minutes billed that it is not over.
  void _releaseLost(String companyId, Date day) {
    final read = tasksById;
    List<ApprovedMark> marks() => [
      for (final m in HandledTime.decode(handled.value).approvedOn(day))
        if (m.companyId == companyId && !m.lost) m,
    ];
    if (read == null || marks().isEmpty) return;
    unawaited(
      _inTurn(() async {
        final all = marks();
        final ids = <String, String>{};
        final byId = <String, Task>{};
        // Twice: a task made offline can land, and lose its first id, between
        // asking for the id and reading the task.
        for (var i = 0; i < 2; i++) {
          for (final m in all) {
            ids[m.taskId] = await resolveTaskId(m.taskId);
          }
          for (final t in await read(companyId, ids.values)) {
            byId[t.id] = t;
          }
          if (ids.values.every(byId.containsKey)) break;
        }
        // Not `loggedSpansOf`: an entry rounded up past now is no booking.
        bool same(TimeEntry e, TimeSpan s) =>
            e.start!.isAtSameMomentAs(s.start) ||
            e.start!.isBefore(s.end) && (e.stop?.isAfter(s.start) ?? true);
        // What [s] was saved in. The rounding joined one that no entry is over
        // into the one before it.
        List<TimeSpan> of(TimeSpan s, List<TimeSpan> entries) {
          final over = [
            for (final e in entries)
              if (spansOverlap(e, s)) e,
          ];
          if (over.isNotEmpty) return over;
          final before = [
            for (final e in entries)
              if (!e.start.isAfter(s.start)) e,
          ]..sort((a, b) => a.start.compareTo(b.start));
          return [before.lastOrNull ?? entries.first];
        }

        final lost =
            <
              ({ApprovedMark from, List<TimeSpan> gone, List<TimeSpan> spans})
            >[];
        for (final m in all) {
          final task = byId[ids[m.taskId]];
          // A task that is only not here, not one whose making was discarded.
          if (task == null && !ids[m.taskId]!.startsWith('tmp_')) continue;
          if (task != null && !task.isDeleted && task.isDirty) continue;
          final log = [
            if (task != null && !task.isDeleted)
              for (final e in task.timeLog)
                if (e.start != null) e,
          ];
          final kept = [
            for (final s in m.entries)
              if (log.any((e) => same(e, s))) s,
          ];
          if (kept.length == m.entries.length) continue;
          final gone = [
            for (final s in m.entries)
              if (!kept.contains(s)) s,
          ];
          final spans = [
            for (final s in m.spans)
              if (kept.isEmpty || !of(s, m.entries).any(kept.contains)) s,
          ];
          if (spans.isNotEmpty) lost.add((from: m, gone: gone, spans: spans));
        }
        if (_disposed || lost.isEmpty) return;
        if (_shows(companyId, day)) {
          _returning.addAll([for (final l in lost) ...l.spans]);
        }
        await _setHandled((h) {
          for (final l in lost) {
            h = h.released(
              day,
              l.from,
              gone: l.gone,
              spans: l.spans,
              taskId: ids[l.from.taskId],
            );
          }
          return h;
        });
        await _release(companyId, day);
        await _unreview(companyId, day);
      }).catchError((Object e) {
        _log.warning('releasing lost time failed: ${e.runtimeType}');
      }),
    );
  }

  /// Approve, Undo and Not work one after another: each reads a log or the
  /// time dealt with and writes it back whole, so two at once lose one.
  Future<T> _inTurn<T>(Future<T> Function() job) => _queue.inTurn(job);

  /// Whether anything can be done with [row] now.
  bool accepts(DraftRow row) => _current(row);

  /// Whether [row] is of what is shown now, and not being dealt with already:
  /// a dialog can hold one past a change of day or company.
  bool _current(DraftRow row) =>
      row.companyId == _companyId &&
      row.day == _day &&
      !_isLeaving(row.key) &&
      !_changing.contains(row.key);

  DraftSaid _saidOf(int key) => (
    destination: _destinations[key],
    kept: _kept[key],
    ends: _ends[key],
    once: _once.contains(key),
    held: _held[key],
  );

  /// After an Undo, before the time is offered again: what was said about
  /// each draft holds as it did.
  void _putBackSaid(
    String companyId,
    Date day,
    Iterable<(int, DraftSaid)> said,
  ) {
    if (_disposed || !_shows(companyId, day)) return;
    for (final (key, s) in said) {
      // Said about again since.
      if (_held.containsKey(key)) continue;
      if (s.held case final held?) {
        _hold(key, held);
        _putBack.add(key);
      }
      if (s.destination case final to?) _destinations[key] = to;
      if (s.kept case final to?) _kept[key] = to;
      if (s.ends case final ends?) _ends[key] = ends;
      if (s.once) _once.add(key);
    }
  }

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
      away: [
        for (final a in _result.away)
          // A part of it can have been what was offered.
          if (!gone.any(
            (k) => k <= _awayKeyOf(a) && -k < a.end.millisecondsSinceEpoch,
          ))
            a,
      ],
      notWork: _result.notWork,
    );
    _destinations.removeWhere((k, _) => gone.contains(k));
    _ends.removeWhere((k, _) => gone.contains(k));
    _kept.removeWhere((k, _) => gone.contains(k));
    _once.removeAll(gone);
    _held.removeWhere((k, _) => gone.contains(k));
    _putBack.removeAll(gone);
    _ticked.removeAll(gone);
    if (gone.contains(_opened)) _opened = null;
    // A row that goes from under the pointer never says it was left.
    light();
    _schedule();
  }

  /// Marks the time of [rows] "Not work", for this day and in every company:
  /// it is the time that wasn't work. Only the time shown, so nothing unseen
  /// is ever hidden; a meeting still on is left out from here on as well, but
  /// not what else is recorded during it. The returned call takes it back.
  Future<Future<void> Function()> markNotWork(List<DraftRow> rows) =>
      _leaveOut(rows, (r) => r.spans);

  /// Leaves the part of [row] that may be logged already ([DraftRow
  /// .maybeLogged]) out of the drafts; the rest of it stays one.
  Future<Future<void> Function()> markLogged(DraftRow row) =>
      _leaveOut([row], (r) => r.maybeLogged?.spans ?? const []);

  Future<Future<void> Function()> _leaveOut(
    List<DraftRow> rows,
    List<TimeSpan> Function(DraftRow row) part,
  ) {
    final day = _day;
    final mine = rows.where(_current).toList();
    if (day == null || mine.isEmpty) return Future.value(() async {});
    final companyId = _companyId;
    final now = _now();
    final meetings = {
      for (final r in mine)
        for (final e in _events)
          if (part(r).equals(r.spans) &&
              e.logKey == r.draft.evidence.first.eventKey &&
              e.end.isAfter(now) &&
              !r.draft.end.isBefore(_draftedAt))
            e.logKey,
    };
    final keys = [for (final r in mine) r.key];
    final said = [for (final key in keys) (key, _saidOf(key))];
    _notWorkMeetings.addAll(meetings);
    _leaving.addAll(keys);
    notifyListeners();
    return _inTurn(() async {
      // Less what is marked already, so one Undo is enough.
      final spans = subtractSpans([
        for (final r in mine) ...part(r).map(handledSpan),
      ], _handledNear(day));
      await _setHandled((h) => h.plus(day, spans));
      _leaving.removeAll(keys);
      if (_shows(companyId, day)) {
        _dealt = true;
        _drop(keys);
      }
      if (!_disposed) notifyListeners();
      return () => _inTurn(() async {
        _notWorkMeetings.removeAll(meetings);
        _putBackSaid(companyId, day, said);
        if (_shows(companyId, day)) _returning.addAll(spans);
        await _setHandled((h) => h.minus(day, spans));
        await _release(companyId, day);
        await _unreview(companyId, day);
      });
    });
  }

  bool _shows(String companyId, Date day) =>
      companyId == _companyId && day == _day;

  RoundedUp get _roundedUp => HandledTime.decode(handled.value).roundedUp;

  /// What is still to be reviewed of the day shown, a draft or not.
  List<TimeSpan> _toReview() => [
    for (final d in [..._result.drafts, ..._result.notWork]) ..._row(d).spans,
    for (final a in _result.away) (start: a.start, end: a.end),
    for (final o in _theirs) ...o.spans,
  ];

  List<TimeSpan> _handledNear(Date day) =>
      HandledTime.decode(handled.value).near(day);

  /// Approves [rows] as they were shown: that time, to that place, under that
  /// name, whatever has been recorded since. Time logged meanwhile (a sync, a
  /// timer, another approval) is refused, never logged twice. Learns the
  /// places the user picked. Null when there is nothing to approve or an
  /// approval is under way; throws only before anything was written.
  ///
  /// [unseen]: approved together, no word on any one of them, so what turns out
  /// to be another company's as surely is left to check.
  Future<DraftsApproved?> approve(
    List<DraftRow> rows, {
    bool unseen = false,
  }) async {
    final day = _day;
    var picked = [
      for (final r in rows)
        if (r.ready && _current(r)) r,
    ];
    if (_approving || day == null || picked.isEmpty) return null;
    final companyId = _companyId;
    final keys = [for (final r in picked) r.key];
    final said = {for (final key in keys) key: _saidOf(key)};
    _approving = true;
    _loggingMeetings = {
      for (final r in picked) r.draft.evidence.first.eventKey,
    };
    // As it is now: a wait can outlast a sign-out, and the store with it.
    final who = identity?.call();
    void same() {
      if (identity?.call() != who) throw StateError('no longer signed in so');
    }

    // As it was shown: the user can leave the day while this waits.
    final toReview = _toReview();
    final under = (companyId: companyId, day: day, keys: keys);
    _queue.begin(under);
    try {
      // Before its turn, or an Undo would wait too.
      final asked = unseen && others != null ? _sureNow(companyId, day) : null;
      await _waitForTasks(companyId, day);
      final sure = await asked;
      if (sure != null) {
        picked = [
          for (final r in picked)
            if (r.chosen || _alsoFor(r.spans, sure).isEmpty) r,
        ];
        if (picked.isEmpty) return null;
      }
      final roundings = await approvals.roundingsFor(companyId, [
        for (final r in picked) r.destination!,
      ]);
      return await _inTurn(
        () => _approve(companyId, day, picked, said, same, toReview, roundings),
      );
    } finally {
      _approving = false;
      _loggingMeetings = const {};
      _queue.end(under);
    }
  }

  Future<DraftsApproved> _approve(
    String companyId,
    Date day,
    List<DraftRow> picked,
    Map<int, DraftSaid> said,
    void Function() same,
    List<TimeSpan> toReview,
    Map<String, TaskRounding> roundings,
  ) async {
    same();
    final stale = _mayBeStale;
    final own = await watchTasks(
      companyId,
      DateTime(day.year, day.month, day.day),
    ).first;
    final elsewhere = await loadLoggedElsewhere?.call(companyId, day);
    final logged = [
      ...loggedSpansOf(own, now: _now(), rounded: _roundedUp),
      ...?elsewhere?.ours,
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
      // Nor what came in while this waited and may be the same time, unless
      // the user has said where it goes.
      if (r.spans.any((s) => logged.any((l) => spansOverlap(s, l))) ||
          (!r.chosen &&
              perhapsLogged(
                    elsewhere?.maybe ?? const [],
                    r.spans,
                    clientIds: {placeOf(r.destination!).clientId},
                  ) !=
                  null)) {
        late.add((draft: draft, why: TimeLogReplaceResult.changedElsewhere));
        continue;
      }
      byDraft[draft] = r;
      logged.addAll(r.spans);
    }
    same();
    final done = await approvals.approve(
      companyId: companyId,
      drafts: byDraft.keys.toList(),
      takenEvents: {
        for (final t in own)
          if (t.meta?.calendarEventId case final id?) unscopedEventId(id),
      },
      busy: subtractSpans([
        ...toReview,
        if (_shows(companyId, day)) ..._toReview(),
      ], logged),
      rounded: _roundedUp,
      roundings: roundings,
    );
    final outcome = ApprovalOutcome(
      changes: done.changes,
      refused: [...late, ...done.refused],
      roundedAway: done.roundedAway,
      noRoom: done.noRoom,
    );
    final spans = [for (final c in outcome.changes) ...c.spans];
    await _setHandled(
      (h) => h.plus(
        day,
        spans,
        rounded: outcome.changes.expand((c) => c.rounded),
        approved: [for (final c in outcome.changes) _markOf(companyId, c)],
      ),
    );
    await _claim(companyId, day, spans);
    final before = learning.value;
    final after = await _learn(companyId, outcome, byDraft);
    if (_shows(companyId, day)) {
      if (outcome.approved.isNotEmpty) _dealt = true;
      _drop([for (final d in outcome.approved) byDraft[d]!.key]);
    }
    final approval = DraftsApproved(
      companyId: companyId,
      day: day,
      outcome: outcome,
      learnedBefore: before,
      learnedAfter: after,
      said: {
        for (final d in outcome.approved)
          d: (byDraft[d]!.key, said[byDraft[d]!.key]!),
      },
    );
    if (_shows(companyId, day) && outcome.changes.isNotEmpty) {
      _receipt = approval;
    }
    if (stale && outcome.changes.isNotEmpty) _unsure.add(approval);
    return approval;
  }

  /// Whether nothing is left of [r] to draft or to add as time away, so it can
  /// be one company's. Until then every company is offered the rest.
  static bool _finished(ActivityRecord r, List<TimeSpan> dealtWith) {
    final gaps = unionSpans(workedGapsOf(r));
    return subtractSpans(
          [(start: r.start, end: r.end)],
          [...gaps, ...dealtWith],
        ).every((s) => s.end.difference(s.start) < kDraftMinLength) &&
        subtractSpans(
          gaps,
          dealtWith,
        ).every((s) => s.end.difference(s.start) < kAwayMinLength);
  }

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
          if (!row.chosen || !row.remember) continue;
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
    _putBackSaid(approval.companyId, approval.day, [
      for (final c in undone)
        for (final d in c.drafts) ?approval.said[d],
    ]);
    if (undone.length == approval.outcome.changes.length) {
      _unsure.remove(approval);
    }
    final back = [for (final c in undone) ...c.spans];
    if (_shows(approval.companyId, approval.day)) _returning.addAll(back);
    await _setHandled(
      (h) => h.minus(
        approval.day,
        back,
        rounded: undone.expand((c) => c.rounded),
        approved: [for (final c in undone) _markOf(approval.companyId, c)],
      ),
    );
    await _release(approval.companyId, approval.day);
    if (undone.isNotEmpty) await _unreview(approval.companyId, approval.day);
    if (identical(_receipt, approval)) {
      _receipt = null;
      if (!_disposed) notifyListeners();
    }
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
    lit.dispose();
    for (final l in _listened) {
      l.removeListener(_schedule);
    }
    records.deletions.removeListener(_onDeleted);
    unawaited(_namesSub?.cancel());
    _namesTimer?.cancel();
    _queue.removeListener(_onQueue);
    _refreshTimer?.cancel();
    _recordTimer?.cancel();
    _againTimer?.cancel();
    _lookTimer?.cancel();
    unawaited(_recordSub?.cancel());
    unawaited(_taskSub?.cancel());
    super.dispose();
  }
}
