import AppKit
import XCTest

@testable import Activity

/// The recorder's AppKit half, where it runs headless
/// (docs/automatic-timesheets.md § The Mac recorder).
@MainActor
final class NinjaActivityRecorderTests: XCTestCase {
  /// App Nap would slow a hidden window's 15-second ticker to a crawl, so
  /// recording holds an activity (one that lets the Mac sleep) until it stops.
  func testRecordingHoldsOffAppNapUntilItStops() {
    _ = NSApplication.shared
    let recorder = NinjaActivityRecorder()
    XCTAssertFalse(recorder.holdsActivity)
    recorder.start(titles: false, owner: "user-a")
    XCTAssertTrue(recorder.holdsActivity)
    _ = recorder.stop()
    XCTAssertFalse(recorder.holdsActivity)
  }

  /// A stop (a pause, a sign-out, a wipe) forgets what the last quit kept.
  func testAStopForgetsTheQuitsSpan() {
    let key = "ninja.activity.pendingSpans"
    UserDefaults.standard.set(
      NinjaActivityCore.encodePending([["appId": "a"]], owner: "user-a"), forKey: key)
    _ = NinjaActivityRecorder().stop()
    XCTAssertNil(UserDefaults.standard.data(forKey: key))
  }
}
