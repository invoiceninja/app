// The app's own runner and system tray, with nothing else of the app: no
// sign-in, no store, and a timer that is made up. Built with `-t` for
// check_windows.ps1, which opens its menu and closes its window, and checks
// the ninja is drawn and put on the icon with the window hidden. Logs to
// $NINJA_TRAY_SMOKE_LOG.
import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:admin/app/menu_bar/linux_tray_host_io.dart';
import 'package:admin/app/menu_bar/ninja/ninja_icon_renderer.dart';
import 'package:admin/app/menu_bar/tray_bridge.dart';
import 'package:admin/app/menu_bar/tray_host.dart';
import 'package:admin/app/menu_bar/tray_ninja.dart';
import 'package:admin/app/native_window.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(NativeWindow.instance.listenForNativeEvents());
  final path = Platform.environment['NINJA_TRAY_SMOKE_LOG'];
  void log(String line) {
    // Windows gives a window's program nowhere to write.
    if (Platform.isLinux) stdout.writeln(line);
    if (path != null) {
      File(
        path,
      ).writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
    }
  }

  if (Platform.isLinux) {
    // Where a second copy finds this one; the app's own store is there by now.
    Directory(
      '${Platform.environment['HOME']}/.local/share/'
      'com.invoiceninja.InvoiceNinja',
    ).createSync(recursive: true);
  }

  final now = DateTime.now().millisecondsSinceEpoch;
  Map<String, Object?> state({
    bool visible = true,
    bool running = true,
    int timers = 1,
  }) => {
    'visible': visible,
    'companyId': 'co',
    'locked': false,
    'rtl': false,
    'military': true,
    'locale': 'en',
    'canCreate': true,
    'timers': [
      if (visible && running)
        for (var i = 0; i < timers; i++)
          {
            'id': 'a$i',
            'title':
                Platform.environment['NINJA_TRAY_SMOKE_TITLE'] ??
                'Logo_design & more $i',
            'subtitle': 'Blue Door Café',
            'since': now - 5045000,
            'canStop': true,
            'editing': false,
          },
    ],
    'recents': [
      {'id': 'b', 'title': 'Website redesign'},
    ],
    'due': null,
    'totals': [
      {
        'label': 'Today',
        'start': now - 40000000,
        'end': now + 40000000,
        'ended': false,
        'seconds': 14400,
        'earlierLabel': null,
        'earlier': null,
      },
    ],
    'totalChoices': [
      {'id': 'today', 'title': 'Today', 'on': true},
      {'id': 'thisWeek', 'title': 'This Week', 'on': false},
    ],
    'compare': false,
    'canCompare': true,
    'strings': {
      'stop': 'Stop',
      'stopAll': 'Stop All',
      'view': 'View Task',
      'switchTo': 'Switch To',
      'startAnother': 'Start Another',
      'recent': 'Recent',
      'resume': 'Resume {task}',
      'newTask': 'New Task',
      'showTotals': 'Show Totals',
      'compare': 'Compare',
      'open': 'Open Invoice Ninja',
      'settings': 'Settings',
      'quit': 'Quit',
      'quitKeepRunning': 'Quit and Keep Timer Running',
      'trayHint': 'Still running',
      'question': 'What are you working on?',
    },
  };

  var hinted = false;
  late final TrayBridge bridge;

  /// With the window hidden, as it is while a timer runs: another timer
  /// starts (a switch, which plays a move), and the first is left running.
  Future<void> whileHidden() async {
    log('HIDDEN DRAWING');
    await bridge.update(state(timers: 2));
    await Future<void>.delayed(const Duration(milliseconds: 2500));
    await bridge.update(state());
    await Future<void>.delayed(const Duration(milliseconds: 500));
    log('HIDDEN DONE');
  }

  bridge = TrayBridge(
    host: _LoggingHost(
      Platform.isLinux ? linuxTrayHost() : ChannelTrayHost(),
      log,
    ),
    ask: ({required question, note = ''}) async => 'Named',
    hintShown: ({required recording}) => hinted,
    setHintShown: ({required recording}) async {
      log('CLOSED');
      hinted = true;
      unawaited(whileHidden());
    },
    // A CI machine may have Windows' animations off: the moves are what is
    // being checked.
    reducedMotion: () => false,
  );
  bridge.listen((method, arguments) async {
    log('CHOICE $method ${arguments['id'] ?? ''}'.trim());
    switch (method) {
      case 'stop':
        unawaited(bridge.update(state(running: false)));
      case 'start':
        unawaited(bridge.update(state()));
    }
    return null;
  });
  if (Platform.isLinux) {
    // Wayland lets nobody else close a window.
    ProcessSignal.sigusr1.watch().listen(
      (_) => const MethodChannel(
        'invoice_ninja/native_window',
      ).invokeMethod<void>('close'),
    );
  }
  AppLifecycleListener(
    onStateChange: (state) => log('LIFECYCLE ${state.name}'),
    onExitRequested: () async {
      log('EXIT ASKED');
      return AppExitResponse.exit;
    },
  );
  runApp(
    const ColoredBox(
      color: Color(0xFF2255AA),
      child: Center(
        child: Text(
          'Invoice Ninja',
          textDirection: TextDirection.ltr,
          style: TextStyle(fontSize: 60, color: Color(0xFFFFFFFF)),
        ),
      ),
    ),
  );
  WidgetsBinding.instance.addPostFrameCallback((_) async {
    // Every state it can be in, before it settles into one.
    for (final next in [
      state(),
      state(timers: 3),
      state(running: false),
      state(visible: false),
      state(),
    ]) {
      await bridge.update(next);
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    log('READY');
    // check_windows_crash.ps1: crash as a user who allows crash reports
    // would, and leave the report to be found (docs/windows-hang-reports.md).
    if (Platform.environment['NINJA_CRASH_SMOKE'] == '1') {
      await const MethodChannel(
        'invoice_ninja/hang_watchdog',
      ).invokeMethod<Object?>('ping', {'report': true, 'framePending': false});
      log('CRASHING');
      // A native library reading address zero, as a crash in a driver or the
      // database is: strlen(NULL) in the C runtime.
      DynamicLibrary.open('ucrtbase.dll').lookupFunction<
        IntPtr Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('strlen')(nullptr);
      log('STILL HERE');
    }
  });
}

/// The tray as it is, saying what the ninja's frames came to.
class _LoggingHost implements TrayHost {
  _LoggingHost(this._host, this._log);

  final TrayHost _host;
  final void Function(String line) _log;

  @override
  bool get keeps => _host.keeps;

  @override
  Future<void> send(String method, [Object? arguments]) =>
      _host.send(method, arguments);

  @override
  void listen(
    Future<Object?> Function(String method, Object? arguments)? onCall,
  ) => _host.listen(
    onCall == null
        ? null
        : (method, arguments) {
            if (method == 'iconSpec') _log('SPEC $arguments');
            return onCall(method, arguments);
          },
  );

  @override
  Future<TrayIconSpec?> iconSpec() async {
    final spec = await _host.iconSpec();
    _log('SPEC $spec');
    return spec;
  }

  /// `ICON <size> opaque=<pixels> set`: the frame was drawn, has the disc in
  /// it, and the tray took it.
  @override
  Future<void> icon(List<NinjaFrame> images) async {
    final image = images.first;
    var opaque = 0;
    for (var i = 3; i < image.rgba.length; i += 4) {
      if (image.rgba[i] == 255) opaque++;
    }
    try {
      await _host.icon(images);
      _log('ICON ${image.width} opaque=$opaque set');
    } catch (e) {
      _log('ICON FAILED $e');
      rethrow;
    }
  }
}
