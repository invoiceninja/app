import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:admin/app/host_system.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/services/home_widget_bridge.dart';
import 'package:admin/domain/focus_filter.dart';

/// Whether this device has the Focus filter: iPhone and iPad from iOS 17,
/// the Mac from macOS 14 (docs/focus-filter.md § Platforms). [system] is
/// `Platform.operatingSystemVersion` ("Version 17.2 (Build 21C52)");
/// unreadable counts as yes, as the native side answers nothing where it
/// can't.
bool focusFilterSupported({
  TargetPlatform? platform,
  String Function()? system,
}) {
  if (kIsWeb) return false;
  final floor = switch (platform ?? defaultTargetPlatform) {
    TargetPlatform.iOS => 17,
    TargetPlatform.macOS => 14,
    _ => null,
  };
  if (floor == null) return false;
  final text = (system ?? hostSystemDescription)();
  final match = RegExp(r'^Version (\d+)\.').firstMatch(text);
  final major = match == null ? null : int.tryParse(match.group(1)!);
  return major == null || major >= floor;
}

/// The Focus filter's state in the app (docs/focus-filter.md): what the
/// filter names ([filter], read from the native file), what the app did
/// about this activation (the device preference
/// `DevicePrefKeys.focusFilterHandled`), and the banner's offer.
///
/// It never switches on its own: `FocusFilterBanner` in the shell does,
/// through `switchCompanyGuarded`, with a `BuildContext` for its prompts.
class FocusFilterController extends ChangeNotifier {
  FocusFilterController({
    required HomeWidgetBridge bridge,
    required DevicePrefsStore prefs,
    required ValueListenable<AuthSession?> session,
    bool? supported,
    AppLifecycleState? Function()? lifecycle,
  }) : _bridge = bridge,
       _prefs = prefs,
       _session = session,
       supported = supported ?? focusFilterSupported(),
       _lifecycle =
           lifecycle ?? (() => WidgetsBinding.instance.lifecycleState) {
    _companyId = session.value?.currentCompanyId;
    _userId = session.value?.userId;
    _session.addListener(_onSession);
    _prefs.addListener(notifyListeners);
  }

  final HomeWidgetBridge _bridge;
  final DevicePrefsStore _prefs;
  final ValueListenable<AuthSession?> _session;
  final AppLifecycleState? Function() _lifecycle;

  /// This device has the Focus filter (iOS 17, macOS 14).
  final bool supported;

  StreamSubscription<void>? _changes;
  String? _companyId;
  String? _userId;
  bool _read = false;
  bool _disposed = false;

  FocusFilter _filter = FocusFilter.none;

  /// What the Focus filter names now.
  FocusFilter get filter => _filter;

  /// The current activation reached the app while it was away (killed,
  /// suspended, or on the Mac not the frontmost app): applied silently when
  /// nothing would ask. One that arrived in front, or that was ever offered
  /// (kept in the handled record, so a restart can't turn an offer into a
  /// silent switch), only ever offers.
  bool get arrivedWhileAway {
    final h = _handled;
    if (h != null && h.covers(_filter) && h.offered) return false;
    return _arrivedWhileAway;
  }

  bool _arrivedWhileAway = true;

  /// The banner's offer for the current activation, or null.
  ({int seq, FocusFilterWait wait})? _offer;

  /// Starts listening to the native side; reads the filter once.
  void start() {
    if (!supported || _changes != null) return;
    // A change the intent just wrote is read as written: reconciling it with
    // the system's record then could read that record before it moved.
    _changes = _bridge.focusChanged.listen(
      (_) => unawaited(refresh(reconcile: false)),
    );
    unawaited(refresh());
  }

  /// Whether the user is looking at the app: resumed, or on iPhone and iPad
  /// inactive (Control Center or Notification Center pulled over it, where a
  /// Focus is often turned on). On the Mac inactive means another app is in
  /// front.
  bool _inFront() {
    final state = _lifecycle();
    if (state == AppLifecycleState.resumed) return true;
    return state == AppLifecycleState.inactive &&
        defaultTargetPlatform == TargetPlatform.iOS;
  }

  /// Reads the filter again. [inFront] says whether a change found now
  /// arrived while the user was looking: by default, whether the app is in
  /// front. The first read of a launch always counts as away. [reconcile]
  /// lets the native side heal its file from the system's own record first
  /// (launch and resume only).
  Future<void> refresh({bool? inFront, bool reconcile = true}) async {
    if (!supported) return;
    final front = inFront ?? _inFront();
    final next = await _bridge.focusFilter(reconcile: reconcile);
    if (_disposed || next == null) return;
    final first = !_read;
    _read = true;
    if (next.seq == _filter.seq && next.companyId == _filter.companyId) {
      if (next.name != _filter.name) {
        _filter = next;
        notifyListeners();
      }
      return;
    }
    _filter = next;
    _arrivedWhileAway = first || !front;
    _offer = null;
    notifyListeners();
  }

  FocusFilterHandled? get _handled =>
      FocusFilterHandled.decode(_prefs.read(DevicePrefKeys.focusFilterHandled));

  /// The filter's company, when it is one of the session's.
  AuthCompany? get target {
    final session = _session.value;
    if (!supported || session == null || !_filter.isOn) return null;
    for (final c in session.companies) {
      if (c.id == _filter.companyId) return c;
    }
    return null;
  }

  /// How many companies the session lists.
  int get companyCount => _session.value?.companies.length ?? 0;

  /// The filter names a company of this session, and there is more than one
  /// to choose between: the switcher shows its row.
  bool get applies => target != null && companyCount > 1;

  /// The filter names a company this session doesn't have (signed in as
  /// someone else, or a company since left): Device Settings says so, and
  /// nothing else does.
  bool get namesUnknownCompany =>
      supported && _filter.isOn && _session.value != null && target == null;

  /// The user chose otherwise for this activation (Not now, Show all, Undo,
  /// a switch of their own): the switcher lists every company, and nothing
  /// is offered until the Focus changes.
  bool get paused {
    final h = _handled;
    return applies && h != null && h.covers(_filter) && h.paused;
  }

  /// The filter is on and not paused: the switcher lists only its company.
  bool get limitsSwitcher => applies && !paused;

  /// The current activation still wants the app moved to [target].
  bool get wantsSwitch {
    final t = target;
    if (t == null || !applies) return false;
    // A store that didn't load can't say this activation was applied: never
    // risk switching again after a restart.
    if (!_prefs.loadSucceeded) return false;
    final h = _handled;
    if (h != null && h.covers(_filter) && h.settled) return false;
    return _session.value?.currentCompanyId != t.id;
  }

  /// The banner shows: an offer made for this activation that still wants
  /// its switch.
  FocusFilterWait? get offer {
    final o = _offer;
    return o != null && o.seq == _filter.seq && wantsSwitch ? o.wait : null;
  }

  /// Shows the banner for this activation, and records that it was offered,
  /// so it is never switched silently, even after a restart.
  Future<void> offerSwitch(FocusFilterWait wait) async {
    _offer = (seq: _filter.seq, wait: wait);
    notifyListeners();
    final h = _handled;
    if (h != null && h.covers(_filter) && h.offered) return;
    await _record(paused: false, offered: true, keepOffer: true);
  }

  /// The switch for this activation is done, or there was nothing to do.
  Future<void> markApplied() => _record(paused: false);

  /// Not now, Show all, Undo: the switcher lists every company and nothing
  /// is offered until the Focus changes.
  Future<void> pause() => _record(paused: true);

  /// Turn back on: the filter applies again, and offers its switch if the
  /// app is in another company.
  Future<void> turnBackOn() async {
    _arrivedWhileAway = false;
    // Offered, never silent: the user is looking at the app.
    await _record(paused: false, offered: true);
  }

  Future<void> _record({
    required bool paused,
    bool offered = false,
    bool keepOffer = false,
  }) async {
    if (!_filter.isOn) return;
    if (!keepOffer) _offer = null;
    await _prefs.write(
      DevicePrefKeys.focusFilterHandled,
      FocusFilterHandled(
        seq: _filter.seq,
        companyId: _filter.companyId,
        paused: paused,
        offered: offered,
      ).encode(),
    );
    notifyListeners();
  }

  /// A company switch, whoever made it. Into the filter's company it applies
  /// this activation; anywhere else, while the filter is on and not paused,
  /// it is the user's own choice, which wins until the Focus changes.
  void _onSession() {
    final session = _session.value;
    final before = _companyId;
    final sameUser = session != null && session.userId == _userId;
    _companyId = session?.currentCompanyId;
    _userId = session?.userId;
    if (session == null || before == null || !sameUser) {
      notifyListeners();
      return;
    }
    final now = session.currentCompanyId;
    if (now == before || !applies) {
      notifyListeners();
      return;
    }
    final h = _handled;
    final isPaused = h != null && h.covers(_filter) && h.paused;
    if (now == _filter.companyId) {
      if (!isPaused) unawaited(markApplied());
    } else if (!isPaused) {
      unawaited(pause());
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _session.removeListener(_onSession);
    _prefs.removeListener(notifyListeners);
    unawaited(_changes?.cancel());
    super.dispose();
  }
}
