@TestOn('vm')
library;

import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/menu_bar/linux_tray_host_io.dart';
import 'package:admin/app/menu_bar/ninja/ninja_icon_renderer.dart';
import 'package:admin/app/menu_bar/ninja/ninja_pose.dart';
import 'package:admin/app/menu_bar/ninja/ninja_tray.dart';
import 'package:admin/app/menu_bar/tray_bridge.dart';
import 'package:admin/data/services/status_notifier.dart';

/// The Linux system tray over a real bus, with a desktop's part played here.

const _window = MethodChannel('test/linux_tray');
const _itemInterface = 'org.kde.StatusNotifierItem';
const _menuInterface = 'com.canonical.dbusmenu';

class _Watcher extends DBusObject {
  _Watcher() : super(DBusObjectPath('/StatusNotifierWatcher'));

  final List<(String sender, String path)> items = [];

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.name != 'RegisterStatusNotifierItem') {
      return DBusMethodErrorResponse.unknownMethod();
    }
    items.add((call.sender!, call.values.single.asString()));
    return DBusMethodSuccessResponse();
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late DBusServer server;
  late DBusAddress address;
  late DBusClient desktop;
  late _Watcher watcher;
  late LinuxTrayHost host;
  late List<(String, Object?)> toWindow;
  late List<(String, Object?)> calls;
  late List<Map<String, Object?>> rows;
  late bool hasBus;

  // On a Mac it has to be told who it is.
  DBusClient connect() =>
      DBusClient(address, authClient: DBusAuthClient(uid: '0'));

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 80));

  Future<void> startDesktop() async {
    watcher = _Watcher();
    await desktop.registerObject(watcher);
    await desktop.requestName('org.kde.StatusNotifierWatcher');
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('tray');
    server = DBusServer();
    address = await server.listenAddress(DBusAddress.unix(dir: dir));
    desktop = connect();
    toWindow = [];
    calls = [];
    hasBus = true;
    rows = [
      {'title': 'Logo_design', 'time': '1:30', 'key': ''},
      {'title': 'Stop', 'key': 'k1'},
      {'separator': true},
      {
        'title': 'Show Totals',
        'key': '',
        'rows': [
          {'title': 'Today', 'key': 'k2', 'checkable': true, 'checked': true},
        ],
      },
    ];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_window, (
      call,
    ) async {
      toWindow.add((call.method, call.arguments));
      return null;
    });
    host = LinuxTrayHost(
      window: _window,
      connect: () => hasBus ? connect() : throw StateError('no session bus'),
      // Small: on a Mac, the bus this runs on loses a message over 8 KB.
      sizes: const [22, 16],
      icons: (mood) async => [
        TrayPixmap(1, switch (mood) {
          'awake' => const [255, 1, 2, 3],
          _ => const [255, 9, 9, 9],
        }),
      ],
    );
    host.listen((method, arguments) async {
      calls.add((method, arguments));
      return method == 'menu' ? rows : null;
    });
  });

  tearDown(() async {
    host.listen(null);
    await settle();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(_window, null);
    await desktop.close();
    await server.close();
    await dir.delete(recursive: true);
  });

  Map<String, Object?> state({
    bool visible = true,
    bool keepsRunning = true,
    String mood = 'awake',
    String label = '0:00:01',
  }) => {
    'visible': visible,
    'keepsRunning': keepsRunning,
    'rtl': false,
    'mood': mood,
    'tip': '0:00 · Logo design',
    'label': label,
  };

  Future<void> show([Map<String, Object?>? to]) async {
    await host.send('tray', to ?? state());
    await settle();
  }

  DBusRemoteObject item([String path = '']) => DBusRemoteObject(
    desktop,
    name: watcher.items.last.$1,
    path: DBusObjectPath('${watcher.items.last.$2}$path'),
  );

  Future<DBusValue> property(String name) =>
      item().getProperty(_itemInterface, name);

  Future<List<DBusValue>> menu(String method, List<DBusValue> values) async =>
      (await item('/Menu').callMethod(_menuInterface, method, values)).values;

  Future<List<(int, Map<String, Object?>, List<DBusValue>)>> layout() async {
    final [_, root] = await menu('GetLayout', [
      const DBusInt32(0),
      const DBusInt32(-1),
      DBusArray.string(const []),
    ]);
    List<(int, Map<String, Object?>, List<DBusValue>)> read(
      Iterable<DBusValue> rows,
    ) => [
      for (final row in rows.map((r) => r.asVariant().asStruct()))
        (
          row[0].asInt32(),
          {
            for (final e in row[1].asStringVariantDict().entries)
              e.key: e.value.toNative(),
          },
          row[2].asArray().toList(),
        ),
    ];
    return read(root.asStruct()[2].asArray());
  }

  Future<void> click(int id) async {
    await menu('Event', [
      DBusInt32(id),
      const DBusString('clicked'),
      const DBusVariant(DBusInt32(0)),
      const DBusUint32(0),
    ]);
    await settle();
  }

  bool? keepsRunning() =>
      toWindow.where((c) => c.$1 == 'keepRunning').lastOrNull?.$2 as bool?;

  int shown() => toWindow.where((c) => c.$1 == 'showIfHidden').length;

  List<Object?> chosen() => [
    for (final c in calls)
      if (c.$1 == 'chosen') c.$2,
  ];

  test('the icon, its time and its tip', () async {
    await startDesktop();
    await show();
    expect(watcher.items, hasLength(1));
    expect((await property('Status')).asString(), 'Active');
    expect((await property('XAyatanaLabel')).asString(), '0:00:01');
    expect(
      (await property('ToolTip')).asStruct()[2].asString(),
      '0:00 · Logo design',
    );
    final pixmap = (await property('IconPixmap')).asArray().single.asStruct();
    expect(pixmap[0].asInt32(), 1);
    expect(pixmap[2].asByteArray(), [255, 1, 2, 3]);
    // How a desktop reads them.
    final all = await item().getAllProperties(_itemInterface);
    expect(all['Menu']!.asObjectPath().value, '${watcher.items.last.$2}/Menu');
  });

  test('only what changed is announced', () async {
    await startDesktop();
    await show();
    // As a desktop does, once it has the item.
    await property('IconPixmap');
    final signals = <String>[];
    final listening = DBusSignalStream(
      desktop,
      sender: watcher.items.last.$1,
    ).listen((s) => signals.add(s.name));
    await settle();
    await show(state(label: '0:00:02'));
    expect(signals, ['XAyatanaNewLabel']);
    await show(state(label: '0:00:02', mood: 'wary'));
    expect(signals, ['XAyatanaNewLabel', 'NewIcon']);
    await show(state(label: '0:00:02', mood: 'wary'));
    expect(signals, hasLength(2));
    await listening.cancel();
  });

  test('the menu, as the desktop reads it', () async {
    await startDesktop();
    await show();
    final top = await layout();
    expect(top[0].$2, containsPair('label', 'Logo__design: 1:30'));
    expect(top[0].$2, containsPair('enabled', false));
    expect(top[1].$2, containsPair('label', 'Stop'));
    expect(top[1].$2, containsPair('enabled', true));
    expect(top[1].$2, isNot(contains('toggle-type')));
    expect(top[2].$2, {'type': 'separator'});
    expect(top[3].$2, containsPair('children-display', 'submenu'));
    final child = top[3].$3.single.asVariant().asStruct();
    expect(child[1].asStringVariantDict()['toggle-state']!.asInt32(), 1);

    await click(top[1].$1);
    expect(chosen(), ['k1']);
    await click(child[0].asInt32());
    expect(chosen(), ['k1', 'k2']);
    await click(top[0].$1);
    expect(chosen(), hasLength(2), reason: 'not a choice');
  });

  test('it is brought up to date as it opens', () async {
    await startDesktop();
    await show();
    final before = await layout();
    final unchanged = await menu('AboutToShow', [const DBusInt32(0)]);
    expect(unchanged.single.asBoolean(), isFalse);

    rows = [
      {'title': 'Resume', 'key': 'k9'},
    ];
    final changed = await menu('AboutToShow', [const DBusInt32(0)]);
    expect(changed.single.asBoolean(), isTrue);
    final after = await layout();
    expect(after.single.$2, containsPair('label', 'Resume'));

    // A click on the one still on screen is of what it said.
    await click(before[1].$1);
    expect(chosen(), ['k1']);
    expect(after.single.$1, isNot(isIn(before.map((r) => r.$1))));
  });

  test('a menu reworded keeps its rows, and says only what changed', () async {
    await startDesktop();
    await show();
    final before = await layout();
    final signals = <DBusSignal>[];
    final listening = DBusSignalStream(
      desktop,
      sender: watcher.items.last.$1,
    ).listen(signals.add);
    await settle();
    rows = [
      {...rows[0], 'time': '1:31'},
      ...rows.skip(1),
    ];
    await host.send('menuChanged');
    await settle();
    final [signal] = signals;
    expect(signal.name, 'ItemsPropertiesUpdated');
    final changed = signal.values[0].asArray().single.asStruct();
    expect(changed[0].asInt32(), before[0].$1);
    expect(
      changed[1].asStringVariantDict()['label']!.asString(),
      'Logo__design: 1:31',
    );
    expect(
      [for (final r in await layout()) r.$1],
      [for (final r in before) r.$1],
    );
    await listening.cancel();
  });

  test('an open menu keeps its rows until it closes', () async {
    await startDesktop();
    await show();
    final before = await layout();
    Future<void> event(String name) async {
      await menu('Event', [
        const DBusInt32(0),
        DBusString(name),
        const DBusVariant(DBusInt32(0)),
        const DBusUint32(0),
      ]);
      await settle();
    }

    await event('opened');
    rows = [
      {'title': 'Resume', 'key': 'k9'},
    ];
    await host.send('menuChanged');
    await settle();
    expect((await layout()).length, before.length);
    await event('closed');
    expect((await layout()).single.$2, containsPair('label', 'Resume'));
  });

  test(
    'closing the window hides it only with an icon to come back by',
    () async {
      await show();
      expect(keepsRunning(), isNot(isTrue), reason: 'no tray');

      await startDesktop();
      await settle();
      expect(watcher.items, hasLength(1), reason: 'found once there is one');
      expect(keepsRunning(), isTrue);

      await show(state(keepsRunning: false));
      expect(keepsRunning(), isFalse, reason: 'no timer');
      expect(shown(), 0);

      await show();
      await desktop.releaseName('org.kde.StatusNotifierWatcher');
      await settle();
      expect(keepsRunning(), isFalse);
      // As GNOME's does each time the screen locks.
      expect(shown(), 0, reason: 'only the tray went');
    },
  );

  test('taken away, it brings back a hidden window', () async {
    await startDesktop();
    await show();
    final name = watcher.items.last.$1;
    expect(await desktop.nameHasOwner(name), isTrue);
    await show(state(visible: false));
    expect(await desktop.nameHasOwner(name), isFalse);
    expect(keepsRunning(), isFalse);
    expect(shown(), 1);

    await show();
    expect(watcher.items, hasLength(2));
    expect(keepsRunning(), isTrue);
  });

  test('with no bus at all, nothing happens', () async {
    hasBus = false;
    await show();
    await host.send('menuChanged');
    await host.send('notify', 'Still running');
    await show(state(label: '0:00:02'));
    expect(keepsRunning(), isFalse);
  });

  test('closing is explained in a notification', () async {
    final notified = <List<DBusValue>>[];
    await desktop.registerObject(_Notifications(notified));
    await desktop.requestName('org.freedesktop.Notifications');
    await host.send('notify', 'Still running');
    expect(notified.single[4].asString(), 'Still running');
  });

  /// A frame [size] square of one colour, as `TrayNinja` draws them: RGBA.
  NinjaFrame frame(int size, int red) => NinjaFrame(
    size,
    size,
    Uint8List.fromList([
      for (var i = 0; i < size * size; i++) ...[red, 2, 3, 255],
    ]),
  );

  test('the ninja\'s frames, at every size the tray may ask for', () async {
    await startDesktop();
    expect(LinuxTrayHost.defaultSizes, [48, 32, 24, 22, 20, 16]);
    final spec = await host.iconSpec();
    expect(spec!.sizes, [22, 16]);
    await host.icon([for (final size in spec.sizes) frame(size, 7)]);
    await show();
    final pixmaps = [
      for (final p in (await property('IconPixmap')).asArray()) p.asStruct(),
    ];
    expect([for (final p in pixmaps) p[0].asInt32()], spec.sizes);
    expect([for (final p in pixmaps) p[1].asInt32()], spec.sizes);
    // Alpha first, big-endian.
    expect(pixmaps.last[2].asByteArray().take(4), [255, 7, 2, 3]);
    expect(pixmaps.last[2].asByteArray(), hasLength(16 * 16 * 4));
    // The mood no longer picks the bundled icon.
    await show(state(mood: 'asleep'));
    final last = (await property('IconPixmap')).asArray().last.asStruct();
    expect(last[2].asByteArray().take(4), [255, 7, 2, 3]);
  });

  test('a panel slow to read is told of the newest frame, not each', () async {
    await startDesktop();
    await show();
    await property('IconPixmap');
    final signals = <String>[];
    final listening = DBusSignalStream(
      desktop,
      sender: watcher.items.last.$1,
    ).listen((s) => signals.add(s.name));
    await settle();
    final sizes = (await host.iconSpec())!.sizes;
    int told() => signals.where((s) => s == 'NewIcon').length;
    for (var red = 10; red < 20; red++) {
      await host.icon([for (final size in sizes) frame(size, red)]);
    }
    await settle();
    expect(told(), 1);
    // When it reads, it has the last.
    final newest = (await property('IconPixmap')).asArray().last.asStruct();
    expect(newest[2].asByteArray().take(4), [255, 19, 2, 3]);
    await host.icon([for (final size in sizes) frame(size, 30)]);
    await settle();
    expect(told(), 2);
    // One that never reads is told again, a second on.
    await host.icon([for (final size in sizes) frame(size, 31)]);
    await settle();
    expect(told(), 2);
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    expect(told(), 3);
    await listening.cancel();
  });

  test('a start plays on the icon, frame by frame, and ends at rest', () async {
    await startDesktop();
    final tray = LinuxTrayHost(
      window: _window,
      connect: connect,
      sizes: const [22, 16],
    );
    final bridge = TrayBridge(
      host: tray,
      ask: ({required question, note = ''}) async => null,
      hintShown: ({required recording}) => true,
      setHintShown: ({required recording}) async {},
      reducedMotion: () => false,
      ticking: false,
    );
    bridge.listen((method, arguments) async => null);
    final now = DateTime.now().millisecondsSinceEpoch;
    Map<String, Object?> state(List<String> timers) => {
      'visible': true,
      'companyId': 'co',
      'timers': [
        for (final id in timers)
          {'id': id, 'since': now - 60000, 'canStop': true},
      ],
    };
    await bridge.update(state(const []));
    await settle();
    final signals = <String>[];
    final listening = DBusSignalStream(
      desktop,
      sender: watcher.items.last.$1,
    ).listen((s) => signals.add(s.name));
    // The panel reads each icon it is told of, as a desktop does.
    final read = <List<int>>[];
    Future<void> readIcon() async {
      final pixmaps = (await property('IconPixmap')).asArray();
      expect([for (final p in pixmaps) p.asStruct()[0].asInt32()], [22, 16]);
      read.add(pixmaps.last.asStruct()[2].asByteArray().toList());
    }

    await readIcon();
    await bridge.update(state(const ['a']));
    expect(bridge.ninja.busy, isTrue);
    while (bridge.ninja.busy) {
      bridge.ninja.step();
      await bridge.ninja.drawn;
      await settle();
      await readIcon();
    }
    expect(signals.where((s) => s == 'NewIcon').length, greaterThan(3));
    expect(read.toSet().length, greaterThan(3), reason: 'it moved');
    // The last is the rest for a running timer, as the renderer draws it.
    final rest = await NinjaTrayIcon.render(
      NinjaTrayFrame.rest(NinjaPose.awake, const NinjaTraySize(16)),
      const NinjaTraySize(16),
      darkBar: true,
    );
    final rgba = rest.rgba;
    expect(read.last, [
      for (var i = 0; i < rgba.length; i += 4) ...[
        rgba[i + 3],
        rgba[i],
        rgba[i + 1],
        rgba[i + 2],
      ],
    ]);
    await listening.cancel();
    bridge.listen(null);
    await settle();
  });

  test('the menu opening is passed on, for the ninja to notice', () async {
    await startDesktop();
    await show();
    await menu('Event', [
      const DBusInt32(0),
      const DBusString('opened'),
      const DBusVariant(DBusInt32(0)),
      const DBusUint32(0),
    ]);
    await settle();
    expect([for (final c in calls) c.$1], contains('opened'));
  });
}

class _Notifications extends DBusObject {
  _Notifications(this.notified)
    : super(DBusObjectPath('/org/freedesktop/Notifications'));

  final List<List<DBusValue>> notified;

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    notified.add(call.values);
    return DBusMethodSuccessResponse([const DBusUint32(1)]);
  }
}
