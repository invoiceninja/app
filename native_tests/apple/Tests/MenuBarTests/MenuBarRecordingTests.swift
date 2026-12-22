import AppKit
import XCTest

@testable import MenuBar

/// Automatic timesheets' recording in the menu bar
/// (docs/automatic-timesheets.md § The recording indicator).
@MainActor
final class MenuBarRecordingTests: XCTestCase {
  var sent: [(method: String, arguments: [String: Any])] = []
  var timer: NinjaMenuBarTimer!

  static let strings: [String: String] = [
    "header": "Automatic timesheets", "status": "Recording on this Mac · since 8:02 AM",
    "pause15": "Pause for 15 minutes", "pause60": "Pause for 1 hour",
    "pauseTomorrow": "Pause until tomorrow", "resume": "Resume",
    "quit": "Quit Invoice Ninja (stops recording)",
  ]

  override func setUp() async throws {
    _ = NSApplication.shared
    sent = []
    timer = NinjaMenuBarTimer()
    timer.send = { [weak self] method, arguments, _ in self?.sent.append((method, arguments)) }
  }

  override func tearDown() async throws {
    timer.apply(["visible": false])
    timer = nil
  }

  func menu(paused: Bool, review: Bool = false) -> NSMenu {
    timer.apply([
      "visible": true, "companyId": "", "animated": false,
      "strings": ["quit": "Quit", "open": "Open Invoice Ninja"],
      "recording": ["paused": paused, "review": review, "strings": Self.strings],
    ])
    let menu = NSMenu()
    timer.menuNeedsUpdate(menu)
    return menu
  }

  func titles(_ menu: NSMenu) -> [String] {
    menu.items.filter { !$0.isSeparatorItem }.map(\.title)
  }

  func choose(_ menu: NSMenu, _ title: String) {
    guard let item = menu.items.first(where: { $0.title == title }), let action = item.action
    else { return XCTFail("no row \(title)") }
    _ = (item.target as AnyObject).perform(action, with: item)
  }

  func testRecordingComesFirstWithItsPauses() {
    let m = menu(paused: false)
    XCTAssertEqual(
      Array(titles(m).prefix(5)),
      [
        "Automatic timesheets", "Recording on this Mac · since 8:02 AM", "Pause for 15 minutes",
        "Pause for 1 hour", "Pause until tomorrow",
      ])
    XCTAssertEqual(
      Array(titles(m).suffix(2)), ["Open Invoice Ninja", "Quit Invoice Ninja (stops recording)"],
      "recording alone: the way in, and Quit says it stops recording")
    choose(m, "Pause for 1 hour")
    XCTAssertEqual(sent.last?.method, "recordingPause")
    XCTAssertEqual(sent.last?.arguments["minutes"] as? Int, 60)
    choose(m, "Pause until tomorrow")
    XCTAssertEqual(sent.last?.arguments["minutes"] as? Int, 0)
  }

  func testPausedOffersResume() {
    let m = menu(paused: true)
    XCTAssertTrue(titles(m).contains("Resume"))
    XCTAssertFalse(titles(m).contains("Pause for 1 hour"))
    choose(m, "Resume")
    XCTAssertEqual(sent.last?.method, "recordingResume")
  }

  func testPausedForReviewResumesThroughTheApp() {
    var shown = 0
    timer.showWindow = { shown += 1 }
    choose(menu(paused: true), "Resume")
    XCTAssertEqual(shown, 0)
    choose(menu(paused: true, review: true), "Resume")
    XCTAssertEqual(sent.last?.method, "recordingResume")
    XCTAssertEqual(shown, 1, "the day to review shows in the window")
  }

  func testReviewTodayShowsTheWindow() {
    XCTAssertFalse(titles(menu(paused: false)).contains { $0.hasPrefix("Review today") })
    var strings = Self.strings
    strings["reviewToday"] = "Review today · 3h 20m"
    timer.apply([
      "visible": true, "companyId": "", "animated": false,
      "recording": ["paused": false, "strings": strings],
    ])
    let m = NSMenu()
    timer.menuNeedsUpdate(m)
    var shown = 0
    timer.showWindow = { shown += 1 }
    choose(m, "Review today · 3h 20m")
    XCTAssertEqual(shown, 1)
    XCTAssertEqual(sent.last?.method, "recordingReview")
  }

  func testTheIconCantBeDraggedOffWhileRecording() {
    _ = menu(paused: false)
    XCTAssertFalse(timer.removable)
    timer.apply(["visible": true, "companyId": "co1", "strings": ["quit": "Quit"]])
    XCTAssertTrue(timer.removable, "a timer alone may be dragged off, as before")
  }

  func testTheMarkIsDrawnOnlyWhileRecording() {
    let icon = NinjaMenuBarIcon.image(.asleep, darkBar: false)
    XCTAssertTrue(NinjaMenuBarTimer.marked(icon, recording: nil, darkBar: false) === icon)
    let marked = NinjaMenuBarTimer.marked(
      icon, recording: NinjaMenuBarTimer.Recording(), darkBar: false)
    XCTAssertFalse(marked.isTemplate, "a red dot can't be a template")
    XCTAssertEqual(marked.size, icon.size, "one size, or the time beside it would move")
    XCTAssertNotNil(marked.cgImage(forProposedRect: nil, context: nil, hints: nil))
  }

  func testARecordingStateWithNothingInItIsNoRecording() {
    XCTAssertNil(NinjaMenuBarTimer.Recording("yes"))
    XCTAssertEqual(NinjaMenuBarTimer.Recording([:])?.paused, false)
  }
}
