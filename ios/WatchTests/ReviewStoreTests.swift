import Foundation
import XCTest

@testable import InvoiceNinjaWatch

/// The independent review's findings (2026-12-14) at the store: what is
/// handed to WatchConnectivity, what another process wrote, the faces'
/// reload budget, canStop.
@MainActor
final class ReviewStoreTests: XCTestCase {
  let now = Fixtures.writtenAt + 5_000
  var transport = FakeTransport()
  var reloads = 0

  private func store(persist: Bool = false) -> WatchStore {
    let s = WatchStore(engine: WatchEngine(format: Fixtures.utc))
    s.persist = persist
    s.notifier = nil
    s.transport = transport
    s.haptic = { _ in }
    s.reloadFaces = { [unowned self] in self.reloads += 1 }
    s.clock = { [now] in Date(ms: now) }
    return s
  }

  private var fixtureJSON: String { String(decoding: Fixtures.data("v1_watch.json"), as: UTF8.self) }

  // 1: once handed to WatchConnectivity a command is answered, never deleted.

  func testAHandedOffStopIsUndoneOnThePhoneToo() throws {
    let s = store()
    s.receive(stateJSON: fixtureJSON)
    s.stop(try XCTUnwrap(s.engine.running(now: now).first))
    XCTAssertEqual(s.engine.local.queue.first?.state, .handedOff)
    let group = try XCTUnwrap(s.engine.local.stops.first?.group)
    s.clock = { [now] in Date(ms: now + 1_000) }
    s.undoStop(group: group)
    XCTAssertEqual(transport.sent.map(\.kind), ["stop", "undoStop"])
  }

  func testAStopTheSessionCouldntTakeIsDeletedOnUndo() throws {
    transport.accepts = false
    let s = store()
    s.receive(stateJSON: fixtureJSON)
    s.stop(try XCTUnwrap(s.engine.running(now: now).first))
    XCTAssertEqual(s.engine.local.queue.first?.state, .unsent)
    let group = try XCTUnwrap(s.engine.local.stops.first?.group)
    s.clock = { [now] in Date(ms: now + 1_000) }
    s.undoStop(group: group)
    XCTAssertTrue(s.engine.local.queue.isEmpty, "it never left the watch")
  }

  func testAFailedTransferAndALostMessageAreSentAgain() throws {
    let s = store()
    s.receive(stateJSON: fixtureJSON)
    s.stop(try XCTUnwrap(s.engine.running(now: now).first))
    let id = try XCTUnwrap(transport.sent.first?.id)
    s.sendFailed(id)
    XCTAssertEqual(transport.sent.map(\.id), [id, id])
    s.clock = { [now] in Date(ms: now + 120_000) }
    s.wake()
    XCTAssertEqual(transport.sent.count, 3, "no verdict after a minute and not held: again")
    transport.outstanding = [id]
    s.clock = { [now] in Date(ms: now + 300_000) }
    s.wake()
    XCTAssertEqual(transport.sent.count, 3, "held by the system: left to it")
  }

  // 10: the complications reload only when what they draw changed.

  func testTheFacesReloadOnlyWhenTheyChange() throws {
    let s = store()
    s.receive(stateJSON: fixtureJSON)
    let after = reloads
    for i in 1...5 {
      s.clock = { [now] in Date(ms: now + Int64(i) * 7_000) }
      s.refreshSideEffects()
    }
    XCTAssertEqual(reloads, after, "the clock moving is not a change")
    s.stop(try XCTUnwrap(s.engine.running(now: s.now).first))
    XCTAssertEqual(reloads, after + 1)
  }

  // 5: Siri, the Action button and the Control never stop a timer the user
  // may not stop.

  func testTheIntentLeavesAnUnstoppableTimer() throws {
    let s = store()
    var j = Fixtures.json("v1_watch.json")
    Fixtures.timer(&j) { t in
      var timers = t["timers"] as! [[String: Any]]
      timers[0]["canStop"] = false
      t["timers"] = timers
    }
    s.receive(stateJSON: String(decoding: try JSONSerialization.data(withJSONObject: j), as: UTF8.self))
    XCTAssertEqual(s.stopFromIntent(), 0)
    XCTAssertTrue(transport.sent.isEmpty)
  }

  // 2: a stop the Control queued in the files (another process) is adopted
  // before this store saves over it.

  func testAStopQueuedByTheControlSurvivesTheAppsNextSave() throws {
    let root = try XCTUnwrap(WatchFiles.root)
    try? FileManager.default.removeItem(at: root)
    defer { try? FileManager.default.removeItem(at: root) }
    let s = store(persist: true)
    s.receive(stateJSON: fixtureJSON)
    // The widget extension's process: the files, not this store.
    XCTAssertEqual(WatchStopTimerIntent.stopInFiles(now: now + 1_000), 1)
    // A background delivery in the app's process.
    s.receive(stateJSON: fixtureJSON)
    XCTAssertEqual(s.engine.local.stops.count, 1, "the Control's stop is kept")
    XCTAssertEqual(WatchFiles.loadLocal().stops.count, 1, "and not saved over")
    XCTAssertTrue(s.engine.running(now: now + 2_000).isEmpty)
  }

  // Final review: the engine the files give (the app's launch, the Stop
  // intent) keeps the session tokens it persisted.

  func testTheFilesEngineKeepsItsSessionTokens() throws {
    let root = try XCTUnwrap(WatchFiles.root)
    try? FileManager.default.removeItem(at: root)
    defer { try? FileManager.default.removeItem(at: root) }
    let data = Fixtures.data("v1_watch.json")
    let p = try XCTUnwrap(WatchProjection.decode(data))
    var e = WatchEngine(projection: p, format: Fixtures.utc)
    let ref = try XCTUnwrap(e.running(now: now).first?.ref)
    e.local.sessions = [
      SessionToken(companyId: ref.companyId, taskId: ref.taskId, token: "persisted", since: ref.runningSince + 500)
    ]
    WatchFiles.saveProjection(data)
    WatchFiles.saveLocal(e.local)
    let loaded = WatchFiles.engine()
    XCTAssertEqual(loaded.local.sessions.first?.token, "persisted")
    XCTAssertEqual(loaded.local.sessions.first?.since, ref.runningSince + 500)
  }
}
