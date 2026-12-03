import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:logging/logging.dart';

import 'package:admin/data/models/domain/bank_account.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';

final _log = Logger('BankConnectReturnWatch');

/// The bank accounts as they stood before the browser opened, so the return
/// can say what changed.
@immutable
class BankConnectBaseline {
  BankConnectBaseline.of(Iterable<BankAccount> accounts)
    : linkedIds = {
        for (final a in accounts)
          if (a.integrationType.isNotEmpty) a.id,
      },
      reconnectIds = {
        for (final a in accounts)
          if (a.needsReconnect) a.id,
      };

  /// Accounts already fed by a provider.
  final Set<String> linkedIds;

  /// Linked accounts whose provider had dropped the connection.
  final Set<String> reconnectIds;
}

/// The return toasts' text, resolved while the caller still had a live
/// `BuildContext` — the watch outlives the screen that started it.
@immutable
class BankConnectReturnStrings {
  const BankConnectReturnStrings({
    required this.connected,
    required this.renewed,
    required this.firstSyncHint,
    required this.view,
  });

  /// "Bank accounts connected successfully".
  final String connected;

  /// "Bank connection renewed".
  final String renewed;

  /// "New transactions arrive within about an hour." — under either toast
  /// when a provider whose server-side first sync is delayed an hour
  /// (GoCardless, Enable Banking) is involved; Yodlee syncs at once.
  final String firstSyncHint;

  /// The connected toast's button, opening the bank accounts list.
  final String view;
}

/// Confirms a bank connect when the user comes back from the browser.
///
/// The server's connect pages never return to this app — a client without
/// `X-REACT` is sent to `APP_URL` — so the app watches for its own return
/// instead: every time it is resumed, for up to [window], it re-reads the
/// bank accounts from our server (`GET /bank_integrations`, never the
/// upstream `refresh_accounts`, whose Enable Banking path spends the bank's
/// daily PSD2 allowance) and compares them with the [BankConnectBaseline].
/// A new linked account says "connected"; a dropped one that works again
/// says "renewed". docs/bank-feed-providers.md.
///
/// Every resume runs a check, with no "away for N seconds" rule: the browser
/// can take focus before the launch call returns (macOS) or before the watch
/// starts at all (a web tab opened from the tap), so a leave edge can't be
/// relied on, and one list request per return is cheap. A
/// [WidgetsBindingObserver], not an `AppLifecycleListener`, whose asserts on
/// skipped lifecycle steps this would outlive its screen to meet
/// (`toast_host.dart`).
///
/// One watch at a time ([start] replaces a running one). It ends at its
/// first result, after [window], or when the session ends or moves to
/// another company or user — listened to, so signing out and back in within
/// the window can't revive it.
class BankConnectReturnWatch with WidgetsBindingObserver {
  BankConnectReturnWatch._({
    required this.companyId,
    required this.userId,
    required this.baseline,
    required this.strings,
    required this.refresh,
    required this.readAccounts,
    required this.session,
    required this.appLocked,
    required this.toasts,
    required this.leaveToastId,
    required this.onView,
  });

  static BankConnectReturnWatch? _current;

  /// Starts watching, replacing any watch already running.
  ///
  /// [refresh] re-reads the bank accounts from the server; [readAccounts]
  /// reads them from the local store afterwards. [leaveMessage] is shown as
  /// the "finish in your browser" toast — after the previous watch has ended,
  /// since the queue dedups an identical toast to the same id, which ending
  /// the old watch would then dismiss — and goes with the result or when the
  /// watch ends. [onView] backs the connected toast's button.
  static void start({
    required String companyId,
    required String userId,
    required BankConnectBaseline baseline,
    required BankConnectReturnStrings strings,
    required Future<void> Function() refresh,
    required Future<List<BankAccount>> Function() readAccounts,
    required ValueListenable<AuthSession?> session,
    required ValueListenable<bool> appLocked,
    required ToastController toasts,
    String? leaveMessage,
    VoidCallback? onView,
    Duration window = const Duration(minutes: 30),
  }) {
    _current?._end();
    final leaveToastId = leaveMessage == null
        ? null
        : toasts.show(variant: NotifyVariant.info, message: leaveMessage);
    final watch = BankConnectReturnWatch._(
      companyId: companyId,
      userId: userId,
      baseline: baseline,
      strings: strings,
      refresh: refresh,
      readAccounts: readAccounts,
      session: session,
      appLocked: appLocked,
      toasts: toasts,
      leaveToastId: leaveToastId,
      onView: onView,
    );
    _current = watch;
    watch._begin(window);
  }

  /// The running watch, if any.
  @visibleForTesting
  static BankConnectReturnWatch? get current => _current;

  /// Ends any running watch — a launch that failed after it started.
  static void stop() => _current?._end();

  /// Ends any running watch — between tests.
  @visibleForTesting
  static void reset() => stop();

  final String companyId;
  final String userId;
  final BankConnectBaseline baseline;
  final BankConnectReturnStrings strings;
  final Future<void> Function() refresh;
  final Future<List<BankAccount>> Function() readAccounts;
  final ValueListenable<AuthSession?> session;
  final ValueListenable<bool> appLocked;
  final ToastController toasts;
  final int? leaveToastId;
  final VoidCallback? onView;

  Timer? _timer;
  bool _ended = false;
  bool _checking = false;

  void _begin(Duration window) {
    WidgetsBinding.instance.addObserver(this);
    session.addListener(_onSession);
    _timer = Timer(window, _end);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(check());
  }

  bool get _sameSession {
    final s = session.value;
    return s != null && s.currentCompanyId == companyId && s.userId == userId;
  }

  void _onSession() {
    if (!_sameSession) _end();
  }

  /// One check: refresh, then compare. Single-flight — the resumes a
  /// browser round-trip produces (Android, web focus churn) arrive in a
  /// burst, and two overlapping checks could toast twice.
  @visibleForTesting
  Future<void> check() async {
    if (_ended || _checking) return;
    _checking = true;
    try {
      try {
        await refresh();
      } catch (e) {
        // Compared anyway: the resume's own `/refresh` may have landed it.
        _log.info('Bank accounts refresh after connect failed: $e');
      }
      if (_ended || !_sameSession) return;
      final List<BankAccount> after;
      try {
        after = await readAccounts();
      } catch (e) {
        _log.info('Bank accounts read after connect failed: $e');
        return;
      }
      if (_ended || !_sameSession) return;
      _compare(after);
    } finally {
      _checking = false;
    }
  }

  void _compare(List<BankAccount> after) {
    final added = [
      for (final a in after)
        if (a.integrationType.isNotEmpty && !baseline.linkedIds.contains(a.id))
          a,
    ];
    final renewed = [
      for (final a in after)
        if (baseline.reconnectIds.contains(a.id) && !a.needsReconnect) a,
    ];
    if (added.isEmpty && renewed.isEmpty) return; // keep watching
    final changed = added.isNotEmpty ? added : renewed;
    final hint = changed.any(_syncsLater) ? strings.firstSyncHint : null;
    // Ended before the toast, so a second resume can't produce another.
    _end();
    _whenUnlocked(() {
      if (added.isNotEmpty) {
        toasts.show(
          variant: NotifyVariant.success,
          message: strings.connected,
          detail: hint,
          action: onView == null ? null : NotifyAction(strings.view, onView!),
        );
      } else {
        toasts.show(
          variant: NotifyVariant.success,
          message: strings.renewed,
          detail: hint,
        );
      }
    });
  }

  /// GoCardless and Enable Banking run their first sync an hour after the
  /// connect (server-side, by design); Yodlee's runs at once.
  static bool _syncsLater(BankAccount a) =>
      BankFeedProvider.fromWire(a.integrationType) != BankFeedProvider.yodlee;

  /// Runs [show] now, or once the app lock lifts: the soft lock can engage
  /// on the very resume that found the result, and a toast under the lock
  /// panel times out unseen (docs/soft-lock.md). Dropped if the session
  /// changed in the meantime — a sign-out from the lock screen.
  void _whenUnlocked(VoidCallback show) {
    if (!appLocked.value) {
      show();
      return;
    }
    late final VoidCallback listener;
    listener = () {
      if (appLocked.value) return;
      appLocked.removeListener(listener);
      if (_sameSession) show();
    };
    appLocked.addListener(listener);
  }

  void _end() {
    if (_ended) return;
    _ended = true;
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    session.removeListener(_onSession);
    final id = leaveToastId;
    if (id != null) toasts.dismiss(id);
    if (identical(_current, this)) _current = null;
  }
}
