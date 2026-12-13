import Foundation
import XCTest

#if canImport(WatchCore)
  @testable import WatchCore
#else
  @testable import InvoiceNinjaWatch
#endif

/// The watch's reducer: taps, replies and projections, through a morning.
final class EngineTests: XCTestCase {
  let now = Fixtures.writtenAt + 5_000

  private func running(_ e: WatchEngine, at: Int64? = nil) -> RunningModel? {
    if case .running(let m) = e.screen(now: at ?? now) { return m }
    return nil
  }

  private func idle(_ e: WatchEngine, at: Int64? = nil) -> IdleModel? {
    if case .idle(let m) = e.screen(now: at ?? now) { return m }
    return nil
  }

  private func row(_ e: WatchEngine, _ task: String, at: Int64? = nil) -> StartRow {
    e.startRows(now: at ?? now).first { $0.recent.taskId == task }!
  }

  private func reply(_ e: inout WatchEngine, _ q: QueuedCommand?, queued: Bool = true, reason: String? = nil) {
    e.receive(RelayReply(id: q!.id, queued: queued, reason: reason), now: now)
  }

  /// The fixture written again at [at], with [results] and t1 gone or kept.
  private func later(
    _ at: Int64, results: [[String: Any]] = [], timers: [[String: Any]]? = nil
  ) -> WatchProjection {
    Fixtures.projection { j in
      j["writtenAt"] = at
      j["results"] = results
      if let timers { Fixtures.timer(&j) { $0["timers"] = timers } }
    }
  }

  // MARK: Screens

  func testNoProjectionIsLooking() {
    XCTAssertEqual(WatchEngine().screen(now: now), .looking)
  }

  func testRunningFromTheFixture() throws {
    let e = Fixtures.engine()
    let m = try XCTUnwrap(running(e))
    XCTAssertEqual(m.timer.ref.taskId, "t1")
    XCTAssertEqual(m.timer.title, "Homepage hero redesign")
    XCTAssertEqual(m.timer.company, "Dev's Electric")
    XCTAssertNil(m.wrongTaskUntil, "started elsewhere")
    // Today: 1h done + 1h 30m 05s of this session.
    XCTAssertEqual(m.today, 3600 + 5405)
    XCTAssertEqual(m.doubleTapFrom, Fixtures.t1Since + 5_000)
    // Switch to offers the active company's rows that aren't running.
    XCTAssertEqual(m.switchRows.map(\.recent.taskId), ["t4", "t2", "t3"])
  }

  func testRowKinds() {
    let e = Fixtures.engine()
    XCTAssertEqual(row(e, "t2").kind, .quick)
    XCTAssertEqual(row(e, "t3").kind, .phone, "no wristUntil: only the iPhone can start it")
    guard case .booked(let answers) = row(e, "t4").kind else { return XCTFail() }
    XCTAssertEqual(answers.map(\.answer), ["booking", "now"])
    // Past every answer's wristUntil the booked job goes to the phone.
    XCTAssertEqual(row(e, "t4", at: 1_791_982_800_001).kind, .phone)
    // Past the plain start's, too.
    XCTAssertEqual(row(e, "t2", at: 1_792_105_200_000).kind, .phone)
  }

  func testStillOnItWhenItsTimeComes() {
    let e = Fixtures.engine()
    if case .stillOnIt = e.screen(now: 1_791_993_600_000) {} else { XCTFail() }
  }

  func testSeveralTimersAcrossCompanies() throws {
    let e = Fixtures.engine { j in
      Fixtures.timer(&j) { t in
        t["timers"] = (t["timers"] as! [[String: Any]]) + [Fixtures.secondTimer()]
      }
    }
    guard case .several(let m) = e.screen(now: now) else { return XCTFail() }
    XCTAssertEqual(m.timers.map(\.ref.taskId), ["t9", "t1"], "newest first")
    XCTAssertTrue(m.showCompany)
  }

  func testAppLockShowsNoNames() throws {
    let e = Fixtures.engine("v1_watch_locked.json")
    let m = try XCTUnwrap(running(e))
    XCTAssertEqual(m.timer.title, "")
    XCTAssertEqual(m.switchRows.count, 1)
    XCTAssertEqual(e.face(now: now).name, "")
  }

  func testSignedOutWipesWhatTheWristDid() {
    var e = Fixtures.engine()
    e.stop(e.running(now: now)[0], now: now)
    e.receive(WatchProjection.decode(Fixtures.data("v1_watch_signed_out.json"))!, now: now)
    XCTAssertEqual(e.screen(now: now), .signedOut)
    XCTAssertTrue(e.local.stops.isEmpty)
    XCTAssertEqual(e.local.queue.count, 1, "kept for the same user")
    XCTAssertTrue(e.toSend().isEmpty, "nothing sent while signed out")
    // The same user again: it goes.
    e.receive(later(now + 1000), now: now + 1000)
    XCTAssertEqual(e.toSend().count, 1)
  }

  func testAnotherUserDropsTheQueue() {
    var e = Fixtures.engine()
    e.stop(e.running(now: now)[0], now: now)
    e.receive(Fixtures.projection { $0["userId"] = "u2"; $0["writtenAt"] = Fixtures.writtenAt + 9000 }, now: now)
    XCTAssertTrue(e.local.queue.isEmpty)
    XCTAssertEqual(e.local.userId, "u2")
  }

  func testAnOlderProjectionIsIgnored() {
    var e = Fixtures.engine()
    e.receive(later(Fixtures.writtenAt - 60_000, timers: []), now: now)
    XCTAssertNotNil(running(e))
  }

  func testUpdatePhoneOnANewerContractOrRelay() {
    var e = Fixtures.engine()
    e.receive(Fixtures.projection { $0["v"] = 2 }, now: now)
    XCTAssertEqual(e.screen(now: now), .updatePhone)

    var f = Fixtures.engine()
    let q = f.stop(f.running(now: now)[0], now: now)
    reply(&f, q, queued: false, reason: "version")
    XCTAssertEqual(f.screen(now: now), .updatePhone)
    XCTAssertTrue(f.toSend().isEmpty)
  }

  // MARK: Stop, Undo, Change end time

  func testStopShowsStoppedAtOnceAndFollowsWhereTheTimeIs() throws {
    var e = Fixtures.engine()
    let t = e.running(now: now)[0]
    let q = try XCTUnwrap(e.stop(t, now: now))
    let body = Fixtures.body(q)
    XCTAssertEqual(body["kind"] as? String, "stop")
    XCTAssertEqual(Fixtures.int(body["runningSince"]), Fixtures.t1Since)
    XCTAssertEqual(Fixtures.int(body["at"]), now)
    XCTAssertNil(body["stopAt"])

    var m = try XCTUnwrap(idle(e)?.stopped)
    XCTAssertEqual(m.rows.map(\.seconds), [5405])
    XCTAssertEqual(m.status, .waiting)
    XCTAssertEqual(m.undoFrom, now + 800)
    XCTAssertEqual(e.waitingCount, 1)

    reply(&e, q)
    m = try XCTUnwrap(idle(e)?.stopped)
    XCTAssertEqual(m.status, .opens)
    XCTAssertEqual(e.waitingCount, 0)

    // The phone applied it; the projection, written since, has no t1.
    let applied: [String: Any] = [
      "id": q.id, "kind": "stop", "outcome": "applied", "at": now, "companyId": "co1",
      "taskId": "t1", "from": Fixtures.t1Since, "to": now, "handledAt": now + 1000, "saved": false,
    ]
    e.receive(later(now + 2000, results: [applied], timers: []), now: now + 2000)
    XCTAssertEqual(idle(e, at: now + 2000)?.stopped?.status, .onPhone)
    var saved = applied
    saved["saved"] = true
    e.receive(later(now + 3000, results: [saved], timers: []), now: now + 3000)
    XCTAssertEqual(idle(e, at: now + 3000)?.stopped?.status, .saved)
    // Gone after the Undo window.
    XCTAssertNil(idle(e, at: now + WatchEngine.undoWindow + 1)?.stopped)
  }

  func testStoppedAtIsClampedToTheSession() throws {
    var e = Fixtures.engine()
    let t = e.running(now: now)[0]
    let q = e.stop(t, stopAt: Fixtures.t1Since - 99_000, now: now)
    XCTAssertEqual(Fixtures.int(Fixtures.body(q)["stopAt"]), Fixtures.t1Since)
    let r = e.stop(t, stopAt: now + 99_000, now: now)
    XCTAssertEqual(Fixtures.int(Fixtures.body(r)["stopAt"]), now)
  }

  func testUndoTakesTapsOnlyFrom800ms() throws {
    var e = Fixtures.engine()
    let q = e.stop(e.running(now: now)[0], now: now)
    reply(&e, q)
    let group = try XCTUnwrap(idle(e)?.stopped?.group)
    XCTAssertNil(e.undoStop(group: group, now: now + 799))
    let u = try XCTUnwrap(e.undoStop(group: group, now: now + 800))
    let body = Fixtures.body(u)
    XCTAssertEqual(body["kind"] as? String, "undoStop")
    XCTAssertEqual(Fixtures.int(body["stoppedAt"]), now, "the Stop's tap")
    XCTAssertEqual(Fixtures.int(body["runningSince"]), Fixtures.t1Since)
    XCTAssertNotNil(running(e, at: now + 900), "running again at once")
  }

  func testUndoOfAStopStillOnTheWatchSendsNothing() throws {
    var e = Fixtures.engine()
    e.stop(e.running(now: now)[0], now: now)
    let group = try XCTUnwrap(idle(e)?.stopped?.group)
    XCTAssertNil(e.undoStop(group: group, now: now + 1000))
    XCTAssertTrue(e.local.queue.isEmpty)
    XCTAssertNotNil(running(e, at: now + 1000))
  }

  func testUndoClosesAfter15Minutes() throws {
    var e = Fixtures.engine()
    let q = e.stop(e.running(now: now)[0], now: now)
    reply(&e, q)
    let group = try XCTUnwrap(idle(e)?.stopped?.group)
    XCTAssertNil(e.undoStop(group: group, now: now + WatchEngine.undoWindow))
  }

  func testChangeEndTimeIsOneBatch() throws {
    var e = Fixtures.engine()
    let q = e.stop(e.running(now: now)[0], now: now)
    reply(&e, q)
    let group = try XCTUnwrap(idle(e)?.stopped?.group)
    let end = now - 30 * 60_000
    let b = try XCTUnwrap(e.changeEndTime(group: group, stopAt: end, now: now + 5000))
    let body = Fixtures.body(b)
    XCTAssertEqual(body["kind"] as? String, "batch")
    let members = body["commands"] as! [[String: Any]]
    XCTAssertEqual(members.map { $0["kind"] as? String }, ["undoStop", "stop"])
    XCTAssertEqual(Fixtures.int(members[0]["stoppedAt"]), now)
    XCTAssertEqual(Fixtures.int(members[1]["stopAt"]), end)
    XCTAssertNil(members[0]["v"])
    XCTAssertNil(members[0]["userId"], "a member takes the batch's")
    XCTAssertEqual(idle(e, at: now + 5000)?.stopped?.rows.map(\.seconds), [Int((end - Fixtures.t1Since) / 1000)])
  }

  func testChangeEndTimeOfAnUnsentStopReplacesIt() throws {
    var e = Fixtures.engine()
    e.stop(e.running(now: now)[0], now: now)
    let group = try XCTUnwrap(idle(e)?.stopped?.group)
    let s = try XCTUnwrap(e.changeEndTime(group: group, stopAt: now - 60_000, now: now + 5000))
    XCTAssertEqual(s.kind, "stop")
    XCTAssertEqual(e.local.queue.count, 1)
  }

  // MARK: Start, Wrong task?, Cancel

  func testAPlainStartRunsFromTheTap() throws {
    var e = Fixtures.engine("v1_watch.json") { j in Fixtures.timer(&j) { $0["timers"] = [] } }
    let q = try XCTUnwrap(e.start(row(e, "t2"), now: now))
    let body = Fixtures.body(q)
    XCTAssertEqual(body["kind"] as? String, "quickStart")
    XCTAssertEqual(body["userId"] as? String, "u1")
    XCTAssertEqual(Fixtures.int(body["v"]), 1)
    XCTAssertNil(body["answer"])
    let m = try XCTUnwrap(running(e))
    XCTAssertEqual(m.timer.ref.taskId, "t2")
    XCTAssertEqual(m.timer.since, now)
    XCTAssertEqual(m.wrongTaskUntil, now + 10_000)
    XCTAssertEqual(m.startStatus, .waiting)
    if case .running(let vo) = e.screen(now: now, voiceOver: true) {
      XCTAssertEqual(vo.wrongTaskUntil, now + 30_000)
    }
    XCTAssertNil(running(e, at: now + 10_000)?.wrongTaskUntil)
  }

  func testAStartTheIphoneCantPlanIsRefusedHere() {
    var e = Fixtures.engine()
    XCTAssertNil(e.start(row(e, "t3"), now: now))
    XCTAssertTrue(e.local.queue.isEmpty)
  }

  func testBookedAnswers() throws {
    var e = Fixtures.engine("v1_watch.json") { j in Fixtures.timer(&j) { $0["timers"] = [] } }
    guard case .booked(let answers) = row(e, "t4").kind else { return XCTFail() }
    let q = try XCTUnwrap(e.start(row(e, "t4"), answer: answers[0], now: now))
    let body = Fixtures.body(q)
    XCTAssertEqual(body["answer"] as? String, "booking")
    XCTAssertEqual(Fixtures.int(body["bookedStart"]), 1_791_975_600_000)
    XCTAssertEqual(running(e)?.timer.since, 1_791_975_600_000, "from the booking")

    var f = Fixtures.engine("v1_watch.json") { j in Fixtures.timer(&j) { $0["timers"] = [] } }
    f.start(row(f, "t4"), answer: answers[1], now: now)
    XCTAssertEqual(running(f)?.timer.since, now, "from now")
    // An answer past its wristUntil starts nothing.
    var g = Fixtures.engine("v1_watch.json") { j in Fixtures.timer(&j) { $0["timers"] = [] } }
    XCTAssertNil(g.start(row(g, "t4"), answer: answers[1], now: 1_791_982_800_000))
  }

  func testCancelOfAStartStillOnTheWatchSendsNothing() throws {
    var e = Fixtures.engine("v1_watch.json") { j in Fixtures.timer(&j) { $0["timers"] = [] } }
    e.start(row(e, "t2"), now: now)
    let t = try XCTUnwrap(running(e)?.timer)
    XCTAssertNil(e.cancelStart(t, now: now + 2000))
    XCTAssertTrue(e.local.queue.isEmpty)
    XCTAssertNil(running(e, at: now + 2000))
  }

  func testCancelOfASentStartIsACancelStart() throws {
    var e = Fixtures.engine("v1_watch.json") { j in Fixtures.timer(&j) { $0["timers"] = [] } }
    guard case .booked(let answers) = row(e, "t4").kind else { return XCTFail() }
    let q = e.start(row(e, "t4"), answer: answers[1], now: now)
    reply(&e, q)
    let t = try XCTUnwrap(running(e)?.timer)
    let c = try XCTUnwrap(e.cancelStart(t, now: now + 2000))
    let body = Fixtures.body(c)
    XCTAssertEqual(body["kind"] as? String, "cancelStart")
    XCTAssertEqual(Fixtures.int(body["runningSince"]), now)
    XCTAssertEqual(Fixtures.int(body["bookedStart"]), 1_791_975_600_000, "the booking put back")
    XCTAssertEqual(Fixtures.int(body["bookedEnd"]), 1_791_982_800_000)
    XCTAssertNil(running(e, at: now + 2000))
  }

  func testCancelIsOnlyForThisWatchsStartInThePhonesWindow() throws {
    var e = Fixtures.engine("v1_watch.json") { j in Fixtures.timer(&j) { $0["timers"] = [] } }
    let q = try XCTUnwrap(e.start(row(e, "t2"), now: now))
    reply(&e, q)
    // The phone resumed a rounded entry: its runningSince is earlier.
    let applied: [String: Any] = [
      "id": q.id, "kind": "quickStart", "outcome": "applied", "at": now, "companyId": "co1",
      "taskId": "t2", "from": now, "runningSince": now - 120_000, "handledAt": now + 1000,
      "saved": false, "priorStop": now - 60_000,
    ]
    e.receive(later(now + 1000, results: [applied], timers: []), now: now + 1000)
    let t = try XCTUnwrap(running(e, at: now + 1000)?.timer)
    XCTAssertEqual(t.since, now - 120_000, "shown where the phone started it")
    var late = e
    XCTAssertNil(late.cancelStart(t, now: now + WatchEngine.cancelWindow + 1), "past the phone's 35 s")
    let c = try XCTUnwrap(e.cancelStart(t, now: now + 2000))
    XCTAssertEqual(Fixtures.int(Fixtures.body(c)["runningSince"]), now, "the start's own from")
    // Never for a timer started elsewhere.
    var f = Fixtures.engine()
    XCTAssertNil(f.cancelStart(f.running(now: now)[0], now: now))
  }

  func testAnUnreadableBatchIsRefusedForEveryMember() throws {
    var e = Fixtures.engine()
    let q = e.stop(e.running(now: now)[0], now: now)
    reply(&e, q)
    let group = try XCTUnwrap(idle(e)?.stopped?.group)
    let b = try XCTUnwrap(e.changeEndTime(group: group, stopAt: now - 60_000, now: now + 2000))
    reply(&e, b)
    let refused: [String: Any] = [
      "id": b.id, "kind": "batch", "outcome": "refused", "reason": "unreadable", "at": now + 2000,
      "companyId": "", "taskId": "", "handledAt": now + 3000,
    ]
    e.receive(later(now + 4000, results: [refused]), now: now + 4000)
    XCTAssertEqual(e.local.notices.map(\.reason), ["unreadable"])
    var english = e
    english.projection?.strings = [:]
    XCTAssertTrue(english.text(e.local.notices[0], names: true).hasSuffix("your phone couldn't read it"))
  }

  func testWrongTaskKeepsTheTapTime() throws {
    var e = Fixtures.engine("v1_watch.json") { j in Fixtures.timer(&j) { $0["timers"] = [] } }
    let q = e.start(row(e, "t2"), now: now)
    reply(&e, q)
    let t = try XCTUnwrap(running(e)?.timer)
    guard case .booked(let answers) = row(e, "t4").kind else { return XCTFail() }
    let b = try XCTUnwrap(e.wrongTask(t, pick: row(e, "t4"), answer: answers[1], now: now + 4000))
    let members = Fixtures.body(b)["commands"] as! [[String: Any]]
    XCTAssertEqual(members.map { $0["kind"] as? String }, ["cancelStart", "quickStart"])
    XCTAssertEqual(Fixtures.int(members[0]["runningSince"]), now)
    XCTAssertEqual(Fixtures.int(members[1]["at"]), now, "the original tap")
    XCTAssertEqual(members[1]["taskId"] as? String, "t4")
    let m = try XCTUnwrap(running(e, at: now + 4000))
    XCTAssertEqual(m.timer.ref.taskId, "t4")
    XCTAssertEqual(m.timer.since, now)
  }

  func testWrongTaskOfAnUnsentStartReplacesIt() throws {
    var e = Fixtures.engine("v1_watch.json") { j in Fixtures.timer(&j) { $0["timers"] = [] } }
    guard case .booked(let answers) = row(e, "t4").kind else { return XCTFail() }
    e.start(row(e, "t4"), answer: answers[1], now: now)
    let t = try XCTUnwrap(running(e)?.timer)
    let q = try XCTUnwrap(e.wrongTask(t, pick: row(e, "t2"), now: now + 3000))
    XCTAssertEqual(q.kind, "quickStart")
    XCTAssertEqual(q.at, now)
    XCTAssertEqual(e.local.queue.map(\.id), [q.id])
  }

  // MARK: Switch

  func testSwitchStartsThenStops() throws {
    var e = Fixtures.engine()
    let t = e.running(now: now)[0]
    let q = try XCTUnwrap(e.switchTo(from: t, row: row(e, "t2"), switchAt: now - 600_000, now: now))
    let body = Fixtures.body(q)
    XCTAssertEqual(body["kind"] as? String, "switch")
    let from = body["from"] as! [String: Any]
    XCTAssertEqual(Fixtures.int(from["runningSince"]), Fixtures.t1Since)
    XCTAssertEqual((body["to"] as! [String: Any])["taskId"] as? String, "t2")
    XCTAssertEqual(Fixtures.int(body["switchAt"]), now - 600_000)
    let m = try XCTUnwrap(running(e))
    XCTAssertEqual(m.timer.ref.taskId, "t2")
    XCTAssertEqual(m.timer.since, now - 600_000)
    XCTAssertNil(m.wrongTaskUntil, "a switch has no Wrong task? window")
    XCTAssertNil(idle(e)?.stopped, "a switch shows no stopped screen")

    // Refused: it wrote nothing, so t1 runs again and the span is noticed.
    let refused: [String: Any] = [
      "id": q.id, "kind": "switch", "outcome": "refused", "reason": "booking", "at": now,
      "companyId": "co1", "taskId": "t2", "from": now - 600_000, "handledAt": now + 1000,
    ]
    e.receive(later(now + 2000, results: [refused]), now: now + 2000)
    XCTAssertEqual(running(e, at: now + 2000)?.timer.ref.taskId, "t1")
    XCTAssertEqual(e.local.notices.count, 1)
    XCTAssertEqual(e.local.notices[0].reason, "booking")
    XCTAssertEqual(e.local.notices[0].from, now - 600_000)
  }

  // MARK: Several timers

  func testStopOneOfTwoKeepsItsCardAndStopAllIsOneUndo() throws {
    let two: (inout [String: Any]) -> Void = { j in
      Fixtures.timer(&j) { t in t["timers"] = (t["timers"] as! [[String: Any]]) + [Fixtures.secondTimer()] }
    }
    var e = Fixtures.engine("v1_watch.json", two)
    let t9 = e.running(now: now)[0]
    e.stop(t9, now: now, fromSeveral: true)
    guard case .several(let m) = e.screen(now: now) else { return XCTFail() }
    XCTAssertEqual(m.timers.map(\.ref.taskId), ["t1"])
    XCTAssertEqual(m.stopped.map(\.stop.ref.taskId), ["t9"])

    var f = Fixtures.engine("v1_watch.json", two)
    let q = try XCTUnwrap(f.stopAll(f.running(now: now), now: now))
    let timers = Fixtures.body(q)["timers"] as! [[String: Any]]
    XCTAssertEqual(timers.count, 2)
    let stopped = try XCTUnwrap(idle(f)?.stopped)
    XCTAssertEqual(stopped.rows.count, 2)
    reply(&f, q)
    let u = try XCTUnwrap(f.undoStop(group: stopped.group, now: now + 1000))
    let members = Fixtures.body(u)["commands"] as! [[String: Any]]
    XCTAssertEqual(members.map { $0["kind"] as? String }, ["undoStop", "undoStop"])
  }

  // MARK: Still on it?

  func testKeepGoingMovesTheQuestionOn() throws {
    var e = Fixtures.engine()
    let ask: Int64 = 1_791_993_600_000
    guard case .stillOnIt(let m) = e.screen(now: ask) else { return XCTFail() }
    let q = try XCTUnwrap(e.keepGoing(m.timer, now: ask))
    XCTAssertEqual(Fixtures.body(q)["kind"] as? String, "keepGoing")
    XCTAssertEqual(running(e, at: ask + 1000)?.timer.stillOnItAt, ask + 21_600_000)
  }

  // MARK: Refusals

  func testARefusedStartIsNoticedOnceWithItsSpan() throws {
    var e = Fixtures.engine("v1_watch.json") { j in Fixtures.timer(&j) { $0["timers"] = [] } }
    let q = try XCTUnwrap(e.start(row(e, "t2"), now: now))
    let refused: [String: Any] = [
      "id": q.id, "kind": "quickStart", "outcome": "refused", "reason": "changed", "at": now,
      "companyId": "co1", "taskId": "t2", "from": now, "handledAt": now + 60_000,
    ]
    let then = now + 2 * 3_600_000
    e.receive(later(then, results: [refused], timers: []), now: then)
    e.receive(later(then + 1, results: [refused], timers: []), now: then + 1)
    XCTAssertEqual(e.local.notices.count, 1)
    let n = e.local.notices[0]
    XCTAssertEqual(n.from, now)
    XCTAssertEqual(n.to, then, "no stop of it here: up to now")
    XCTAssertNil(running(e, at: then))
    let text = e.text(n, names: true).replacingOccurrences(of: "\u{202F}", with: " ")
    XCTAssertTrue(text.hasPrefix("T:watch_not_recorded"), "the phone's words: \(text)")
    var english = e
    english.projection?.strings = [:]
    let plain = english.text(n, names: false).replacingOccurrences(of: "\u{202F}", with: " ")
      .replacingOccurrences(of: "\u{2009}", with: " ")
    XCTAssertTrue(plain.hasPrefix("Not recorded · 11:30"), plain)
    XCTAssertTrue(plain.hasSuffix("(2h 0m) on a task: the task changed on another device") || plain.hasSuffix("(2h) on a task: the task changed on another device"), plain)
  }

  func testARelayRefusalIsFinalButNotWrittenIsRetried() throws {
    var e = Fixtures.engine()
    let q = e.stop(e.running(now: now)[0], now: now)
    reply(&e, q, queued: false, reason: "notWritten")
    XCTAssertEqual(e.toSend().count, 1)
    reply(&e, q, queued: false, reason: "expired")
    XCTAssertEqual(e.toSend().count, 0)
    XCTAssertEqual(e.local.notices.map(\.reason), ["expired"])
    XCTAssertEqual(idle(e)?.stopped, nil, "a refused stop shows no stopped screen")
  }

  func testADuplicateIsQueued() {
    var e = Fixtures.engine()
    let q = e.stop(e.running(now: now)[0], now: now)
    reply(&e, q, queued: false, reason: "duplicate")
    XCTAssertEqual(e.local.queue[0].state, .onPhone)
  }

  func testRepliesAreDecodedLeniently() {
    XCTAssertEqual(
      RelayReply.decode("{\"v\":1,\"id\":\"a\",\"status\":\"queued\"}"),
      RelayReply(id: "a", queued: true, reason: nil))
    XCTAssertEqual(
      RelayReply.decode("{\"v\":1,\"id\":\"a\",\"status\":\"refused\",\"reason\":\"wrongUser\"}")?.reason,
      "wrongUser")
    for junk in ["", "{}", "[]", "{\"status\":\"queued\"}", "{\"id\":3}", "nope"] {
      XCTAssertNil(RelayReply.decode(junk))
    }
  }

  func testQueueOrderAndPersistence() throws {
    var e = Fixtures.engine()
    let a = e.stop(e.running(now: now)[0], now: now)
    let group = try XCTUnwrap(idle(e)?.stopped?.group)
    reply(&e, a)
    let b = e.undoStop(group: group, now: now + 2000)
    let c = e.keepGoing(e.running(now: now + 3000)[0], now: now + 3000)
    XCTAssertEqual(e.toSend().map(\.id), [b!.id, c!.id], "oldest tap first, the sent one not again")
    let data = try JSONEncoder().encode(e.local)
    let back = try JSONDecoder().decode(WatchLocal.self, from: data)
    XCTAssertEqual(back, e.local)
  }

  func testEveryCommandCarriesTheEnvelope() {
    var e = Fixtures.engine()
    let t = e.running(now: now)[0]
    let all = [
      e.factory.queued(e.factory.stop(t.ref, at: now)),
      e.factory.queued(e.factory.stopAll([t.ref], at: now)),
      e.factory.queued(e.factory.quickStart(companyId: "co1", taskId: "t2", at: now)),
      e.factory.queued(e.factory.keepGoing(t.ref, at: now)),
      e.factory.queued(e.factory.undoStop(t.ref, stoppedAt: now, at: now)),
      e.factory.queued(e.factory.cancelStart(t.ref, at: now)),
      e.factory.queued(e.factory.switchTask(from: t.ref, toCompany: "co1", toTask: "t2", at: now)),
      e.factory.queued(e.factory.batch([e.factory.undoStop(t.ref, stoppedAt: now, at: now)], at: now)),
    ]
    for q in all {
      let body = Fixtures.body(q)
      XCTAssertEqual(Fixtures.int(body["v"]), 1)
      XCTAssertEqual(body["userId"] as? String, "u1")
      XCTAssertNotNil((body["id"] as? String)?.range(of: "^[A-Za-z0-9-]{1,64}$", options: .regularExpression))
      XCTAssertEqual(Fixtures.int(body["at"]), now)
      XCTAssertNil(body["source"], "the relay sets source")
      XCTAssertNotEqual(body["kind"] as? String, "start", "never start")
      XCTAssertLessThan(q.json.utf8.count, 16 * 1024)
    }
    _ = e.stop(t, now: now)
  }

  // MARK: The face

  func testFaceNamesOnlyWithShowNames() {
    XCTAssertEqual(Fixtures.engine().face(now: now).name, "")
    let shown = Fixtures.engine { $0["faceNames"] = true }
    XCTAssertEqual(shown.face(now: now).name, "Homepage hero redesign")
  }

  func testFaceKindsAndBoost() {
    var e = Fixtures.engine()
    var f = e.face(now: now)
    XCTAssertEqual(f.kind, .running)
    XCTAssertFalse(f.boost, "the Live Activity is on and current")
    XCTAssertEqual(f.since, Fixtures.t1Since)
    XCTAssertEqual(f.taskStart, Fixtures.t1Since - 7_800_000)
    XCTAssertTrue(f.todayTicks)

    // The Live Activity off: ours leads.
    XCTAssertTrue(Fixtures.engine { j in Fixtures.timer(&j) { $0["enabled"] = false } }.face(now: now).boost)
    // Past 8 hours: iOS has ended the activity.
    XCTAssertTrue(e.face(now: Fixtures.t1Since + 8 * 3_600_000 + 1).boost)

    e.stop(e.running(now: now)[0], now: now)
    f = e.face(now: now)
    XCTAssertEqual(f.kind, .stopped)
    XCTAssertEqual(f.stoppedSeconds, 5405)
    XCTAssertTrue(f.boost, "stopped on the wrist with the phone away")
    XCTAssertEqual(f.waiting, 1)

    let idle = Fixtures.engine { j in Fixtures.timer(&j) { $0["timers"] = []; $0["enabled"] = false } }
    XCTAssertEqual(idle.face(now: now).kind, .idle)
    XCTAssertFalse(idle.face(now: now).boost, "never boosted when nothing runs or waits")
    XCTAssertEqual(WatchEngine().face(now: now).kind, .none)
  }

  func testFaceTimelineHasOnlyStateChanges() {
    var e = Fixtures.engine()
    var dates = e.faceTimeline(now: now).map(\.date)
    // Now, the projection going stale (90 min), Still on it?, the Live
    // Activity's end (8 h, the boost), midnight.
    let stale = Fixtures.writtenAt + WatchEngine.staleAfter
    let ended = Fixtures.t1Since + WatchEngine.liveActivityLife
    XCTAssertEqual(dates, [now, stale, 1_791_993_600_000, ended, Fixtures.utc.nextMidnight(now)])
    XCTAssertEqual(e.faceTimeline(now: now)[2].state.kind, .stillOnIt)
    e.stop(e.running(now: now)[0], now: now)
    dates = e.faceTimeline(now: now).map(\.date)
    XCTAssertEqual(dates, [now, now + WatchEngine.undoWindow, Fixtures.utc.nextMidnight(now)])
    XCTAssertEqual(e.faceTimeline(now: now)[1].state.kind, .idle)
  }

  func testTodayCountsAStopMadeHereBeforeThePhoneKnows() {
    var e = Fixtures.engine()
    e.stop(e.running(now: now)[0], now: now)
    XCTAssertEqual(e.todaySeconds(now: now + 60_000), 3600 + 5405)
  }

  func testAProjectionNotHeardFromForAWeekShowsNoNames() {
    let e = Fixtures.engine()
    XCTAssertFalse(e.namesShown(now: Fixtures.writtenAt + WatchEngine.commandKeep))
    XCTAssertTrue(e.startRows(now: Fixtures.writtenAt + WatchEngine.commandKeep).isEmpty)
  }
}
