import 'package:admin/domain/tasks/task_schedule.dart';
import 'package:admin/domain/tasks/pinned_timers.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/home_widgets/widget_snapshot_builder.dart'
    show widgetTaskTitle;
import 'package:admin/domain/menu_bar/time_totals.dart';
import 'package:admin/domain/tasks/activity_recording.dart';
import 'package:admin/domain/tasks/recording_platform.dart';
import 'package:admin/domain/tasks/timer_panel_rules.dart'
    show timerHoursMinutes;
import 'package:admin/utils/formatting.dart' show formatTimeOfDay;

/// How many tasks the menu offers to start.
const int kMenuBarRecentTasks = 5;

/// How long the idle icon stays after the last timer.
const int kMenuBarIdleDays = 14;

/// The longest name a menu row shows; the menu is as wide as its widest row.
const int kMenuBarTitleLength = 40;

/// Whether [task] is [userId]'s to time: assigned to them, or nobody's and
/// created by them. Narrower than the widgets' "created by or assigned to":
/// an owner who hands out tasks would see the whole team's timers. A task the
/// server has yet to see names no creator, and was made here.
bool isOwnTimer(Task task, String userId) {
  if (userId.isEmpty) return false;
  return task.assignedUserId.isEmpty
      ? task.userId == userId || task.userId.isEmpty
      : task.assignedUserId == userId;
}

/// Whether the icon stays with no timer running: one ran within
/// [kMenuBarIdleDays]. [usedOn] is the stored ISO day, or blank.
bool keepsIdleIcon(String usedOn, {required Date today}) {
  final used = Date.tryParse(usedOn);
  if (used == null) return false;
  return today.differenceInDays(used) <= kMenuBarIdleDays;
}

/// Newest work first, by the time log. The feed is ordered by `updated_at`,
/// so a task somebody only renamed would otherwise head the list.
/// A booking ahead is a plan, not work: it doesn't count, and Resume (or the
/// Start or stop the timer shortcut) on it would claim it rather than start
/// (docs/task-scheduling.md).
List<Task> recentlyTimed(Iterable<Task> tasks, {DateTime? now}) {
  final at = now ?? DateTime.now();
  DateTime last(Task t) => lastWorked(t, now: at);

  // Stable, so tasks with no time keep the feed's order.
  final indexed = [
    for (final (i, t) in tasks.indexed) (index: i, at: last(t), task: t),
  ];
  indexed.sort((a, b) {
    final byTime = b.at.compareTo(a.at);
    return byTime != 0 ? byTime : a.index.compareTo(b.index);
  });
  return [for (final e in indexed) e.task];
}

String _short(String value) {
  final line = value.replaceAll(RegExp(r'\s+'), ' ').trim();
  final runes = line.runes;
  if (runes.length <= kMenuBarTitleLength) return line;
  final cut = String.fromCharCodes(runes.take(kMenuBarTitleLength - 1));
  return '${cut.trimRight()}…';
}

/// What `macos/Runner/NinjaMenuBarTimer.swift` draws, and on Windows and Linux
/// `TrayState` reads (docs/menu-bar-timer.md).
///
/// While [locked] no name leaves this function: the menu bar is readable by
/// anyone who walks past a locked app.
Map<String, Object?> buildMenuBarState({
  required String companyId,
  required List<Task> running,
  required List<Task> recent,
  List<({PinnedTimer pin, Task task})> pins = const [],
  String resumeShortcut = '',
  required Task? due,
  required Map<String, String> clientNames,
  required Map<String, String> projectNames,
  required bool Function(Task task) canEdit,
  required String? editingTaskId,
  required bool canCreate,
  required bool locked,
  required bool animated,
  required bool military,
  required bool rtl,
  required String localeTag,
  required List<Map<String, Object?>> totals,
  required TimeTotalsChoice totalsChoice,
  required String Function(String key, [Map<String, String>? params]) tr,
}) {
  String title(Task t) {
    final name = widgetTaskTitle(t);
    return _short(name.isEmpty ? tr('untitled') : name);
  }

  String rowTitle(Task t) {
    final client = clientNames[t.clientId] ?? '';
    return client.isEmpty ? title(t) : '${title(t)} – ${_short(client)}';
  }

  return {
    'visible': true,
    'companyId': companyId,
    'locked': locked,
    'animated': animated,
    'rtl': rtl,
    'locale': localeTag.replaceAll('-', '_'),
    'military': military,
    'canCreate': canCreate && !locked,
    'timers': [
      for (final t in running)
        {
          'id': t.id,
          'title': locked ? '' : title(t),
          'subtitle': locked
              ? ''
              : [
                  clientNames[t.clientId] ?? '',
                  projectNames[t.projectId] ?? '',
                ].where((s) => s.isNotEmpty).map(_short).join(' · '),
          'since': t.timeLog.last.start!.millisecondsSinceEpoch,
          'canStop': canEdit(t),
          'editing': t.id == editingTaskId,
        },
    ],
    'recents': [
      if (!locked)
        for (final t in recent.take(kMenuBarRecentTasks))
          {'id': t.id, 'title': rowTitle(t)},
    ],
    // Pinned timers (docs/pinned-timers.md): a click starts the task with the
    // pin's description and Billable.
    'pins': [
      if (!locked)
        for (final p in pins)
          {
            'id': p.task.id,
            'pin': p.pin.id,
            'title': p.pin.label.trim().isNotEmpty
                ? _short(p.pin.label.trim())
                : rowTitle(p.task),
          },
    ],
    // Start or stop the timer's global shortcut (GlobalHotkey.encode), shown
    // on Resume so the menu teaches it (docs/global-hotkeys.md); blank when
    // none is registered.
    'resumeShortcut': locked ? '' : resumeShortcut,
    'due': locked || due == null ? null : {'id': due.id, 'title': title(due)},
    'totals': locked ? const <Object?>[] : totals,
    'totalChoices': [
      for (final total in TimeTotal.values)
        {
          'id': total.name,
          'title': tr(total.labelKey),
          'on': totalsChoice.shown.contains(total),
        },
    ],
    'compare': totalsChoice.compare,
    'canCompare': totalsChoice.canCompare,
    'strings': {
      'timer': tr('timer'),
      'stop': tr('stop'),
      'stopAll': tr('stop_all'),
      'stopWhenSlept': tr('stop_when_mac_slept', {'time': '{time}'}),
      'stopWhenComputerSlept': tr('stop_when_computer_slept', {
        'time': '{time}',
      }),
      'keepAllTime': tr('keep_all_time'),
      'openToStop': tr('open_task_to_stop'),
      'view': tr('view_task'),
      'switchTo': tr('switch_to'),
      'startAnother': tr('start_another'),
      'resume': tr('resume_named_task', {'task': '{task}'}),
      'recent': tr('recent_tasks'),
      'pinned': tr('timer_pinned_section'),
      'dueNow': tr('due_now'),
      'showTotals': tr('show_totals'),
      'compare': tr('compare'),
      'unknown': tr('not_available'),
      'newTask': tr('new_task'),
      'question': tr('what_are_you_working_on'),
      'stops': tr('stops_named_task', {'task': '{task}'}),
      'counting': tr('timer_already_running'),
      'open': tr('open_invoice_ninja'),
      'settings': tr('settings'),
      'unlock': tr('unlock_invoice_ninja'),
      'quit': tr('quit_invoice_ninja'),
      'quitKeepRunning': tr('quit_keep_timer_running'),
      'closeHint': tr('menu_bar_close_hint'),
      'trayHint': tr('taskbar_close_hint'),
      'linuxTrayHint': tr('system_tray_close_hint'),
      'started': tr('started_task'),
      'stopped': tr('stopped_task'),
    },
  };
}

/// When [task] was last worked by [now]: the latest end (or start, while
/// running) of an entry already begun that is not a booking; the epoch when
/// none.
DateTime lastWorked(Task task, {required DateTime now}) {
  var latest = DateTime.fromMillisecondsSinceEpoch(0);
  for (final e in task.timeLog) {
    final start = e.start;
    if (start == null || start.isAfter(now)) continue;
    if (isTimeEntryBooking(e, now: now, dueDate: task.dueDate)) continue;
    final end = e.stop ?? start;
    if (end.isAfter(latest)) latest = end;
  }
  return latest;
}

/// Automatic timesheets' recording in the menu bar
/// (docs/automatic-timesheets.md § The recording indicator): every line
/// worded here, the mark and rows drawn by the Mac, or by `TrayState` and
/// `NinjaTrayIcon` for a PC. Null while it is off,
/// when the menu bar shows nothing of it. [today] is what is left to review,
/// said while not [locked].
Map<String, Object?>? menuBarRecording(
  RecordingStatus status, {
  required String Function(String key, [Map<String, String>? params]) tr,
  required bool military,
  Duration today = Duration.zero,
  bool locked = false,
}) {
  if (!status.isOn) return null;
  String clock(DateTime at) {
    final l = at.toLocal();
    return formatTimeOfDay(l.hour, l.minute, military: military);
  }

  final until = status.pausedUntil?.toLocal();
  final line = switch (status.mode) {
    RecordingMode.paused when until != null =>
      until.hour == 0 && until.minute == 0
          ? tr('recording_paused_until_tomorrow')
          : tr('recording_paused_until', {'time': clock(until)}),
    RecordingMode.paused when status.forReview => [
      tr('paused'),
      tr('recording_review_to_resume'),
    ].join(' · '),
    RecordingMode.paused => tr('paused'),
    RecordingMode.titlesOff => tr('recording_apps_only'),
    _ => [
      tr(recordingKey('recording_on_this_mac')),
      if (status.since case final since?)
        tr('recording_since', {'time': clock(since)}),
    ].join(' · '),
  };
  return {
    'paused': status.mode == RecordingMode.paused,
    // Its Resume opens the app, on the day to review.
    'review': status.forReview,
    'strings': {
      'header': tr('automatic_timesheets'),
      'status': line,
      'pause15': tr(RecordingPause.minutes15.labelKey),
      'pause60': tr(RecordingPause.hour.labelKey),
      'pauseTomorrow': tr(RecordingPause.tomorrow.labelKey),
      'resume': tr(status.forReview ? 'review' : 'resume'),
      // Paused for review it has a day to review already, and an older one.
      if (today > Duration.zero && !status.forReview)
        'reviewToday': [
          tr('review_today'),
          if (!locked) timerHoursMinutes(today),
        ].join(' · '),
      'quit': tr('quit_stops_recording'),
      // The first time the window is closed, recording or paused.
      'trayHint': tr('recording_taskbar_close_hint'),
      'linuxTrayHint': tr('recording_tray_close_hint'),
    },
  };
}
