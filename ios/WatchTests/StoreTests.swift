import Foundation
import XCTest

@testable import InvoiceNinjaWatch

final class FakeTransport: WatchTransport {
  var reachable = true
  /// False: the session can't take it (not activated).
  var accepts = true
  var outstanding: Set<String> = []
  var sent: [QueuedCommand] = []
  var looks = 0
  func send(_ command: QueuedCommand) -> Bool {
    guard accepts else { return false }
    sent.append(command)
    return true
  }
  func outstandingIds() -> Set<String> { outstanding }
  func look() { looks += 1 }
}

/// The store the app runs: what each tap sends, the haptic at commit, and
/// what arrives from the phone, junk included.
@MainActor
final class StoreTests: XCTestCase {
  let now = Fixtures.writtenAt + 5_000
  var transport = FakeTransport()
  var haptics: [WatchHaptic] = []
  var reloads = 0

  private func store(_ engine: WatchEngine = WatchEngine(format: Fixtures.utc)) -> WatchStore {
    let s = WatchStore(engine: engine)
    s.persist = false
    s.notifier = nil
    s.transport = transport
    s.haptic = { [unowned self] in self.haptics.append($0) }
    s.reloadFaces = { [unowned self] in self.reloads += 1 }
    s.clock = { [now] in Date(ms: now) }
    return s
  }

  private var fixtureJSON: String { String(decoding: Fixtures.data("v1_watch.json"), as: UTF8.self) }

  func testAProjectionArrivesAndJunkIsIgnored() {
    let s = store()
    for junk in ["", "null", "[]", "{", "{\"v\":true}", String(repeating: "x", count: 60_000)] {
      s.receive(stateJSON: junk)
      s.receive(replyJSON: junk)
    }
    XCTAssertNil(s.engine.projection)
    s.receive(stateJSON: fixtureJSON)
    XCTAssertEqual(s.engine.projection?.userId, "u1")
    if case .running = s.engine.screen(now: now) {} else { XCTFail() }
  }

  func testStopBuzzesAtCommitAndSends() throws {
    let s = store()
    s.receive(stateJSON: fixtureJSON)
    let t = try XCTUnwrap(s.engine.running(now: now).first)
    s.stop(t)
    XCTAssertEqual(haptics, [.stop])
    XCTAssertEqual(transport.sent.map(\.kind), ["stop"])
    XCTAssertEqual(s.move?.kind, .stop, "the seal's move plays on the stopped screen")
    // The relay's verdict.
    s.receive(replyJSON: "{\"v\":1,\"id\":\"\(transport.sent[0].id)\",\"status\":\"queued\"}")
    XCTAssertEqual(s.engine.local.queue[0].state, .onPhone)
    // Sent again only while unsent.
    s.flush()
    XCTAssertEqual(transport.sent.count, 1)
  }

  func testARefusalBuzzesTheFailure() throws {
    let s = store()
    s.receive(stateJSON: fixtureJSON)
    s.stop(try XCTUnwrap(s.engine.running(now: now).first))
    s.receive(replyJSON: "{\"v\":1,\"id\":\"\(transport.sent[0].id)\",\"status\":\"refused\",\"reason\":\"expired\"}")
    XCTAssertEqual(haptics, [.stop, .refused])
    XCTAssertEqual(s.engine.local.notices.count, 1)
  }

  func testStartUndoAndSwitchBuzzTheirOwn() throws {
    let s = store()
    s.receive(stateJSON: fixtureJSON)
    let t = try XCTUnwrap(s.engine.running(now: now).first)
    let row = try XCTUnwrap(s.engine.startRows(now: now).first { $0.recent.taskId == "t2" })
    s.switchTo(from: t, row: row)
    XCTAssertEqual(haptics, [.switched])
    XCTAssertEqual(transport.sent.map(\.kind), ["switch"])
  }

  /// DECISIONS D80: Cancel goes down, Keep going clicks.
  func testCancelAndKeepGoingBuzzTheirOwn() throws {
    let s = store(Fixtures.engine { j in Fixtures.timer(&j) { $0["timers"] = [] } })
    let row = try XCTUnwrap(s.engine.startRows(now: now).first { $0.recent.taskId == "t2" })
    s.start(row)
    let started = try XCTUnwrap(s.engine.running(now: now).first)
    s.cancelStart(started)
    XCTAssertEqual(haptics, [.start, .cancel])
    let k = store()
    k.receive(stateJSON: fixtureJSON)
    k.keepGoing(try XCTUnwrap(k.engine.running(now: now).first))
    XCTAssertEqual(haptics.last, .keepGoing)
    XCTAssertEqual(k.move?.kind, .keepGoing)
  }

  func testAPinStartsFromTheStore() throws {
    let s = store(Fixtures.engine { j in Fixtures.timer(&j) { $0["timers"] = [] } })
    let pin = try XCTUnwrap(s.engine.pinRows(now: now).first)
    s.start(pin)
    XCTAssertEqual(haptics, [.start])
    XCTAssertTrue(transport.sent.first?.json.contains("\"pin\":\"p5\"") == true)
  }

  func testWakeSendsWhatWaitsAndLooks() throws {
    let s = store()
    s.receive(stateJSON: fixtureJSON)
    // The session couldn't take it (not activated yet).
    transport.accepts = false
    s.stop(try XCTUnwrap(s.engine.running(now: now).first))
    XCTAssertTrue(transport.sent.isEmpty)
    transport.accepts = true
    s.wake()
    XCTAssertEqual(transport.sent.count, 1, "unsent: sent on the next open")
    s.wake()
    XCTAssertEqual(transport.sent.count, 1, "handed off: not again")
    XCTAssertGreaterThan(transport.looks, 0)
  }

  func testStopTimerIntentInTheApp() {
    let s = store()
    s.receive(stateJSON: fixtureJSON)
    XCTAssertEqual(s.stopFromIntent(), 1)
    XCTAssertEqual(transport.sent.map(\.kind), ["stop"])
    XCTAssertEqual(s.stopFromIntent(), 0, "nothing left running")
  }

  func testNothingIsSentSignedOut() {
    let s = store()
    s.receive(stateJSON: String(decoding: Fixtures.data("v1_watch_signed_out.json"), as: UTF8.self))
    XCTAssertEqual(s.engine.screen(now: now), .signedOut)
    XCTAssertEqual(s.stopFromIntent(), 0)
    XCTAssertTrue(transport.sent.isEmpty)
  }
}
