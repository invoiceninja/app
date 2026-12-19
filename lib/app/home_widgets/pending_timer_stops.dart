import 'package:flutter/foundation.dart';

/// One Stop applied from outside the app before the timer panel existed (a
/// cold start, Android's `--timer-drain` launch), kept for the panel's Just
/// stopped (docs/mobile-timer-panel.md).
@immutable
class PendingTimerStop {
  const PendingTimerStop({
    required this.userId,
    required this.companyId,
    required this.taskId,
    required this.since,
    required this.stoppedAt,
  });

  /// The user it was applied for: only that user's panel lists it.
  final String userId;
  final String companyId;
  final String taskId;
  final DateTime since;
  final DateTime stoppedAt;
}

/// The stops waiting for the panel, in the order they were applied.
class PendingTimerStops {
  final List<PendingTimerStop> _stops = [];

  int get length => _stops.length;

  void add(PendingTimerStop stop) => _stops.add(stop);

  /// A sign-out: they were the outgoing user's.
  void clear() => _stops.clear();

  /// Hands over [userId]'s stops, oldest first, and forgets every one —
  /// another user's included, which no panel of theirs may list.
  List<PendingTimerStop> takeFor(String? userId) {
    final mine = [
      for (final s in _stops)
        if (userId != null && s.userId == userId) s,
    ];
    _stops.clear();
    return mine;
  }
}
