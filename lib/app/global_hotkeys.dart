import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';

import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/domain/hotkeys/global_hotkey.dart';

final _log = Logger('GlobalHotkeys');

/// The platform this desktop build registers global shortcuts on, or null
/// where there are none (web, phones).
HotkeyPlatform? get currentHotkeyPlatform {
  if (kIsWeb) return null;
  return switch (defaultTargetPlatform) {
    TargetPlatform.macOS => HotkeyPlatform.mac,
    TargetPlatform.windows => HotkeyPlatform.windows,
    TargetPlatform.linux => HotkeyPlatform.linux,
    _ => null,
  };
}

/// How the system answered an action's shortcut.
enum HotkeyStatus {
  /// Registered: it works while another app is in front.
  active,

  /// The system or another app holds the chord.
  taken,

  /// None set (cleared, or quick entry's default).
  off,

  /// The desktop can't register one (Linux, docs/global-hotkeys.md): the
  /// user binds the command in their system's keyboard settings instead.
  unsupported,
}

/// Desktop-wide shortcuts (docs/global-hotkeys.md): registered with the
/// system by the runner over `invoice_ninja/hotkeys` — Carbon
/// `RegisterEventHotKey` on a Mac (no Accessibility permission), Windows'
/// `RegisterHotKey` — from `DevicePrefKeys.globalHotkeys`, again whenever it
/// changes. A press, or on Linux a `--toggle-timer` / `--log-time` command
/// run while the app is open, comes back as `pressed` and runs [onAction].
class GlobalHotkeys {
  GlobalHotkeys({
    required this.prefs,
    required this.onAction,
    MethodChannel? channel,
    HotkeyPlatform? platform,
  }) : _channel = channel ?? const MethodChannel(channelName),
       platform = platform ?? currentHotkeyPlatform;

  static const String channelName = 'invoice_ninja/hotkeys';

  final DevicePrefsStore prefs;
  final Future<void> Function(HotkeyAction action) onAction;
  final HotkeyPlatform? platform;
  final MethodChannel _channel;

  /// Each action's standing with the system, for the settings card.
  final ValueNotifier<Map<HotkeyAction, HotkeyStatus>> status = ValueNotifier(
    const {},
  );

  String? _registered;

  GlobalHotkeyPrefs get choices =>
      GlobalHotkeyPrefs.decode(prefs.read(DevicePrefKeys.globalHotkeys));

  void start() {
    if (platform == null) return;
    _channel.setMethodCallHandler(_onCall);
    prefs.addListener(_sync);
    unawaited(_sync());
  }

  void dispose() {
    if (platform == null) return;
    prefs.removeListener(_sync);
    _channel.setMethodCallHandler(null);
    status.dispose();
  }

  Future<Object?> _onCall(MethodCall call) async {
    if (call.method != 'pressed') return null;
    final id = (call.arguments as Map?)?['action'];
    final action = HotkeyAction.values.where((a) => a.id == id).firstOrNull;
    if (action == null) return null;
    try {
      await onAction(action);
    } catch (e, st) {
      _log.warning('global shortcut "$id" failed', e, st);
    }
    return null;
  }

  /// Hands the runner the chords as they stand: each action with its keys,
  /// or none. Only when they changed.
  Future<void> _sync() async {
    final p = platform;
    if (p == null) return;
    final c = choices;
    final hotkeys = [
      for (final a in HotkeyAction.values)
        if (c.of(a, p) case final h?)
          {
            'action': a.id,
            'key': h.key,
            'ctrl': h.ctrl,
            'alt': h.alt,
            'shift': h.shift,
            'meta': h.meta,
          },
    ];
    final encoded = hotkeys.toString();
    if (encoded == _registered) return;
    _registered = encoded;
    Map<Object?, Object?>? answer;
    try {
      answer = await _channel.invokeMethod<Map<Object?, Object?>>('register', {
        'hotkeys': hotkeys,
      });
    } on MissingPluginException {
      answer = null;
    } on PlatformException catch (e) {
      _log.warning('registering global shortcuts failed', e);
      answer = null;
    }
    status.value = {
      for (final a in HotkeyAction.values)
        a: c.of(a, p) == null
            ? HotkeyStatus.off
            : p == HotkeyPlatform.linux || answer?['supported'] == false
            ? HotkeyStatus.unsupported
            // A runner that couldn't answer: not registered, whatever why.
            : answer?[a.id] == true
            ? HotkeyStatus.active
            : HotkeyStatus.taken,
    };
  }

  /// Sets [action]'s chord (null clears it).
  Future<void> set(HotkeyAction action, GlobalHotkey? hotkey) async {
    await prefs.write(
      DevicePrefKeys.globalHotkeys,
      choices.set(action, hotkey).encode(),
    );
    // Registered again now, not only once the store says it changed.
    await _sync();
  }

  /// Puts [action] back on its default.
  Future<void> reset(HotkeyAction action) async {
    await prefs.write(
      DevicePrefKeys.globalHotkeys,
      choices.reset(action).encode(),
    );
    await _sync();
  }
}
