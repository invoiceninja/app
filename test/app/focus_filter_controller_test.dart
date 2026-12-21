import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/focus_filter_controller.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/services/home_widget_bridge.dart';
import 'package:admin/domain/focus_filter.dart';

/// The bridge as the native side answers it: whatever [next] says.
class _FakeBridge extends HomeWidgetBridge {
  _FakeBridge() : super(supported: true);

  FocusFilter? next = FocusFilter.none;
  final changes = StreamController<void>.broadcast();

  @override
  Future<FocusFilter?> focusFilter({bool reconcile = true}) async => next;

  @override
  Stream<void> get focusChanged => changes.stream;
}

AuthCompany _company(String id, String name) => AuthCompany(
  id: id,
  name: name,
  displayName: name,
  permissions: '',
  isAdmin: true,
  isOwner: true,
);

AuthSession _session(String current, {String user = 'u1'}) => AuthSession(
  baseUrl: 'https://invoicing.co',
  isHosted: true,
  accountId: 'a1',
  companies: [_company('c1', 'Acme LLC'), _company('c2', 'Ninja Personal')],
  currentCompanyId: current,
  userId: user,
);

void main() {
  late _FakeBridge bridge;
  late DevicePrefsStore prefs;
  late ValueNotifier<AuthSession?> session;
  var lifecycle = AppLifecycleState.resumed;

  FocusFilterController build() => FocusFilterController(
    bridge: bridge,
    prefs: prefs,
    session: session,
    supported: true,
    lifecycle: () => lifecycle,
  );

  setUp(() {
    bridge = _FakeBridge();
    prefs = DevicePrefsStore(null);
    session = ValueNotifier(_session('c1'));
    lifecycle = AppLifecycleState.resumed;
  });

  tearDown(() => bridge.changes.close());

  group('focusFilterSupported', () {
    test('iPhone and iPad from iOS 17, the Mac from macOS 14', () {
      bool on(TargetPlatform p, String v) =>
          focusFilterSupported(platform: p, system: () => v);
      expect(on(TargetPlatform.iOS, 'Version 17.0 (Build 21A329)'), isTrue);
      expect(on(TargetPlatform.iOS, 'Version 16.7 (Build 20H19)'), isFalse);
      expect(on(TargetPlatform.macOS, 'Version 14.2 (Build 23C64)'), isTrue);
      expect(on(TargetPlatform.macOS, 'Version 13.6 (Build 22G120)'), isFalse);
      expect(on(TargetPlatform.android, 'Version 17.0'), isFalse);
      expect(on(TargetPlatform.windows, 'Version 17.0'), isFalse);
      // Unreadable counts as yes: the native side answers nothing there.
      expect(on(TargetPlatform.iOS, ''), isTrue);
    });
  });

  test('no filter: nothing wanted, nothing limited', () async {
    final c = build()..start();
    await pumpEventQueue();
    expect(c.filter.isOn, isFalse);
    expect(c.wantsSwitch, isFalse);
    expect(c.limitsSwitcher, isFalse);
    expect(c.namesUnknownCompany, isFalse);
    c.dispose();
  });

  test('the first read of a launch arrived while away, and wants the '
      'switch', () async {
    bridge.next = const FocusFilter(companyId: 'c2', name: 'Ninja', seq: 1);
    final c = build()..start();
    await pumpEventQueue();
    expect(c.arrivedWhileAway, isTrue);
    expect(c.target?.id, 'c2');
    expect(c.wantsSwitch, isTrue);
    expect(c.limitsSwitcher, isTrue);
    c.dispose();
  });

  test('a change found while in front arrived in front', () async {
    final c = build()..start();
    await pumpEventQueue();
    bridge.next = const FocusFilter(companyId: 'c2', seq: 1);
    bridge.changes.add(null);
    await pumpEventQueue();
    expect(c.wantsSwitch, isTrue);
    expect(c.arrivedWhileAway, isFalse);
    c.dispose();
  });

  test(
    'a change found while away (Mac in the background) arrived away',
    () async {
      final c = build()..start();
      await pumpEventQueue();
      lifecycle = AppLifecycleState.inactive;
      bridge.next = const FocusFilter(companyId: 'c2', seq: 1);
      bridge.changes.add(null);
      await pumpEventQueue();
      expect(c.arrivedWhileAway, isTrue);
      c.dispose();
    },
  );

  test('a switch into the filter\'s company applies the activation, and a '
      'restart under the same Focus never wants it again', () async {
    bridge.next = const FocusFilter(companyId: 'c2', seq: 4);
    final c = build()..start();
    await pumpEventQueue();
    session.value = _session('c2');
    await pumpEventQueue();
    final handled = FocusFilterHandled.decode(
      prefs.read(DevicePrefKeys.focusFilterHandled),
    );
    expect(handled?.seq, 4);
    expect(handled?.paused, isFalse);
    c.dispose();

    // The next launch: the user had moved back to c1 meanwhile (a pause).
    session.value = _session('c1');
    final again = build()..start();
    await pumpEventQueue();
    expect(again.wantsSwitch, isFalse, reason: 'applied once, never again');
    again.dispose();
  });

  test('a switch of the user\'s own pauses the filter until the Focus '
      'changes', () async {
    session.value = _session('c2');
    bridge.next = const FocusFilter(companyId: 'c2', seq: 2);
    final c = build()..start();
    await pumpEventQueue();
    expect(c.limitsSwitcher, isTrue);
    session.value = _session('c1');
    await pumpEventQueue();
    expect(c.paused, isTrue);
    expect(c.limitsSwitcher, isFalse);
    expect(c.wantsSwitch, isFalse);

    // The Focus changes: a new activation wants its switch again.
    bridge.next = const FocusFilter(companyId: 'c2', seq: 3);
    await c.refresh(inFront: false);
    expect(c.paused, isFalse);
    expect(c.wantsSwitch, isTrue);
    c.dispose();
  });

  test(
    'Not now / Show all pause; Turn back on offers the switch again',
    () async {
      bridge.next = const FocusFilter(companyId: 'c2', seq: 1);
      final c = build()..start();
      await pumpEventQueue();
      await c.offerSwitch(FocusFilterWait.unsynced);
      expect(c.offer, FocusFilterWait.unsynced);
      await c.pause();
      expect(c.offer, isNull);
      expect(c.paused, isTrue);
      expect(c.wantsSwitch, isFalse);
      await c.turnBackOn();
      expect(c.paused, isFalse);
      expect(c.wantsSwitch, isTrue);
      expect(
        c.arrivedWhileAway,
        isFalse,
        reason: 'turned back on in front: offered, never switched silently',
      );
      c.dispose();
    },
  );

  test('an offer survives a restart: the next launch offers again, never '
      'switches silently', () async {
    bridge.next = const FocusFilter(companyId: 'c2', seq: 7);
    final c = build()..start();
    await pumpEventQueue();
    expect(c.arrivedWhileAway, isTrue);
    await c.offerSwitch(FocusFilterWait.ready);
    c.dispose();

    final again = build()..start();
    await pumpEventQueue();
    expect(again.wantsSwitch, isTrue, reason: 'still waiting on the user');
    expect(again.arrivedWhileAway, isFalse, reason: 'offered once: offer only');
    again.dispose();
  });

  test(
    'the Focus ending stays in the company and lists every one again',
    () async {
      bridge.next = const FocusFilter(companyId: 'c2', seq: 1);
      final c = build()..start();
      await pumpEventQueue();
      session.value = _session('c2');
      await pumpEventQueue();
      bridge.next = const FocusFilter(seq: 2);
      await c.refresh();
      expect(c.filter.isOn, isFalse);
      expect(c.limitsSwitcher, isFalse);
      expect(c.wantsSwitch, isFalse);
      expect(session.value?.currentCompanyId, 'c2');
      c.dispose();
    },
  );

  test('a company not in the session does nothing, and only Device Settings '
      'says so', () async {
    bridge.next = const FocusFilter(companyId: 'gone', name: 'Old Co', seq: 1);
    final c = build()..start();
    await pumpEventQueue();
    expect(c.target, isNull);
    expect(c.wantsSwitch, isFalse);
    expect(c.limitsSwitcher, isFalse);
    expect(c.namesUnknownCompany, isTrue);
    c.dispose();
  });

  test('one company: nothing to limit or switch', () async {
    session.value = AuthSession(
      baseUrl: 'https://invoicing.co',
      isHosted: true,
      accountId: 'a1',
      companies: [_company('c1', 'Acme LLC')],
      currentCompanyId: 'c1',
      userId: 'u1',
    );
    bridge.next = const FocusFilter(companyId: 'c1', seq: 1);
    final c = build()..start();
    await pumpEventQueue();
    expect(c.applies, isFalse);
    expect(c.limitsSwitcher, isFalse);
    c.dispose();
  });

  test('another user signing in is no switch of this user\'s own', () async {
    session.value = _session('c2');
    bridge.next = const FocusFilter(companyId: 'c2', seq: 1);
    final c = build()..start();
    await pumpEventQueue();
    session.value = null;
    session.value = _session('c1', user: 'u2');
    await pumpEventQueue();
    expect(prefs.read(DevicePrefKeys.focusFilterHandled), isNull);
    c.dispose();
  });

  test('an unknown answer keeps what was read', () async {
    bridge.next = const FocusFilter(companyId: 'c2', seq: 1);
    final c = build()..start();
    await pumpEventQueue();
    bridge.next = null;
    await c.refresh();
    expect(c.filter.companyId, 'c2');
    c.dispose();
  });
}
