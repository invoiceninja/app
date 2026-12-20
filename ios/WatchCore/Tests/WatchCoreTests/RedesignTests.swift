import Foundation
import XCTest

#if canImport(WatchCore)
  @testable import WatchCore
#else
  @testable import InvoiceNinjaWatch
#endif

/// The Option 1 redesign's rules that live in the core
/// (~/.claude/plans/tasks-expenses/watch-redesign/DECISIONS.md): Stopped
/// earlier?'s choices, the picker's steps, Nothing running's sections, the
/// pins, the notice's lines, the faces' words and one duration format.
final class RedesignTests: XCTestCase {
  let now = Fixtures.writtenAt + 5_000
  let minute: Int64 = 60_000

  /// 2026-10-14 at [h]:[m] UTC.
  private func at(_ h: Int, _ m: Int, _ s: Int = 0) -> Int64 {
    Fixtures.writtenAt + Int64((h - 11) * 3600 + (m - 30) * 60 + s) * 1000
  }

  // MARK: D31

  func testStoppedEarlierOffersFourChoicesLatestFirst() {
    // 11:47:30, a session from 9:00: 15 and 30 minutes ago, the top of the
    // hour, an hour ago, each to the minute.
    let c = Fixtures.utc.stopChoices(since: at(9, 0), now: at(11, 47, 30))
    XCTAssertEqual(c.map(\.at), [at(11, 32), at(11, 17), at(11, 0), at(10, 47)])
    XCTAssertEqual(c.map(\.top), [false, false, true, false])
  }

  func testTheTopOfTheHourGoesWhenItIsNextToAnotherChoice() {
    // 11:33: 30 minutes ago is 11:03, two minutes from 11:00.
    let c = Fixtures.utc.stopChoices(since: at(9, 0), now: at(11, 33))
    XCTAssertEqual(c.map(\.at), [at(11, 18), at(11, 3), at(10, 33)])
    XCTAssertFalse(c.contains(where: \.top))
  }

  func testNoChoiceBeforeTheSessionsFirstMinute() {
    // Started at 11:20: only 15 minutes ago (11:32) is after 11:21.
    let c = Fixtures.utc.stopChoices(since: at(11, 20), now: at(11, 47))
    XCTAssertEqual(c.map(\.at), [at(11, 32)])
    XCTAssertEqual(Fixtures.utc.stopChoices(since: at(11, 40), now: at(11, 47)), [])
  }

  /// Review C2: a page left open stops "15m ago" from the tap, not from
  /// when it appeared.
  func testAChoiceIsWorkedOutAgainAtTheTap() throws {
    let f = Fixtures.utc
    let opened = at(11, 47, 30)
    let c = try XCTUnwrap(f.stopChoices(since: at(9, 0), now: opened).first { $0.ago == 15 })
    XCTAssertEqual(c.at, at(11, 32))
    XCTAssertEqual(f.current(c, since: at(9, 0), now: at(12, 30, 10)), at(12, 15))
    let top = try XCTUnwrap(f.stopChoices(since: at(9, 0), now: opened).first { $0.top })
    XCTAssertEqual(f.current(top, since: at(9, 0), now: at(12, 30)), at(11, 0), "the time its chip names")
    // Gone once the session hasn't run that long.
    XCTAssertNil(f.current(c, since: at(12, 20), now: at(12, 30)))
  }

  // MARK: D55

  /// Review U5: never the same minute twice.
  func testThePickerNeverShowsTheSameMinuteTwice() {
    let list = WatchFormat.pickerChoices(since: at(10, 51), top: at(11, 25, 30))
    XCTAssertEqual(Array(list.prefix(3)), [at(11, 25, 30), at(11, 20), at(11, 15)])
  }

  func testThePickerStepsOnTheClockFromNowToTheStart() {
    let list = WatchFormat.pickerChoices(since: at(10, 51), top: at(11, 17, 20))
    XCTAssertEqual(list, [at(11, 17, 20), at(11, 15), at(11, 10), at(11, 5), at(11, 0), at(10, 55), at(10, 51)])
    // Now on a step: the next step is five minutes back.
    XCTAssertEqual(WatchFormat.pickerChoices(since: at(11, 0), top: at(11, 10)), [at(11, 10), at(11, 5), at(11, 0)])
  }

  /// A booking across midnight is its two times, never two dates.
  func testARangeAcrossMidnightIsItsTimes() {
    let f = Fixtures.utc
    let late = at(23, 13) - 0
    let range = f.range(late, late + 7_200_000)
    XCTAssertFalse(range.contains("/"), range)
    XCTAssertTrue(range.contains("11:13"), range)
    XCTAssertTrue(range.contains("1:13"), range)
    XCTAssertFalse(f.range(at(9, 14), at(11, 6)).contains("/"))
  }

  // MARK: D9

  func testOneDurationFormatFlooredNotPadded() {
    let f = Fixtures.utc
    XCTAssertEqual(f.duration(4_140), "1h 9m")
    XCTAssertEqual(f.duration(5_099), "1h 24m", "1:24:59 never reads 1h 25m")
    XCTAssertEqual(f.duration(1_440), "24m")
    XCTAssertEqual(f.duration(10_800), "3h")
  }

  // MARK: D43 to D47

  func testNothingRunningPutsABookingUnderWayFirstThenPinsThenRecent() throws {
    let e = Fixtures.engine { j in Fixtures.timer(&j) { $0["timers"] = [] } }
    guard case .idle(let m) = e.screen(now: now) else { return XCTFail() }
    XCTAssertEqual(m.underWay.map(\.recent.taskId), ["t4"], "booked 11:00 to 13:00, under way at 11:30")
    XCTAssertEqual(m.pins.map(\.pin), ["p5", "p6"])
    XCTAssertEqual(m.recent.map(\.recent.taskId), ["t2", "t3"])
  }

  func testABookingLaterTodayIsNotUnderWay() {
    let e = Fixtures.engine { j in
      Fixtures.timer(&j) { t in
        t["timers"] = []
        var recent = t["recent"] as! [[String: Any]]
        recent[0]["answers"] = [["answer": "now", "wristUntil": 1_791_982_800_000]]
        t["recent"] = recent
      }
    }
    guard case .idle(let m) = e.screen(now: now) else { return XCTFail() }
    XCTAssertEqual(m.underWay, [])
    XCTAssertEqual(m.recent.first?.recent.taskId, "t4")
  }

  func testAPinTakesItsClientFromItsTasksRecentEntryAndFiveAtMost() {
    let e = Fixtures.engine { j in
      Fixtures.timer(&j) { t in
        t["pins"] = (0..<7).map { i in
          ["companyId": "co1", "taskId": i == 0 ? "t2" : "t\(10 + i)", "pin": "p\(i)", "title": "Pin \(i)",
           "wristUntil": 1_792_105_200_000] as [String: Any]
        }
      }
    }
    let rows = e.pinRows(now: now)
    XCTAssertEqual(rows.count, 5)
    XCTAssertEqual(rows[0].recent.client, "Lumen Labs", "t2's client")
    XCTAssertEqual(rows[1].recent.client, "")
  }

  func testAppLockHasNoPinsSection() {
    let e = Fixtures.engine("v1_watch_locked.json") { j in Fixtures.timer(&j) { $0["timers"] = [] } }
    guard case .idle(let m) = e.screen(now: now) else { return XCTFail() }
    XCTAssertTrue(m.locked)
    XCTAssertEqual(m.pins, [])
  }

  /// Review C3: a pin the wrist can start is a start: no "as of" and no
  /// "Open Invoice Ninja on your iPhone" above it.
  func testAStartablePinIsAStart() {
    func engine(pins: Bool) -> WatchEngine {
      Fixtures.engine { j in
        j["writtenAt"] = Fixtures.writtenAt - 7_200_000
        Fixtures.timer(&j) { t in
          t["timers"] = []
          t["recent"] = (t["recent"] as! [[String: Any]]).filter { $0["taskId"] as? String == "t3" }
          if !pins { t["pins"] = [] }
        }
      }
    }
    guard case .idle(let with) = engine(pins: true).screen(now: now),
      case .idle(let without) = engine(pins: false).screen(now: now)
    else { return XCTFail() }
    XCTAssertNil(with.asOf)
    XCTAssertNotNil(without.asOf)
  }

  /// Review C1: the phone rounding a wrist start to the second (or resuming
  /// an earlier entry) keeps the screen's key, so nothing pushed is popped.
  func testTheScreenKeyIgnoresWhereTheStartBegan() throws {
    var e = Fixtures.engine { j in Fixtures.timer(&j) { $0["timers"] = [] } }
    let tap = now + 123
    let row = try XCTUnwrap(e.startRows(now: tap).first { $0.recent.taskId == "t2" })
    let q = try XCTUnwrap(e.start(row, now: tap))
    let before = e.screen(now: tap + 1_000).key
    e.receive(
      Fixtures.projection { j in
        j["writtenAt"] = tap + 2_000
        j["results"] = [["id": q.id, "kind": "quickStart", "outcome": "applied", "at": tap, "runningSince": tap - 123 - 600_000]]
        Fixtures.timer(&j) { t in
          t["timers"] = [[
            "companyId": "co1", "taskId": "t2", "title": "Logo refresh", "runningSince": tap - 123 - 600_000,
            "workedSoFar": 0, "canStop": true,
          ]]
        }
      }, now: tap + 2_000)
    XCTAssertEqual(e.screen(now: tap + 3_000).key, before)
    XCTAssertTrue(before.hasPrefix("running|co1|t2"))
  }

  // MARK: D64

  func testTheNoticeSaysTheSpanTheTaskAndWhy() {
    let e = Fixtures.engine()
    let n = Notice(id: "n", from: at(9, 14), to: at(11, 6), title: "Logo refresh", reason: "changed")
    let lines = e.noticeLines(n, names: true)
    XCTAssertEqual(lines.on, "1h 52m on Logo refresh")
    XCTAssertEqual(lines.why, "The task changed on another device. Add the time on your iPhone.")
    XCTAssertTrue(lines.span.contains("9:14"))
    XCTAssertFalse(lines.span.contains("("), "the span alone, without its duration")
    XCTAssertEqual(e.noticeLines(n, names: false).on, "1h 52m on a task")
    for reason in ["changed", "expired", "not_allowed", "booking", "missing", "unreadable"] {
      XCTAssertNotNil(WatchWords.ownEnglish["not_recorded_why_\(reason)"], reason)
    }
  }

  // MARK: D74, D75

  func testTheFacesHaveTheirNewWords() {
    let f = Fixtures.engine { j in Fixtures.timer(&j) { $0["timers"] = [] } }.face(now: now)
    XCTAssertEqual(f.kind, .idle)
    XCTAssertEqual(f.label("tap_to_start"), "Tap to start")
    XCTAssertEqual(f.label("stopped_row"), "Stopped · :duration")
    let none = WatchEngine(format: Fixtures.utc).face(now: now)
    XCTAssertEqual(none.kind, .none)
    XCTAssertEqual(none.label("app_name"), "Invoice Ninja")
  }

  /// Review U8, R4: a running face has an entry each minute of its session
  /// (since + k minutes) for the next hour, fixed text a face can fit; the
  /// last, and anything past the hour, ticks; an idle one has none extra.
  func testARunningFaceHasAnEntryEachMinuteOfItsSession() throws {
    let running = Fixtures.engine().faceTimeline(now: now)
    let since = try XCTUnwrap(running.first?.state.since)
    let list = running.minuteByMinute(from: now)
    XCTAssertEqual(list.first?.entry.date, now)
    XCTAssertEqual(list.map(\.entry.date), list.map(\.entry.date).sorted())
    let minutes = list.dropFirst().filter { $0.entry.date < now + 3_600_000 && $0.entry.state.kind == .running }
    XCTAssertGreaterThanOrEqual(minutes.count, 59)
    XCTAssertTrue(minutes.allSatisfy { ($0.entry.date - since) % 60_000 == 0 }, "on the session's minutes")
    XCTAssertEqual(list.last?.fixed, false, "the last entry ticks")
    XCTAssertTrue(list.filter { $0.entry.date >= now + 3_600_000 }.allSatisfy { !$0.fixed })
    XCTAssertTrue(list.first?.fixed == true)
    let idle = Fixtures.engine { j in Fixtures.timer(&j) { $0["timers"] = [] } }.faceTimeline(now: now)
    XCTAssertEqual(idle.minuteByMinute(from: now).count, idle.filter { $0.date >= now }.count)
  }

  /// Review R1: the same session keeps its key through the phone's rounding
  /// (and two minutes on, its start record kept); a new session of the same
  /// task gets a new one.
  func testTheKeyFollowsTheSessionNotTheTask() throws {
    var e = Fixtures.engine { j in Fixtures.timer(&j) { $0["timers"] = [] } }
    let tap = now + 123
    let row = try XCTUnwrap(e.startRows(now: tap).first { $0.recent.taskId == "t2" })
    let q = try XCTUnwrap(e.start(row, now: tap))
    let before = e.screen(now: tap + 1_000).key
    func phone(_ since: Int64, at: Int64, results: [[String: Any]] = []) -> WatchProjection {
      Fixtures.projection { j in
        j["writtenAt"] = at
        j["results"] = results
        Fixtures.timer(&j) { t in
          t["timers"] = [["companyId": "co1", "taskId": "t2", "title": "Logo refresh", "runningSince": since,
                          "workedSoFar": 0, "canStop": true]]
        }
      }
    }
    let rounded = tap / 1000 * 1000
    e.receive(phone(rounded, at: tap + 2_000, results: [
      ["id": q.id, "kind": "quickStart", "outcome": "applied", "at": tap, "runningSince": rounded, "handledAt": tap + 1_500],
    ]), now: tap + 2_000)
    XCTAssertEqual(e.screen(now: tap + 3_000).key, before)
    e.receive(phone(rounded, at: tap + 120_000), now: tap + 120_000)
    XCTAssertEqual(e.screen(now: tap + 121_000).key, before, "still the start made here, two minutes on")
    // The phone stopped it and started the task again.
    e.receive(phone(tap + 300_000, at: tap + 301_000), now: tap + 301_000)
    XCTAssertNotEqual(e.screen(now: tap + 302_000).key, before)
    // A phone session keeps its key through a later write.
    let again = e.screen(now: tap + 302_000).key
    e.receive(phone(tap + 300_000, at: tap + 400_000), now: tap + 400_000)
    XCTAssertEqual(e.screen(now: tap + 401_000).key, again)
  }

  /// Review R2: Change end time's list holds the stop itself, once in its
  /// minute.
  func testChangeEndTimeOpensOnTheStop() {
    let stop = at(11, 25, 10)
    let list = WatchFormat.pickerChoices(since: at(9, 0), top: at(11, 25, 40), including: stop)
    XCTAssertEqual(list.first, stop)
    XCTAssertEqual(list.filter { $0 / 60_000 == stop / 60_000 }.count, 1)
    XCTAssertEqual(list.firstIndex { $0 <= stop }, 0)
    XCTAssertEqual(Array(list.prefix(3)), [stop, at(11, 20), at(11, 15)])
  }

  /// Review U12: a card stopped from Several keeps its place.
  func testSeveralKeepsEveryCardInPlace() throws {
    var e = Fixtures.engine { j in
      Fixtures.timer(&j) { t in t["timers"] = (t["timers"] as! [[String: Any]]) + [Fixtures.secondTimer()] }
    }
    guard case .several(let before) = e.screen(now: now) else { return XCTFail() }
    let order = before.items.map(\.since)
    let newest = try XCTUnwrap(before.timers.first)
    e.stop(newest, now: now, fromSeveral: true)
    guard case .several(let after) = e.screen(now: now + 1_000) else { return XCTFail() }
    XCTAssertEqual(after.items.map(\.since), order)
    if case .stopped = after.items[0] {} else { XCTFail("the stopped card stays first") }
  }

  /// Review U14 and the phone's durations: the clock in the locale's digits,
  /// "1h 27m" in every language.
  func testDigitsAndDurations() {
    let ar = WatchFormat(locale: Locale(identifier: "ar_SA"), timeZone: TimeZone(identifier: "UTC")!)
    XCTAssertFalse(ar.clock(5_047).contains("1"), ar.clock(5_047))
    XCTAssertEqual(Fixtures.utc.clock(5_047), "1:24:07")
    let de = WatchFormat(locale: Locale(identifier: "de_DE"), timeZone: TimeZone(identifier: "UTC")!)
    XCTAssertEqual(de.duration(5_220), "1h 27m")
  }

  // MARK: D82, D83

  func testTheDeadKeysAreGone() {
    for key in ["signed_out_title", "signed_out_body", "found_body", "how_to_add", "stopped_at_button",
                "switch_now", "pick_time"] {
      XCTAssertNil(WatchWords.ownEnglish[key], key)
    }
    for (key, value) in WatchWords.ownEnglish {
      XCTAssertFalse(value.contains("—"), key)
    }
  }
}
