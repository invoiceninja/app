/// A request a home-screen widget, a Live Activity, the timer notification or
/// a Control queues for the app — see `docs/home-screen-widgets.md` § The
/// only write is a queued command, and `docs/timer-everywhere.md` for the
/// timer's commands.
///
/// Written by the native side's own code (an App Intent in the extension, a
/// non-exported receiver or service on Android) into storage only the app can
/// reach — never a URL, which any app or web page can fire. The app applies it
/// the next time it runs, through the outbox.
library;

/// The command kinds the app understands.
enum WidgetCommandKind {
  /// Stop a running timer at the time of the tap.
  stop('stop'),

  /// Start a task's timer. Queued by a tap that also opens the app, which
  /// opens the task and starts it there — a start can need a booking question
  /// only the app can ask.
  start('start'),

  /// Start a task's timer in place, from outside the app, at the time of the
  /// tap: only a task the snapshot offered as a quick start
  /// (`TimerSurfaceTask.quickStartUntil`), and planned again by the app when
  /// it applies it.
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
  keepGoing('keepGoing');

  const WidgetCommandKind(this.wire);
  final String wire;
}

/// Commands older than this are dropped rather than applied: a stop from a
/// month ago would rewrite a month of someone's time log.
const Duration kWidgetCommandMaxAge = Duration(days: 7);

/// A start is applied as the app opens, seconds after the tap. One that waited
/// longer (the app never came up, the user cancelled a company switch) is
/// dropped: starting a timer an hour after the tap would bill an hour nobody
/// worked.
const Duration kWidgetStartMaxAge = Duration(minutes: 10);

/// One timer a [WidgetCommandKind.stopAll] names, as the native side showed
/// it.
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
  });

  /// Unique per tap; the file is named after it, and the app applies each id
  /// once.
  final String id;
  final WidgetCommandKind kind;
  final String userId;

  /// Empty only for a [WidgetCommandKind.stopAll], whose [timers] name theirs.
  final String companyId;
  final String taskId;

  /// The running entry's start as the native side showed it — the stop is
  /// dropped if the task has been stopped or restarted elsewhere since. Set
  /// for a stop, an Undo Stop and a Keep going; a start has none.
  final DateTime? runningSince;

  /// An Undo Stop's: when the session was stopped.
  final DateTime? stoppedAt;

  /// A Stop all's timers.
  final List<WidgetCommandTimer> timers;

  /// When the user tapped — the time a timer stops or starts at.
  final DateTime at;

  /// Parses one queued command, or null for anything it can't trust: a
  /// different schema, an unknown kind, a missing field. Native code writes
  /// these, so nothing here may throw.
  static WidgetCommand? tryParse(Object? raw) {
    if (raw is! Map) return null;
    if (raw['v'] != 1) return null;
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

    final id = str(raw, 'id');
    final userId = str(raw, 'userId');
    final companyId = str(raw, 'companyId');
    final taskId = str(raw, 'taskId');
    final runningSince = millis(raw, 'runningSince');
    final stoppedAt = millis(raw, 'stoppedAt');
    final at = millis(raw, 'at');
    if (kind == null || id == null || userId == null || at == null) {
      return null;
    }

    final timers = <WidgetCommandTimer>[];
    if (kind == WidgetCommandKind.stopAll) {
      final list = raw['timers'];
      if (list is! List) return null;
      for (final t in list) {
        if (t is! Map) return null;
        final c = str(t, 'companyId');
        final task = str(t, 'taskId');
        final since = millis(t, 'runningSince');
        if (c == null || task == null || since == null) return null;
        timers.add(
          WidgetCommandTimer(companyId: c, taskId: task, runningSince: since),
        );
      }
      if (timers.isEmpty) return null;
    } else if (companyId == null || taskId == null) {
      return null;
    }
    final needsSince = switch (kind) {
      WidgetCommandKind.stop ||
      WidgetCommandKind.undoStop ||
      WidgetCommandKind.keepGoing => true,
      _ => false,
    };
    if (needsSince && runningSince == null) return null;
    if (kind == WidgetCommandKind.undoStop && stoppedAt == null) return null;
    return WidgetCommand(
      id: id,
      kind: kind,
      userId: userId,
      companyId: companyId ?? '',
      taskId: taskId ?? '',
      runningSince: runningSince,
      stoppedAt: stoppedAt,
      timers: timers,
      at: at,
    );
  }

  Map<String, Object?> toJson() => {
    'v': 1,
    'id': id,
    'kind': kind.wire,
    'userId': userId,
    if (companyId.isNotEmpty) 'companyId': companyId,
    if (taskId.isNotEmpty) 'taskId': taskId,
    if (runningSince != null)
      'runningSince': runningSince!.millisecondsSinceEpoch,
    if (stoppedAt != null) 'stoppedAt': stoppedAt!.millisecondsSinceEpoch,
    if (timers.isNotEmpty) 'timers': [for (final t in timers) t.toJson()],
    'at': at.millisecondsSinceEpoch,
  };
}
