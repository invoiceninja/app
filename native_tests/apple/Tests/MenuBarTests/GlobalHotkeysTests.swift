import Carbon
import XCTest

@testable import MenuBar

/// The Mac's global shortcuts (docs/global-hotkeys.md): every key Dart may
/// send maps to a code, and the modifiers to Carbon's flags.
final class GlobalHotkeysTests: XCTestCase {
  func testEveryDartKeyHasACode() {
    let keys =
      (65...90).map { String(UnicodeScalar($0)!) } + (0...9).map(String.init)
      + (1...12).map { "F\($0)" } + ["Space"]
    for key in keys {
      XCTAssertNotNil(NinjaGlobalHotkeys.keyCode(key), key)
    }
    XCTAssertEqual(NinjaGlobalHotkeys.keyCode("T"), UInt32(kVK_ANSI_T))
    XCTAssertNil(NinjaGlobalHotkeys.keyCode("Esc"))
  }

  func testModifiers() {
    XCTAssertEqual(
      NinjaGlobalHotkeys.modifiers(ctrl: true, alt: true, shift: false, meta: true),
      UInt32(controlKey) | UInt32(optionKey) | UInt32(cmdKey))
    XCTAssertEqual(NinjaGlobalHotkeys.modifiers(ctrl: false, alt: false, shift: true, meta: false), UInt32(shiftKey))
  }

  func testAKeyItCannotMapIsRefusedNotRegistered() {
    let hotkeys = NinjaGlobalHotkeys()
    let answer = hotkeys.register([["action": "toggle_timer", "key": "Esc", "ctrl": true]])
    XCTAssertEqual(answer["toggle_timer"] as? Bool, false)
    XCTAssertEqual(answer["supported"] as? Bool, true)
  }
}
