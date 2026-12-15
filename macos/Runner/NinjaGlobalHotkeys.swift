import Carbon
import Foundation

/// Desktop-wide shortcuts (docs/global-hotkeys.md): Carbon's
/// `RegisterEventHotKey`, which needs no Accessibility permission and so asks
/// the user nothing. Dart hands the chords over (`register`), each with the
/// action it runs; a press calls [onPress] with that action. No Flutter here,
/// so the native tests compile this file as it ships (docs/native-tests.md).
final class NinjaGlobalHotkeys {
  /// Runs on a press, with the action's id ("toggle_timer", "quick_entry").
  var onPress: ((String) -> Void)?

  private var refs: [UInt32: EventHotKeyRef] = [:]
  private var actions: [UInt32: String] = [:]
  private var handler: EventHandlerRef?

  /// 'NJHK': ours among the app's hot keys.
  private static let signature = OSType(0x4E4A_484B)

  deinit {
    unregisterAll()
    if let handler { RemoveEventHandler(handler) }
  }

  /// Registers [hotkeys] in place of the ones before, each a map of
  /// `action`, `key` and the four modifiers. The answer says, per action,
  /// whether the system took it: false when another app holds the chord.
  func register(_ hotkeys: [[String: Any]]) -> [String: Any] {
    installHandlerIfNeeded()
    unregisterAll()
    var answer: [String: Any] = ["supported": true]
    for (index, hotkey) in hotkeys.enumerated() {
      guard let action = hotkey["action"] as? String else { continue }
      guard let key = hotkey["key"] as? String,
        let code = NinjaGlobalHotkeys.keyCode(key)
      else {
        answer[action] = false
        continue
      }
      let modifiers = NinjaGlobalHotkeys.modifiers(
        ctrl: hotkey["ctrl"] as? Bool ?? false,
        alt: hotkey["alt"] as? Bool ?? false,
        shift: hotkey["shift"] as? Bool ?? false,
        meta: hotkey["meta"] as? Bool ?? false)
      let id = EventHotKeyID(signature: NinjaGlobalHotkeys.signature, id: UInt32(index + 1))
      var ref: EventHotKeyRef?
      let status = RegisterEventHotKey(
        code, modifiers, id, GetApplicationEventTarget(), 0, &ref)
      if status == noErr, let ref {
        refs[id.id] = ref
        actions[id.id] = action
        answer[action] = true
      } else {
        answer[action] = false
      }
    }
    return answer
  }

  func unregisterAll() {
    for ref in refs.values { UnregisterEventHotKey(ref) }
    refs.removeAll()
    actions.removeAll()
  }

  fileprivate func pressed(_ id: UInt32) {
    guard let action = actions[id] else { return }
    onPress?(action)
  }

  private func installHandlerIfNeeded() {
    guard handler == nil else { return }
    var spec = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, data in
        guard let event, let data else { return OSStatus(eventNotHandledErr) }
        var id = EventHotKeyID()
        let status = GetEventParameter(
          event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
          nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
        guard status == noErr, id.signature == NinjaGlobalHotkeys.signature else {
          return OSStatus(eventNotHandledErr)
        }
        let me = Unmanaged<NinjaGlobalHotkeys>.fromOpaque(data).takeUnretainedValue()
        me.pressed(id.id)
        return noErr
      },
      1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
  }

  /// Carbon's modifier flags for a chord.
  static func modifiers(ctrl: Bool, alt: Bool, shift: Bool, meta: Bool) -> UInt32 {
    var flags: UInt32 = 0
    if ctrl { flags |= UInt32(controlKey) }
    if alt { flags |= UInt32(optionKey) }
    if shift { flags |= UInt32(shiftKey) }
    if meta { flags |= UInt32(cmdKey) }
    return flags
  }

  /// The virtual key code of one of Dart's `kHotkeyKeys`, or nil. The ANSI
  /// codes are positions on the keyboard, the same on every layout.
  static func keyCode(_ key: String) -> UInt32? {
    let codes: [String: Int] = [
      "A": kVK_ANSI_A, "B": kVK_ANSI_B, "C": kVK_ANSI_C, "D": kVK_ANSI_D,
      "E": kVK_ANSI_E, "F": kVK_ANSI_F, "G": kVK_ANSI_G, "H": kVK_ANSI_H,
      "I": kVK_ANSI_I, "J": kVK_ANSI_J, "K": kVK_ANSI_K, "L": kVK_ANSI_L,
      "M": kVK_ANSI_M, "N": kVK_ANSI_N, "O": kVK_ANSI_O, "P": kVK_ANSI_P,
      "Q": kVK_ANSI_Q, "R": kVK_ANSI_R, "S": kVK_ANSI_S, "T": kVK_ANSI_T,
      "U": kVK_ANSI_U, "V": kVK_ANSI_V, "W": kVK_ANSI_W, "X": kVK_ANSI_X,
      "Y": kVK_ANSI_Y, "Z": kVK_ANSI_Z,
      "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3,
      "4": kVK_ANSI_4, "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7,
      "8": kVK_ANSI_8, "9": kVK_ANSI_9,
      "F1": kVK_F1, "F2": kVK_F2, "F3": kVK_F3, "F4": kVK_F4, "F5": kVK_F5,
      "F6": kVK_F6, "F7": kVK_F7, "F8": kVK_F8, "F9": kVK_F9, "F10": kVK_F10,
      "F11": kVK_F11, "F12": kVK_F12,
      "Space": kVK_Space,
    ]
    return codes[key].map { UInt32($0) }
  }
}
