#ifndef RUNNER_GLOBAL_HOTKEY_KEYS_H_
#define RUNNER_GLOBAL_HOTKEY_KEYS_H_

#include <cstdint>
#include <string>

// The desktop-wide shortcuts' keys and modifiers as RegisterHotKey takes them
// (docs/global-hotkeys.md). Plain C++ with the Win32 values spelled out, so a
// unit test runs it on any machine (native_tests/cpp, docs/native-tests.md).

// MOD_ALT, MOD_CONTROL, MOD_SHIFT, MOD_WIN, MOD_NOREPEAT.
constexpr uint32_t kHotkeyModAlt = 0x0001;
constexpr uint32_t kHotkeyModControl = 0x0002;
constexpr uint32_t kHotkeyModShift = 0x0004;
constexpr uint32_t kHotkeyModWin = 0x0008;
constexpr uint32_t kHotkeyModNoRepeat = 0x4000;

// The virtual-key code of one of Dart's kHotkeyKeys, or 0 for none.
inline uint32_t NinjaHotkeyVirtualKey(const std::string& key) {
  if (key.size() == 1) {
    const char c = key[0];
    if (c >= 'A' && c <= 'Z') return static_cast<uint32_t>(c);  // VK_A..
    if (c >= '0' && c <= '9') return static_cast<uint32_t>(c);  // VK_0..
    return 0;
  }
  if (key == "Space") return 0x20;  // VK_SPACE
  if (key.size() >= 2 && key[0] == 'F') {
    int n = 0;
    for (size_t i = 1; i < key.size(); ++i) {
      if (key[i] < '0' || key[i] > '9') return 0;
      n = n * 10 + (key[i] - '0');
    }
    if (n >= 1 && n <= 12) return 0x70 + (n - 1);  // VK_F1..VK_F12
  }
  return 0;
}

// The modifiers, without repeat: a held chord is one press.
inline uint32_t NinjaHotkeyModifiers(bool ctrl, bool alt, bool shift,
                                     bool meta) {
  uint32_t mods = kHotkeyModNoRepeat;
  if (ctrl) mods |= kHotkeyModControl;
  if (alt) mods |= kHotkeyModAlt;
  if (shift) mods |= kHotkeyModShift;
  if (meta) mods |= kHotkeyModWin;
  return mods;
}

#endif  // RUNNER_GLOBAL_HOTKEY_KEYS_H_
