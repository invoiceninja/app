import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/global_hotkeys.dart';
import 'package:admin/app/linux_package.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/domain/hotkeys/global_hotkey.dart';
import 'package:admin/ui/features/settings/widgets/global_hotkeys_section.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(GlobalHotkeys.channelName);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('hands the runner the default chord, and reads its answer per '
      'action', () async {
    final sent = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      sent.add(call.arguments);
      return {'supported': true, 'toggle_timer': false};
    });
    final hotkeys = GlobalHotkeys(
      prefs: DevicePrefsStore(null),
      onAction: (_) async {},
      platform: HotkeyPlatform.mac,
    )..start();
    addTearDown(hotkeys.dispose);
    await pumpEventQueue();
    final list = (sent.single! as Map)['hotkeys'] as List;
    expect(list, hasLength(1), reason: 'quick entry has no default');
    expect((list.single as Map)['key'], 'T');
    expect((list.single as Map)['meta'], isTrue);
    expect(hotkeys.status.value[HotkeyAction.toggleTimer], HotkeyStatus.taken);
    expect(hotkeys.status.value[HotkeyAction.quickEntry], HotkeyStatus.off);

    // Cleared: registered again without it.
    await hotkeys.set(HotkeyAction.toggleTimer, null);
    await pumpEventQueue();
    expect(((sent.last! as Map)['hotkeys'] as List), isEmpty);
    expect(hotkeys.status.value[HotkeyAction.toggleTimer], HotkeyStatus.off);
    expect(
      hotkeys.prefs.read(DevicePrefKeys.globalHotkeys),
      'toggle_timer=off',
    );
  });

  test(
    'a desktop that can register none reads as unsupported (Linux)',
    () async {
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => {'supported': false},
      );
      final hotkeys = GlobalHotkeys(
        prefs: DevicePrefsStore(null),
        onAction: (_) async {},
        platform: HotkeyPlatform.linux,
      )..start();
      addTearDown(hotkeys.dispose);
      await pumpEventQueue();
      expect(
        hotkeys.status.value[HotkeyAction.toggleTimer],
        HotkeyStatus.unsupported,
      );
    },
  );

  test('a press runs its action', () async {
    messenger.setMockMethodCallHandler(channel, (call) async => {});
    final pressed = <HotkeyAction>[];
    final hotkeys = GlobalHotkeys(
      prefs: DevicePrefsStore(null),
      onAction: (a) async => pressed.add(a),
      platform: HotkeyPlatform.windows,
    )..start();
    addTearDown(hotkeys.dispose);
    await messenger.handlePlatformMessage(
      GlobalHotkeys.channelName,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('pressed', {'action': 'quick_entry'}),
      ),
      (_) {},
    );
    expect(pressed, [HotkeyAction.quickEntry]);
  });

  test('the Linux command is the one for the package in use', () {
    String cmd(LinuxPackage p, {String appImage = '', String exe = ''}) =>
        linuxHotkeyCommand(
          HotkeyAction.toggleTimer,
          package: p,
          appImage: appImage,
          executable: exe,
        );
    expect(
      cmd(LinuxPackage.flatpak),
      'flatpak run com.invoiceninja.InvoiceNinja --toggle-timer',
    );
    expect(cmd(LinuxPackage.snap), 'invoiceninja --toggle-timer');
    expect(
      cmd(LinuxPackage.none, appImage: '/home/me/Apps/Invoice Ninja.AppImage'),
      '"/home/me/Apps/Invoice Ninja.AppImage" --toggle-timer',
    );
    expect(
      cmd(LinuxPackage.none, exe: '/opt/invoiceninja/admin'),
      '/opt/invoiceninja/admin --toggle-timer',
    );
    expect(
      linuxHotkeyCommand(HotkeyAction.quickEntry, package: LinuxPackage.snap),
      'invoiceninja --log-time',
    );
  });
}
