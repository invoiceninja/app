import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';

import 'package:admin/domain/focus_filter.dart';
import 'package:admin/domain/home_widgets/widget_command.dart';
import 'package:admin/domain/home_widgets/widget_snapshot.dart';

final _log = Logger('HomeWidgetBridge');

/// What the native side says is on the user's home screens.
class InstalledWidgets {
  const InstalledWidgets({
    this.kinds = const {},
    this.companyIds = const {},
    this.periods = const {},
    this.watch = false,
    this.tile = false,
  });

  static const InstalledWidgets none = InstalledWidgets();

  final Set<WidgetKind> kinds;

  /// Companies a widget is pinned to. A widget on "Current company" adds
  /// nothing here; it follows the active one.
  final Set<String> companyIds;
  final Set<WidgetPeriod> periods;

  /// A watch app is installed on a paired watch and wants the timer
  /// (docs/watch-apps.md): iOS `WCSession.isWatchAppInstalled`, Android the
  /// Wear relay's capability check. Not a widget: [isEmpty] ignores it.
  final bool watch;

  /// Android's Quick Settings tile "Task timer" is in the user's tiles
  /// (docs/timer-everywhere.md § The Quick Settings tile): the timer block is
  /// filled for it with the notification off too. Not a widget: [isEmpty]
  /// ignores it.
  final bool tile;

  bool get isEmpty => kinds.isEmpty;

  static InstalledWidgets fromChannel(Object? raw) {
    if (raw is! Map) return none;
    Set<String> strings(Object? v) => v is List
        ? {
            for (final s in v)
              if (s is String && s.isNotEmpty) s,
          }
        : const {};
    return InstalledWidgets(
      kinds: {
        for (final k in strings(raw['kinds']))
          if (WidgetKind.fromWire(k) case final kind?) kind,
      },
      companyIds: strings(raw['companyIds']),
      periods: {
        for (final p in strings(raw['periods']))
          if (WidgetPeriod.fromWire(p) case final period?) period,
      },
      watch: raw['watch'] == true,
      tile: raw['tile'] == true,
    );
  }
}

/// [HomeWidgetBridge.siriPhrases]' answer.
class SiriPhrases {
  const SiriPhrases({required this.language, required this.phrases});

  static const SiriPhrases none = SiriPhrases(language: '', phrases: []);

  /// The phrase files' language (`fr`, `zh-Hans`), or empty when unknown.
  final String language;
  final List<SiriPhrase> phrases;
}

class SiriPhrase {
  const SiriPhrase({required this.text, this.mayAskApp = false});

  final String text;

  /// Siri may answer it with "Invoice Ninja or Wallet?" (an invoice).
  final bool mayAskApp;
}

/// The app's half of the home-screen widgets: writes the snapshot they read,
/// asks which are installed, and takes the commands they queued. The native
/// halves live in `ios/HomeWidgets/` (iOS and macOS) and the Android
/// `homewidgets` package — see `docs/home-screen-widgets.md`.
///
/// Every call is a no-op where there are no widgets (web, Windows, Linux) and
/// survives a platform that has not registered the channel (a test, a build
/// without the native half): a widget must never take the app down.
class HomeWidgetBridge {
  HomeWidgetBridge({MethodChannel? channel, bool? supported})
    : _channel = channel ?? const MethodChannel(kChannelName),
      supported = supported ?? _platformSupported();

  static const String kChannelName = 'invoice_ninja/home_widgets';

  final MethodChannel _channel;

  /// Whether this platform has home-screen widgets at all.
  final bool supported;

  final StreamController<void> _commandsQueued =
      StreamController<void>.broadcast();
  final StreamController<void> _widgetsChanged =
      StreamController<void>.broadcast();
  final StreamController<void> _focusChanged =
      StreamController<void>.broadcast();

  /// How long a native call may take. `signOut` is awaited inside the logout
  /// hooks, and a handler that never replied would hang the sign-out.
  static const Duration kCallTimeout = Duration(seconds: 5);

  bool _listening = false;

  Future<Object?> Function()? _onDrainCommands;

  /// Answers the native side's `drainCommands` — the commands-only path an
  /// Android short service runs on the app's one engine after a Stop from the
  /// notification or the wrist (docs/timer-everywhere.md, decision D3). Its
  /// reply is the drain's result, which the service shows as "Syncing" until
  /// it says synced.
  set onDrainCommands(Future<Object?> Function()? handler) {
    _onDrainCommands = handler;
    _listen();
  }

  Future<void> Function()? _onWatchLook;

  /// Answers a watch app's `look` (decision D3) while the app runs: the
  /// publisher writes the projection again.
  set onWatchLook(Future<void> Function()? handler) {
    _onWatchLook = handler;
    _listen();
  }

  /// Fires when a widget queued a command while the app was running (macOS,
  /// or an Android widget tapped with the app in the background).
  ///
  /// The native side is listened to from the first read, not from
  /// construction: `Services.build` runs before a test has a binding, and a
  /// channel handler set then asserts.
  Stream<void> get commandsQueued {
    _listen();
    return _commandsQueued.stream;
  }

  /// Fires when a widget was placed or reconfigured — it may show a company
  /// or a period nothing has fetched yet.
  Stream<void> get widgetsChanged {
    _listen();
    return _widgetsChanged.stream;
  }

  /// Fires when the Focus filter's intent wrote a change while the app was
  /// running (docs/focus-filter.md): read it with [focusFilter].
  Stream<void> get focusChanged {
    _listen();
    return _focusChanged.stream;
  }

  void _listen() {
    if (supported && !_listening) {
      _listening = true;
      _channel.setMethodCallHandler(_onNativeCall);
    }
  }

  static bool _platformSupported() {
    if (kIsWeb) return false;
    return switch (defaultTargetPlatform) {
      TargetPlatform.iOS ||
      TargetPlatform.android ||
      TargetPlatform.macOS => true,
      _ => false,
    };
  }

  Future<Object?> _onNativeCall(MethodCall call) async {
    switch (call.method) {
      case 'commandsQueued':
        _commandsQueued.add(null);
      case 'widgetsChanged':
        _widgetsChanged.add(null);
      case 'focusChanged':
        _focusChanged.add(null);
      case 'drainCommands':
        return await _onDrainCommands?.call();
      case 'watchLook':
        // A watch app opened and asks for a fresh look (decision D3): the
        // projection is rewritten from the cache now.
        await _onWatchLook?.call();
    }
    return null;
  }

  /// Replaces the snapshot file and reloads the widgets of [reload] kinds —
  /// all of them when null. The file is written atomically by the native side.
  /// Returns whether it was written — a caller must not treat a failed write
  /// as delivered, or an identical snapshot is never sent again.
  ///
  /// [timer] says the snapshot's `timer` block changed: the native side then
  /// updates the Live Activity or the timer notification from it
  /// (docs/timer-everywhere.md), which no widget reload reaches.
  ///
  /// [watch] is a new watch projection (docs/watch-apps.md): the native side
  /// keeps it as `watch.json` and relays it to the watch app verbatim.
  Future<bool> write(
    Map<String, Object?> snapshot, {
    Set<WidgetKind>? reload,
    bool timer = false,
    Map<String, Object?>? watch,
  }) async => (await _call<void>('write', {
    'json': jsonEncode(snapshot),
    if (reload != null) 'reload': [for (final k in reload) k.wire],
    if (timer) 'timer': true,
    if (watch != null) 'watch': jsonEncode(watch),
  })).ok;

  /// The placed widgets, or null when the native side didn't answer — which
  /// is "unknown", never "none": read as none it would write a snapshot with
  /// no figures and no timers, and blank every widget on the screen.
  Future<InstalledWidgets?> installed() async {
    final (:ok, :value) = await _call<Object?>('installed');
    return ok ? InstalledWidgets.fromChannel(value) : null;
  }

  /// The commands waiting, oldest first. Unparseable ones are skipped (and
  /// left for [deleteAllCommands]).
  Future<List<({String fileId, WidgetCommand? command})>> takeCommands() async {
    final raw = await _invoke<Object?>('takeCommands');
    if (raw is! List) return const [];
    final out = <({String fileId, WidgetCommand? command})>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final fileId = item['fileId'];
      if (fileId is! String || fileId.isEmpty) continue;
      Object? decoded;
      try {
        final json = item['json'];
        decoded = json is String ? jsonDecode(json) : null;
      } on FormatException {
        decoded = null;
      }
      out.add((
        fileId: fileId,
        // A watch's command the app can't read is still answered
        // (docs/watch-apps.md): refused, by its id.
        command: WidgetCommand.read(decoded, fileId),
      ));
    }
    return out;
  }

  /// Asks the launcher to place a [kind] widget (Android, where the launcher
  /// supports it). False when it can't — the user then adds it from
  /// the home screen; iOS never can.
  Future<bool> pin(WidgetKind kind) async =>
      (await _invoke<bool>('pin', {'kind': kind.wire})) ?? false;

  /// A few of the app's Siri phrases (iPhone), as Siri hears them: in the
  /// phone's language ([SiriPhrases.language], a BCP 47 tag), from the app's
  /// own phrase files, with the app's name filled in. Empty where there are
  /// none or the native side can't say.
  ///
  /// No [kCallTimeout]: nothing waits on it but a settings card, which shows
  /// its title and fills the phrases in when they come.
  Future<SiriPhrases> siriPhrases() async {
    if (!supported) return SiriPhrases.none;
    Object? raw;
    try {
      raw = await _channel.invokeMethod<Object?>('siriPhrases');
    } on MissingPluginException {
      return SiriPhrases.none;
    } on PlatformException {
      return SiriPhrases.none;
    }
    if (raw is! Map) return SiriPhrases.none;
    final language = raw['language'];
    final phrases = raw['phrases'];
    return SiriPhrases(
      language: language is String ? language : '',
      phrases: [
        if (phrases is List)
          for (final p in phrases)
            if (p is Map &&
                p['text'] is String &&
                (p['text'] as String).trim().isNotEmpty)
              SiriPhrase(
                text: (p['text'] as String).trim(),
                mayAskApp: p['mayAskApp'] == true,
              ),
      ],
    );
  }

  /// What the Focus filter names now (docs/focus-filter.md), after the
  /// native side reconciled its file with the system's record. Null where
  /// there is no Focus filter (below iOS 17 / macOS 14, Android) or the
  /// native side didn't answer: unknown, never "off".
  ///
  /// [reconcile] false skips the native side's heal from the system's record:
  /// a read the intent's own notification asked for reads the file as the
  /// intent just wrote it.
  Future<FocusFilter?> focusFilter({bool reconcile = true}) async {
    if (!supported || defaultTargetPlatform == TargetPlatform.android) {
      return null;
    }
    final (:ok, :value) = await _call<Object?>('focusFilter', {
      'reconcile': reconcile,
    });
    if (!ok || value is! Map || value['supported'] != true) return null;
    return FocusFilter.fromChannel(value);
  }

  Future<void> deleteCommand(String fileId) =>
      _invoke<void>('deleteCommand', {'fileId': fileId});

  Future<void> deleteAllCommands() => _invoke<void>('deleteAllCommands');

  Future<T?> _invoke<T>(String method, [Map<String, Object?>? args]) async =>
      (await _call<T>(method, args)).value;

  /// [method]'s answer, and whether there was one: a timeout, a platform
  /// error or a missing native half is `ok: false`.
  Future<({bool ok, T? value})> _call<T>(
    String method, [
    Map<String, Object?>? args,
  ]) async {
    if (!supported) return (ok: false, value: null);
    try {
      final value = await _channel
          .invokeMethod<T>(method, args)
          .timeout(kCallTimeout);
      return (ok: true, value: value);
    } on MissingPluginException {
      return (ok: false, value: null);
    } on TimeoutException {
      _log.warning('Home widget call $method timed out');
      return (ok: false, value: null);
    } on PlatformException catch (e, st) {
      _log.warning('Home widget call $method failed', e, st);
      return (ok: false, value: null);
    }
  }

  void dispose() {
    if (_listening) _channel.setMethodCallHandler(null);
    unawaited(_commandsQueued.close());
    unawaited(_widgetsChanged.close());
    unawaited(_focusChanged.close());
  }
}
