import 'dart:async';
import 'dart:ui' as ui;

import 'package:dbus/dbus.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';

import 'package:admin/app/menu_bar/ninja/ninja_icon_renderer.dart';
import 'package:admin/app/menu_bar/tray_host.dart';
import 'package:admin/app/menu_bar/tray_ninja.dart';
import 'package:admin/data/services/status_notifier.dart';

final _log = Logger('LinuxTray');

TrayHost linuxTrayHost() => LinuxTrayHost();

/// The system tray on Linux (docs/menu-bar-timer.md): the icon and menu go over
/// D-Bus ([StatusNotifier]), and the window's part to
/// `linux/runner/my_application.cc`.
class LinuxTrayHost implements TrayHost {
  LinuxTrayHost({
    MethodChannel? window,
    DBusClient Function()? connect,
    Future<List<TrayPixmap>> Function(String mood)? icons,
    this.sizes = defaultSizes,
  }) : _window = window ?? const MethodChannel('invoice_ninja/menu_bar_timer'),
       _connect = connect,
       _icons = icons ?? _bundledIcons;

  /// The sizes the ninja is drawn at, in pixels.
  final List<int> sizes;

  final MethodChannel _window;
  final DBusClient Function()? _connect;
  final Future<List<TrayPixmap>> Function(String mood) _icons;

  Future<Object?> Function(String method, Object? arguments)? _onCall;
  Map<Object?, Object?> _state = const {};
  StatusNotifier? _tray;
  bool _unavailable = false;
  bool? _keptRunning;
  final Map<String, List<TrayPixmap>> _loaded = {};

  /// The ninja as the app draws it, once it has; till then the bundled icons.
  List<TrayPixmap>? _drawn;

  /// Offered largest first: some trays take the first and shrink it. KDE's
  /// panel asks for 22, Ubuntu's 16 (32 at twice the scale), and 48 is for
  /// KDE's at twice.
  static const defaultSizes = [48, 32, 24, 22, 20, 16];

  /// Panels could be any colour: the disc keeps its grey ring on all of them.
  @override
  Future<TrayIconSpec?> iconSpec() async =>
      TrayIconSpec(sizes: sizes, darkBar: true);

  @override
  Future<void> icon(List<NinjaFrame> images) {
    _drawn = [for (final image in images) _argb(image)];
    return _enqueue(_draw);
  }

  /// As StatusNotifierItem has it: alpha first, big-endian.
  static TrayPixmap _argb(NinjaFrame image) {
    final rgba = image.rgba;
    final argb = Uint8List(rgba.length);
    for (var i = 0; i < rgba.length; i += 4) {
      argb[i] = rgba[i + 3];
      argb[i + 1] = rgba[i];
      argb[i + 2] = rgba[i + 1];
      argb[i + 3] = rgba[i + 2];
    }
    return TrayPixmap(image.width, argb);
  }

  /// One at a time, in order.
  Future<void> _queue = Future.value();

  @override
  bool get keeps => true;

  @override
  void listen(
    Future<Object?> Function(String method, Object? arguments)? onCall,
  ) {
    _onCall = onCall;
    _window.setMethodCallHandler(
      onCall == null ? null : (call) => onCall(call.method, call.arguments),
    );
    if (onCall == null) {
      _state = const {};
      unawaited(_enqueue(_draw));
    }
  }

  @override
  Future<void> send(String method, [Object? arguments]) {
    switch (method) {
      case 'tray':
        _state = arguments as Map? ?? const {};
        return _enqueue(_draw);
      case 'menuChanged':
        return _enqueue(() => _guarded(_tray?.menuChanged));
      case 'notify':
        return _notify(arguments as String? ?? '');
      default:
        return _window.invokeMethod<void>(method);
    }
  }

  Future<void> _enqueue(Future<void> Function() action) =>
      _queue = _queue.then((_) => action()).catchError((Object e) {
        _log.warning('system tray: $e');
      });

  Future<void> _draw() async {
    if (_state['visible'] != true) {
      final had = _tray != null;
      await _close();
      await _tellWindow();
      // Taken away, and with it the way back. Not when only the tray goes: that
      // happens each time GNOME locks, and opening the app is a way back too.
      if (had) await _window.invokeMethod<void>('showIfHidden');
      return;
    } else if (!_unavailable) {
      await _guarded(() async {
        final tray = _tray ??= await _open();
        final mood = _state['mood'] as String? ?? '';
        await tray.update(
          icon: _drawn ?? (_loaded[mood] ??= await _icons(mood)),
          tip: _state['tip'] as String? ?? '',
          label: _state['label'] as String? ?? '',
          rtl: _state['rtl'] == true,
        );
      });
    }
    await _tellWindow();
  }

  Future<StatusNotifier> _open() async {
    final tray = StatusNotifier(
      connect: _connect,
      menu: () async => [
        for (final row
            in await _onCall?.call('menu', null) as List? ?? const [])
          (row as Map).cast<String, Object?>(),
      ],
      onChosen: (key) => unawaited(_onCall?.call('chosen', key)),
      onActivated: () => unawaited(send('showWindow')),
      onOpened: () => unawaited(_onCall?.call('opened', null)),
      onShown: () => unawaited(_enqueue(_tellWindow)),
    );
    try {
      // A bus that takes the connection and never answers.
      await tray.open().timeout(const Duration(seconds: 5));
    } catch (_) {
      await tray.close();
      rethrow;
    }
    return tray;
  }

  Future<void> _close() async {
    final tray = _tray;
    _tray = null;
    if (tray != null) await _guarded(tray.close);
  }

  /// Whether closing the window hides it, which takes an icon to come back by.
  Future<void> _tellWindow() async {
    final shown = _tray?.isShown ?? false;
    final keep = shown && _state['keepsRunning'] == true;
    if (keep != _keptRunning) {
      _keptRunning = keep;
      await _window.invokeMethod<void>('keepRunning', keep);
    }
  }

  /// The desktop's side of this may do anything, or not be there at all.
  Future<void> _guarded(Future<void> Function()? action) async {
    if (action == null) return;
    try {
      await action();
    } catch (e, st) {
      // With no icon yet there is no bus to put it on, which won't change.
      if (_tray == null) _unavailable = true;
      _log.info('system tray: $e', e, st);
    }
  }

  Future<void> _notify(String text) async {
    DBusClient? client;
    try {
      client = (_connect ?? DBusClient.session)();
      await client.callMethod(
        destination: 'org.freedesktop.Notifications',
        path: DBusObjectPath('/org/freedesktop/Notifications'),
        interface: 'org.freedesktop.Notifications',
        name: 'Notify',
        values: [
          const DBusString('Invoice Ninja'),
          const DBusUint32(0),
          const DBusString('com.invoiceninja.InvoiceNinja'),
          const DBusString('Invoice Ninja'),
          DBusString(text),
          DBusArray.string(const []),
          DBusDict.stringVariant(const {
            'desktop-entry': DBusString('com.invoiceninja.InvoiceNinja'),
          }),
          const DBusInt32(-1),
        ],
      );
    } catch (e) {
      _log.info('not notified: $e');
    } finally {
      await client?.close();
    }
  }

  static Future<List<TrayPixmap>> _bundledIcons(String mood) async => [
    // Largest first: some take the first, and shrink it.
    for (final size in const [64, 48, 32, 24])
      await _pixmap('assets/tray/${mood}_$size.png', size),
  ];

  static Future<TrayPixmap> _pixmap(String asset, int size) async {
    final data = await rootBundle.load(asset);
    final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
    final image = (await codec.getNextFrame()).image;
    final rgba = (await image.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    ))!.buffer.asUint8List();
    image.dispose();
    codec.dispose();
    return _argb(NinjaFrame(size, size, rgba));
  }
}
