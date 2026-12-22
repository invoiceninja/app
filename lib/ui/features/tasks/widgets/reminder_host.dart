import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/services/local_notifications.dart';
import 'package:admin/domain/menu_bar/menu_bar_state.dart';
import 'package:admin/domain/tasks/timesheet_review_reminder.dart';
import 'package:admin/domain/tasks/tracking_reminders.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/tasks/timer_panel/timer_panel.dart';
import 'package:admin/ui/features/tasks/timer_panel/timer_panel_controller.dart';
import 'package:admin/ui/features/tasks/widgets/idle_host.dart';

/// The notification ids the time-tracking reminders use.
const kStartReminderId = 7101;
const kLogReminderId = 7102;
const kBudgetAlertNotificationId = 7103;

/// Starts the local notifications with the reminders' channel and buttons,
/// once (later calls wait on the first). Read the strings now: [context] is
/// not used after the first await.
Future<void> startTrackingNotifications(
  BuildContext context,
  LocalNotifications notifications,
) {
  final tr = context.tr;
  return notifications.start(
    channelName: tr('time_tracking_reminders'),
    channelDescription: tr('time_tracking_reminders_help'),
    categories: {
      LocalNotifications.startCategory: [
        LocalNotificationAction('start_timer', tr('start_timer')),
        LocalNotificationAction('later', tr('later')),
        LocalNotificationAction('not_today', tr('not_today')),
      ],
      LocalNotifications.logCategory: [
        LocalNotificationAction('log_time', tr('log_time')),
        LocalNotificationAction('later', tr('later')),
      ],
    },
  );
}

/// Keeps "Start tracking?" and "Log today's time" scheduled from what the
/// device knows (the user's own timers, today's logged time, the settings),
/// rescheduling whenever any of it changes, and carries out a tap or a button
/// (docs/tracking-reminders.md). Mounted once, around the shell.
class ReminderHost extends StatefulWidget {
  const ReminderHost({super.key, required this.child});

  final Widget child;

  @override
  State<ReminderHost> createState() => _ReminderHostState();
}

class _ReminderHostState extends State<ReminderHost>
    with WidgetsBindingObserver {
  late final Services _services;
  late final TimerPanelController _panel;
  late final LocalNotifications _notifications;
  StreamSubscription<List<Task>>? _tasks;
  StreamSubscription<LocalNotificationResponse>? _responses;
  String? _companyId;
  List<Task> _recent = const [];
  Timer? _midnight;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _services = context.read<Services>();
    _panel = _services.timerPanel;
    _notifications = _services.localNotifications;
    WidgetsBinding.instance.addObserver(this);
    _panel.addListener(_reschedule);
    _services.trackingRemindersPref.addListener(_onPrefs);
    _services.auth.session.addListener(_onSession);
    _onSession();
    _responses = _notifications.responses.listen(_onResponse);
    // Started only once a reminder is on: nothing touches notifications for
    // a user who never asked for them. After the first frame: starting reads
    // the localized strings, which initState may not.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _onPrefs();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _panel.removeListener(_reschedule);
    _services.trackingRemindersPref.removeListener(_onPrefs);
    _services.auth.session.removeListener(_onSession);
    _tasks?.cancel();
    _responses?.cancel();
    _midnight?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _reschedule();
  }

  ReminderPrefs get _prefs =>
      ReminderPrefs.decode(_services.trackingRemindersPref.value);

  ReminderLog _log(DateTime now) => ReminderLog.decode(
    _services.devicePrefs.read(DevicePrefKeys.trackingReminderLog),
  ).on(now);

  Future<void> _saveLog(ReminderLog log) => _services.devicePrefs.write(
    DevicePrefKeys.trackingReminderLog,
    log.encode(),
  );

  void _onPrefs() {
    if (_prefs.anyOn && !_started) {
      _started = true;
      unawaited(_startNotifications().then((_) => _reschedule()));
      return;
    }
    _reschedule();
  }

  Future<void> _startNotifications() =>
      startTrackingNotifications(context, _notifications);

  void _onSession() {
    final companyId = _services.auth.session.value?.currentCompanyId;
    if (companyId == _companyId) return;
    _companyId = companyId;
    _tasks?.cancel();
    _recent = const [];
    if (companyId == null) {
      _reschedule();
      return;
    }
    _tasks = _services.tasks
        .watchRecentlyWorked(companyId: companyId, limit: 40)
        .listen((tasks) {
          _recent = tasks;
          _reschedule();
        });
  }

  /// The user's own tasks among the recently worked ones.
  Iterable<Task> get _own {
    final userId = _services.auth.session.value?.userId ?? '';
    return _recent.where((t) => isOwnTimer(t, userId));
  }

  bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  bool _rescheduling = false;
  bool _again = false;

  /// One at a time: a stop moves both the tasks and the timer panel, and two
  /// overlapping passes would schedule a reminder twice. A request made
  /// during a pass runs once after it.
  Future<void> _reschedule() async {
    if (_rescheduling) {
      _again = true;
      return;
    }
    _rescheduling = true;
    try {
      do {
        _again = false;
        await _reschedulePass();
      } while (_again && mounted);
    } catch (e) {
      // A platform that refused (a past date, a bus not allowed): the next
      // change tries again.
      debugPrint('Reminders not rescheduled: $e');
    } finally {
      _rescheduling = false;
    }
  }

  Future<void> _reschedulePass() async {
    if (!mounted || kIsWeb) return;
    final prefs = _prefs;
    final now = DateTime.now();
    if (!prefs.anyOn || _services.auth.session.value == null) {
      if (_started) {
        await _notifications.cancel(kStartReminderId);
        await _notifications.cancel(kLogReminderId);
      }
      return;
    }
    if (!_started) return;

    // What went off since the last look: counted, so the day's limit holds.
    var log = _log(now);
    final stored = ReminderLog.decode(
      _services.devicePrefs.read(DevicePrefKeys.trackingReminderLog),
    );
    final pendingStart = stored.pendingStart;
    if (pendingStart != null && !pendingStart.isAfter(now)) {
      if (_sameDay(pendingStart, now)) {
        // Counted, and its gap remembered: once per gap.
        log = log.copyWith(
          startsFired: log.startsFired + 1,
          remindedGap: stored.pendingGap,
        );
      }
      log = log.copyWith(clearPendingStart: true);
    }
    final pendingLog = stored.pendingLog;
    if (pendingLog != null && !pendingLog.isAfter(now)) {
      if (_sameDay(pendingLog, now)) log = log.copyWith(logFired: true);
      log = log.copyWith(clearPendingLog: true);
    }

    // The day as this device knows it. Logged is as of today's log reminder
    // when that is still to come, so a timer running now counts the time it
    // will have run by then, not only what it has so far.
    final logTime = DateTime(
      now.year,
      now.month,
      now.day,
      prefs.logAt ~/ 60,
      prefs.logAt % 60,
    );
    final asOf = logTime.isAfter(now) ? logTime : now;
    var logged = Duration.zero;
    DateTime? idleSince;
    for (final t in _own) {
      for (final e in t.timeLog) {
        final start = e.start?.toLocal();
        final stop = e.stop?.toLocal();
        if (start == null || !_sameDay(start, now) || start.isAfter(now)) {
          continue;
        }
        logged += e.durationUpTo(e.isRunning ? asOf : now);
        if (stop != null &&
            !stop.isAfter(now) &&
            (idleSince == null || stop.isAfter(idleSince))) {
          idleSince = stop;
        }
      }
    }
    final running = _panel.running.isNotEmpty;

    final tr = context.tr;
    final startAt = nextStartReminder(
      prefs: prefs,
      log: log,
      now: now,
      timerRunning: running,
      idleSince: idleSince,
    );
    if (startAt == null) {
      await _notifications.cancel(kStartReminderId);
    } else {
      await _notifications.schedule(
        id: kStartReminderId,
        at: startAt,
        title: tr('reminder_start_title'),
        body: tr('reminder_start_body'),
        payload: 'start',
        category: LocalNotifications.startCategory,
      );
    }
    final logAt = nextLogReminder(
      prefs: prefs,
      log: log,
      now: now,
      loggedToday: logged,
    );
    if (logAt == null) {
      await _notifications.cancel(kLogReminderId);
    } else {
      final todays = _sameDay(logAt, now);
      await _notifications.schedule(
        id: kLogReminderId,
        at: logAt,
        title: tr('reminder_log_title'),
        // A later day's total is unknown now: say so generically.
        body: todays
            ? tr('reminder_log_body', {'logged': _hours(logged)})
            : tr('reminder_log_body_generic'),
        payload: 'log',
        category: LocalNotifications.logCategory,
      );
    }
    await _saveLog(
      log.copyWith(
        pendingStart: startAt,
        clearPendingStart: startAt == null,
        pendingGap: startAt == null
            ? null
            : startGapFrom(prefs: prefs, now: now, idleSince: idleSince),
        pendingLog: logAt,
        clearPendingLog: logAt == null,
      ),
    );

    // A new day starts the counts again and moves the schedule.
    _midnight?.cancel();
    final tomorrow = DateTime(now.year, now.month, now.day + 1, 0, 1);
    _midnight = Timer(tomorrow.difference(now), _reschedule);
  }

  String _hours(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes % 60;
    final hours = context.tr('hours_short_count', {'count': '$h'});
    final minutes = context.tr('minutes_short_count', {'count': '$m'});
    if (h == 0) return minutes;
    return m == 0 ? hours : '$hours $minutes';
  }

  Future<void> _onResponse(LocalNotificationResponse r) async {
    final now = DateTime.now();
    final log = _log(now);
    switch (r.actionId) {
      case 'later':
        if (r.payload == 'log') {
          await _saveLog(
            log.copyWith(logSnoozedUntil: now.add(const Duration(hours: 1))),
          );
          await _reschedule();
          return;
        }
        await _saveLog(
          log.copyWith(snoozedUntil: now.add(const Duration(minutes: 30))),
        );
        await _reschedule();
        return;
      case 'not_today':
        await _saveLog(log.copyWith(silenced: true));
        await _reschedule();
        return;
      case 'log_time':
        _openDaily();
        return;
      case 'start_timer':
        _openTimers();
        return;
      default:
        switch (r.payload) {
          // `TimesheetsReminderHost`'s.
          case final p when p.startsWith(kReviewReminderPayload):
            break;
          case 'log':
            _openDaily();
          case 'away':
            // The app came forward: the idle host asks.
            askAboutAway?.call();
          default:
            _openTimers();
        }
    }
  }

  void _openTimers() {
    if (!mounted) return;
    unawaited(showTimerPanel(context));
  }

  void _openDaily() {
    if (!mounted) return;
    GoRouter.of(context).go('/tasks?view=daily');
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
