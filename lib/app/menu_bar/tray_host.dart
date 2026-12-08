import 'package:flutter/services.dart';

/// The far end of a `TrayBridge`: what draws the icon and its menu.
abstract interface class TrayHost {
  /// Whether it keeps the menu, and a time beside the icon, rather than asking
  /// for a menu as it opens and having nowhere for a time.
  bool get keeps;

  /// `tray`, `showWindow`, `quit`, `notify` or, when it [keeps] one,
  /// `menuChanged`.
  Future<void> send(String method, [Object? arguments]);

  /// `menu`, `chosen`, `closed` or `display`. Null stops listening.
  void listen(
    Future<Object?> Function(String method, Object? arguments)? onCall,
  );
}

/// `windows/runner/tray_timer.cpp`.
class ChannelTrayHost implements TrayHost {
  ChannelTrayHost([MethodChannel? channel])
    : _channel = channel ?? const MethodChannel('invoice_ninja/menu_bar_timer');

  final MethodChannel _channel;

  @override
  bool get keeps => false;

  @override
  Future<void> send(String method, [Object? arguments]) =>
      _channel.invokeMethod<void>(method, arguments);

  @override
  void listen(
    Future<Object?> Function(String method, Object? arguments)? onCall,
  ) => _channel.setMethodCallHandler(
    onCall == null ? null : (call) => onCall(call.method, call.arguments),
  );
}
