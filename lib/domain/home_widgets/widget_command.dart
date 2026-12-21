/// A request a home-screen widget, a Live Activity, the timer notification,
/// a Control or a watch queues for the app — see `docs/home-screen-widgets.md`
/// § The only write is a queued command, `docs/timer-everywhere.md` for the
/// timer's commands and `docs/watch-apps.md` for the watch's.
///
/// Written by the native side's own code (an App Intent in the extension, a
/// non-exported receiver or service on Android, the watch relay) into storage
/// only the app can reach — never a URL, which any app or web page can fire.
/// The app applies it the next time it runs, through the outbox.
library;

/// The command kinds the app understands.
enum WidgetCommandKind {
  /// Stop a running timer at the time of the tap, or at [WidgetCommand.stopAt]
  /// (a watch's "Stopped at…").
  stop('stop'),

  /// Start a task's timer. Queued by a tap that also opens the app, which
  /// opens the task and starts it there — a start can need a booking question
  /// only the app can ask.
  start('start'),

  /// Start a task's timer in place, from outside the app, at the time of the
  /// tap: only a task the snapshot offered as a quick start
  /// (`TimerSurfaceTask.quickStartUntil`, or for a watch `wristUntil` or one
  /// of its `answers`), and planned again by the app when it applies it.
  quickStart('quickStart'),

  /// Stop every timer in [WidgetCommand.timers] at the time of the tap — the
  /// Control pressed while timers run (decision D8), each guarded like a
  /// [stop].
  stopAll('stopAll'),

  /// Undo a Stop: reopen the session that was stopped, so the time since is
  /// billed. Within `kTimerUndoWindow` of the stop.
  undoStop('undoStop'),

  /// "Still on it?" answered Keep going: the question moves on by the
  /// threshold, from the tap. Writes nothing to the server.
  keepGoing('keepGoing'),

  /// A watch's Switch: start [WidgetCommand.taskId] (as a [quickStart]) at
  /// [WidgetCommand.switchAt] or the tap, then stop [WidgetCommand.from] at
  /// the same moment, only if the start ran. A refused switch writes nothing.
  switchTo('switch'),

  /// A watch's Cancel (or the first half of Wrong task?): take back the start
  /// that began [WidgetCommand.runningSince], only while it is still the
  /// task's last entry and running. A claimed booking is put back.
  cancelStart('cancelStart'),

  /// Several of the above, applied in order as one tap: Wrong task?
  /// (`cancelStart` + `quickStart` at the original tap), Change end time
  /// (`undoStop` + `stop` with `stopAt`), Undo Stop both.
  batch('batch'),

  /// Never on the wire: a watch command the app could not read
  /// ([WidgetCommand.unreadableFrom]), kept only to answer the watch.
  unreadable('');

  const WidgetCommandKind(this.wire);
  final String wire;
}

/// Who made a command: `source: "watch"` on every watch command, so the phone
/// posts no notice of its own for its outcome — the watch does (decision
/// D11, one owner per notification).
const String kWidgetCommandSourceWatch = 'watch';

/// A quick start or Stop all from Siri or the Shortcuts app (`siri`) or the
/// Task Timer Control (`control`) on the iPhone. Nothing applies one until
/// the app next runs, so its start is kept as long as a stop
/// ([kWidgetCommandMaxAge]) and applied at its tap, never dropped after
/// [kQuickStartMaxValidity]: the native side showed it running from the tap
/// (docs/timer-everywhere.md § Siri and the Task Timer Control).
const String kWidgetCommandSourceSiri = 'siri';
const String kWidgetCommandSourceControl = 'control';

/// A start from a pinned timer's Android launcher shortcut (PinShortcuts.kt).
/// It may have been tapped signed out or under App Lock, where the shortcut
/// could not check its pin, so it starts only while the pin is still that
/// company's pin for that task, and says so in a toast with Undo
/// (docs/pinned-timers.md).
const String kWidgetCommandSourceShortcut = 'shortcut';

/// A quick start (Resume) or a stop from Android's Quick Settings tile
/// "Task timer" (TimerQuickSettingsTile.kt). Its start is kept as long as the
/// watch's ([kWristQuickStartMaxValidity]): the snapshot it read offered it
/// past midnight, and the tile showed it running from the tap. Its results
/// go back in a drain's reply, so the notification and the tile show where
/// the session really began (docs/timer-everywhere.md § The Quick Settings
/// tile).
const String kWidgetCommandSourceTile = 'tile';

/// Commands older than this are dropped rather than applied: a stop from a
/// month ago would rewrite a month of someone's time log.
const Duration kWidgetCommandMaxAge = Duration(days: 7);

/// A start is applied as the app opens, seconds after the tap. One that waited
/// longer (the app never came up, the user cancelled a company switch) is
/// dropped: starting a timer an hour after the tap would bill an hour nobody
/// worked.
const Duration kWidgetStartMaxAge = Duration(minutes: 10);

/// The most commands a [WidgetCommandKind.batch] may hold.
const int kWidgetCommandBatchMax = 6;

/// One timer a [WidgetCommandKind.stopAll] names, or a switch's `from`, as
/// the native side showed it.
class WidgetCommandTimer {
  const WidgetCommandTimer({
    required this.companyId,
    required this.taskId,
    required this.runningSince,
  });

  final String companyId;
  final String taskId;
  final DateTime runningSince;

  Map<String, Object?> toJson() => {
    'companyId': companyId,
    'taskId': taskId,
    'runningSince': runningSince.millisecondsSinceEpoch,
  };
}

class WidgetCommand {
  const WidgetCommand({
    required this.id,
    required this.kind,
    required this.userId,
    this.companyId = '',
    this.taskId = '',
    this.runningSince,
    this.stoppedAt,
    this.timers = const [],
    required this.at,
    this.source = '',
    this.stopAt,
    this.switchAt,
    this.answer,
    this.bookedStart,
    this.bookedEnd,
    this.from,
    this.commands = const [],
    this.sentKind = '',
    this.pin = '',
  });

  /// An [WidgetCommandKind.unreadable] command's `kind` as sent.
  final String sentKind;

  /// Unique per tap; the file is named after it, and the app applies each id
  /// once.
  final String id;
  final WidgetCommandKind kind;
  final String userId;

  /// Empty only for a [WidgetCommandKind.stopAll] and a batch. For a switch,
  /// the task it starts (the wire's `to`).
  final String companyId;
  final String taskId;

  /// The running entry's start as the native side showed it — the stop is
  /// dropped if the task has been stopped or restarted elsewhere since. Set
  /// for a stop, an Undo Stop, a Keep going and a cancelStart; a start has
  /// none.
  final DateTime? runningSince;

  /// An Undo Stop's: when the session was stopped (the Stop's tap).
  final DateTime? stoppedAt;

  /// A Stop all's timers.
  final List<WidgetCommandTimer> timers;

  /// When the user tapped — the time a timer stops or starts at.
  final DateTime at;

  /// [kWidgetCommandSourceWatch] for a watch's, else empty.
  final String source;

  /// A stop's (or Stop all's) chosen end, no later than [at]: "Stopped at…".
  final DateTime? stopAt;

  /// A switch's chosen moment, no later than [at]: "Switched at…".
  final DateTime? switchAt;

  /// A booked start's answer (`booking` or `now`, `TaskClaimFrom.name`), with
  /// the [bookedStart] of the booking it was offered for. A quickStart or a
  /// switch only.
  final String? answer;

  /// The booking a start answered ([answer]) or a cancelStart puts back.
  final DateTime? bookedStart;

  /// A cancelStart's booking end, to put the booking back.
  final DateTime? bookedEnd;

  /// A switch's timer to stop.
  final WidgetCommandTimer? from;

  /// A batch's commands, in the order they apply.
  final List<WidgetCommand> commands;

  /// A start's pinned timer (`TimerSurfacePin.pin`), or empty: the app starts
  /// the task with that pin's description and Billable, read from its own pin
  /// store. A pin it no longer holds, or one for another task, starts the
  /// task plainly. A start or a quickStart only.
  final String pin;

  bool get fromWatch => source == kWidgetCommandSourceWatch;

  /// From a pinned timer's launcher shortcut.
  bool get fromShortcut => source == kWidgetCommandSourceShortcut;

  /// From Android's Quick Settings tile.
  bool get fromTile => source == kWidgetCommandSourceTile;

  /// From Siri, the Shortcuts app or the Task Timer Control.
  bool get fromIntent =>
      source == kWidgetCommandSourceSiri ||
      source == kWidgetCommandSourceControl;

  /// When a start this command makes begins: a switch's [switchAt], else the
  /// tap.
  DateTime get startsAt => switchAt ?? at;

  /// Parses one queued command, or null for anything it can't trust: a
  /// different schema, an unknown kind, a missing field. Native code writes
  /// these, so nothing here may throw.
  static WidgetCommand? tryParse(Object? raw) => _parse(raw, nested: false);

  /// What a queued file holds: [tryParse], else, for a watch's,
  /// [unreadableFrom] so it is still answered.
  static WidgetCommand? read(Object? raw, String fileId) =>
      tryParse(raw) ?? unreadableFrom(raw, fileId);

  /// A watch's command [tryParse] couldn't read, as far as it can be read: a
  /// [WidgetCommandKind.unreadable] carrying its id (or the file's), user and
  /// tap, so the app can answer it `refused` instead of leaving the watch
  /// waiting. Null for anything that isn't a watch's (`source: "watch"`, set
  /// by the relay).
  static WidgetCommand? unreadableFrom(Object? raw, String fileId) {
    if (raw is! Map || raw['source'] != kWidgetCommandSourceWatch) return null;
    final user = raw['userId'];
    if (user is! String || user.isEmpty) return null;
    final rawId = raw['id'];
    final id = rawId is String && rawId.isNotEmpty
        ? rawId
        : fileId.replaceAll(RegExp(r'\.json$'), '');
    final at = raw['at'];
    final kind = raw['kind'];
    return WidgetCommand(
      id: id,
      kind: WidgetCommandKind.unreadable,
      userId: user,
      at: at is num && at.isFinite && at > 0 && at < 8640000000000000
          ? DateTime.fromMillisecondsSinceEpoch(at.toInt(), isUtc: true)
          : DateTime.now().toUtc(),
      source: kWidgetCommandSourceWatch,
      sentKind: kind is String ? kind : '',
    );
  }

  static WidgetCommand? _parse(
    Object? raw, {
    required bool nested,
    String? userId,
    String? source,
  }) {
    if (raw is! Map) return null;
    if (!nested && raw['v'] != 1) return null;
    final kind = WidgetCommandKind.values
        .where((k) => k.wire == raw['kind'])
        .firstOrNull;
    String? str(Map<Object?, Object?> m, String key) {
      final v = m[key];
      return v is String && v.isNotEmpty ? v : null;
    }

    DateTime? millis(Map<Object?, Object?> m, String key) {
      final v = m[key];
      // `toInt` throws on NaN or infinity, and `DateTime` past ±8.64e15 ms:
      // one such file would stop every command after it.
      if (v is! num || !v.isFinite || v.abs() > 8640000000000000) return null;
      return DateTime.fromMillisecondsSinceEpoch(v.toInt(), isUtc: true);
    }

    WidgetCommandTimer? timer(Object? t) {
      if (t is! Map) return null;
      final c = str(t, 'companyId');
      final task = str(t, 'taskId');
      final since = millis(t, 'runningSince');
      if (c == null || task == null || since == null) return null;
      return WidgetCommandTimer(
        companyId: c,
        taskId: task,
        runningSince: since,
      );
    }

    final id = str(raw, 'id');
    // A batch's commands are the batch's user's, from the batch's source.
    final user = userId ?? str(raw, 'userId');
    final rawSource = raw['source'];
    final from = source ?? (rawSource is String ? rawSource : '');
    final at = millis(raw, 'at');
    if (kind == null || id == null || user == null || at == null) return null;
    if (kind == WidgetCommandKind.unreadable) return null;
    if (nested && kind == WidgetCommandKind.batch) return null;
    // The widgets' open-the-app start needs the app on screen; a watch has
    // its own starts, worked out in advance.
    if (from == kWidgetCommandSourceWatch && kind == WidgetCommandKind.start) {
      return null;
    }

    // A switch names the task it starts in `to`; every other kind at the top.
    final target = kind == WidgetCommandKind.switchTo ? raw['to'] : raw;
    if (target is! Map) return null;
    final companyId = str(target, 'companyId');
    final taskId = str(target, 'taskId');
    final answer = str(target, 'answer');
    final bookedStart = millis(target, 'bookedStart');
    final bookedEnd = millis(raw, 'bookedEnd');
    final runningSince = millis(raw, 'runningSince');
    final stoppedAt = millis(raw, 'stoppedAt');
    final stopAt = millis(raw, 'stopAt');
    final switchAt = millis(raw, 'switchAt');
    final pin = switch (kind) {
      WidgetCommandKind.start ||
      WidgetCommandKind.quickStart => str(raw, 'pin'),
      _ => null,
    };

    final timers = <WidgetCommandTimer>[];
    final commands = <WidgetCommand>[];
    WidgetCommandTimer? fromTimer;
    switch (kind) {
      case WidgetCommandKind.stopAll:
        final list = raw['timers'];
        if (list is! List) return null;
        for (final t in list) {
          final parsed = timer(t);
          if (parsed == null) return null;
          timers.add(parsed);
        }
        if (timers.isEmpty) return null;
      case WidgetCommandKind.batch:
        final list = raw['commands'];
        if (list is! List ||
            list.isEmpty ||
            list.length > kWidgetCommandBatchMax) {
          return null;
        }
        for (final c in list) {
          final parsed = _parse(c, nested: true, userId: user, source: from);
          if (parsed == null) return null;
          commands.add(parsed);
        }
      case WidgetCommandKind.switchTo:
        fromTimer = timer(raw['from']);
        if (fromTimer == null) return null;
        if (companyId == null || taskId == null) return null;
      case _:
        if (companyId == null || taskId == null) return null;
    }
    final needsSince = switch (kind) {
      WidgetCommandKind.stop ||
      WidgetCommandKind.undoStop ||
      WidgetCommandKind.keepGoing ||
      WidgetCommandKind.cancelStart => true,
      _ => false,
    };
    if (needsSince && runningSince == null) return null;
    if (kind == WidgetCommandKind.undoStop && stoppedAt == null) return null;
    // "Stopped at…" and "Switched at…" look back, never ahead of the tap: one
    // ahead (a watch clock ahead of the phone, whose relay clamped the tap
    // to the phone's now) is the tap, never dropped.
    DateTime? notAfterTap(DateTime? t) => t != null && t.isAfter(at) ? at : t;
    // An answer names the booking it was offered for, and is one of two.
    if (answer != null &&
        (answer != 'booking' && answer != 'now' || bookedStart == null)) {
      return null;
    }
    return WidgetCommand(
      id: id,
      kind: kind,
      userId: user,
      companyId: companyId ?? '',
      taskId: taskId ?? '',
      runningSince: runningSince,
      stoppedAt: stoppedAt,
      timers: timers,
      at: at,
      source: from,
      stopAt: notAfterTap(stopAt),
      switchAt: kind == WidgetCommandKind.switchTo
          ? notAfterTap(switchAt)
          : null,
      answer: answer,
      bookedStart: bookedStart,
      bookedEnd: bookedEnd,
      from: fromTimer,
      commands: commands,
      pin: pin ?? '',
    );
  }

  Map<String, Object?> toJson() => {
    'v': 1,
    'id': id,
    'kind': kind.wire,
    'userId': userId,
    if (source.isNotEmpty) 'source': source,
    if (kind == WidgetCommandKind.switchTo) ...{
      'from': from?.toJson(),
      'to': {
        'companyId': companyId,
        'taskId': taskId,
        if (answer != null) 'answer': answer,
        if (bookedStart != null)
          'bookedStart': bookedStart!.millisecondsSinceEpoch,
      },
      if (switchAt != null) 'switchAt': switchAt!.millisecondsSinceEpoch,
    } else ...{
      if (companyId.isNotEmpty) 'companyId': companyId,
      if (taskId.isNotEmpty) 'taskId': taskId,
      if (answer != null) 'answer': answer,
      if (bookedStart != null)
        'bookedStart': bookedStart!.millisecondsSinceEpoch,
      if (pin.isNotEmpty) 'pin': pin,
    },
    if (runningSince != null)
      'runningSince': runningSince!.millisecondsSinceEpoch,
    if (stoppedAt != null) 'stoppedAt': stoppedAt!.millisecondsSinceEpoch,
    if (stopAt != null) 'stopAt': stopAt!.millisecondsSinceEpoch,
    if (bookedEnd != null) 'bookedEnd': bookedEnd!.millisecondsSinceEpoch,
    if (timers.isNotEmpty) 'timers': [for (final t in timers) t.toJson()],
    if (commands.isNotEmpty)
      'commands': [
        for (final c in commands)
          {
            for (final e in c.toJson().entries)
              if (e.key != 'v' && e.key != 'userId' && e.key != 'source')
                e.key: e.value,
          },
      ],
    'at': at.millisecondsSinceEpoch,
  };
}
