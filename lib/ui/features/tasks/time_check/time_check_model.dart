import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:logging/logging.dart';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/prefs/device_pref.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/domain/entity_state.dart';
import 'package:admin/domain/tasks/task_rounding.dart';
import 'package:admin/domain/tasks/time_audit.dart';
import 'package:admin/domain/tasks/time_check_prefs.dart';

final _log = Logger('TimeCheck');

/// How far [TimeCheckModel.loadRange] pages: 20 pages of 50 tasks.
const int kTimeCheckLoadMaxPages = 20;

/// Where a ranged load stands.
enum TimeCheckLoad { idle, loading, loaded, failed }

/// Time check for one company, as the Day, Week and Month views and the
/// phone's list show it. It watches the company's active and archived tasks,
/// the settings and the "Looks right" marks, and runs the audit only when one
/// of them changes, never on a build.
///
/// docs/time-audit.md § Time check reads the task stream once per change
class TimeCheckModel extends ChangeNotifier {
  TimeCheckModel({
    required this.repo,
    required this.companyId,
    required this.userId,
    required this.prefs,
    required this.dismissedPref,
    int Function()? firstDayOfWeek,
    this.useActivityDates = false,
    this.loadRounding,
    DateTime Function() now = DateTime.now,
  }) : _now = now,
       _firstDayOfWeek = firstDayOfWeek ?? (() => 0) {
    _sub = repo
        .watchAllActive(
          companyId: companyId,
          states: const {EntityState.active, EntityState.archived},
        )
        .listen(_onTasks);
    prefs.addListener(_changed);
    dismissedPref.addListener(_changed);
    _armMidnight();
    // A timer stops while the device sleeps: back from sleep, check again.
    _lifecycle = AppLifecycleListener(
      onResume: () {
        _stale.addAll(_roundings.keys);
        _changed();
      },
    );
  }

  AppLifecycleListener? _lifecycle;

  /// The day the memo was built on: a new day empties it.
  Date? _memoDay;

  final TaskRepository repo;
  final String companyId;
  final String userId;
  final DevicePref<String> prefs;
  final DevicePref<String> dismissedPref;

  /// The week "This week" starts on, read each time (the screen's
  /// `calendarFirstDayOfWeek`, which can change once the formatter loads).
  final int Function() _firstDayOfWeek;

  /// The server answers `activity_dates` (`ServerFeatures.taskActivityDates`),
  /// so a ranged load finds a task begun before the range.
  final bool useActivityDates;

  /// How the server rounds the time of a client's tasks, null when it can't
  /// be told; without it, nothing is rounded. Asked once per client with
  /// something to flag, and again after the app was away.
  final Future<TaskRounding?> Function(String clientId)? loadRounding;
  final Map<String, TaskRounding?> _roundings = {};

  /// Clients to ask about again, what was known holding until the answer.
  final Set<String> _stale = {};
  final DateTime Function() _now;

  StreamSubscription<List<Task>>? _sub;
  Timer? _midnight;
  List<Task> _tasks = const [];
  bool _hasLoaded = false;
  bool _disposed = false;
  final Map<String, TimeAudit> _memo = {};
  final Map<String, TimeCheckLoad> _loads = {};

  bool get hasLoaded => _hasLoaded;

  TimeCheckPrefs get settings => TimeCheckPrefs.decode(prefs.value);
  bool get enabled => settings.enabled;
  TimeCheckRange get range => settings.range;

  Set<String> get _dismissed =>
      TimeCheckDismissals.decode(dismissedPref.value).of(companyId);

  /// The days [range] covers today.
  ({Date from, Date to}) get bounds =>
      range.bounds(_today, firstDayOfWeek: _firstDayOfWeek());

  Date get _today {
    final n = _now().toLocal();
    return Date(n.year, n.month, n.day);
  }

  /// The audit of the panel's range.
  TimeAudit get audit {
    final b = bounds;
    return between(b.from, b.to);
  }

  /// The audit of [from] to [to] (inclusive), for the days Week and Month
  /// show. Memoised until the tasks, settings or marks change.
  TimeAudit between(Date from, Date to, {bool withDismissed = false}) {
    final today = _today;
    if (_memoDay != today) {
      _memo.clear();
      _memoDay = today;
    }
    final key = '${from.toIso()}|${to.toIso()}|$withDismissed';
    return _memo[key] ??= auditTimeLogs(
      _tasks,
      userId: userId,
      now: _now(),
      longEntry: settings.longEntry,
      from: from,
      to: to,
      dismissed: withDismissed ? const {} : _dismissed,
      roundingOf: loadRounding == null
          ? null
          : (task) => _roundingOf(task.clientId),
    );
  }

  /// Null until it is known: the issue shows, its fixes wait.
  TaskRounding? _roundingOf(String clientId) {
    if (!_roundings.containsKey(clientId) || _stale.remove(clientId)) {
      _roundings.putIfAbsent(clientId, () => null);
      unawaited(_loadRounding(clientId));
    }
    return _roundings[clientId];
  }

  Future<void> _loadRounding(String clientId) async {
    TaskRounding? found;
    try {
      found = await loadRounding!(clientId);
    } catch (e) {
      _log.fine('time check rounding lookup failed: ${e.runtimeType}');
    }
    if (_disposed) return;
    final was = _roundings[clientId];
    if (found?.seconds == was?.seconds && found?.up == was?.up) return;
    _roundings[clientId] = found;
    _changed();
  }

  /// Whether a one-tap fix may still change a task of [clientId], asked again
  /// at the tap: the setting can change while this screen stays open. When it
  /// may not, the card says so by itself.
  Future<bool> mayFix(String clientId) async {
    if (loadRounding == null) return true;
    await _loadRounding(clientId);
    final r = _roundings[clientId];
    return r != null && !r.on;
  }

  /// How many issues in the panel's range are hidden by "Looks right".
  int get hiddenInRange {
    final b = bounds;
    final all = between(b.from, b.to, withDismissed: true).issues;
    final marks = _dismissed;
    return all.where((i) => marks.contains(i.key)).length;
  }

  /// The issues of [day] in the panel's range.
  List<TimeAuditIssue> issuesOn(Date day) => [
    for (final i in audit.issues)
      if (i.day == day) i,
  ];

  /// Marks [issue] as right; the returned call takes the mark back (the
  /// toast's Undo).
  Future<VoidCallback> dismiss(TimeAuditIssue issue) async {
    final key = issue.key;
    await dismissedPref.set(
      TimeCheckDismissals.decode(
        dismissedPref.value,
      ).add(companyId, key).encode(),
    );
    return () => unawaited(
      dismissedPref.set(
        TimeCheckDismissals.decode(
          dismissedPref.value,
        ).remove(companyId, key).encode(),
      ),
    );
  }

  /// "Show again": brings back every issue of this company marked as right.
  Future<void> showAgain() => dismissedPref.set(
    TimeCheckDismissals.decode(dismissedPref.value).clear(companyId).encode(),
  );

  Future<void> setRange(TimeCheckRange next) =>
      prefs.set(settings.copyWith(range: next).encode());

  /// Where the ranged load of the panel's range stands.
  TimeCheckLoad get load {
    final b = bounds;
    return _loads['${b.from.toIso()}|${b.to.toIso()}'] ?? TimeCheckLoad.idle;
  }

  /// "Load Mar 4 – 17 and check again": pages the range's tasks from the
  /// server into the device, then the audit runs again on the stream's
  /// change. Without `activity_dates` it goes by `calculated_start_date`, so a
  /// task begun before the range can still be missed.
  Future<void> loadRange() async {
    final b = bounds;
    final key = '${b.from.toIso()}|${b.to.toIso()}';
    if (_loads[key] == TimeCheckLoad.loading) return;
    _loads[key] = TimeCheckLoad.loading;
    _changed();
    var complete = false;
    try {
      for (var page = 1; page <= kTimeCheckLoadMaxPages; page++) {
        final more = await repo.ensurePageLoaded(
          companyId: companyId,
          page: page,
          states: const {EntityState.active, EntityState.archived},
          extraFilters: useActivityDates
              ? {
                  'activity_dates': {'${b.from.toIso()},${b.to.toIso()}'},
                }
              : {
                  'date_range': {
                    'calculated_start_date,${b.from.toIso()},${b.to.toIso()}',
                  },
                },
          ignoreCursor: true,
        );
        if (_disposed) return;
        if (!more) {
          complete = true;
          break;
        }
      }
    } catch (e) {
      _log.fine('time check range load failed: $e');
      if (_disposed) return;
      _loads[key] = TimeCheckLoad.failed;
      _changed();
      return;
    }
    // Past the page cap the range may still hold more: it isn't loaded.
    _loads[key] = complete ? TimeCheckLoad.loaded : TimeCheckLoad.failed;
    _changed();
  }

  /// At local midnight the range moves on and "Today" is another day: the
  /// audit runs again.
  void _armMidnight() {
    final n = _now().toLocal();
    final next = DateTime(n.year, n.month, n.day + 1);
    _midnight = Timer(next.difference(n) + const Duration(seconds: 1), () {
      _changed();
      if (!_disposed) _armMidnight();
    });
  }

  void _onTasks(List<Task> tasks) {
    _tasks = tasks;
    _hasLoaded = true;
    _changed();
  }

  void _changed() {
    _memo.clear();
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _sub?.cancel();
    _midnight?.cancel();
    _lifecycle?.dispose();
    prefs.removeListener(_changed);
    dismissedPref.removeListener(_changed);
    super.dispose();
  }
}
