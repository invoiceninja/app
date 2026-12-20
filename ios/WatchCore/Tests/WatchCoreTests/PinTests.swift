import Foundation
import XCTest

#if canImport(WatchCore)
  @testable import WatchCore
#else
  @testable import InvoiceNinjaWatch
#endif

/// Pinned timers on the wrist (docs/watch-apps.md, docs/pinned-timers.md):
/// decoded from the phone's golden projection, started with the existing
/// `quickStart` naming the pin, and never shown without names.
final class PinTests: XCTestCase {
  let now = Fixtures.writtenAt + 5_000

  func testDecodesThePinsInOrder() throws {
    let p = try XCTUnwrap(WatchProjection.decode(Fixtures.data("v1_watch.json")))
    XCTAssertEqual(p.pins.map(\.pin), ["p5", "p6"])
    XCTAssertEqual(p.pins[0].title, "Daily standup")
    XCTAssertEqual(p.pins[0].taskId, "t5")
    XCTAssertEqual(p.pins[0].wristUntil, 1_792_105_200_000)
    XCTAssertNil(p.pins[1].wristUntil, "no one-tap start: only the iPhone can")
  }

  func testNoPinsWithoutNames() {
    let p = Fixtures.projection { j in
      j["names"] = false
      Fixtures.timer(&j) { t in
        t["pins"] = [["companyId": "co1", "taskId": "t5", "pin": "p5", "title": "Secret"]]
      }
    }
    XCTAssertEqual(p.pins, [])
    XCTAssertEqual(Fixtures.engine("v1_watch_locked.json").pinRows(now: now), [])
  }

  func testJunkPinsAreSkipped() {
    let p = Fixtures.projection { j in
      Fixtures.timer(&j) { t in
        t["pins"] = [
          1, "x", ["taskId": "t5", "pin": "p5"], ["companyId": "co1", "taskId": "", "pin": "p", "title": "T"],
          ["companyId": "co1", "taskId": "t5", "pin": "p5", "title": "Kept", "wristUntil": "soon"],
        ] as [Any]
      }
    }
    XCTAssertEqual(p.pins.map(\.title), ["Kept"])
    XCTAssertNil(p.pins[0].wristUntil)
  }

  func testRowsAreQuickWhileOffered() {
    let e = Fixtures.engine()
    let rows = e.pinRows(now: now)
    XCTAssertEqual(rows.map(\.pin), ["p5", "p6"])
    XCTAssertEqual(rows.map(\.kind), [.quick, .phone])
    XCTAssertEqual(rows[0].recent.title, "Daily standup")
    XCTAssertNotEqual(rows[0].id, e.startRows(now: now).first { $0.recent.taskId == "t5" }?.id)
    // Past its wristUntil, the iPhone starts it.
    XCTAssertEqual(e.pinRows(now: 1_792_105_200_000).first?.kind, .phone)
    // The engine redraws when the offer runs out.
    XCTAssertTrue(e.nextChanges(now: now).contains(1_792_105_200_000))
  }

  func testStartingAPinNamesItInAPlainQuickStart() throws {
    var e = Fixtures.engine { j in Fixtures.timer(&j) { $0["timers"] = [] } }
    let row = try XCTUnwrap(e.pinRows(now: now).first)
    let q = try XCTUnwrap(e.start(row, now: now))
    let body = Fixtures.body(q)
    XCTAssertEqual(body["kind"] as? String, "quickStart")
    XCTAssertEqual(body["taskId"] as? String, "t5")
    XCTAssertEqual(body["pin"] as? String, "p5")
    XCTAssertNil(body["answer"])
    // It runs at once, and its row goes while it does.
    XCTAssertEqual(e.running(now: now).first?.ref.taskId, "t5")
    XCTAssertEqual(e.pinRows(now: now).map(\.pin), ["p6"])
    // A row only the iPhone can start sends nothing.
    var f = Fixtures.engine { j in Fixtures.timer(&j) { $0["timers"] = [] } }
    XCTAssertNil(f.start(e.pinRows(now: now)[0], now: now))
  }

  func testAPlainStartNamesNoPin() throws {
    var e = Fixtures.engine { j in Fixtures.timer(&j) { $0["timers"] = [] } }
    let row = try XCTUnwrap(e.startRows(now: now).first { $0.recent.taskId == "t2" })
    XCTAssertNil(Fixtures.body(e.start(row, now: now))["pin"])
  }

  /// A switch has no `pin` (DECISIONS D37): a pin is never switched to,
  /// so its description is never lost to a plain start.
  func testAPinIsNeverSwitchedTo() throws {
    var e = Fixtures.engine()
    let t = try XCTUnwrap(e.running(now: now).first)
    let row = try XCTUnwrap(e.pinRows(now: now).first)
    XCTAssertNil(e.switchTo(from: t, row: row, now: now))
    XCTAssertTrue(e.local.queue.isEmpty)
  }

  func testWrongTaskToAPinKeepsTheTapAndNamesThePin() throws {
    var e = Fixtures.engine { j in Fixtures.timer(&j) { $0["timers"] = [] } }
    let start = try XCTUnwrap(e.startRows(now: now).first { $0.recent.taskId == "t2" })
    let q = try XCTUnwrap(e.start(start, now: now))
    e.receive(RelayReply(id: q.id, queued: true, reason: nil), now: now)
    let t = try XCTUnwrap(e.running(now: now + 2_000).first)
    let pin = try XCTUnwrap(e.pinRows(now: now + 2_000).first)
    let batch = Fixtures.body(e.wrongTask(t, pick: pin, now: now + 2_000))
    let members = try XCTUnwrap(batch["commands"] as? [[String: Any]])
    XCTAssertEqual(members.map { $0["kind"] as? String }, ["cancelStart", "quickStart"])
    XCTAssertEqual(members[1]["pin"] as? String, "p5")
    XCTAssertEqual(Fixtures.int(members[1]["at"]), now)
  }
}
