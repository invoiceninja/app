import 'dart:async';

import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// How long the keyboard and mouse have been idle, on the desktop
/// (docs/idle-detection.md). Only the time since the last input is read,
/// never what it was. The one place the app reads activity from the system;
/// automatic timesheets will add to it.
abstract class ActivityMonitor {
  /// Seconds since the last keyboard or mouse input; null when this desktop
  /// can't say.
  Future<Duration?> idle();

  /// The one monitor the app uses (the idle host and the settings card).
  static final ActivityMonitor shared = forPlatform();

  /// The monitor for this platform: Mac and Windows over the runner's
  /// `invoice_ninja/activity` channel, Linux over GNOME's idle monitor, and
  /// nothing anywhere else.
  static ActivityMonitor forPlatform() {
    if (kIsWeb) return const NoActivityMonitor();
    return switch (defaultTargetPlatform) {
      TargetPlatform.macOS ||
      TargetPlatform.windows => ChannelActivityMonitor(),
      TargetPlatform.linux => LinuxActivityMonitor(),
      _ => const NoActivityMonitor(),
    };
  }
}

/// A platform that reads no activity: phones, the web.
class NoActivityMonitor implements ActivityMonitor {
  const NoActivityMonitor();
  @override
  Future<Duration?> idle() async => null;
}

/// Mac (`CGEventSource`) and Windows (`GetLastInputInfo`), in the runners.
class ChannelActivityMonitor implements ActivityMonitor {
  ChannelActivityMonitor({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('invoice_ninja/activity');

  final MethodChannel _channel;

  @override
  Future<Duration?> idle() async {
    try {
      final seconds = await _channel.invokeMethod<num>('idleSeconds');
      if (seconds == null || seconds < 0) return null;
      return Duration(milliseconds: (seconds * 1000).round());
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}

/// Linux: GNOME's `org.gnome.Mutter.IdleMonitor` on the session bus, on
/// X11 and Wayland alike. Elsewhere (another desktop, or a sandbox that may
/// not talk to it) there is no answer, and the setting says so.
class LinuxActivityMonitor implements ActivityMonitor {
  LinuxActivityMonitor({DBusClient Function()? connect})
    : _connect = connect ?? DBusClient.session;

  final DBusClient Function() _connect;
  DBusClient? _client;

  /// False once the monitor has refused: not asked again this run.
  bool _available = true;

  @override
  Future<Duration?> idle() async {
    if (!_available) return null;
    try {
      final client = _client ??= _connect();
      final object = DBusRemoteObject(
        client,
        name: 'org.gnome.Mutter.IdleMonitor',
        path: DBusObjectPath('/org/gnome/Mutter/IdleMonitor/Core'),
      );
      final reply = await object
          .callMethod(
            'org.gnome.Mutter.IdleMonitor',
            'GetIdletime',
            const [],
            replySignature: DBusSignature('t'),
          )
          .timeout(const Duration(seconds: 2));
      final ms = reply.returnValues.first.asUint64();
      return Duration(milliseconds: ms);
    } catch (_) {
      _available = false;
      final client = _client;
      _client = null;
      if (client != null) unawaited(client.close());
      return null;
    }
  }
}
