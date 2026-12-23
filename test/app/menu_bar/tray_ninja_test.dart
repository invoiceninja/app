import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/menu_bar/ninja/ninja_cast.dart';
import 'package:admin/app/menu_bar/ninja/ninja_icon_renderer.dart';
import 'package:admin/app/menu_bar/ninja/ninja_moves.dart';
import 'package:admin/app/menu_bar/ninja/ninja_pose.dart';
import 'package:admin/app/menu_bar/ninja/ninja_tray.dart';
import 'package:admin/app/menu_bar/tray_bridge.dart';
import 'package:admin/app/menu_bar/tray_host.dart';
import 'package:admin/app/menu_bar/tray_ninja.dart';

/// The ninja on a Windows or Linux tray icon (docs/menu-bar-timer.md): when it
/// moves, what reaches the icon, and that a slow icon is never flooded.

class _Icon {
  final List<List<NinjaFrame>> shown = [];
  Completer<void>? hold;

  Future<void> show(List<NinjaFrame> images) async {
    shown.add(images);
    await hold?.future;
  }
}

/// A Windows taskbar, as far as the bridge can tell.
class _Host implements TrayHost {
  TrayIconSpec? spec = const TrayIconSpec(sizes: [16], darkBar: true);

  final List<String> calls = [];
  final List<List<NinjaFrame>> icons = [];
  Future<Object?> Function(String method, Object? arguments)? onCall;

  @override
  bool get keeps => false;

  @override
  Future<void> send(String method, [Object? arguments]) async =>
      calls.add(method);

  @override
  void listen(
    Future<Object?> Function(String method, Object? arguments)? onCall,
  ) => this.onCall = onCall;

  @override
  Future<TrayIconSpec?> iconSpec() async => spec;

  @override
  Future<void> icon(List<NinjaFrame> images) async {
    calls.add('icon');
    icons.add(images);
  }
}

Future<NinjaFrame> _rest(NinjaPose pose, int pixels) => NinjaTrayIcon.render(
  NinjaTrayFrame.rest(pose, NinjaTraySize(pixels)),
  NinjaTraySize(pixels),
  darkBar: true,
);

Map<String, Object?> _state({
  List<String> timers = const [],
  bool animated = true,
}) => {
  'visible': true,
  'companyId': 'co',
  'animated': animated,
  'rtl': false,
  'timers': [
    for (final id in timers)
      {
        'id': id,
        'title': 'Task $id',
        'since': DateTime.now()
            .subtract(const Duration(minutes: 5))
            .millisecondsSinceEpoch,
        'canStop': true,
        'editing': false,
      },
  ],
  'recents': const [],
  'totals': const [],
  'totalChoices': const [],
  'strings': {'stop': 'Stop'},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const spec16 = TrayIconSpec(sizes: [16], darkBar: true);

  group('TrayNinja', () {
    late _Icon icon;
    late bool still;
    late TrayNinja ninja;

    setUp(() {
      icon = _Icon();
      still = false;
      ninja = TrayNinja(show: icon.show, still: () => still, ticking: false);
    });

    /// Steps through whatever is playing, letting each frame be drawn.
    Future<int> playOut() async {
      var steps = 0;
      while (ninja.busy) {
        ninja.step();
        await ninja.drawn;
        steps++;
      }
      return steps;
    }

    test('at rest it is drawn once, by the renderer the moves use', () async {
      ninja.jumpTo(NinjaPose.awake);
      ninja.spec = spec16;
      await ninja.drawn;
      ninja.rest = NinjaPose.awake;
      await ninja.drawn;
      expect(icon.shown, hasLength(1));
      expect(
        icon.shown.single.single.rgba,
        (await _rest(NinjaPose.awake, 16)).rgba,
      );
    });

    test(
      'switched off, or with less motion asked for, nothing moves',
      () async {
        still = true;
        ninja.spec = spec16;
        ninja.jumpTo(NinjaPose.awake);
        ninja.play(const NinjaSwitched(double.infinity));
        expect(ninja.busy, isFalse);
        ninja.rest = NinjaPose.asleep;
        expect(ninja.busy, isFalse, reason: 'no nap either');
        await ninja.drawn;
        expect(
          icon.shown.last.single.rgba,
          (await _rest(NinjaPose.asleep, 16)).rgba,
          reason: 'straight to the rest',
        );
      },
    );

    test('a move plays to its end, and ends on the rest frame', () async {
      ninja.spec = spec16;
      ninja.jumpTo(NinjaPose.awake);
      await ninja.drawn;
      icon.shown.clear();
      ninja.playMove('spin', NinjaMoves.spin);
      expect(ninja.busy, isTrue);
      expect(await playOut(), 14);
      // A drawing held for several frames is sent once.
      expect(icon.shown.length, inInclusiveRange(7, 13));
      expect(
        icon.shown.last.single.rgba,
        (await _rest(NinjaPose.awake, 16)).rgba,
      );
      expect(ninja.pose, NinjaPose.awake);
    });

    test('every frame is drawn at every size the tray asks for', () async {
      ninja.spec = const TrayIconSpec(
        sizes: [48, 32, 24, 22, 20, 16],
        darkBar: true,
      );
      ninja.jumpTo(NinjaPose.asleep);
      ninja.playMove('wake', NinjaMoves.wake);
      ninja.rest = NinjaPose.awake;
      await playOut();
      for (final images in icon.shown) {
        expect([for (final i in images) i.width], [48, 32, 24, 22, 20, 16]);
        expect([for (final i in images) i.height], [48, 32, 24, 22, 20, 16]);
      }
      expect(icon.shown.last[3].rgba, (await _rest(NinjaPose.awake, 22)).rgba);
    });

    test(
      'a slow icon gets the newest frame, not a queue of old ones',
      () async {
        ninja.spec = spec16;
        ninja.jumpTo(NinjaPose.awake);
        await ninja.drawn;
        icon.shown.clear();
        icon.hold = Completer();
        ninja.playMove('notice', NinjaMoves.notice);
        ninja.step();
        // Drawing the first.
        await pumpEventQueue();
        expect(icon.shown, hasLength(1));
        while (ninja.busy) {
          ninja.step();
        }
        await pumpEventQueue();
        expect(icon.shown, hasLength(1), reason: 'still showing the first');
        icon.hold!.complete();
        icon.hold = null;
        await ninja.drawn;
        expect(icon.shown, hasLength(2), reason: 'only the last of the rest');
        expect(
          icon.shown.last.single.rgba,
          (await _rest(NinjaPose.awake, 16)).rgba,
        );
      },
    );

    test('settling: to sleep with a nap, wary with a look', () async {
      final cast = NinjaCast();
      ninja = TrayNinja(
        show: icon.show,
        still: () => false,
        cast: cast,
        ticking: false,
      );
      ninja.spec = spec16;
      ninja.jumpTo(NinjaPose.awake);
      ninja.rest = NinjaPose.asleep;
      expect(
        cast.played.last,
        isIn([for (final p in NinjaCast.usual(const NinjaNap())) p.name]),
      );
      await playOut();
      expect(ninja.pose, NinjaPose.asleep);
      ninja.jumpTo(NinjaPose.awake);
      ninja.rest = NinjaPose.wary;
      expect(
        cast.played.last,
        isIn([for (final p in NinjaCast.usual(const NinjaSlept())) p.name]),
      );
    });
  });

  group('TrayBridge', () {
    late _Host host;
    late NinjaCast cast;
    late TrayBridge bridge;
    var reduced = false;

    setUp(() {
      host = _Host();
      cast = NinjaCast();
      reduced = false;
      bridge = TrayBridge(
        host: host,
        ask: ({required question, note = ''}) async => null,
        hintShown: ({required recording}) => true,
        setHintShown: ({required recording}) async {},
        cast: cast,
        reducedMotion: () => reduced,
        ticking: false,
      );
      bridge.listen((method, arguments) async => null);
    });

    tearDown(() => bridge.listen(null));

    List<String> names(NinjaEvent event) => [
      for (final p in NinjaCast.usual(event)) p.name,
      for (final p in NinjaCast.special(
        event,
        month: DateTime.now().month,
        day: DateTime.now().day,
        hour: DateTime.now().hour,
      ).$2)
        p.name,
    ];

    test('the icon is drawn before it is shown', () async {
      await bridge.update(_state());
      expect(host.calls.take(2), ['icon', 'tray']);
      expect(
        host.icons.first.single.rgba,
        (await _rest(NinjaPose.asleep, 16)).rgba,
      );
    });

    void playOut() {
      while (bridge.ninja.busy) {
        bridge.ninja.step();
      }
    }

    test('a start, a switch, the menu and a stop from it each play', () async {
      await bridge.update(_state());
      await bridge.update(_state(timers: ['a']));
      expect(bridge.ninja.busy, isTrue);
      expect(cast.played.last, isIn(names(const NinjaStarted(first: true))));
      playOut();

      await bridge.update(_state(timers: ['b']));
      expect(cast.played.last, isIn(names(const NinjaSwitched(0))));
      playOut();

      // Windows asks for the menu as it opens.
      final menu = (await host.onCall!('menu', null) as List)
          .cast<Map<Object?, Object?>>();
      expect(
        cast.played.last,
        isIn(names(const NinjaMenuOpened(awake: true, times: 1))),
      );
      playOut();
      final stop = menu.firstWhere((r) => r['title'] == 'Stop');
      await host.onCall!('chosen', stop['key']);
      await bridge.update(_state());
      expect(cast.played.last, isIn(names(const NinjaStopped(300))));
      expect(bridge.ninja.busy, isTrue);
    });

    test('a stop made elsewhere only sends it to sleep', () async {
      await bridge.update(_state(timers: ['a']));
      playOut();
      await bridge.update(_state());
      expect(cast.played.last, isIn(names(const NinjaNap())));
    });

    test('Animate the Icon off, or less motion asked for: no moves, and the '
        'rest drawn all the same', () async {
      await bridge.update(_state(animated: false));
      await bridge.update(_state(timers: ['a'], animated: false));
      expect(bridge.ninja.busy, isFalse);
      expect(cast.played, isEmpty);
      await bridge.ninja.drawn;
      expect(
        host.icons.last.single.rgba,
        (await _rest(NinjaPose.awake, 16)).rgba,
      );

      // Switched on, it says hello.
      await bridge.update(_state(timers: ['a']));
      expect(bridge.ninja.busy, isTrue);
      playOut();

      reduced = true;
      await bridge.update(_state(timers: ['b']));
      expect(bridge.ninja.busy, isFalse);
    });

    test('a new size from the taskbar is drawn at once', () async {
      await bridge.update(_state(timers: ['a']));
      playOut();
      await host.onCall!('iconSpec', {'size': 24, 'dark': false});
      await bridge.ninja.drawn;
      expect(host.icons.last.single.width, 24);
      expect(bridge.ninja.spec?.darkBar, isFalse);
    });
  });

  test('recording starting, pausing and ending each redraw the icon', () async {
    final host = _Host();
    final bridge = TrayBridge(
      host: host,
      ask: ({required question, note = ''}) async => null,
      hintShown: ({required recording}) => true,
      setHintShown: ({required recording}) async {},
      ticking: false,
    );
    Future<List<int>> icon(bool? paused) async {
      await bridge.update({
        ..._state(),
        if (paused != null)
          'recording': {'paused': paused, 'strings': const <String, String>{}},
      });
      await bridge.ninja.drawn;
      return host.icons.last.single.rgba;
    }

    final plain = await icon(null);
    final dot = await icon(false);
    final bars = await icon(true);
    expect(dot, isNot(plain));
    expect(bars, isNot(plain));
    expect(bars, isNot(dot));
    expect(await icon(null), plain);
    final drawn = host.icons.length;
    await icon(null);
    expect(host.icons, hasLength(drawn), reason: 'nothing changed');
  });
}
