import 'package:intl/intl.dart';

import 'package:admin/domain/hotkeys/global_hotkey.dart';
import 'package:admin/utils/formatting.dart';

/// What choosing a row of the tray menu does.
enum TrayChoice {
  /// Brings the window forward, and nothing more.
  open,

  /// Goes to `MenuBarTimer` as [TrayAction.method].
  send,

  /// The same, once for each of the arguments listed under `each`.
  sendEach,

  /// [send], with the window brought forward first.
  openAndSend,

  /// Asks what to call a new task.
  newTask,

  /// Withdraws the offer to stop when the computer slept.
  keepAllTime,

  quit,
}

class TrayAction {
  const TrayAction(this.choice, [this.method = '', this.args = const {}]);

  final TrayChoice choice;
  final String method;
  final Map<String, Object?> args;
}

/// A row of the timer's menu on Windows and Linux (docs/menu-bar-timer.md).
class TrayRow {
  const TrayRow(
    this.title, {
    this.time = '',
    this.action,
    this.checked,
    this.rows,
  }) : separator = false;

  const TrayRow.separator()
    : separator = true,
      title = '',
      time = '',
      action = null,
      checked = null,
      rows = null;

  final bool separator;
  final String title;

  /// Shown at the row's far edge.
  final String time;

  /// Null for a row that only says something.
  final TrayAction? action;

  /// Null for a row that is never ticked.
  final bool? checked;
  bool get checkable => checked != null;

  /// A submenu.
  final List<TrayRow>? rows;
}

/// Hours and minutes: an open menu doesn't count, and seconds that stand still
/// read as a stopped timer.
String trayDuration(Duration value) {
  final minutes = value.isNegative ? 0 : value.inMinutes;
  return '${minutes ~/ 60}:${(minutes % 60).toString().padLeft(2, '0')}';
}

/// The state `buildMenuBarState` makes, read back.
class TrayState {
  TrayState(this._map);

  final Map<String, Object?> _map;

  bool _flag(String key) => _map[key] == true;

  List<Map<String, Object?>> _rows(String key) => [
    for (final row in _map[key] as List? ?? const [])
      (row as Map).cast<String, Object?>(),
  ];

  bool get visible => _flag('visible');

  /// Automatic timesheets' recording (`menuBarRecording`), null while it is
  /// off (docs/automatic-timesheets.md § The recording indicator).
  late final Map<String, Object?>? _recording = (_map['recording'] as Map?)
      ?.cast<String, Object?>();
  bool get recording => _recording != null;
  bool get recordingPaused => _recording?['paused'] == true;
  String recordingText(String key) =>
      (_recording?['strings'] as Map? ?? const {})[key] as String? ?? '';

  /// Device Settings' Animate the Icon; on when unsaid.
  bool get animated => _map['animated'] != false;
  bool get locked => _flag('locked');
  bool get rtl => _flag('rtl');
  bool get military => _flag('military');
  String get companyId => _map['companyId'] as String? ?? '';
  String get locale => _map['locale'] as String? ?? '';

  /// Newest first.
  late final List<Map<String, Object?>> timers = _rows('timers')
    ..sort((a, b) => since(b).compareTo(since(a)));

  String text(String key) =>
      (_map['strings'] as Map? ?? const {})[key] as String? ?? '';

  static DateTime _time(Object? ms) =>
      DateTime.fromMillisecondsSinceEpoch(ms! as int);

  static DateTime since(Map<String, Object?> timer) => _time(timer['since']);

  static bool canStop(Map<String, Object?> timer) =>
      timer['canStop'] == true && timer['editing'] != true;

  /// The newest timer, to the second as the app has it, for a desktop that
  /// shows it beside the icon.
  String label(DateTime now) {
    if (timers.isEmpty) return '';
    final elapsed = now.difference(since(timers.first));
    final seconds = elapsed.isNegative ? 0 : elapsed.inSeconds;
    return '${trayDuration(elapsed)}:${(seconds % 60).toString().padLeft(2, '0')}'
        '${timers.length > 1 ? ' +${timers.length - 1}' : ''}';
  }

  /// What hovering over the icon says.
  String tip(DateTime now) {
    final status = recordingText('status');
    if (timers.isEmpty) {
      return ['Invoice Ninja', if (status.isNotEmpty) status].join(' · ');
    }
    final newest = timers.first;
    final title = newest['title'] as String? ?? '';
    return [
      trayDuration(now.difference(since(newest))) +
          (timers.length > 1 ? ' +${timers.length - 1}' : ''),
      if (!locked && title.isNotEmpty) title,
      if (status.isNotEmpty) status,
    ].join(' · ');
  }

  /// The menu, as `NinjaMenuBarTimer.swift` draws it. [sleptAt] is when the
  /// computer slept with a timer running, if it has.
  List<TrayRow> menu({required DateTime now, DateTime? sleptAt}) => [
    ..._recordingRows(),
    // What a global shortcut just did, for a few seconds.
    if (notice.isNotEmpty && !locked) ...[
      TrayRow(notice),
      const TrayRow.separator(),
    ],
    ...locked ? _locked(now, sleptAt) : _unlocked(now, sleptAt),
  ];

  /// What a global shortcut just did (docs/global-hotkeys.md).
  String get notice => _map['notice'] as String? ?? '';

  /// First on every menu, the locked one included: what is being recorded, and
  /// the pause.
  List<TrayRow> _recordingRows() {
    if (!recording) return const [];
    // Paused for review, Resume opens the day to review.
    final review = _recording?['review'] == true;
    final today = recordingText('reviewToday');
    return [
      TrayRow(recordingText('header')),
      TrayRow(recordingText('status')),
      if (recordingPaused)
        TrayRow(
          recordingText('resume'),
          action: TrayAction(
            review ? TrayChoice.openAndSend : TrayChoice.send,
            'recordingResume',
          ),
        )
      else
        for (final (key, minutes) in const [
          ('pause15', 15),
          ('pause60', 60),
          ('pauseTomorrow', 0),
        ])
          TrayRow(
            recordingText(key),
            action: TrayAction(TrayChoice.send, 'recordingPause', {
              'minutes': minutes,
            }),
          ),
      if (today.isNotEmpty)
        TrayRow(
          today,
          action: const TrayAction(TrayChoice.openAndSend, 'recordingReview'),
        ),
      const TrayRow.separator(),
    ];
  }

  List<TrayRow> _locked(DateTime now, DateTime? sleptAt) {
    final stoppable = timers.where(canStop).toList();
    final overnight = [
      for (final t in stoppable)
        if (sleptAt != null && since(t).isBefore(sleptAt)) t,
    ];
    return [
      if (stoppable.isNotEmpty) ...[
        stoppable.length == 1 ? _stop(stoppable.single) : _stopAll(stoppable),
        if (overnight.isNotEmpty) _stopWhenSlept(overnight, sleptAt!, now),
        if (overnight.isNotEmpty) _keepAllTime(),
        const TrayRow.separator(),
      ],
      TrayRow(text('unlock'), action: const TrayAction(TrayChoice.open)),
      ..._quit(),
    ];
  }

  List<TrayRow> _unlocked(DateTime now, DateTime? sleptAt) {
    // Kept by recording alone (no company, or the timer's setting off): the
    // way into the app, and out.
    if (companyId.isEmpty) {
      return [
        TrayRow(text('open'), action: const TrayAction(TrayChoice.open)),
        ..._quit(),
      ];
    }
    final recents = _rows('recents');
    final due = (_map['due'] as Map?)?.cast<String, Object?>();
    final canCreate = _flag('canCreate');
    // "Switch To" stops the one timer it switches from.
    final from = timers.length == 1 && canStop(timers.single)
        ? timers.single
        : null;
    final stoppable = timers.where(canStop).toList();
    final top = <TrayRow>[
      if (timers.length == 1) ...[
        TrayRow(_title(timers.single), time: _elapsed(timers.single, now)),
        if (_subtitle(timers.single).isNotEmpty)
          TrayRow(_subtitle(timers.single)),
        ..._controls(timers.single, sleptAt, now),
      ] else ...[
        for (final t in timers)
          TrayRow(
            _title(t),
            time: _elapsed(t, now),
            rows: _controls(t, sleptAt, now),
          ),
        if (stoppable.length > 1) _stopAll(stoppable),
      ],
      if (timers.isNotEmpty && sleptAt != null) _keepAllTime(),
      if (timers.isEmpty) ...[
        if (due != null)
          TrayRow(
            '${text('dueNow')}: ${_title(due)}…',
            action: _send('view', due, window: true),
          ),
        if (recents.isNotEmpty)
          TrayRow(
            text('resume').replaceAll('{task}', _title(recents.first)),
            // The accelerator column: the runners turn a tab in a title into
            // a space, so the chord rides in the time slot.
            time: _shortcutLabel(),
            action: _send('start', recents.removeAt(0)),
          ),
        if (canCreate) _newTask(null),
      ],
    ];
    final pins = _rows('pins');
    final pinned = <TrayRow>[
      for (final p in pins)
        TrayRow(
          _title(p),
          action: _send(
            'start',
            p,
            extra: {..._stopping(from), 'pin': p['pin'] ?? ''},
          ),
        ),
    ];
    final more = <TrayRow>[
      if (canCreate && timers.isNotEmpty) _newTask(from),
      for (final t in recents)
        TrayRow(_title(t), action: _send('start', t, extra: _stopping(from))),
    ];
    return [
      ...top,
      if (pinned.isNotEmpty) ...[
        if (top.isNotEmpty) const TrayRow.separator(),
        TrayRow(text('pinned')),
        ...pinned,
      ],
      if (more.isNotEmpty) ...[
        if (top.isNotEmpty) const TrayRow.separator(),
        TrayRow(
          text(
            timers.isEmpty
                ? 'recent'
                : timers.length == 1
                ? 'switchTo'
                : 'startAnother',
          ),
        ),
        ...more,
      ],
      if (top.isNotEmpty || more.isNotEmpty) const TrayRow.separator(),
      ..._totals(now),
      const TrayRow.separator(),
      TrayRow(text('open'), action: const TrayAction(TrayChoice.open)),
      TrayRow(
        '${text('settings')}…',
        action: _send('settings', const {}, window: true),
      ),
      ..._quit(),
    ];
  }

  List<TrayRow> _controls(
    Map<String, Object?> timer,
    DateTime? sleptAt,
    DateTime now,
  ) {
    if (timer['editing'] == true) {
      // Its edit form holds a timer that is a draft until Save.
      return [
        TrayRow(text('openToStop'), action: const TrayAction(TrayChoice.open)),
      ];
    }
    return [
      if (canStop(timer)) ...[
        _stop(timer),
        if (sleptAt != null && since(timer).isBefore(sleptAt))
          _stopWhenSlept([timer], sleptAt, now),
      ],
      TrayRow(text('view'), action: _send('view', timer, window: true)),
    ];
  }

  List<TrayRow> _totals(DateTime now) {
    final rows = <TrayRow>[];
    for (final total in _rows('totals')) {
      rows.add(
        TrayRow(total['label'] as String? ?? '', time: _worked(total, now)),
      );
      final label = total['earlierLabel'] as String?;
      if (label == null) continue;
      final earlier = _earlier(total, now);
      // Known, and nothing.
      if (total['earlier'] != null && (earlier?.inMinutes ?? 0) < 1) continue;
      rows.add(
        TrayRow(label, time: earlier == null ? '—' : trayDuration(earlier)),
      );
    }
    return [
      ...rows,
      TrayRow(
        text('showTotals'),
        rows: [
          for (final choice in _rows('totalChoices'))
            TrayRow(
              choice['title'] as String? ?? '',
              checked: choice['on'] == true,
              action: _send('toggleTotal', choice),
            ),
          const TrayRow.separator(),
          TrayRow(
            text('compare'),
            checked: _flag('compare'),
            action: _flag('canCompare')
                ? _send('toggleTotal', const {'id': 'compare'})
                : null,
          ),
        ],
      ),
    ];
  }

  /// Worked in [total]'s period, with what is running now.
  String _worked(Map<String, Object?> total, DateTime now) {
    final known = total['seconds'] as int?;
    if (known == null) return '—';
    final end = _time(total['end']);
    final ended = total['ended'] == true;
    // The day has turned since this was worked out: it starts from nothing.
    final over = !ended && !now.isBefore(end);
    var sum = Duration(seconds: over ? 0 : known);
    final start = over ? end : _time(total['start']);
    final until = ended && end.isBefore(now) ? end : now;
    for (final t in timers) {
      final from = since(t).isAfter(start) ? since(t) : start;
      if (until.isAfter(from)) sum += until.difference(from);
    }
    return trayDuration(sum);
  }

  /// What had been worked by this point in the period before.
  Duration? _earlier(Map<String, Object?> total, DateTime now) {
    final spans = total['earlier'] as List?;
    if (spans == null || !now.isBefore(_time(total['end']))) return null;
    var sum = Duration.zero;
    for (var i = 0; i + 1 < spans.length; i += 2) {
      final from = _time(spans[i]);
      final to = _time(spans[i + 1]);
      final until = to.isBefore(now) ? to : now;
      if (until.isAfter(from)) sum += until.difference(from);
    }
    return sum;
  }

  String _title(Map<String, Object?> row) => row['title'] as String? ?? '';
  String _subtitle(Map<String, Object?> row) =>
      row['subtitle'] as String? ?? '';
  String _elapsed(Map<String, Object?> timer, DateTime now) =>
      trayDuration(now.difference(since(timer)));

  TrayAction _send(
    String method,
    Map<String, Object?> row, {
    Map<String, Object?> extra = const {},
    bool window = false,
  }) => TrayAction(window ? TrayChoice.openAndSend : TrayChoice.send, method, {
    ...extra,
    'id': row['id'] ?? '',
    'companyId': companyId,
  });

  /// Resume's shortcut ("Ctrl+Alt+Shift+T"), drawn in the row's time
  /// column, the Windows menu's accelerator column; Linux registers none.
  String _shortcutLabel() {
    final hotkey = GlobalHotkey.decode(_map['resumeShortcut'] as String?);
    if (hotkey == null) return '';
    return [
      if (hotkey.ctrl) 'Ctrl',
      if (hotkey.alt) 'Alt',
      if (hotkey.shift) 'Shift',
      if (hotkey.meta) 'Win',
      hotkey.key,
    ].join('+');
  }

  Map<String, Object?> _stopping(Map<String, Object?>? from) =>
      from == null ? const {} : {'stopId': from['id'], 'since': from['since']};

  TrayRow _stop(Map<String, Object?> timer) => TrayRow(
    text('stop'),
    action: _send('stop', timer, extra: {'since': timer['since']}),
  );

  TrayRow _stopAll(List<Map<String, Object?>> stoppable) => TrayRow(
    '${text('stopAll')} (${stoppable.length})',
    action: _send('stopAll', const {}),
  );

  TrayRow _stopWhenSlept(
    List<Map<String, Object?>> slept,
    DateTime at,
    DateTime now,
  ) => TrayRow(
    text('stopWhenComputerSlept').replaceAll('{time}', _clock(at, now)),
    action: TrayAction(TrayChoice.sendEach, 'stop', {
      'each': [
        for (final t in slept)
          {
            'id': t['id'],
            'companyId': companyId,
            'since': t['since'],
            'at': at.millisecondsSinceEpoch,
          },
      ],
    }),
  );

  TrayRow _keepAllTime() => TrayRow(
    text('keepAllTime'),
    action: const TrayAction(TrayChoice.keepAllTime),
  );

  TrayRow _newTask(Map<String, Object?>? from) => TrayRow(
    '${text('newTask')}…',
    action: TrayAction(TrayChoice.newTask, from == null ? '' : _title(from), {
      ..._stopping(from),
      'id': '',
      'companyId': companyId,
    }),
  );

  List<TrayRow> _quit() => [
    const TrayRow.separator(),
    TrayRow(
      // Quitting stops recording, and the menu says so.
      recording
          ? recordingText('quit')
          : text(timers.isEmpty ? 'quit' : 'quitKeepRunning'),
      action: const TrayAction(TrayChoice.quit),
    ),
  ];

  String _clock(DateTime at, DateTime now) {
    final local = at.toLocal();
    final time = formatTimeOfDay(local.hour, local.minute, military: military);
    // Past a day, a bare time no longer says which one.
    if (now.difference(at) < const Duration(hours: 24)) return time;
    try {
      return '${DateFormat.E(locale).format(local)} $time';
    } catch (_) {
      return time;
    }
  }
}
