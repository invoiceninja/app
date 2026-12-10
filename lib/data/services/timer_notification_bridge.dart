import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// What Android says about the timer notification
/// (docs/timer-everywhere.md): whether it may show at all, whether it shows as
/// a Live Update, and whether the user swiped it away.
@immutable
class TimerNotificationState {
  const TimerNotificationState({
    required this.permitted,
    this.promoted,
    this.hidden = false,
  });

  /// Notifications allowed for the app (Android 13+ asks).
  final bool permitted;

  /// A Live Update in the status bar (Android 16+); null before 16, where
  /// there is none.
  final bool? promoted;

  /// Swiped away: hidden until the timer changes.
  final bool hidden;

  static TimerNotificationState? fromChannel(Object? raw) {
    if (raw is! Map) return null;
    final permitted = raw['permitted'];
    if (permitted is! bool) return null;
    final promoted = raw['promoted'];
    return TimerNotificationState(
      permitted: permitted,
      promoted: promoted is bool ? promoted : null,
      hidden: raw['hidden'] == true,
    );
  }
}

/// The app's half of `invoice_ninja/timer_notification` (Android's
/// `TimerNotificationChannel`): the timer notification's state, the system's
/// permission prompt and its settings pages. Every call survives a platform
/// without the channel — a test, iOS — and answers null or false there.
class TimerNotificationBridge {
  TimerNotificationBridge({MethodChannel? channel, bool? supported})
    : _channel = channel ?? const MethodChannel(kChannelName),
      supported =
          supported ??
          (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

  static const String kChannelName = 'invoice_ninja/timer_notification';

  final MethodChannel _channel;
  final bool supported;

  /// The state now, or null when the native side didn't say.
  Future<TimerNotificationState?> state() async =>
      TimerNotificationState.fromChannel(await _invoke<Object?>('state'));

  /// Raises the system's notification prompt (Android 13+); whether
  /// notifications are allowed after it. Android answers at once, with no
  /// prompt, once the user has refused twice.
  Future<bool> requestPermission() async =>
      await _invoke<bool>('requestPermission') ?? false;

  /// Opens the app's notification settings, or Android 16's Live Updates
  /// switch for [promotion]. Whether a page opened.
  Future<bool> openSettings({bool promotion = false}) async =>
      await _invoke<bool>('openSettings', {
        'page': promotion ? 'promotion' : 'notifications',
      }) ??
      false;

  Future<T?> _invoke<T>(String method, [Map<String, Object?>? args]) async {
    if (!supported) return null;
    try {
      return await _channel
          .invokeMethod<T>(method, args)
          .timeout(const Duration(minutes: 5));
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } on TimeoutException {
      return null;
    }
  }
}
