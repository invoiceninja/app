import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import 'package:admin/data/db/dao/activity_records_dao.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/activity_recording.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';
import 'package:admin/domain/tasks/timesheet_drafts.dart';
import 'package:admin/domain/tasks/timesheet_review_reminder.dart';

final _log = Logger('TimesheetsBacklog');

/// The past days nobody has reviewed (docs/automatic-timesheets.md § Recording
/// pauses when seven work days wait for review): pauses recording when they
/// are too many, and says which are about to be deleted.
class TimesheetsBacklog extends ChangeNotifier {
  TimesheetsBacklog({
    required this.records,
    required this.user,
    required this.recording,
    required this.pausedUntil,
    required this.setPausedUntil,
    required this.retentionDays,
    required this.dealtWith,
    required this.session,
    required this.changes,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final ActivityRecordsDao records;

  /// The signed-in user who consented and their companies; blank while there
  /// is none.
  final String Function() user;

  /// Whether tracking is on: there is nothing to pause otherwise.
  final bool Function() recording;

  /// The end of the pause (`DevicePrefKeys.autoTimesheetsPausedUntil`).
  final ValueListenable<String> pausedUntil;
  final Future<void> Function(String value) setPausedUntil;
  final int Function() retentionDays;

  /// The time logged or dealt with since a day, in any company; [fetch] asks
  /// the server for what was logged elsewhere first.
  final Future<List<TimeSpan>> Function(Date since, {required bool fetch})
  dealtWith;

  /// What [user] goes by. A refresh tells of a change too, and is none.
  final Listenable session;

  /// What else may change the answer, but for the record and its reviews.
  final Listenable changes;
  final DateTime Function() _now;

  /// Shows a day to review; set by whoever can. Null while nobody can.
  void Function(Date day)? onReview;

  /// The unreviewed days deleted within three days, the first to go first.
  List<UnreviewedDay> get going => _going;
  List<UnreviewedDay> _going = const [];

  /// The unreviewed work days, oldest first; null while not known.
  List<Date>? _workDays;

  /// The day [day]'s record is deleted if nobody reviews it.
  Date deletedOn(Date day) => activityDeleteOn(
    ActivityDaySummary(day: day),
    retentionDays: retentionDays(),
  );

  StreamSubscription<void>? _reviews;
  Timer? _soon;
  Timer? _ticks;
  String _user = '';

  /// When it was last worked out, and for which day.
  DateTime? _checked;
  bool _disposed = false;

  void attach() {
    if (_reviews != null || _disposed) return;
    _reviews = records.reviewChanges().listen((_) => _checkSoon());
    records.deletions.addListener(_checkSoon);
    changes.addListener(_checkSoon);
    session.addListener(_onSession);
    _user = user();
    _ticks = Timer.periodic(const Duration(minutes: 5), (_) => _tick());
    unawaited(check());
  }

  void _onSession() {
    final now = user();
    if (now == _user) return;
    _user = now;
    _checkSoon();
  }

  /// Hourly, for time logged by hand, and at once on a new day: yesterday may
  /// be one too many.
  void _tick() {
    final last = _checked;
    final now = _now().toLocal();
    if (last != null &&
        last.day == now.day &&
        now.difference(last).abs() < const Duration(hours: 1)) {
      unawaited(_readToday());
      return;
    }
    unawaited(check());
  }

  void _checkSoon() {
    _soon?.cancel();
    _soon = Timer(const Duration(seconds: 1), check);
  }

  /// What today has left to review, as of the last five minutes: the menu
  /// bar's Review today. None while nothing records.
  ValueListenable<Duration> get today => _today;
  final ValueNotifier<Duration> _today = ValueNotifier(Duration.zero);

  /// The day [today] was read on: past midnight, still the one it told of.
  Date? _todayOf;

  /// A reading that began before the latest is void.
  int _reads = 0;

  /// Asks for the day of [today] to be shown.
  void reviewToday() {
    final now = _now().toLocal();
    onReview?.call(_todayOf ?? Date(now.year, now.month, now.day));
  }

  Future<void> _readToday() async {
    final read = ++_reads;
    final who = user();
    final now = _now().toLocal();
    final day = Date(now.year, now.month, now.day);
    var left = Duration.zero;
    try {
      if (who.isNotEmpty && recording()) {
        final rows = (await records.unreviewedBefore(
          day.addDays(1),
          from: day,
        ))[day];
        // Without the tasks first, which take longest to read.
        if (rows != null &&
            timeLeftToReview(rows, const []) >= kReviewReopensAfter) {
          left = timeLeftToReview(rows, await dealtWith(day, fetch: false));
        }
      }
    } catch (e) {
      // None, and not what was there: that can be a user's who signed out.
      _log.fine('reading what today has left failed: ${e.runtimeType}');
    }
    if (_disposed || read != _reads) return;
    // One user's is never shown to the next.
    if (who.isNotEmpty && user() != who) left = Duration.zero;
    _todayOf = day;
    _today.value = left < kReviewReopensAfter ? Duration.zero : left;
  }

  Future<void>? _checking;
  bool _again = false;

  /// Works it out again, from what is there when it is called or later.
  Future<void> check() {
    _again = true;
    return _checking ??= _check();
  }

  Future<void> _check() async {
    while (_again && !_disposed) {
      _again = false;
      try {
        await _readToday();
        await _checkOnce();
      } catch (e, st) {
        _workDays = null;
        _checked = null;
        // The type only: a database error's text can carry a window title.
        _log.warning(
          'looking for unreviewed days failed: ${e.runtimeType}',
          null,
          st,
        );
      }
    }
    _checking = null;
  }

  Future<void> _checkOnce() async {
    final who = user();
    final now = _now().toLocal();
    _checked = now;
    if (who.isEmpty) return _set(const [], const []);
    final today = Date(now.year, now.month, now.day);
    var days = await _read(today, fetch: false);
    // Before recording stops: logged on the phone, perhaps.
    if (recording() &&
        !isReviewPause(pausedUntil.value) &&
        workDaysToReview(days, today: today).length >= kUnreviewedDaysToPause) {
      days = await _read(today, fetch: true);
    }
    // Deleted while that was read, perhaps; one due for it is as good as gone.
    final recorded = {
      for (final day in await records.recordedDays())
        if (!_due(day, today)) day,
    };
    days = [
      for (final d in days)
        if (recorded.contains(d.day)) d,
    ];
    if (_disposed || user() != who) return;
    final workDays = workDaysToReview(days, today: today);
    if (recording()) {
      final stored = pausedUntil.value;
      final next = pausedUntilAfter(
        stored,
        workDays: workDays,
        recorded: recorded,
      );
      if (next != stored) await setPausedUntil(next);
    }
    _set(workDays, _goingOf(days, today));
  }

  List<UnreviewedDay> _goingOf(List<UnreviewedDay> days, Date today) =>
      unreviewedDaysGoing(days, today: today, retentionDays: retentionDays());

  /// Whether [day] is to be deleted by now, though it can wait hours for the
  /// next [ActivityRecordsDao.prune].
  bool _due(Date day, Date today) => deletedOn(day).compareTo(today) <= 0;

  Future<List<UnreviewedDay>> _read(Date today, {required bool fetch}) async {
    final byDay = await records.unreviewedBefore(today);
    byDay.removeWhere((day, _) => _due(day, today));
    List<UnreviewedDay> left(Iterable<Date> days, List<TimeSpan> taken) => [
      for (final day in days)
        if (timeLeftToReview(byDay[day]!, [
              for (final s in taken)
                if (_touches(s, day)) s,
            ])
            case final left when left >= kReviewReopensAfter)
          (day: day, left: left),
    ];
    // The tasks take longest to read, and only make it less: not read where
    // there is nothing to say without them.
    final some = left(byDay.keys, const []);
    if (some.isEmpty ||
        (!isReviewPause(pausedUntil.value) &&
            workDaysToReview(some, today: today).length <
                kUnreviewedDaysToPause &&
            _goingOf(some, today).isEmpty)) {
      return some;
    }
    final days = [for (final d in some) d.day]..sort((a, b) => a.compareTo(b));
    return left(days, await dealtWith(days.first, fetch: fetch));
  }

  /// Whether [s] can lie over what is recorded on [day], a day's leeway kept
  /// for one recorded in another time zone.
  static bool _touches(TimeSpan s, Date day) =>
      s.end.isAfter(DateTime(day.year, day.month, day.day - 1)) &&
      s.start.isBefore(DateTime(day.year, day.month, day.day + 2));

  void _set(List<Date> workDays, List<UnreviewedDay> going) {
    if (_disposed) return;
    _workDays = workDays;
    if (listEquals(going, _going)) return;
    _going = going;
    notifyListeners();
  }

  /// Opens the oldest work day to review. True only when none is left: not
  /// while that is not known, or nothing can show it.
  Future<bool> review() async {
    await check();
    final days = _workDays;
    if (_disposed || days == null) return false;
    if (days.isEmpty) return true;
    onReview?.call(days.first);
    return false;
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_reviews?.cancel());
    _soon?.cancel();
    _ticks?.cancel();
    session.removeListener(_onSession);
    records.deletions.removeListener(_checkSoon);
    changes.removeListener(_checkSoon);
    _today.dispose();
    super.dispose();
  }
}
