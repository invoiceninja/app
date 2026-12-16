import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/hotkeys/global_hotkey.dart';

void main() {
  test('a chord reads back what it wrote; anything else is no chord', () {
    const h = GlobalHotkey(key: 'T', ctrl: true, alt: true, meta: true);
    expect(h.encode(), 'ctrl+alt+meta+T');
    expect(GlobalHotkey.decode(h.encode()), h);
    expect(GlobalHotkey.decode('ctrl+alt+Tab'), isNull, reason: 'no code');
    expect(GlobalHotkey.decode('hyper+T'), isNull);
    expect(GlobalHotkey.decode('ctrl+ctrl+T'), isNull);
    expect(GlobalHotkey.decode(''), isNull);
  });

  test('key caps in each platform\'s order and names', () {
    const h = GlobalHotkey(key: 'T', ctrl: true, alt: true, shift: true);
    expect(h.caps(HotkeyPlatform.mac), ['⌃', '⌥', '⇧', 'T']);
    expect(h.caps(HotkeyPlatform.windows), ['Ctrl', 'Alt', 'Shift', 'T']);
    const s = GlobalHotkey(key: 'Space', meta: true, alt: true);
    expect(s.caps(HotkeyPlatform.linux), ['Alt', 'Super', 'Space']);
  });

  test('a global chord needs a real modifier, two with a letter, and none '
      'the system keeps', () {
    String? why(GlobalHotkey h, [HotkeyPlatform p = HotkeyPlatform.mac]) =>
        globalHotkeyRejection(h, p);
    expect(why(const GlobalHotkey(key: 'L')), 'hotkey_needs_modifier_mac');
    expect(
      why(const GlobalHotkey(key: 'L', shift: true), HotkeyPlatform.windows),
      'hotkey_needs_modifier',
    );
    expect(
      why(const GlobalHotkey(key: 'T', ctrl: true), HotkeyPlatform.windows),
      'hotkey_needs_two_modifiers',
    );
    expect(
      why(const GlobalHotkey(key: 'T', meta: true)),
      'hotkey_needs_two_modifiers_mac',
      reason: '⌘T opens a tab in every browser',
    );
    expect(why(const GlobalHotkey(key: 'F8', ctrl: true)), isNull);
    expect(
      why(const GlobalHotkey(key: 'Space', meta: true)),
      'hotkey_taken_by_system',
    );
    expect(
      why(
        const GlobalHotkey(key: 'T', ctrl: true, alt: true),
        HotkeyPlatform.linux,
      ),
      'hotkey_taken_by_system',
      reason: 'GNOME\'s terminal',
    );
    for (final p in HotkeyPlatform.values) {
      final d = defaultGlobalHotkey(HotkeyAction.toggleTimer, p)!;
      expect(why(d, p), isNull, reason: 'the default is allowed on $p');
    }
  });

  test('stored choices: the default until changed, off once cleared, back '
      'to the default on reset', () {
    var prefs = const GlobalHotkeyPrefs();
    const mac = HotkeyPlatform.mac;
    expect(
      prefs.of(HotkeyAction.toggleTimer, mac)?.encode(),
      'ctrl+alt+meta+T',
    );
    expect(prefs.of(HotkeyAction.quickEntry, mac), isNull);

    prefs = prefs
        .set(HotkeyAction.toggleTimer, null)
        .set(
          HotkeyAction.quickEntry,
          const GlobalHotkey(key: 'L', ctrl: true, alt: true, meta: true),
        );
    prefs = GlobalHotkeyPrefs.decode(prefs.encode());
    expect(prefs.of(HotkeyAction.toggleTimer, mac), isNull);
    expect(prefs.isDefault(HotkeyAction.toggleTimer), isFalse);
    expect(prefs.of(HotkeyAction.quickEntry, mac)?.encode(), 'ctrl+alt+meta+L');

    prefs = prefs.reset(HotkeyAction.toggleTimer);
    expect(prefs.of(HotkeyAction.toggleTimer, mac)?.key, 'T');
    expect(
      GlobalHotkeyPrefs.decode('junk;=x;toggle_timer=bad').encode(),
      'toggle_timer=bad',
    );
    expect(
      GlobalHotkeyPrefs.decode(
        'toggle_timer=bad',
      ).of(HotkeyAction.toggleTimer, mac)?.key,
      'T',
      reason: 'an unreadable chord falls back to the default',
    );
  });
}
