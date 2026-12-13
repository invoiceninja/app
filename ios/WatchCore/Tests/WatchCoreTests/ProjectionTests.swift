import Foundation
import XCTest

#if canImport(WatchCore)
  @testable import WatchCore
#else
  @testable import InvoiceNinjaWatch
#endif

/// The projection Dart writes (docs/watch-apps.md § A watch app reads only the
/// projection), decoded from the phone's own golden fixtures.
final class ProjectionTests: XCTestCase {
  func testDecodesTheGoldenProjection() throws {
    let p = try XCTUnwrap(WatchProjection.decode(Fixtures.data("v1_watch.json")))
    XCTAssertEqual(p.v, 1)
    XCTAssertFalse(p.tooNew)
    XCTAssertTrue(p.signedIn)
    XCTAssertEqual(p.userId, "u1")
    XCTAssertEqual(p.activeCompanyId, "co1")
    XCTAssertTrue(p.names)
    XCTAssertFalse(p.faceNames)
    XCTAssertEqual(p.companies.map(\.name), ["Dev's Electric", "Globex"])
    XCTAssertEqual(p.strings["timer_since"], "T:timer_since")
    XCTAssertTrue(p.liveActivity)
    XCTAssertEqual(p.stillOnItAfter, 21600)
    XCTAssertEqual(p.day, "2026-10-14")
    XCTAssertEqual(p.todayDone, 3600)

    XCTAssertEqual(p.timers.count, 1)
    let t = p.timers[0]
    XCTAssertEqual(t.title, "Homepage hero redesign")
    XCTAssertEqual(t.client, "Bramble & Oak Coffee")
    // Carried back exactly as given.
    XCTAssertEqual(t.runningSince, 1_791_972_000_000)
    XCTAssertEqual(t.workedSoFar, 7800)
    XCTAssertEqual(t.estimate, 10800)
    XCTAssertEqual(t.stillOnItAt, 1_791_993_600_000)

    XCTAssertEqual(p.recent.map(\.taskId), ["t4", "t2", "t3"])
    let booked = p.recent[0]
    XCTAssertEqual(booked.booking, .init(start: 1_791_975_600_000, end: 1_791_982_800_000))
    XCTAssertEqual(booked.answers.map(\.answer), ["booking", "now"])
    XCTAssertEqual(booked.answers[0].startAt, 1_791_975_600_000)
    XCTAssertNil(booked.wristUntil)
    XCTAssertEqual(p.recent[1].wristUntil, 1_792_105_200_000)
    XCTAssertEqual(p.recent[1].lastWorked, 1_791_913_200_000)
    XCTAssertNil(p.recent[2].wristUntil)

    XCTAssertEqual(p.results.map(\.outcome), ["applied", "refused"])
    XCTAssertEqual(p.results[0].saved, true)
    XCTAssertEqual(p.results[1].reason, "changed")
  }

  func testAppLockBlanksEveryName() throws {
    // The fixture's names are blank already; the decoder blanks them too, so
    // a projection that got one past Dart still never shows it.
    let p = Fixtures.projection("v1_watch_locked.json") { j in
      Fixtures.timer(&j) { t in
        var timers = t["timers"] as! [[String: Any]]
        timers[0]["title"] = "Secret"
        t["timers"] = timers
      }
      j["faceNames"] = true
    }
    XCTAssertFalse(p.names)
    XCTAssertFalse(p.faceNames, "never face names without names")
    XCTAssertEqual(p.timers[0].title, "")
    XCTAssertEqual(p.recent.count, 1)
  }

  func testSignedOutStub() throws {
    let p = try XCTUnwrap(WatchProjection.decode(Fixtures.data("v1_watch_signed_out.json")))
    XCTAssertFalse(p.signedIn)
    XCTAssertTrue(p.timers.isEmpty)
    XCTAssertEqual(p.userId, "")
  }

  func testANewerContractIsTooNewAndReadsNothing() throws {
    let p = Fixtures.projection { $0["v"] = 2 }
    XCTAssertTrue(p.tooNew)
    XCTAssertTrue(p.timers.isEmpty)
  }

  func testSignedInWithoutAUserIsSignedOut() {
    let p = Fixtures.projection { $0["userId"] = "" }
    XCTAssertFalse(p.signedIn)
  }

  func testJunkIsNilNeverACrash() {
    let junk: [Data] = [
      Data(), Data("[]".utf8), Data("null".utf8), Data("{}".utf8), Data("\"x\"".utf8),
      Data("{\"v\":\"1\"}".utf8), Data("{\"v\":true}".utf8), Data([0xff, 0xfe, 0x00]),
      Data(repeating: 0x7b, count: 100), Data(repeating: 0x20, count: WatchProjection.maxBytes + 1),
    ]
    for d in junk { XCTAssertNil(WatchProjection.decode(d)) }
  }

  func testWrongTypesAreDroppedField_by_field() {
    let p = Fixtures.projection { j in
      j["names"] = "yes"
      j["companies"] = [1, "x", ["id": 3], ["id": "co9", "name": 4]]
      j["strings"] = ["a": 1, "b": "B"]
      j["results"] = [["id": "r", "outcome": 3], "x", ["id": "r2", "outcome": "applied", "at": true]]
      Fixtures.timer(&j) { t in
        t["timers"] = [
          ["taskId": "a", "runningSince": "1"], ["taskId": "b", "runningSince": true],
          ["taskId": "c", "runningSince": Double.infinity.description], ["runningSince": 5],
          ["taskId": "ok", "runningSince": 1_791_972_000_000, "workedSoFar": -9, "estimate": 0],
        ]
        t["recent"] = [
          ["taskId": "r1", "answers": [["answer": "booking", "wristUntil": 5]]],  // no booking
          ["taskId": "r2", "answers": [["answer": "later", "wristUntil": 5]]],
          ["taskId": "r3", "wristUntil": -4],
        ]
      }
    }
    XCTAssertFalse(p.names)
    XCTAssertEqual(p.companies.map(\.id), ["co9"])
    XCTAssertEqual(p.strings, ["b": "B"])
    XCTAssertEqual(p.results.map(\.id), ["r2"])
    XCTAssertEqual(p.results[0].at, 0)
    XCTAssertEqual(p.timers.map(\.taskId), ["ok"])
    XCTAssertEqual(p.timers[0].workedSoFar, 0)
    XCTAssertNil(p.timers[0].estimate)
    XCTAssertTrue(p.recent.allSatisfy(\.answers.isEmpty))
    XCTAssertNil(p.recent[2].wristUntil)
  }

  /// Random damage to the fixture: the decoder, the reducer and every screen
  /// and face derived from it run without a crash.
  func testRandomDamageNeverCrashes() {
    var rng = SeededRandom(seed: 42)
    let values: [Any] = [
      NSNull(), 0, -1, 1.5, Int64.max, Double.greatestFiniteMagnitude, "", "x", true, [Any](),
      [String: Any](), [1, 2], ["id": 1],
    ]
    for _ in 0..<400 {
      var j = Fixtures.json("v1_watch.json")
      damage(&j, values: values, rng: &rng, depth: 0)
      guard let data = try? JSONSerialization.data(withJSONObject: j),
        let p = WatchProjection.decode(data)
      else { continue }
      var e = WatchEngine(format: Fixtures.utc)
      let now = Fixtures.writtenAt
      e.receive(p, now: now)
      _ = e.screen(now: now)
      _ = e.faceTimeline(now: now)
      for row in e.startRows(now: now) {
        if case .booked(let answers) = row.kind { e.start(row, answer: answers.first, now: now) }
        else { e.start(row, now: now) }
      }
      for t in e.running(now: now) { e.stop(t, now: now + 1000) }
      _ = e.screen(now: now + 2000)
    }
  }

  private func damage(_ j: inout [String: Any], values: [Any], rng: inout SeededRandom, depth: Int) {
    for key in j.keys {
      let roll = Int.random(in: 0..<10, using: &rng)
      if roll == 0 {
        j[key] = values[Int.random(in: 0..<values.count, using: &rng)]
      } else if roll == 1 {
        j.removeValue(forKey: key)
      } else if depth < 3, var child = j[key] as? [String: Any] {
        damage(&child, values: values, rng: &rng, depth: depth + 1)
        j[key] = child
      } else if depth < 3, var list = j[key] as? [Any] {
        for i in list.indices {
          if var child = list[i] as? [String: Any] {
            damage(&child, values: values, rng: &rng, depth: depth + 1)
            list[i] = child
          }
        }
        j[key] = list
      }
    }
  }
}

/// A repeatable generator, so a failing damage is the same every run.
struct SeededRandom: RandomNumberGenerator {
  var state: UInt64
  init(seed: UInt64) { state = seed }
  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }
}

final class FormatTests: XCTestCase {
  let f = Fixtures.utc

  func testDurationIsHoursAndMinutesNeverAClock() {
    XCTAssertEqual(f.duration(5_040), "1h 24m")
    XCTAssertEqual(f.duration(5_099), "1h 24m")
    XCTAssertEqual(f.duration(720), "12m")
    XCTAssertEqual(f.duration(0), "0m")
    XCTAssertEqual(f.duration(-5), "0m")
    XCTAssertEqual(f.duration(36_000), "10h")
    XCTAssertEqual(f.duration(21_720), "6h 2m")
  }

  func testClock() {
    XCTAssertEqual(f.clock(5_047), "1:24:07")
    XCTAssertEqual(f.clock(4), "0:00:04")
    XCTAssertEqual(f.clock(37_447), "10:24:07")
  }

  func testTimesAndSpans() {
    XCTAssertEqual(f.time(Fixtures.t1Since).replacingOccurrences(of: "\u{202F}", with: " "), "10:00 AM")
    let span = f.span(1_791_969_240_000, 1_791_975_960_000)
      .replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{2009}", with: " ")
    XCTAssertTrue(span.hasPrefix("9:14"), span)
    XCTAssertTrue(span.hasSuffix("11:06 AM (1h 52m)"), span)
  }

  func testMidnightAndDay() {
    XCTAssertEqual(f.iso(Fixtures.writtenAt), "2026-10-14")
    XCTAssertTrue(f.beforeToday(Fixtures.writtenAt - 12 * 3_600_000, now: Fixtures.writtenAt))
    XCTAssertFalse(f.beforeToday(Fixtures.t1Since, now: Fixtures.writtenAt))
    XCTAssertEqual(f.nextMidnight(Fixtures.writtenAt) - f.midnight(Fixtures.writtenAt), 86_400_000)
  }

  func testFillIsLongestFirst() {
    XCTAssertEqual(WatchFormat.fill(":task :task_name", ["task": "A", "task_name": "B"]), "A B")
  }

  func testWordsFallBackToEnglish() {
    let w = WatchWords(strings: ["stop": "Arrêter", "today": " "])
    XCTAssertEqual(w.phone("stop"), "Arrêter")
    XCTAssertEqual(w.phone("today"), "Today")
    XCTAssertEqual(w.own("wrong_task"), "Wrong task?")
    XCTAssertEqual(w.own("changes_waiting", ["count": "2"]), "2 changes waiting for iPhone")
  }
}
