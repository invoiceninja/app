import Foundation
import XCTest

#if canImport(WatchCore)
  @testable import WatchCore
#else
  @testable import InvoiceNinjaWatch
#endif

/// The independent review's findings (2026-12-14), each pinned.
final class ReviewTests: XCTestCase {
  let now = Fixtures.writtenAt + 5_000

  private func idle(_ e: WatchEngine, at: Int64? = nil) -> IdleModel? {
    if case .idle(let m) = e.screen(now: at ?? now) { return m }
    return nil
  }

  private func row(_ e: WatchEngine, _ task: String) -> StartRow {
    e.startRows(now: now).first { $0.recent.taskId == task }!
  }

  private func idleEngine() -> WatchEngine {
    Fixtures.engine("v1_watch.json") { j in Fixtures.timer(&j) { $0["timers"] = [] } }
  }

  private func two(_ edit: @escaping (inout [String: Any]) -> Void = { _ in }) -> WatchEngine {
    Fixtures.engine("v1_watch.json") { j in
      Fixtures.timer(&j) { t in t["timers"] = (t["timers"] as! [[String: Any]]) + [Fixtures.secondTimer()] }
      edit(&j)
    }
  }

  private func later(_ at: Int64, results: [[String: Any]], timers: [[String: Any]]? = nil) -> WatchProjection {
    Fixtures.projection { j in
      j["writtenAt"] = at
      j["results"] = results
      if let timers { Fixtures.timer(&j) { $0["timers"] = timers } }
    }
  }

  // MARK: 1. A command handed to WatchConnectivity is answered, never deleted

  func testAHandedOffStopIsUndoneBySendingAnUndo() throws {
    var e = Fixtures.engine()
    let stop = try XCTUnwrap(e.stop(e.running(now: now)[0], now: now))
    e.handedOff(stop.id, now: now)
    let group = try XCTUnwrap(idle(e)?.stopped?.group)
    XCTAssertEqual(idle(e)?.stopped?.status, .waiting, "handed off is still waiting for the iPhone")
    XCTAssertEqual(e.waitingCount, 1)
    XCTAssertTrue(e.toSend().isEmpty, "not sent twice")
    let undo = try XCTUnwrap(e.undoStop(group: group, now: now + 1000), "the stop may land: answer it")
    XCTAssertEqual(undo.kind, "undoStop")
    XCTAssertEqual(e.local.queue.map(\.id), [stop.id, undo.id])
  }

  func testAHandedOffStartIsCancelledBySendingACancel() throws {
    var e = idleEngine()
    let start = try XCTUnwrap(e.start(row(e, "t2"), now: now))
    e.handedOff(start.id, now: now)
    let t = try XCTUnwrap(e.running(now: now + 2000).first)
    let cancel = try XCTUnwrap(e.cancelStart(t, now: now + 2000))
    XCTAssertEqual(cancel.kind, "cancelStart")

    var f = idleEngine()
    let s2 = try XCTUnwrap(f.start(row(f, "t2"), now: now))
    f.handedOff(s2.id, now: now)
    let t2 = try XCTUnwrap(f.running(now: now + 2000).first)
    guard case .booked(let answers) = row(f, "t4").kind else { return XCTFail() }
    let swap = try XCTUnwrap(f.wrongTask(t2, pick: row(f, "t4"), answer: answers[1], now: now + 3000))
    XCTAssertEqual(swap.kind, "batch", "Wrong task? answers a handed-off start with a batch")
  }

  func testAHandedOffStopsEndTimeChangesByBatch() throws {
    var e = Fixtures.engine()
    let stop = try XCTUnwrap(e.stop(e.running(now: now)[0], now: now))
    e.handedOff(stop.id, now: now)
    let group = try XCTUnwrap(idle(e)?.stopped?.group)
    let b = try XCTUnwrap(e.changeEndTime(group: group, stopAt: now - 60_000, now: now + 2000))
    XCTAssertEqual(b.kind, "batch")
  }

  func testAFailedTransferIsSentAgainAndALostOneResent() throws {
    var e = Fixtures.engine()
    let stop = try XCTUnwrap(e.stop(e.running(now: now)[0], now: now))
    e.handedOff(stop.id, now: now)
    XCTAssertTrue(e.resendable(now: now + 30_000, outstanding: []).isEmpty, "too soon")
    XCTAssertTrue(e.resendable(now: now + 61_000, outstanding: [stop.id]).isEmpty, "still held by the system")
    XCTAssertEqual(e.resendable(now: now + 61_000, outstanding: []).map(\.id), [stop.id])
    e.sendFailed(stop.id)
    XCTAssertEqual(e.toSend().map(\.id), [stop.id])
  }

  // MARK: 3. The last of several timers stopped keeps every card's Undo

  func testStoppingEveryTimerOneByOneKeepsEachUndo() throws {
    var e = two()
    let timers = e.running(now: now)
    e.stop(timers[0], now: now, fromSeveral: true)
    e.stop(timers[1], now: now + 1000, fromSeveral: true)
    let m = try XCTUnwrap(idle(e, at: now + 2000))
    XCTAssertEqual(Set(m.cards.map(\.stop.ref.taskId)), ["t1", "t9"])
    // Each card's Undo works (still on the watch, so deleted, nothing sent).
    for card in m.cards { e.undoStop(group: card.stop.group, now: now + 2000) }
    XCTAssertEqual(e.running(now: now + 2000).count, 2)
    XCTAssertTrue(e.local.queue.isEmpty)
  }

  // MARK: 4. A refused Cancel shows the start running again

  func testARefusedCancelShowsTheTimerTheIphoneStillRuns() throws {
    var e = idleEngine()
    let start = try XCTUnwrap(e.start(row(e, "t2"), now: now))
    e.receive(RelayReply(id: start.id, queued: true, reason: nil), now: now)
    let t = try XCTUnwrap(e.running(now: now + 2000).first)
    let cancel = try XCTUnwrap(e.cancelStart(t, now: now + 2000))
    XCTAssertTrue(e.running(now: now + 2000).isEmpty)
    let refused: [String: Any] = [
      "id": cancel.id, "kind": "cancelStart", "outcome": "refused", "reason": "expired",
      "at": now + 2000, "companyId": "co1", "taskId": "t2", "handledAt": now + 3000,
    ]
    let listed: [String: Any] = [
      "companyId": "co1", "taskId": "t2", "title": "Logo refresh", "client": "Lumen Labs", "project": "",
      "runningSince": now, "workedSoFar": 0, "canStop": true, "inForm": false,
    ]
    e.receive(later(now + 4000, results: [refused], timers: [listed]), now: now + 4000)
    XCTAssertEqual(e.running(now: now + 4000).map(\.ref.taskId), ["t2"])
  }

  func testARelayRefusedCancelShowsTheStartAgain() throws {
    var e = idleEngine()
    let start = try XCTUnwrap(e.start(row(e, "t2"), now: now))
    e.receive(RelayReply(id: start.id, queued: true, reason: nil), now: now)
    let t = try XCTUnwrap(e.running(now: now + 2000).first)
    let cancel = try XCTUnwrap(e.cancelStart(t, now: now + 2000))
    e.receive(RelayReply(id: cancel.id, queued: false, reason: "expired"), now: now + 3000)
    XCTAssertEqual(e.running(now: now + 3000).map(\.ref.taskId), ["t2"])
  }

  // MARK: 5. A refused stop shows the timer; canStop is honoured everywhere

  func testARefusedStopShowsTheTimerRunning() throws {
    var e = Fixtures.engine()
    let stop = try XCTUnwrap(e.stop(e.running(now: now)[0], now: now))
    let refused: [String: Any] = [
      "id": stop.id, "kind": "stop", "outcome": "refused", "reason": "changed", "at": now,
      "companyId": "co1", "taskId": "t1", "from": Fixtures.t1Since, "to": now, "handledAt": now + 1000,
    ]
    e.receive(later(now + 2000, results: [refused]), now: now + 2000)
    XCTAssertEqual(e.running(now: now + 2000).map(\.ref.taskId), ["t1"])
  }

  func testATimerThatCantBeStoppedIsNeverStopped() throws {
    var e = two { j in
      Fixtures.timer(&j) { t in
        var timers = t["timers"] as! [[String: Any]]
        timers[0]["canStop"] = false
        t["timers"] = timers
      }
    }
    let locked = try XCTUnwrap(e.running(now: now).first { !$0.canStop })
    XCTAssertNil(e.stop(locked, now: now))
    let all = try XCTUnwrap(e.stopAll(e.running(now: now), now: now))
    let timers = Fixtures.body(all)["timers"] as! [[String: Any]]
    XCTAssertEqual(timers.map { $0["taskId"] as? String }, ["t9"])
  }

  // MARK: 6. Wrong task? has a deadline the UI can keep

  func testWrongTaskHasADeadline() throws {
    var e = idleEngine()
    e.start(row(e, "t2"), now: now)
    let t = try XCTUnwrap(e.running(now: now + 1000).first)
    XCTAssertEqual(e.wrongTaskDeadline(t), now + WatchEngine.cancelWindow)
    XCTAssertNil(Fixtures.engine().wrongTaskDeadline(Fixtures.engine().running(now: now)[0]))
  }

  // MARK: 9. The Smart Stack boost starts when the Live Activity ends

  func testTheBoostStartsAtEightHours() {
    let e = Fixtures.engine()
    let ended = Fixtures.t1Since + WatchEngine.liveActivityLife
    let timeline = e.faceTimeline(now: now)
    let entry = timeline.first { $0.date == ended }
    XCTAssertNotNil(entry, "an entry when iOS ends the Live Activity")
    XCTAssertEqual(entry?.state.boost, true)
    XCTAssertEqual(timeline.first?.state.boost, false)
    XCTAssertTrue(e.face(now: ended).boost, "at eight hours exactly")
  }

  func testABoostLastsUntilTheNextEntry() {
    let e = Fixtures.engine { j in Fixtures.timer(&j) { $0["enabled"] = false } }
    let timeline = e.faceTimeline(now: now)
    XCTAssertTrue(timeline[0].state.boost)
    XCTAssertEqual(timeline.boostSeconds(at: 0), TimeInterval(timeline[1].date - now) / 1000)
    XCTAssertEqual(timeline.boostSeconds(at: timeline.count - 1), 8 * 3600)
    XCTAssertGreaterThan(timeline.boostSeconds(at: 0), 15 * 60, "longer than the old fixed 15 minutes")
  }

  // MARK: 12. What is on disk survives an update

  func testLocalDecodesAcrossVersions() throws {
    let json = """
      {"userId":"u1","futureKey":{"a":1},
       "queue":[
         {"id":"q1","kind":"stop","at":5,"userId":"u1","json":"{}","state":"someNewState","futureField":true},
         {"id":"q2","json":"{}"},
         {"broken":true},
         {"id":"q3","kind":"stop","at":6,"userId":"u1","json":"{}","state":"handedOff","handedAt":7}
       ],
       "starts":[{"commandId":"c","companyId":"co1","taskId":"t","at":9}],
       "stops":[{"commandId":"s","ref":{"companyId":"co1","taskId":"t","runningSince":1},"stoppedAt":9}],
       "notices":[{"id":"n"}]}
      """
    let local = try JSONDecoder().decode(WatchLocal.self, from: Data(json.utf8))
    XCTAssertEqual(local.queue.map(\.id), ["q1", "q2", "q3"], "a bad element is skipped, the rest kept")
    XCTAssertEqual(local.queue[0].state, .unsent, "an unknown state is sent again")
    XCTAssertEqual(local.queue[2].state, .handedOff)
    XCTAssertEqual(local.starts.first?.runningSince, 9)
    XCTAssertEqual(local.stops.first?.stopAt, 9)
    XCTAssertEqual(local.notices.first?.reason, "missing")
    XCTAssertFalse(local.welcomed)
    // And back.
    XCTAssertEqual(try JSONDecoder().decode(WatchLocal.self, from: JSONEncoder().encode(local)), local)
  }
}
