import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/domain/sync/mutation.dart';

/// An outbox row the server has confirmed — the moment `SyncRepository`
/// deletes it as delivered. Carried on `SyncRepository.landed` for the review
/// prompt, which counts finished work only once the server holds it, never
/// at enqueue time (docs/review-prompt.md).
@immutable
class LandedMutation {
  const LandedMutation({
    required this.entityType,
    required this.mutationKind,
    this.saveQueryKeys = const {},
    required this.rowCreatedAt,
    this.committedSettle = false,
    this.companyId = '',
    this.entityId = '',
    this.taskSession,
  });

  /// Built from an outbox row's columns. [payload] is decoded only for a
  /// `create` / `update`, the two kinds whose save query (`__save_query`) can
  /// carry an action — a "mark paid" or "mark sent" on the edit screen.
  factory LandedMutation.fromRow({
    required String entityType,
    required String mutationKind,
    required String payload,
    required int createdAtMs,
    bool committedSettle = false,
    String companyId = '',
    String entityId = '',
  }) {
    var keys = const <String>{};
    LandedTaskSession? session;
    if (mutationKind == MutationKind.create.wireName ||
        mutationKind == MutationKind.update.wireName) {
      try {
        final decoded = jsonDecode(payload);
        final query = decoded is Map ? decoded[kSaveQueryPayloadKey] : null;
        if (query is Map) keys = {for (final k in query.keys) '$k'};
        if (entityType == 'task' && decoded is Map) {
          session = LandedTaskSession.fromPayload(
            decoded,
            queuedAt: DateTime.fromMillisecondsSinceEpoch(
              createdAtMs,
              isUtc: true,
            ),
          );
        }
      } on FormatException {
        // An unreadable payload carries no save query.
      }
    }
    return LandedMutation(
      entityType: entityType,
      mutationKind: mutationKind,
      saveQueryKeys: keys,
      rowCreatedAt: DateTime.fromMillisecondsSinceEpoch(
        createdAtMs,
        isUtc: true,
      ),
      committedSettle: committedSettle,
      companyId: companyId,
      entityId: entityId,
      taskSession: session,
    );
  }

  /// The entity's wire name — `invoice`, `payment`, `recurring_invoice`.
  final String entityType;

  /// The [MutationKind.wireName] the row was queued under.
  final String mutationKind;

  /// The keys of the row's save query, if it had one.
  final Set<String> saveQueryKeys;

  /// When the row was queued. A payload collapsed into an older queued row
  /// keeps that row's time.
  final DateTime rowCreatedAt;

  /// The write reached the server but something after it failed (a
  /// client-too-old reply, a company switch mid-response) — still a success,
  /// but not a moment to ask anything in.
  final bool committedSettle;

  /// The company the row was queued under.
  final String companyId;

  /// The record the row was for — its real id by now: a `tmp_` id is
  /// rewritten in every queued row once its create lands
  /// (`OutboxDao.rewriteTempIdInPayloads`). What the after-emailing actions
  /// fetch the sent document by (docs/after-emailing.md).
  final String entityId;

  /// A task save's newest finished session, as the saved `time_log` holds
  /// it — null for any other row, and for a task left with a timer running.
  /// What tells a timer stop from any other task save (`classifyReviewWin`).
  final LandedTaskSession? taskSession;

  /// [mutationKind] as a [MutationKind]; null for a wire name this build
  /// doesn't know. Not `MutationKind.tryParse`, which answers only the core
  /// kinds (create, update, delete, …) and returns null for `email_entity`,
  /// `mark_paid` and every other action a win is made of.
  MutationKind? get kind {
    for (final k in MutationKind.values) {
      if (k.wireName == mutationKind) return k;
    }
    return null;
  }
}

/// The newest finished entry of a task save's `time_log`, and whose task it
/// is — read from the payload the server accepted, never from the device's
/// copy, which may have moved on since (docs/review-prompt.md § Wins).
@immutable
class LandedTaskSession {
  const LandedTaskSession({
    required this.start,
    required this.stop,
    this.assignedUserId = '',
    this.userId = '',
  });

  /// From a task's wire payload (`Task.toApiJson`) queued at [queuedAt].
  /// Null when the log still has an entry running — a save that leaves a
  /// timer running started or resumed it, or edited around it, and stopped
  /// nothing — or has no entry that had ended by [queuedAt]. Of those, the
  /// one that ended last; a booking still ahead is no session.
  static LandedTaskSession? fromPayload(
    Map<dynamic, dynamic> payload, {
    required DateTime queuedAt,
  }) {
    final raw = payload['time_log'];
    final log = TimeEntry.parseLog(raw is String ? raw : null);
    if (log.isEmpty || log.any((e) => e.isRunning)) return null;
    // The wire log holds whole seconds, so a stop stamped as the row was
    // queued may read up to a second later than the row's own time.
    final endedBy = queuedAt.add(const Duration(seconds: 1));
    TimeEntry? newest;
    for (final e in log) {
      final stop = e.stop;
      if (e.start == null || stop == null || stop.isAfter(endedBy)) continue;
      if (newest == null || stop.isAfter(newest.stop!)) newest = e;
    }
    if (newest == null) return null;
    String str(Object? v) => v is String ? v : '';
    return LandedTaskSession(
      start: newest.start!,
      stop: newest.stop!,
      assignedUserId: str(payload['assigned_user_id']),
      userId: str(payload['user_id']),
    );
  }

  final DateTime start;
  final DateTime stop;

  /// The task's assignee and creator, for "the user's own timer" — the same
  /// rule as the menu bar's `isOwnTimer`.
  final String assignedUserId;
  final String userId;

  Duration get length => stop.difference(start);

  /// Whether this is [user]'s own timer: assigned to them, or assigned to
  /// nobody and created by them (or not yet created on the server).
  bool isOwnedBy(String user) {
    if (user.isEmpty) return false;
    return assignedUserId.isEmpty
        ? userId == user || userId.isEmpty
        : assignedUserId == user;
  }
}
