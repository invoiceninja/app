import AppKit
import XCTest

@testable import Activity

private final class MemoryPendingStore: NinjaPendingStore {
  var data: Data?
  var uses = 0
  func read() -> Data? { data }
  func write(_ data: Data) {
    uses += 1
    self.data = data
  }
  func delete() {
    uses += 1
    data = nil
  }
}

/// The recorder's AppKit half, where it runs headless
/// (docs/automatic-timesheets.md § The Mac recorder).
@MainActor
final class NinjaActivityRecorderTests: XCTestCase {
  /// App Nap would slow a hidden window's 15-second ticker to a crawl, so
  /// recording holds an activity (one that lets the Mac sleep) until it stops.
  func testRecordingHoldsOffAppNapUntilItStops() {
    _ = NSApplication.shared
    let recorder = NinjaActivityRecorder(pending: MemoryPendingStore())
    XCTAssertFalse(recorder.holdsActivity)
    recorder.start(titles: false, owner: "user-a")
    XCTAssertTrue(recorder.holdsActivity)
    _ = recorder.stop()
    XCTAssertFalse(recorder.holdsActivity)
  }

  /// A stop (a pause, a sign-out, a wipe) forgets what the last quit kept.
  func testAStopForgetsTheQuitsSpan() {
    let store = MemoryPendingStore()
    store.data = NinjaActivityCore.encodePending([["appId": "a"]], owner: "user-a")
    _ = NinjaActivityRecorder(pending: store).stop()
    XCTAssertNil(store.data)
  }

  /// What a quit keeps goes only through the store (the Keychain), for its
  /// owner, once; never into the app's defaults, a plain file.
  func testAKeptSpanIsHandedOverOnceAndOnlyToItsOwner() {
    let store = MemoryPendingStore()
    let recorder = NinjaActivityRecorder(pending: store)
    store.write(NinjaActivityCore.encodePending([["appId": "a"]], owner: "user-a")!)
    XCTAssertEqual(recorder.takePending(owner: "user-a").count, 1)
    XCTAssertTrue(recorder.takePending(owner: "user-a").isEmpty)
    store.write(NinjaActivityCore.encodePending([["appId": "a"]], owner: "user-a")!)
    XCTAssertTrue(recorder.takePending(owner: "user-b").isEmpty)
    recorder.start(titles: false, owner: "user-a")
    recorder.stopForQuit()
    XCTAssertNil(UserDefaults.standard.object(forKey: "ninja.activity.pendingSpans"))
  }

  /// Every user of the Mac app has a recorder; one who never records gets no
  /// Keychain call when they quit.
  func testAQuitWhileNotRecordingTouchesNothing() {
    let store = MemoryPendingStore()
    NinjaActivityRecorder(pending: store).stopForQuit()
    XCTAssertEqual(store.uses, 0)
  }

  func testRunningAppsLeaveThisOneOut() {
    let apps = NinjaActivityRecorder.runningApps()
    XCTAssertFalse(apps.contains { $0["id"] == Bundle.main.bundleIdentifier })
    XCTAssertTrue(apps.allSatisfy { !($0["id"] ?? "").isEmpty && !($0["name"] ?? "").isEmpty })
  }
}
