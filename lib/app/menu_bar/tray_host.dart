import 'package:flutter/services.dart';

import 'package:admin/app/menu_bar/ninja/ninja_icon_renderer.dart';
import 'package:admin/app/menu_bar/tray_ninja.dart';

/// The far end of a `TrayBridge`: what draws the icon and its menu.
abstract interface class TrayHost {
  /// Whether it keeps the menu, and a time beside the icon, rather than asking
  /// for a menu as it opens and having nowhere for a time.
  bool get keeps;

  /// `tray`, `showWindow`, `quit`, `notify` or, when it [keeps] one,
  /// `menuChanged`.
  Future<void> send(String method, [Object? arguments]);

  /// `menu`, `chosen`, `closed`, `display`, `opened` (the menu, where it isn't
  /// asked for as it opens) or `iconSpec` (the icon's size or bar changed,
  /// with what [iconSpec] answers). Null stops listening.
  void listen(
    Future<Object?> Function(String method, Object? arguments)? onCall,
  );

  /// What the icon is drawn at; null where it can't be drawn from here.
  Future<TrayIconSpec?> iconSpec();

  /// Puts [images], one for each of [iconSpec]'s sizes, on the icon.
  Future<void> icon(List<NinjaFrame> images);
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

  /// The taskbar's icon size at its display's scale, its colour, and whether
  /// Windows animates controls.
  @override
  Future<TrayIconSpec?> iconSpec() async =>
      TrayIconSpec.fromMap(await _channel.invokeMethod<Object?>('iconSpec'));

  /// The runner answers whether the taskbar took it.
  @override
  Future<void> icon(List<NinjaFrame> images) async {
    final image = images.single;
    final taken = await _channel.invokeMethod<bool>('icon', {
      'size': image.width,
      'rgba': image.rgba,
    });
    if (taken != true) throw StateError('the taskbar took no icon');
  }
}
