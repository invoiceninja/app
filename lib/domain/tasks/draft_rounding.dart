import 'package:collection/collection.dart';

import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/domain/tasks/task_rounding.dart';
import 'package:admin/domain/tasks/timesheet_drafts.dart';

/// What of some drafts can go onto one task ([fitDrafts]).
class FittedDrafts {
  const FittedDrafts({
    required this.entries,
    required this.existing,
    required this.kept,
    required this.away,
    this.noRoom = const {},
    this.counted = Duration.zero,
  });

  /// The new entries, earliest first.
  final List<TimeEntry> entries;

  /// The task's own, as they stay.
  final List<TimeEntry> existing;

  /// Which drafts [entries] are, by their place in the list given.
  final Set<int> kept;

  /// Which the rounding would leave nothing of.
  final Set<int> away;

  /// Which, rounded, have no room between the task's other entries. The rest,
  /// in none of the three, are time the task holds already.
  final Set<int> noRoom;

  /// What of [kept] the entry before it is rounded up over: the task counts it.
  final Duration counted;
}

class _Piece {
  _Piece(this.start, this.stop, this.drafts);

  DateTime start;
  DateTime stop;
  final Set<int> drafts;

  TimeEntry get entry => TimeEntry(start: start, stop: stop);
}

/// [drafts], each its stretches of time, as they can go onto a task that holds
/// [existing] so that what the server stores is the time worked, rounded once,
/// and overlaps nothing: with [rounding] on it rounds each entry alone, after
/// it checked the log, and then refuses every later save of a task whose
/// entries overlap (docs/automatic-timesheets.md § Approving writes only what
/// the user saw).
///
/// An entry never covers time outside its drafts but a gap it is joined over,
/// or less than a step before it, and none of that in [busy]: time that is
/// still to be reviewed, which would vanish from the drafts as logged. What
/// the server rounds it up over stays to be reviewed ([RoundedUp]); on the same
/// task, whose entries can't overlap, the next one starts after it.
FittedDrafts fitDrafts(
  List<List<TimeSpan>> drafts,
  List<TimeEntry> existing,
  TaskRounding rounding, {
  List<TimeSpan> busy = const [],
  RoundedUp rounded = const {},
  String taskId = '',
}) {
  bool overlaps(TimeSpan s, DateTime from, DateTime? to) =>
      s.end.isAfter(from) && (to == null || s.start.isBefore(to));

  // A draft over time the task holds, a booking and a running timer too, is
  // not fitted around it.
  final holds = [
    for (final e in existing)
      if (e.start case final start? when e.stop != start)
        (start, approvedStopOf(taskId, e, rounded)),
  ];
  final open = {
    for (final (i, spans) in drafts.indexed)
      if (!spans.any((s) => holds.any((h) => overlaps(s, h.$1, h.$2)))) i,
  };
  var pieces = [
    for (final i in open)
      for (final s in drafts[i])
        if (s.end.isAfter(s.start)) _Piece(s.start, s.end, {i}),
  ].sorted((a, b) => a.start.compareTo(b.start));

  // Rounded down to nothing, an entry still stands in the way inside a draft's
  // time. One that says nothing either can go, and at the very start of a draft
  // it does no harm, as long as that start stays: the server takes them in
  // that order.
  final stays = <TimeEntry>[];
  final harmless = <TimeEntry>{};
  for (final e in existing) {
    final start = e.start;
    final within = start == null || e.stop != start
        ? null
        : pieces.firstWhereOrNull(
            (p) => start.isAfter(p.start) && start.isBefore(p.stop),
          );
    if (within != null && e.description.trim().isEmpty) continue;
    stays.add(e);
    if (start != null &&
        e.stop == start &&
        pieces.any((p) => p.start.isAtSameMomentAs(start))) {
      harmless.add(e);
    }
    if (within != null) {
      open.removeAll(within.drafts);
      pieces = [
        for (final p in pieces)
          if (p.drafts.every(open.contains)) p,
      ];
    }
  }

  final entries = <TimeEntry>[];
  final kept = <int>{}, away = <int>{}, noRoom = <int>{};
  final counted = <(Set<int>, Duration)>[];
  if (!rounding.on) {
    for (final p in pieces) {
      entries.add(p.entry);
      kept.addAll(p.drafts);
    }
    return FittedDrafts(
      entries: entries,
      existing: stays,
      kept: kept,
      away: away,
    );
  }

  final step = Duration(seconds: rounding.seconds);
  final held = [
    for (final e in stays)
      if (e.start != null && !harmless.contains(e)) rounding.stored(e),
  ];
  bool free(DateTime from, DateTime to) =>
      !from.isBefore(to) ||
      !busy.any((b) => overlaps(b, from, to)) &&
          !held.any((h) => !h.start!.isBefore(from) && h.start!.isBefore(to));

  bool pinned(_Piece p) =>
      harmless.any((h) => h.start!.isAtSameMomentAs(p.start));

  // Pieces less than a step apart are one, as long as they add up to.
  final joined = <_Piece>[];
  // Where the last one's time really ended: joining moves its end back.
  DateTime? reached;
  for (final p in pieces) {
    final last = joined.lastOrNull;
    if (last != null &&
        !pinned(p) &&
        p.start.difference(reached!) < step &&
        free(reached, p.start)) {
      last
        ..stop = last.stop.add(p.stop.difference(p.start))
        ..drafts.addAll(p.drafts);
    } else {
      joined.add(p);
    }
    reached = p.stop;
  }

  for (final (i, p) in joined.indexed) {
    // Stored as nothing, now or on the next save, which rounds again.
    bool gone(_Piece p) {
      final e = rounding.stored(rounding.stored(p.entry));
      return !e.stop!.isAfter(e.start!);
    }

    if (gone(p)) {
      away.addAll(p.drafts);
      continue;
    }
    DateTime? before;
    var next = i + 1 < joined.length ? joined[i + 1].start : null;
    for (final h in [
      ...held,
      if (entries.isNotEmpty) rounding.stored(entries.last),
    ]) {
      if (h.start!.isBefore(p.start)) {
        if (h.stop case final stop? when before?.isBefore(stop) ?? true) {
          before = stop;
        }
      } else if (next?.isAfter(h.start!) ?? true) {
        next = h.start;
      }
    }
    // What the entry before it is rounded up over is that entry's.
    final from = p.start;
    if (before != null && before.isAfter(from)) p.start = before;
    if (p.start.isAfter(from)) {
      final to = p.start.isBefore(p.stop) ? p.start : p.stop;
      counted.add((p.drafts, to.difference(from)));
    }
    if (!p.stop.isAfter(p.start) || gone(p)) continue;
    final stored = rounding.stored(p.entry).stop!;
    if (next != null && stored.isAfter(next)) {
      // Less than a step earlier where nothing is, else the steps that fit.
      final by = stored.difference(next);
      final earlier = p.start.subtract(by);
      final a = earlier.toLocal(), b = p.start.toLocal();
      if (by < step &&
          !pinned(p) &&
          a.day == b.day &&
          !(before?.isAfter(earlier) ?? false) &&
          free(earlier, p.start)) {
        p
          ..stop = p.stop.subtract(by)
          ..start = earlier;
      } else {
        final steps = next.difference(p.start).inSeconds ~/ rounding.seconds;
        if (steps < 1) {
          noRoom.addAll(p.drafts);
          continue;
        }
        p.stop = p.start.add(step * steps);
      }
    }
    entries.add(p.entry);
    kept.addAll(p.drafts);
  }
  return FittedDrafts(
    entries: entries,
    existing: stays,
    kept: kept,
    counted: counted
        .where((c) => c.$1.any(kept.contains))
        .fold(Duration.zero, (sum, c) => sum + c.$2),
    // A draft some of which is stored is approved: the rounding takes the
    // rest, as it would of a timer.
    away: away.difference(kept),
    noRoom: noRoom.difference(kept).difference(away),
  );
}
