/// What the phone tells a watch app, and what it keeps to check the watch's
/// commands — see `docs/watch-apps.md`.
///
/// A leaf like `timer_surface.dart`: no Flutter, no Drift. The watch reads a
/// projection of the widget snapshot (the `timer` block plus the user, the
/// companies' names and the words), relayed verbatim by the phone app's native
/// code (`WatchRelay` on iOS, the Wear relay on Android). No token, no money,
/// no figures.
///
/// **Bump [kWatchContractVersion] only for a change an older watch would
/// misread.** Adding a field is not one. A watch that meets a newer version
/// than it knows says "Update Invoice Ninja on your phone" and sends nothing.
library;

import 'dart:convert';

import 'package:admin/domain/home_widgets/timer_surface.dart';
import 'package:admin/domain/home_widgets/widget_command.dart';
import 'package:admin/domain/home_widgets/widget_snapshot.dart';
import 'package:logging/logging.dart';

const int kWatchContractVersion = 1;

/// The largest projection the phone sends. WatchConnectivity's application
/// context and a Wear `DataItem` both hold more (about 65 KB and 100 KB), and
/// a relay refuses anything above its own limit; the fixture is about 4 KB.
const int kWatchStateMaxBytes = 48 * 1024;

/// How long a command's result is relayed back to the watch.
const Duration kWatchResultKeep = Duration(hours: 24);

/// The most results relayed.
const int kWatchResultsKept = 30;

/// How long an offer (a start the phone sent for the wrist) is kept after its
/// `wristUntil` to check a start tapped before then that reached the phone
/// later (the phone in the van all day).
const Duration kWatchOfferKeep = Duration(hours: 36);

/// The most offers kept.
const int kWatchOffersKept = 200;

/// The words a watch draws from the phone, in the app's language: the Lock
/// Screen's timer words plus the watch's own. Text a watch shows before any
/// projection exists (its first run, "Install on your phone") lives in the
/// watch app's own string catalog.
const List<String> kWatchStringKeys = [
  'task',
  'today',
  'stop',
  'stop_all',
  'resume',
  'undo',
  'syncing',
  'timer_running',
  'timer_running_count',
  'timer_since',
  'timer_since_yesterday',
  'timer_task_of_estimate',
  'timer_started',
  'timer_stopped_at',
  'timer_undo_stop',
  'timer_syncs_when_online',
  'timer_stop_not_applied',
  'timer_stopped_elsewhere',
  'timer_still_on_it',
  'timer_keep_going',
  'timer_stop_now',
  'timer_stopped_earlier',
  'timer_switch',
  'booked_from_to',
  'start_from_booking',
  'start_from_now',
  'watch_not_recorded',
  'watch_not_recorded_changed',
  'watch_not_recorded_expired',
  'watch_not_recorded_not_allowed',
  'watch_not_recorded_booking',
  'watch_not_recorded_missing',
  'watch_not_recorded_unreadable',
];

/// What became of a watch command on the phone.
enum WatchOutcome {
  /// Written through the outbox (`saved` says whether the server has it).
  applied,

  /// Nothing written: the watch posts "Not recorded" with the span (D5).
  refused,

  /// Kept on the phone for another company to be the active one.
  waiting,

  /// Nothing to do, nothing to say: stopped already, a second tap.
  skipped,
}

/// Why a watch command was refused — the reason's string key is
/// `watch_not_recorded_<wire>`.
enum WatchRefusal {
  /// The task changed on another device since the tap.
  changed('changed'),

  /// It reached the phone too late (a quick start older than the wrist's
  /// 36 hours, anything older than seven days).
  expired('expired'),

  /// The user may not change the task, or it is invoiced or deleted.
  notAllowed('not_allowed'),

  /// The booking changed, or the start the phone offered is no longer the
  /// plan.
  booking('booking'),

  /// The task isn't on the phone (deleted, or another user's).
  missing('missing'),

  /// The relay took it but the app couldn't read it (a field missing or
  /// mistyped): a watch that doesn't follow this contract. Keyed by the
  /// command's (or batch's) own id.
  unreadable('unreadable');

  const WatchRefusal(this.wire);
  final String wire;

  static WatchRefusal? fromWire(Object? value) {
    for (final r in values) {
      if (r.wire == value) return r;
    }
    return null;
  }
}

/// One watch command's result, relayed back in the projection's `results`
/// (and an Android drain's reply) so the watch can say where its time is.
class WatchCommandResult {
  const WatchCommandResult({
    required this.id,
    required this.kind,
    required this.outcome,
    required this.at,
    this.reason,
    this.companyId = '',
    this.taskId = '',
    this.from,
    this.to,
    this.runningSince,
    this.handledAt,
    this.priorStop,
  });

  /// The command's id (a batch's member's, for one in a batch).
  final String id;

  /// The command's wire kind.
  final String kind;
  final WatchOutcome outcome;
  final WatchRefusal? reason;

  /// The tap.
  final DateTime at;
  final String companyId;
  final String taskId;

  /// The span a refused start or stop leaves unrecorded: from its start;
  /// [to] when the phone knows the end (a refused stop), else the watch ends
  /// it at its own stop or now.
  final DateTime? from;
  final DateTime? to;

  /// For an applied start, the running entry's start as the phone wrote it,
  /// which a resume of a rounded entry moves earlier than the tap
  /// (docs/task-scheduling.md § A Start inside the rounding tail): the watch
  /// carries it in later commands about that timer.
  final DateTime? runningSince;

  /// When the phone handled it; results go [kWatchResultKeep] after.
  final DateTime? handledAt;

  /// An applied start that resumed a rounded entry: that entry's stop before
  /// the resume, which a Cancel puts back. The phone's own; a watch may
  /// ignore it.
  final DateTime? priorStop;

  Map<String, Object?> toJson({bool? saved}) => {
    'id': id,
    'kind': kind,
    'outcome': outcome.name,
    if (reason != null) 'reason': reason!.wire,
    'at': at.millisecondsSinceEpoch,
    if (companyId.isNotEmpty) 'companyId': companyId,
    if (taskId.isNotEmpty) 'taskId': taskId,
    if (from != null) 'from': from!.millisecondsSinceEpoch,
    if (to != null) 'to': to!.millisecondsSinceEpoch,
    if (runningSince != null)
      'runningSince': runningSince!.millisecondsSinceEpoch,
    if (handledAt != null) 'handledAt': handledAt!.millisecondsSinceEpoch,
    if (priorStop != null) 'priorStop': priorStop!.millisecondsSinceEpoch,
    if (saved != null) 'saved': saved,
  };

  static WatchCommandResult? fromJson(Object? raw) {
    if (raw is! Map) return null;
    DateTime? ms(String key) {
      final v = raw[key];
      if (v is! num || !v.isFinite || v.abs() > 8640000000000000) return null;
      return DateTime.fromMillisecondsSinceEpoch(v.toInt(), isUtc: true);
    }

    final id = raw['id'];
    final kind = raw['kind'];
    final outcome = WatchOutcome.values
        .where((o) => o.name == raw['outcome'])
        .firstOrNull;
    final at = ms('at');
    if (id is! String || kind is! String || outcome == null || at == null) {
      return null;
    }
    final company = raw['companyId'];
    final task = raw['taskId'];
    return WatchCommandResult(
      id: id,
      kind: kind,
      outcome: outcome,
      reason: WatchRefusal.fromWire(raw['reason']),
      at: at,
      companyId: company is String ? company : '',
      taskId: task is String ? task : '',
      from: ms('from'),
      to: ms('to'),
      runningSince: ms('runningSince'),
      handledAt: ms('handledAt'),
      priorStop: ms('priorStop'),
    );
  }
}

/// The stored results (`DevicePrefKeys.timerWatchResults`); anything it can't
/// read is left out.
List<WatchCommandResult> parseWatchResults(String stored) {
  if (stored.isEmpty) return const [];
  try {
    final raw = jsonDecode(stored);
    if (raw is! List) return const [];
    return [
      for (final r in raw)
        if (WatchCommandResult.fromJson(r) case final result?) result,
    ];
  } on FormatException {
    return const [];
  }
}

/// [stored] with [added] recorded — a later result for the same id replaces
/// the earlier one — keeping the newest [kWatchResultsKept] handled within
/// [kWatchResultKeep] of [now].
String recordWatchResults(
  List<WatchCommandResult> stored,
  Iterable<WatchCommandResult> added,
  DateTime now,
) {
  final byId = <String, WatchCommandResult>{
    for (final r in stored) r.id: r,
    for (final r in added) r.id: r,
  };
  final kept =
      byId.values
          .where((r) => now.difference(r.handledAt ?? r.at) <= kWatchResultKeep)
          .toList()
        ..sort((a, b) => (b.handledAt ?? b.at).compareTo(a.handledAt ?? a.at));
  return jsonEncode([for (final r in kept.take(kWatchResultsKept)) r.toJson()]);
}

/// A start the phone offered the wrist: a plain quick start (`answer` empty)
/// or one answer to a booking, valid for a tap before [until].
class WatchOffer {
  const WatchOffer({
    required this.companyId,
    required this.taskId,
    required this.until,
    this.answer = '',
    this.bookedStart,
  });

  final String companyId;
  final String taskId;
  final String answer;
  final DateTime? bookedStart;
  final DateTime until;

  String get key => watchOfferKey(companyId, taskId, answer, bookedStart);

  Map<String, Object?> toJson() => {
    'companyId': companyId,
    'taskId': taskId,
    if (answer.isNotEmpty) 'answer': answer,
    if (bookedStart != null) 'bookedStart': bookedStart!.millisecondsSinceEpoch,
    'until': until.millisecondsSinceEpoch,
  };
}

/// One offer's key. To the second: the wire log holds whole seconds.
String watchOfferKey(
  String companyId,
  String taskId,
  String answer,
  DateTime? bookedStart,
) =>
    '$companyId|$taskId|$answer|'
    '${bookedStart == null ? '' : bookedStart.millisecondsSinceEpoch ~/ 1000}';

/// The stored offers (`DevicePrefKeys.timerWatchOffers`), by key.
Map<String, WatchOffer> parseWatchOffers(String stored) {
  if (stored.isEmpty) return const {};
  try {
    final raw = jsonDecode(stored);
    if (raw is! List) return const {};
    final out = <String, WatchOffer>{};
    for (final o in raw) {
      if (o is! Map) continue;
      final c = o['companyId'];
      final t = o['taskId'];
      final until = o['until'];
      final booked = o['bookedStart'];
      final answer = o['answer'];
      if (c is! String || t is! String || until is! int) continue;
      final offer = WatchOffer(
        companyId: c,
        taskId: t,
        answer: answer is String ? answer : '',
        bookedStart: booked is int
            ? DateTime.fromMillisecondsSinceEpoch(booked, isUtc: true)
            : null,
        until: DateTime.fromMillisecondsSinceEpoch(until, isUtc: true),
      );
      out[offer.key] = offer;
    }
    return out;
  } on FormatException {
    return const {};
  }
}

/// The offers in [block]'s `recent` (a plain start's `wristUntil`, each
/// booked answer) and its `pins` (a plain start's `wristUntil`: a pin is
/// started by a plain `quickStart` naming it).
List<WatchOffer> watchOffersIn(TimerSurface block) => [
  for (final r in block.recent) ...[
    if (r.wristUntil case final until?)
      WatchOffer(companyId: r.companyId, taskId: r.taskId, until: until),
    for (final a in r.answers)
      WatchOffer(
        companyId: r.companyId,
        taskId: r.taskId,
        answer: a.answer,
        bookedStart: r.booking?.start,
        until: a.wristUntil,
      ),
  ],
  for (final p in block.pins)
    if (p.wristUntil case final until?)
      WatchOffer(companyId: p.companyId, taskId: p.taskId, until: until),
];

/// [stored] with [block]'s offers added — the later `until` winning — and
/// those past [kWatchOfferKeep] dropped, the newest [kWatchOffersKept] kept.
/// Every offer ever sent is kept that long, not only the last snapshot's: a
/// start tapped on an older one may reach the phone after newer ones went.
String recordWatchOffers(
  Map<String, WatchOffer> stored,
  TimerSurface block,
  DateTime now,
) {
  final all = {...stored};
  for (final o in watchOffersIn(block)) {
    final had = all[o.key];
    if (had == null || o.until.isAfter(had.until)) all[o.key] = o;
  }
  final kept =
      all.values
          .where((o) => now.difference(o.until) <= kWatchOfferKeep)
          .toList()
        ..sort((a, b) => b.until.compareTo(a.until));
  return jsonEncode([for (final o in kept.take(kWatchOffersKept)) o.toJson()]);
}

/// Whether the phone offered the start [command] makes (a watch's
/// quickStart, or a switch's `to`) for a tap at its time: a plain start
/// before that task's `wristUntil`, or the answer it names, for the booking
/// it names, before that answer's `wristUntil`. Null when it did; else why
/// not — the relay's check against what it sent (docs/watch-apps.md § The
/// phone checks every watch command against what it offered).
WatchRefusal? checkWatchStart(
  WidgetCommand command,
  Map<String, WatchOffer> offers,
) {
  final offer =
      offers[watchOfferKey(
        command.companyId,
        command.taskId,
        command.answer ?? '',
        command.answer == null ? null : command.bookedStart,
      )];
  if (offer == null) {
    return command.answer == null ? WatchRefusal.missing : WatchRefusal.booking;
  }
  if (!command.startsAt.isBefore(offer.until)) return WatchRefusal.expired;
  return null;
}

/// The projection a watch reads (docs/watch-apps.md § The watch reads a
/// projection of the snapshot): the `timer` block, the user, the companies'
/// names, the words, and the results of its own commands. [unsentTaskKeys] are
/// `company|task` keys with rows still in the outbox; an applied result is
/// `saved` when its task is not one. Pure; the publisher writes it next to the snapshot.
Map<String, Object?> buildWatchState({
  required WidgetSnapshot snapshot,
  required DateTime writtenAt,
  List<WatchCommandResult> results = const [],
  Set<String> unsentTaskKeys = const {},
}) {
  if (!snapshot.signedIn || !snapshot.timer.filled) {
    // Signed out, or no watch content: the watch forgets names, recents and
    // the start list at once.
    return {
      'v': kWatchContractVersion,
      'writtenAt': writtenAt.millisecondsSinceEpoch,
      'signedIn': snapshot.signedIn,
      if (snapshot.signedIn) 'userId': snapshot.userId,
    };
  }
  final timer = snapshot.timer;
  // The pins ride along (docs/pinned-timers.md): the watch lists them above
  // its start list and starts one with a plain quickStart naming it.
  final block = timer.toJson();
  // Under App Lock no name leaves the app, and the start list is one
  // Resume last task (D7). A pin is known by its name, so there are none
  // (the builder writes none then; this holds it for the watch too).
  if (!timer.names) {
    block.remove('pins');
    final recent = block['recent'];
    if (recent is List && recent.length > 1) {
      block['recent'] = recent.take(1).toList();
    }
  }
  return _fitted({
    'v': kWatchContractVersion,
    'writtenAt': writtenAt.millisecondsSinceEpoch,
    'signedIn': true,
    'userId': snapshot.userId,
    'activeCompanyId': snapshot.activeCompanyId,
    'rtl': snapshot.rtl,
    // The app and the Wear tile: names unless App Lock. Complications, the
    // Smart Stack and the iPhone's notifications: only with Show names.
    'names': timer.names,
    'faceNames': timer.names && timer.lockScreenNames,
    'companies': [
      for (final c in snapshot.companies) {'id': c.id, 'name': c.name},
    ],
    'strings': {
      for (final k in kWatchStringKeys)
        if (snapshot.strings[k] case final value?) k: value,
    },
    'timer': block,
    'results': [
      for (final r in results)
        r.toJson(
          saved: r.outcome == WatchOutcome.applied
              ? !unsentTaskKeys.contains('${r.companyId}|${r.taskId}')
              : null,
        ),
    ],
  });
}

/// [state] under [kWatchStateMaxBytes]: a relay drops a larger projection
/// whole and the watch would stay on the last one. Measured as it is sent:
/// the publisher writes the real `writtenAt` (13 digits) after this, so the
/// size counts one that long, with a little room. What goes first is what
/// the watch can do without: the companies nothing in it names (the active
/// one stays, and a list of several keeps two), then the pins, then the recent tasks from the end, then the
/// oldest results. The running timers, the user and the words stay; if that
/// is still too much, it says so in the log.
Map<String, Object?> _fitted(Map<String, Object?> state) {
  int size() =>
      utf8.encode(jsonEncode({...state, 'writtenAt': _widestWrittenAt})).length;
  bool over() => size() > kWatchStateMaxBytes - _sizeRoom;
  if (!over()) return state;
  final timer = state['timer'];
  final companies = state['companies'];
  if (companies is List && timer is Map<String, Object?>) {
    final named = <Object?>{
      state['activeCompanyId'],
      for (final key in ['timers', 'recent', 'pins'])
        if (timer[key] case final List<Object?> list)
          for (final e in list)
            if (e is Map) e['companyId'],
      if (state['results'] case final List<Object?> list)
        for (final e in list)
          if (e is Map) e['companyId'],
    };
    final kept = [
      for (final c in companies)
        if (c is Map && named.contains(c['id'])) c,
    ];
    // Both watches read "more than one company" from the list's length (the
    // iPhone's "Starts in …", Wear's "Today (all)"), so a trim never takes a
    // list of several below two.
    if (companies.length > 1 && kept.length < 2) {
      for (final c in companies) {
        if (kept.length >= 2) break;
        if (c is Map && !kept.contains(c)) kept.add(c);
      }
    }
    state['companies'] = kept;
  }
  if (over() && timer is Map<String, Object?>) {
    timer.remove('pins');
    final recent = timer['recent'];
    if (recent is List) {
      final kept = [...recent];
      while (kept.isNotEmpty && over()) {
        kept.removeLast();
        timer['recent'] = kept;
      }
    }
  }
  final results = state['results'];
  if (results is List) {
    final kept = [...results];
    while (kept.isNotEmpty && over()) {
      kept.removeLast();
      state['results'] = kept;
    }
  }
  if (over()) {
    _log.warning(
      'Watch projection is ${size()} bytes even trimmed, over '
      '$kWatchStateMaxBytes: the relay will drop it.',
    );
  }
  return state;
}

/// The widest `writtenAt` a projection is sent with (13 digits, past 2286).
const int _widestWrittenAt = 9999999999999;

/// Room kept under [kWatchStateMaxBytes] for what a relay adds around it.
const int _sizeRoom = 64;

final Logger _log = Logger('WatchState');
