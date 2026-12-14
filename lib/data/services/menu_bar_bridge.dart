import 'package:flutter/services.dart';

/// The Dart end of `invoice_ninja/menu_bar_timer`
/// (`macos/Runner/NinjaMenuBarTimer.swift`, docs/menu-bar-timer.md).
class MenuBarBridge {
  MenuBarBridge({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('invoice_ninja/menu_bar_timer');

  final MethodChannel _channel;

  /// Draws [state], or takes the icon away (`visible: false`).
  Future<void> update(Map<String, Object?> state) =>
      _channel.invokeMethod<void>('update', state);

  /// Brings the app's window forward, reopening one the user closed.
  Future<void> showWindow() => _channel.invokeMethod<void>('showWindow');

  /// Withdraws the offer to stop when the computer slept: the app's "You
  /// were away" prompt has answered it (docs/idle-detection.md).
  Future<void> clearSleep() => _channel.invokeMethod<void>('clearSleep');

  /// What the user chose, and what to answer. Null stops listening.
  void listen(
    Future<Object?> Function(String method, Map<String, Object?> arguments)?
    onChoice,
  ) {
    _channel.setMethodCallHandler(
      onChoice == null
          ? null
          : (call) => onChoice(call.method, {
              for (final e in (call.arguments as Map? ?? const {}).entries)
                '${e.key}': e.value as Object?,
            }),
    );
  }
}
