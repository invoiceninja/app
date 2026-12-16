/// A desktop-wide keyboard shortcut: it works while another app is in front
/// (docs/global-hotkeys.md). The runners register it with the system: Carbon
/// `RegisterEventHotKey` on a Mac (no Accessibility permission), Windows'
/// `RegisterHotKey`, X11's `XGrabKey` or the GlobalShortcuts portal on Linux.
///
/// Its rules are not the in-app shortcuts' (`shortcutBindingRejection`): a
/// global chord needs Alt / Option freely, and must never take a key another
/// app types with, so it needs a real modifier.
library;

/// The platforms a global shortcut is offered on.
enum HotkeyPlatform { mac, windows, linux }

/// What a global shortcut does.
enum HotkeyAction {
  /// Stops the running timer (the newest, if several run), or restarts the
  /// last one.
  toggleTimer('toggle_timer'),

  /// Brings the app forward with the timer panel open, the quick entry field
  /// focused.
  quickEntry('quick_entry');

  const HotkeyAction(this.id);

  /// Its key in the stored preference, and the runners' channel argument.
  final String id;
}

/// The keys a global chord may end in: each has a code on every platform the
/// runners map without a keyboard layout lookup.
const kHotkeyKeys = <String>[
  'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'M', //
  'N', 'O', 'P', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z', //
  '0', '1', '2', '3', '4', '5', '6', '7', '8', '9', //
  'F1', 'F2', 'F3', 'F4', 'F5', 'F6', 'F7', 'F8', 'F9', 'F10', 'F11', 'F12',
  'Space',
];

/// A chord: modifiers and one key from [kHotkeyKeys]. `meta` is ⌘ on a Mac
/// and the Windows / Super key elsewhere.
class GlobalHotkey {
  const GlobalHotkey({
    required this.key,
    this.ctrl = false,
    this.alt = false,
    this.shift = false,
    this.meta = false,
  });

  final String key;
  final bool ctrl;
  final bool alt;
  final bool shift;
  final bool meta;

  /// "ctrl+alt+meta+T": the stored form, modifiers in a fixed order.
  String encode() => [
    if (ctrl) 'ctrl',
    if (alt) 'alt',
    if (shift) 'shift',
    if (meta) 'meta',
    key,
  ].join('+');

  /// Null for anything [encode] didn't write, or a key the runners can't map.
  static GlobalHotkey? decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final parts = raw.split('+');
    final key = parts.removeLast();
    if (!kHotkeyKeys.contains(key)) return null;
    const known = {'ctrl', 'alt', 'shift', 'meta'};
    if (parts.any((p) => !known.contains(p))) return null;
    if (parts.toSet().length != parts.length) return null;
    return GlobalHotkey(
      key: key,
      ctrl: parts.contains('ctrl'),
      alt: parts.contains('alt'),
      shift: parts.contains('shift'),
      meta: parts.contains('meta'),
    );
  }

  /// The key caps, in the platform's own order and names: ⌃⌥⇧⌘ on a Mac,
  /// Ctrl Alt Shift Win (Super on Linux) elsewhere.
  List<String> caps(HotkeyPlatform platform) => switch (platform) {
    HotkeyPlatform.mac => [
      if (ctrl) '⌃',
      if (alt) '⌥',
      if (shift) '⇧',
      if (meta) '⌘',
      key,
    ],
    _ => [
      if (ctrl) 'Ctrl',
      if (alt) 'Alt',
      if (shift) 'Shift',
      if (meta) platform == HotkeyPlatform.windows ? 'Win' : 'Super',
      key,
    ],
  };

  @override
  bool operator ==(Object other) =>
      other is GlobalHotkey && other.encode() == encode();

  @override
  int get hashCode => encode().hashCode;

  @override
  String toString() => encode();
}

/// Why [hotkey] can't be a global shortcut on [platform], as a translation
/// key, or null when it can. The system may still refuse one this doesn't
/// know (another app holds it): the runner's answer is the last word.
String? globalHotkeyRejection(GlobalHotkey hotkey, HotkeyPlatform platform) {
  // Shift alone types a capital: every app would lose the key.
  // The Mac's words for its keys (Control, Option, Command).
  final mac = platform == HotkeyPlatform.mac;
  if (!hotkey.ctrl && !hotkey.alt && !hotkey.meta) {
    return mac ? 'hotkey_needs_modifier_mac' : 'hotkey_needs_modifier';
  }
  final taken = switch (platform) {
    HotkeyPlatform.mac => _macTaken,
    HotkeyPlatform.windows => _windowsTaken,
    HotkeyPlatform.linux => _linuxTaken,
  };
  if (taken.contains(hotkey.encode())) return 'hotkey_taken_by_system';
  // A single modifier with a letter or digit is some app's everyday command
  // (⌘T, Ctrl+T, Alt+F): two modifiers at least, or a function key.
  final modifiers = [
    hotkey.ctrl,
    hotkey.alt,
    hotkey.shift,
    hotkey.meta,
  ].where((m) => m).length;
  final isFunctionKey = hotkey.key.startsWith('F') && hotkey.key.length > 1;
  if (modifiers < 2 && !isFunctionKey) {
    return mac
        ? 'hotkey_needs_two_modifiers_mac'
        : 'hotkey_needs_two_modifiers';
  }
  return null;
}

/// The chords the system keeps for itself; registering one fails or steals
/// it from the user.
const _macTaken = {
  'meta+Space', 'ctrl+Space', 'alt+meta+Space', 'shift+meta+3', //
  'shift+meta+4', 'shift+meta+5', 'ctrl+meta+Q', 'alt+meta+D', //
  'ctrl+meta+Space', 'ctrl+meta+F',
};
const _windowsTaken = {
  'ctrl+alt+Space', 'alt+F4', 'meta+L', 'meta+D', 'meta+E', 'meta+R', //
  'shift+meta+S', 'ctrl+shift+meta+B', 'meta+Space', 'alt+shift+meta+F4',
};
const _linuxTaken = {
  'ctrl+alt+T', 'ctrl+alt+L', 'ctrl+alt+D', 'meta+Space', 'meta+L', //
  'alt+F2', 'alt+F4', 'ctrl+alt+Space',
};

/// The default for [action] on [platform]; quick entry has none.
GlobalHotkey? defaultGlobalHotkey(
  HotkeyAction action,
  HotkeyPlatform platform,
) => switch ((action, platform)) {
  (HotkeyAction.toggleTimer, HotkeyPlatform.mac) => const GlobalHotkey(
    key: 'T',
    ctrl: true,
    alt: true,
    meta: true,
  ),
  (HotkeyAction.toggleTimer, _) => const GlobalHotkey(
    key: 'T',
    ctrl: true,
    alt: true,
    shift: true,
  ),
  (HotkeyAction.quickEntry, _) => null,
};

/// The stored choices: an action's chord, or "off" when the user cleared it
/// (so the default doesn't come back), or nothing for the default.
class GlobalHotkeyPrefs {
  const GlobalHotkeyPrefs([this._chosen = const {}]);

  final Map<String, String> _chosen;

  static const _off = 'off';

  static GlobalHotkeyPrefs decode(String? raw) {
    if (raw == null || raw.isEmpty) return const GlobalHotkeyPrefs();
    final chosen = <String, String>{};
    for (final pair in raw.split(';')) {
      final at = pair.indexOf('=');
      if (at <= 0) continue;
      chosen[pair.substring(0, at)] = pair.substring(at + 1);
    }
    return GlobalHotkeyPrefs(chosen);
  }

  /// "toggle_timer=ctrl+alt+meta+T;quick_entry=off".
  String encode() => [
    for (final a in HotkeyAction.values)
      if (_chosen[a.id] case final v?) '${a.id}=$v',
  ].join(';');

  /// The chord [action] answers to on [platform], or null when it has none.
  GlobalHotkey? of(HotkeyAction action, HotkeyPlatform platform) {
    final chosen = _chosen[action.id];
    if (chosen == null) return defaultGlobalHotkey(action, platform);
    if (chosen == _off) return null;
    return GlobalHotkey.decode(chosen) ?? defaultGlobalHotkey(action, platform);
  }

  bool isDefault(HotkeyAction action) => !_chosen.containsKey(action.id);

  GlobalHotkeyPrefs set(HotkeyAction action, GlobalHotkey? hotkey) =>
      GlobalHotkeyPrefs({..._chosen, action.id: hotkey?.encode() ?? _off});

  GlobalHotkeyPrefs reset(HotkeyAction action) =>
      GlobalHotkeyPrefs({..._chosen}..remove(action.id));
}
