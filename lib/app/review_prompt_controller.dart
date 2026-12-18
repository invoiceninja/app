import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:store_services/store_services.dart';

import 'package:admin/app/env.dart';
import 'package:admin/app/prompt_hold.dart';
import 'package:admin/app/version.dart';
import 'package:admin/app/whats_new_controller.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/domain/review_prompt.dart';
import 'package:admin/domain/sync/landed_mutation.dart';

/// This build's review channel (docs/review-prompt.md).
ReviewChannel currentReviewChannel() => resolveReviewChannel(
  isWeb: kIsWeb,
  platform: defaultTargetPlatform,
  isStoreBuild: StoreReview.isStoreBuild,
  isDemo: Env.isDemoBuild || Env.demoMode,
);

/// How an open of the review card ended — the controller moves the schedule
/// by it ([ReviewPromptController.noteCardResult]).
enum ReviewCardResult {
  /// Closed at the first question, or "Not now" there.
  closed,

  /// Closed, or "Not now", after saying they enjoy the app.
  closedAfterYes,

  /// Closed after "Not really" — or "Send feedback", which the host follows
  /// with Contact Us.
  unhappy,

  /// "Send feedback": [unhappy], and the host opens Contact Us.
  sendFeedback,

  /// The store or review page opened.
  rated,
}

/// What stops an automatic ask, first one first — the Debug Panel's answer
/// to "why hasn't it asked?" ([ReviewPromptController.blockingGateAt],
/// [ReviewPromptState.lastGate]; docs/review-prompt.md § Gates).
enum ReviewGate {
  // The device's own record ([ReviewPromptController.blockingGateAt]).
  /// The prompt is off in this build: beta, `IN_REVIEW_PROMPT=false`, no
  /// channel (the demo), or the device store not read yet.
  off,

  /// Rated, or out of card shows.
  done,
  gaAge,
  installAge,
  daysSeen,
  wins,
  recentProblem,

  /// Before `nextAt`.
  snoozed,

  /// Not newer than the version last asked on.
  sameVersion,

  /// The OS's 3 a year, or the card's 3.
  askCap,
  whatsNew,

  /// The promo or the first-run Welcome showed recently.
  otherPrompt,

  // The moment ([ReviewPromptController.dueBlockAt] and the host).
  /// No finishing win just landed — the last one only counted, or its
  /// minute passed.
  moment,

  /// Another automatic dialog opened this launch, or the prompt already
  /// asked in it.
  otherDialog,

  /// A dead or unconfirmed change waits in the outbox.
  outboxAttention,
  offline,

  /// The moment passed while the app was locked.
  locked,

  /// The moment passed while the outbox was still sending.
  outboxBusy,

  /// The moment passed while the user was busy (`QuietMomentCheck`).
  notQuiet,

  /// The OS was asked and said no (macOS with no main window).
  osDeclined,
}

/// The review prompt's schedule — the owner of [DevicePrefKeys.reviewPrompt]
/// (docs/review-prompt.md).
///
/// Counts on every build, beta included: the days this device is used and
/// the wins the server confirms. Asks only when a finishing win has just
/// landed, the install is old enough, nothing went wrong lately, and the
/// build is out of beta — through the OS's own sheet on a store build, our
/// card everywhere else.
class ReviewPromptController extends ChangeNotifier {
  ReviewPromptController({
    required DevicePrefsStore prefs,
    this.autoAsk = false,
    WhatsNewController? whatsNew,
    bool Function(DateTime now)? promoShownRecently,
    ReviewChannel? channel,
    this.isBeta = kAppIsBeta,
    this.version = AppVersion.kClientVersion,
    DateTime Function()? clock,
  }) : _prefs = prefs,
       _whatsNew = whatsNew,
       _promoShownRecently = promoShownRecently,
       channel = channel ?? currentReviewChannel(),
       _clock = clock ?? DateTime.now {
    _sync();
    _prefs.addListener(_sync);
  }

  final DevicePrefsStore _prefs;
  final WhatsNewController? _whatsNew;
  final bool Function(DateTime now)? _promoShownRecently;
  final DateTime Function() _clock;

  /// Whether this build asks unasked. Off unless `main()` says so: a test or
  /// harness that builds the graph must never get a sheet or a card over the
  /// screen it is driving. The manual "Rate the app" entries don't ask.
  final bool autoAsk;

  /// Where this build sends a review.
  final ReviewChannel channel;

  /// `kAppIsBeta`, injectable for tests. While true nothing asks and no
  /// "Rate the app" entry shows — but the counters still run.
  final bool isBeta;

  /// This build's version, for "only on a newer version" re-asks.
  final String version;

  DateTime get now => _clock();

  // The gates (docs/review-prompt.md § Gates).
  static const Duration minInstallAge = Duration(days: 7);
  static const int minDaysSeen = 5;
  static const int minWins = 3;
  static const int minWinDays = 2;
  static const Duration minGaAge = Duration(days: 3);
  static const Duration problemHold = Duration(days: 3);

  /// Wins closer together than this are one burst — a bulk email of twenty
  /// invoices is one win.
  static const Duration burstWindow = Duration(minutes: 5);

  /// Only a row queued this recently is "just finished" — a reconnect that
  /// lands yesterday's offline edits is no moment.
  static const Duration freshRow = Duration(minutes: 10);

  /// How long a win stays a moment.
  static const Duration momentWindow = Duration(seconds: 60);

  // The cadence.
  static const Duration nativeInterval = Duration(days: 120);
  static const int maxNativeAsksPerYear = 3;
  static const int maxCardShows = 3;
  static const List<Duration> cardSnoozes = [
    Duration(days: 30),
    Duration(days: 90),
  ];
  static const Duration afterYesSnooze = Duration(days: 90);
  static const Duration unhappyHold = Duration(days: 180);

  ReviewPromptState get state => _state;
  ReviewPromptState _state = const ReviewPromptState();

  DateTime? _armedAt;

  /// When the last arming win landed, while it is still a moment.
  DateTime? get armedAt => _armedAt;

  /// Set once this process has asked on its own; a second sign-in in the
  /// same launch must not ask again.
  bool askedThisLaunch = false;

  /// Whether the "Rate the app" entries (About, the command palette) show
  /// for [session]: out of beta, with a page to open, and never to someone
  /// signed into the demo server — a tap there would set [ReviewPromptState.
  /// done] and this device would never be asked once a real account signs in.
  bool offersManualRatingTo(AuthSession? session) =>
      !isBeta &&
      kReviewPromptEnabled &&
      reviewListingUri(channel) != null &&
      session != null &&
      !session.isDemo;

  /// Count [today] as a day this device was used — on a session, a resume
  /// and a win — and stamp the install and GA dates the first time.
  Future<void> recordUseDay([Date? today]) async {
    if (!_prefs.isLoaded) return;
    final day = today ?? _dateOf(now);
    final s = _state;
    final firstSeen = s.firstSeenAt == null;
    final firstGa = !isBeta && s.gaFirstSeenAt == null;
    final newDay = Date.tryParse(s.lastDay) != day;
    if (!firstSeen && !firstGa && !newDay) return;
    final t = now;
    await _save(
      s.copyWith(
        firstSeenAt: firstSeen ? t : null,
        gaFirstSeenAt: firstGa ? t : null,
        daysSeen: newDay ? s.daysSeen + 1 : null,
        lastDay: newDay ? day.toIso() : null,
      ),
    );
  }

  /// A change the server confirmed. Returns whether it armed a moment.
  ///
  /// [userId] is the signed-in user, whose own timer's stop may arm
  /// ([classifyReviewWin]). [otherDialog] is whether another automatic
  /// dialog already opened this launch, which the host knows. Every win
  /// records the check it makes ([ReviewPromptState.lastGate]), and an
  /// arming one that finds every gate open counts as due.
  Future<bool> noteWin(
    LandedMutation m, {
    String userId = '',
    bool otherDialog = false,
  }) async {
    final win = classifyReviewWin(m, userId: userId);
    if (win == ReviewWin.none || !_prefs.isLoaded) return false;
    await recordUseDay();
    final t = now;
    final s = _state;
    final last = s.lastWinAt;
    final newBurst =
        last == null || t.difference(last) > burstWindow || t.isBefore(last);
    final today = _dateOf(t).toIso();
    final counted = newBurst || s.lastWinDay != today
        ? s.copyWith(
            wins: newBurst ? s.wins + 1 : null,
            lastWinAt: t,
            winDays: s.lastWinDay != today ? s.winDays + 1 : null,
            lastWinDay: today,
          )
        : s.copyWith(lastWinAt: t);
    final age = t.difference(m.rowCreatedAt);
    final arms =
        win == ReviewWin.arms &&
        !m.committedSettle &&
        !age.isNegative &&
        age <= freshRow;
    // Checked against the counted state, so the win that meets the
    // threshold is the one that finds it met.
    _state = counted;
    final gate = arms
        ? (otherDialog || askedThisLaunch
              ? ReviewGate.otherDialog
              : blockingGateAt(t))
        : blockingGateAt(t) ?? ReviewGate.moment;
    await _save(_checked(counted, gate, t));
    if (arms) {
      _armedAt = t;
      notifyListeners();
    }
    return arms;
  }

  /// The check that ended a moment without an ask — the host gave up on it
  /// ([gate]: what it was still waiting on), or the OS said no.
  Future<void> noteMomentLost(ReviewGate gate) {
    if (!_prefs.isLoaded) return Future.value();
    return _save(_checked(_state, gate, now));
  }

  /// [s] with a check's result recorded: [gate], or none — due.
  static ReviewPromptState _checked(
    ReviewPromptState s,
    ReviewGate? gate,
    DateTime t,
  ) => s.copyWith(
    lastCheckAt: t,
    lastGate: gate?.name ?? ReviewPromptState.gateDue,
    dueCount: gate == null ? s.dueCount + 1 : null,
  );

  /// Something went wrong with the user's work — a dead, unconfirmed,
  /// conflicting or rejected change. No ask for [problemHold].
  Future<void> noteProblem() async {
    final hadMoment = _armedAt != null;
    _armedAt = null;
    if (!_prefs.isLoaded) return;
    final t = now;
    final next = _state.copyWith(lastProblemAt: t);
    // A moment it ends is lost to it.
    await _save(hadMoment ? _checked(next, ReviewGate.recentProblem, t) : next);
  }

  /// Whether this device has earned an ask, leaving out the moment and the
  /// live inputs ([isDue] adds those).
  bool isEligibleAt(DateTime t) => blockingGateAt(t) == null;

  /// The first gate [isEligibleAt] finds shut at [t], or null when every
  /// one is open.
  ReviewGate? blockingGateAt(DateTime t) {
    final s = _state;
    if (!_prefs.isLoaded || !kReviewPromptEnabled || isBeta) {
      return ReviewGate.off;
    }
    if (channel == ReviewChannel.none) return ReviewGate.off;
    if (s.done) return ReviewGate.done;
    if (!_elapsed(s.gaFirstSeenAt, minGaAge, t)) return ReviewGate.gaAge;
    if (!_elapsed(s.firstSeenAt, minInstallAge, t)) {
      return ReviewGate.installAge;
    }
    if (s.daysSeen < minDaysSeen) return ReviewGate.daysSeen;
    if (s.wins < minWins || s.winDays < minWinDays) return ReviewGate.wins;
    final problem = s.lastProblemAt;
    if (problem != null && !_elapsed(problem, problemHold, t)) {
      return ReviewGate.recentProblem;
    }
    final next = s.nextAt;
    if (next != null && t.isBefore(next)) return ReviewGate.snoozed;
    if (s.newerThan.isNotEmpty && compareSemver(version, s.newerThan) <= 0) {
      return ReviewGate.sameVersion;
    }
    if (channel.isNative) {
      final yearAgo = t.subtract(const Duration(days: 365));
      final recent = s.asks.where((a) => a.isAfter(yearAgo)).length;
      if (recent >= maxNativeAsksPerYear) return ReviewGate.askCap;
    } else if (s.cardShows >= maxCardShows) {
      return ReviewGate.askCap;
    }
    // Only while What's New may still open this launch, or has: not for a
    // day after it opens, which cost most of every update week.
    if (_whatsNew?.holdsBackPromptsThisLaunch ?? false) {
      return ReviewGate.whatsNew;
    }
    if (_promoShownRecently?.call(t) ?? false) return ReviewGate.otherPrompt;
    return null;
  }

  /// Whether to ask right now: [isEligibleAt], a win that is still a moment,
  /// nothing waiting for the user's attention in the outbox, and online.
  bool isDue({required int attentionCount, required bool online}) =>
      dueBlockAt(attentionCount: attentionCount, online: online) == null;

  /// What [isDue] finds shut, first one first; null when it is due.
  ReviewGate? dueBlockAt({required int attentionCount, required bool online}) {
    final t = now;
    final armed = _armedAt;
    if (armed == null) return ReviewGate.moment;
    final since = t.difference(armed);
    if (since.isNegative || since > momentWindow) return ReviewGate.moment;
    if (attentionCount > 0) return ReviewGate.outboxAttention;
    if (!online) return ReviewGate.offline;
    return blockingGateAt(t);
  }

  /// Whether another automatic prompt (the mobile-app promo) must wait: for
  /// [kAutomaticPromptGap] after this one asked.
  bool holdsBackPromptsAt(DateTime t) =>
      promptHoldsBack(_state.shownAt, kAutomaticPromptGap, t);

  /// The OS was asked to show its sheet.
  Future<void> noteNativeAsk() {
    final t = now;
    _armedAt = null;
    final yearAgo = t.subtract(const Duration(days: 365));
    return _save(
      _state.copyWith(
        asks: [..._state.asks.where((a) => a.isAfter(yearAgo)), t],
        nextAt: t.add(nativeInterval),
        newerThan: version,
        shownAt: t,
        askCount: _state.askCount + 1,
        lastGate: ReviewPromptState.gateAsked,
        lastCheckAt: t,
      ),
    );
  }

  /// The card is opening — recorded on open, so a card a 401 tears down
  /// still counts and still holds the promo back.
  Future<void> noteCardShown() {
    _armedAt = null;
    final t = now;
    return _save(
      _state.copyWith(
        cardShows: _state.cardShows + 1,
        shownAt: t,
        askCount: _state.askCount + 1,
        lastGate: ReviewPromptState.gateAsked,
        lastCheckAt: t,
      ),
    );
  }

  /// How the card closed.
  Future<void> noteCardResult(ReviewCardResult result) {
    final t = now;
    final s = _state;
    switch (result) {
      case ReviewCardResult.rated:
        return _save(s.copyWith(done: true));
      case ReviewCardResult.unhappy || ReviewCardResult.sendFeedback:
        return _save(
          s.copyWith(
            nextAt: t.add(unhappyHold),
            newerThan: version,
            done: s.cardShows >= maxCardShows,
          ),
        );
      case ReviewCardResult.closedAfterYes:
        return _save(
          s.copyWith(
            nextAt: t.add(afterYesSnooze),
            done: s.cardShows >= maxCardShows,
          ),
        );
      case ReviewCardResult.closed:
        final i = (s.cardShows - 1).clamp(0, cardSnoozes.length - 1);
        return _save(
          s.copyWith(
            nextAt: t.add(cardSnoozes[i]),
            done: s.cardShows >= maxCardShows,
          ),
        );
    }
  }

  /// The open now showing is the last one the card gets.
  bool get isLastCardShow => _state.cardShows >= maxCardShows;

  /// "Rate the app" opened the listing: never ask this device again.
  Future<void> noteRatedManually() =>
      _state.done ? Future.value() : _save(_state.copyWith(done: true));

  /// Debug Panel: start the schedule over.
  Future<void> reset() async {
    _armedAt = null;
    askedThisLaunch = false;
    await _save(const ReviewPromptState());
  }

  static bool _elapsed(DateTime? since, Duration span, DateTime t) {
    if (since == null) return false;
    final d = t.difference(since);
    // A stamp in the future — the clock moved back — counts as elapsed
    // rather than holding for however long the jump was.
    return d.isNegative || d >= span;
  }

  static Date _dateOf(DateTime t) {
    final local = t.toLocal();
    return Date(local.year, local.month, local.day);
  }

  Future<void> _save(ReviewPromptState next) async {
    _state = next;
    notifyListeners();
    await _prefs.write(DevicePrefKeys.reviewPrompt, next.encode());
  }

  /// Re-read the store (its `load`, or a wipe — which keeps this key).
  void _sync() {
    final next = ReviewPromptState.decode(
      _prefs.read(DevicePrefKeys.reviewPrompt),
    );
    if (next == _state) return;
    _state = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _prefs.removeListener(_sync);
    super.dispose();
  }
}

/// The Debug Panel's review-prompt lines, as (label key, value): the asks
/// that were due and made, what the last check found, and what blocks an ask
/// at [t]. Values are diagnostic codes ([ReviewGate] names and counts), not
/// prose — the panel is a developer's tool. On this device only.
List<(String, String)> reviewPromptDiagnostics(
  ReviewPromptController c,
  DateTime t,
) {
  final s = c.state;
  final last = s.shownAt;
  final check = s.lastCheckAt;
  final now = c.blockingGateAt(t);
  return [
    (
      'review_diagnostics_asks',
      'due ${s.dueCount} · asked ${s.askCount}'
          '${last == null ? '' : ' · last ${_stamp(last)}'}',
    ),
    (
      'review_diagnostics_last_check',
      check == null || s.lastGate.isEmpty
          ? '-'
          // The gate alone: its numbers have moved on since.
          : '${_stamp(check)} · ${s.lastGate}',
    ),
    (
      'review_diagnostics_now',
      // Every gate open: it waits only for a finishing win.
      _gateDetail(c, (now ?? ReviewGate.moment).name),
    ),
  ];
}

/// A gate's name, with the numbers that say how far off it is.
String _gateDetail(ReviewPromptController c, String gate) {
  final s = c.state;
  String until(DateTime? since, Duration span) =>
      since == null ? '' : ' (until ${_stamp(since.add(span))})';
  return switch (gate) {
    'gaAge' =>
      'gaAge${until(s.gaFirstSeenAt, ReviewPromptController.minGaAge)}',
    'installAge' =>
      'installAge${until(s.firstSeenAt, ReviewPromptController.minInstallAge)}',
    'daysSeen' =>
      'daysSeen ${s.daysSeen}/${ReviewPromptController.minDaysSeen}',
    'wins' =>
      'wins ${s.wins}/${ReviewPromptController.minWins}'
          ' over ${s.winDays}/${ReviewPromptController.minWinDays} days',
    'recentProblem' =>
      'recentProblem${until(s.lastProblemAt, ReviewPromptController.problemHold)}',
    'snoozed' => 'snoozed${until(s.nextAt, Duration.zero)}',
    'sameVersion' => 'sameVersion (asked on ${s.newerThan})',
    _ => gate,
  };
}

/// A local `YYYY-MM-DD HH:MM`, the Debug Panel's own stamp.
String _stamp(DateTime t) {
  final l = t.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${l.year}-${two(l.month)}-${two(l.day)} ${two(l.hour)}:${two(l.minute)}';
}

/// The stored schedule — `review_prompt_json`.
@immutable
class ReviewPromptState {
  const ReviewPromptState({
    this.firstSeenAt,
    this.gaFirstSeenAt,
    this.lastDay = '',
    this.daysSeen = 0,
    this.wins = 0,
    this.lastWinAt,
    this.winDays = 0,
    this.lastWinDay = '',
    this.lastProblemAt,
    this.asks = const [],
    this.newerThan = '',
    this.cardShows = 0,
    this.nextAt,
    this.shownAt,
    this.done = false,
    this.dueCount = 0,
    this.askCount = 0,
    this.lastCheckAt,
    this.lastGate = '',
  });

  /// [lastGate] when the last check found every gate open.
  static const String gateDue = 'due';

  /// [lastGate] when the last check asked.
  static const String gateAsked = 'asked';

  /// The first launch that counted — the install's age.
  final DateTime? firstSeenAt;

  /// The first launch of a build out of beta.
  final DateTime? gaFirstSeenAt;

  /// The last day counted in [daysSeen], `YYYY-MM-DD`.
  final String lastDay;

  /// Distinct calendar days this device was used while signed in.
  final int daysSeen;

  /// Bursts of confirmed wins.
  final int wins;
  final DateTime? lastWinAt;

  /// Distinct days with a win, and the last of them.
  final int winDays;
  final String lastWinDay;

  final DateTime? lastProblemAt;

  /// Native asks in the last year.
  final List<DateTime> asks;

  /// The next ask needs a version newer than this; empty is any.
  final String newerThan;

  /// Times the card has opened on its own.
  final int cardShows;

  /// No ask before this instant.
  final DateTime? nextAt;

  /// The last automatic ask of either kind — holds the promo back.
  final DateTime? shownAt;

  /// Rated, or out of card shows: never ask again.
  final bool done;

  // Diagnostics, on this device only — never sent anywhere. The Debug
  // Panel's answer to "why hasn't it asked?" (docs/review-prompt.md §
  // Testing it).

  /// Arming wins that found every gate open.
  final int dueCount;

  /// Automatic asks made, native and card together; [shownAt] is the last.
  final int askCount;

  /// The last check: a win landing, a moment lost, an ask.
  final DateTime? lastCheckAt;

  /// What it found — a [ReviewGate] name, [gateDue] or [gateAsked]; empty
  /// before the first.
  final String lastGate;

  ReviewPromptState copyWith({
    DateTime? firstSeenAt,
    DateTime? gaFirstSeenAt,
    String? lastDay,
    int? daysSeen,
    int? wins,
    DateTime? lastWinAt,
    int? winDays,
    String? lastWinDay,
    DateTime? lastProblemAt,
    List<DateTime>? asks,
    String? newerThan,
    int? cardShows,
    DateTime? nextAt,
    DateTime? shownAt,
    bool? done,
    int? dueCount,
    int? askCount,
    DateTime? lastCheckAt,
    String? lastGate,
  }) => ReviewPromptState(
    firstSeenAt: firstSeenAt ?? this.firstSeenAt,
    gaFirstSeenAt: gaFirstSeenAt ?? this.gaFirstSeenAt,
    lastDay: lastDay ?? this.lastDay,
    daysSeen: daysSeen ?? this.daysSeen,
    wins: wins ?? this.wins,
    lastWinAt: lastWinAt ?? this.lastWinAt,
    winDays: winDays ?? this.winDays,
    lastWinDay: lastWinDay ?? this.lastWinDay,
    lastProblemAt: lastProblemAt ?? this.lastProblemAt,
    asks: asks ?? this.asks,
    newerThan: newerThan ?? this.newerThan,
    cardShows: cardShows ?? this.cardShows,
    nextAt: nextAt ?? this.nextAt,
    shownAt: shownAt ?? this.shownAt,
    done: done ?? this.done,
    dueCount: dueCount ?? this.dueCount,
    askCount: askCount ?? this.askCount,
    lastCheckAt: lastCheckAt ?? this.lastCheckAt,
    lastGate: lastGate ?? this.lastGate,
  );

  static int? _ms(DateTime? t) => t?.toUtc().millisecondsSinceEpoch;

  String encode() => jsonEncode({
    if (firstSeenAt != null) 'firstSeenAt': _ms(firstSeenAt),
    if (gaFirstSeenAt != null) 'gaFirstSeenAt': _ms(gaFirstSeenAt),
    'lastDay': lastDay,
    'daysSeen': daysSeen,
    'wins': wins,
    if (lastWinAt != null) 'lastWinAt': _ms(lastWinAt),
    'winDays': winDays,
    'lastWinDay': lastWinDay,
    if (lastProblemAt != null) 'lastProblemAt': _ms(lastProblemAt),
    'asks': [for (final a in asks) _ms(a)],
    'newerThan': newerThan,
    'cardShows': cardShows,
    if (nextAt != null) 'nextAt': _ms(nextAt),
    if (shownAt != null) 'shownAt': _ms(shownAt),
    'done': done,
    'dueCount': dueCount,
    'askCount': askCount,
    if (lastCheckAt != null) 'lastCheckAt': _ms(lastCheckAt),
    'lastGate': lastGate,
  });

  /// A missing or unreadable row is a device that has never been counted.
  static ReviewPromptState decode(String? raw) {
    if (raw == null) return const ReviewPromptState();
    try {
      final json = jsonDecode(raw);
      if (json is! Map<String, dynamic>) return const ReviewPromptState();
      final asks = json['asks'];
      return ReviewPromptState(
        firstSeenAt: _time(json['firstSeenAt']),
        gaFirstSeenAt: _time(json['gaFirstSeenAt']),
        lastDay: _str(json['lastDay']),
        daysSeen: _int(json['daysSeen']),
        wins: _int(json['wins']),
        lastWinAt: _time(json['lastWinAt']),
        winDays: _int(json['winDays']),
        lastWinDay: _str(json['lastWinDay']),
        lastProblemAt: _time(json['lastProblemAt']),
        asks: asks is List
            ? [
                for (final a in asks)
                  if (_time(a) case final t?) t,
              ]
            : const [],
        newerThan: _str(json['newerThan']),
        cardShows: _int(json['cardShows']),
        nextAt: _time(json['nextAt']),
        shownAt: _time(json['shownAt']),
        done: json['done'] == true,
        dueCount: _int(json['dueCount']),
        askCount: _int(json['askCount']),
        lastCheckAt: _time(json['lastCheckAt']),
        lastGate: _str(json['lastGate']),
      );
    } on FormatException {
      return const ReviewPromptState();
    }
  }

  static DateTime? _time(Object? v) =>
      v is int ? DateTime.fromMillisecondsSinceEpoch(v, isUtc: true) : null;
  static int _int(Object? v) => v is int && v >= 0 ? v : 0;
  static String _str(Object? v) => v is String ? v : '';

  @override
  bool operator ==(Object other) =>
      other is ReviewPromptState && other.encode() == encode();

  @override
  int get hashCode => encode().hashCode;
}
