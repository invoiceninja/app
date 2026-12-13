import XCTest

@testable import HomeWidgets

/// What the Live Activity shows, made from the snapshot's `timer` block
/// (docs/timer-everywhere.md). The golden cases are in
/// tools/widget_snapshot_contract.swift; these are the edges.
final class TimerActivityStateTests: XCTestCase {
  let since = Date(timeIntervalSince1970: 1_791_972_000)

  func block(_ timers: [[String: Any]], _ extra: [String: Any] = [:]) -> TimerSurface {
    var j: [String: Any] = ["v": 1, "enabled": true, "names": true, "day": "2026-10-14", "timers": timers]
    j.merge(extra) { $1 }
    return TimerSurface.parse(j)!
  }

  func timer(_ id: String, company: String = "c1", since: Date? = nil, stillOnIt: Date? = nil)
    -> [String: Any]
  {
    var t: [String: Any] = [
      "companyId": company, "taskId": id, "title": "Task \(id)", "client": "Client",
      "runningSince": ((since ?? self.since).timeIntervalSince1970 * 1000), "canStop": true,
    ]
    if let stillOnIt { t["stillOnItAt"] = stillOnIt.timeIntervalSince1970 * 1000 }
    return t
  }

  func make(_ b: TimerSurface, stopping: Set<String> = [], now: Date? = nil) -> TimerActivityState? {
    TimerActivityState.make(
      block: b, companyNames: ["c1": "One", "c2": "Two"], strings: [:], rtl: false,
      stopping: stopping, now: now ?? since.addingTimeInterval(600))
  }

  func testAtMostThreeRowsButEveryTimerCounted() {
    let b = block((1...5).map { timer("t\($0)") }, ["runningCount": 7])
    let state = make(b)!
    XCTAssertEqual(state.rows.map(\.taskId), ["t1", "t2", "t3"])
    XCTAssertEqual(state.runningCount, 7)
    // A queued Stop takes its session out of the count.
    let stopping = make(b, stopping: [WidgetFiles.stopKey("t1", since)])!
    XCTAssertEqual(stopping.rows.first?.taskId, "t2")
    XCTAssertEqual(stopping.runningCount, 6)
  }

  func testEveryTimerStoppingIsNoActivity() {
    let b = block([timer("t1"), timer("t2")])
    XCTAssertNil(
      make(b, stopping: [WidgetFiles.stopKey("t1", since), WidgetFiles.stopKey("t2", since)]))
    XCTAssertNil(make(block([])))
  }

  func testTodayIsOnlyForTheBlocksDay() {
    let b = block([timer("t1")], ["todayDone": 3600, "runningCount": 1])
    let elsewhere = make(b, now: WidgetDay.noon("2026-10-20"))!
    XCTAssertNil(elsewhere.todayStart)
    XCTAssertNil(elsewhere.todayValue, "a day it isn't for: no Today line")
  }

  func testTodayAcrossMidnightCountsOnlyToday() {
    let noon = WidgetDay.noon("2026-10-14")
    let yesterday = noon.addingTimeInterval(-24 * 3600)
    let b = block(
      [timer("t1", since: yesterday), timer("t2", since: noon.addingTimeInterval(-60))],
      ["todayDone": 100])
    let state = make(b, now: noon)!
    // t1 from midnight (12 h), t2 a minute, and what was done.
    XCTAssertEqual(state.todayValue, 12 * 3600 + 60 + 100)
  }

  func testAFutureStartIsNotNegativeTime() {
    let noon = WidgetDay.noon("2026-10-14")
    let b = block([timer("t1", since: noon.addingTimeInterval(3600)), timer("t2")], ["todayDone": 5])
    let state = make(b, now: noon)!
    XCTAssertGreaterThanOrEqual(state.todayValue ?? -1, 5)
  }

  func testAskingRowIsTheFirstStillOnIt() {
    let b = block([
      timer("t1", stillOnIt: since.addingTimeInterval(900)),
      timer("t2", stillOnIt: since.addingTimeInterval(300)),
      timer("t3"),
    ])
    let state = make(b)!
    XCTAssertEqual(state.askingRow?.taskId, "t2")
    XCTAssertEqual(state.staleDate, since.addingTimeInterval(300))
    XCTAssertFalse(state.isSummary)
    var stopped = state
    for i in stopped.rows.indices { stopped.rows[i].stoppedAt = since }
    XCTAssertTrue(stopped.isSummary)
    XCTAssertNil(stopped.askingRow)
    XCTAssertNil(stopped.staleDate)
  }

  func testCompaniesAreNamedOnlyWhenThereAreTwo() {
    let one = make(block([timer("t1"), timer("t2")]))!
    XCTAssertEqual(one.rows.map(\.company), ["", ""])
    let two = make(block([timer("t1"), timer("t2", company: "c2"), timer("t3", company: "c3")]))!
    XCTAssertEqual(two.rows.map(\.company), ["One", "Two", ""], "an unknown company is unnamed")
  }

  func testLabels() {
    let state = TimerActivityState.make(
      block: block([timer("t1")]), companyNames: [:],
      strings: ["stop": "Stopp", "undo": "  ", "today": "", "unrelated": "x"], rtl: true, stopping: [],
      now: since)!
    XCTAssertEqual(state.label("stop"), "Stopp")
    XCTAssertEqual(state.label("undo"), "Undo", "blank: English")
    XCTAssertEqual(state.label("today"), "Today")
    XCTAssertNil(state.labels["unrelated"], "only the words the activity draws ride in its state")
    for key in TimerActivityState.labelKeys {
      XCTAssertNotNil(TimerActivityState.englishLabels[key], "\(key) has an English fallback")
    }
  }

  func testFrozenNeverStepsBack() {
    for tap in stride(from: -5.0, through: 5.0, by: 0.1) {
      let frozen = TimerActivityState.frozen(since: since, tap: since.addingTimeInterval(tap))
      XCTAssertGreaterThanOrEqual(frozen, since, "a tap before the start freezes at the start")
      XCTAssertGreaterThanOrEqual(frozen.timeIntervalSince(since), tap)
      XCTAssertEqual(frozen.timeIntervalSince(since).rounded(), frozen.timeIntervalSince(since))
    }
  }

  func testMergingKeepsARowStoppedHereOnce() {
    let b = block([timer("t1"), timer("t2")])
    var before = make(b)!
    before.rows[0].stoppedAt = since
    before.rows[0].sync = .offline
    let after = make(block([timer("t2")]))!.merging(stoppedFrom: before, queued: [])
    XCTAssertEqual(after.rows.map(\.taskId), ["t2", "t1"])
    XCTAssertEqual(after.rows.last?.sync, .done)
    // Merged again with itself: not doubled.
    let again = after.merging(stoppedFrom: after, queued: [])
    XCTAssertEqual(again.rows.map(\.taskId), ["t2", "t1"])
    XCTAssertEqual(after.merging(stoppedFrom: nil, queued: []), after)
  }

  func testTheStateStaysUnderActivityKitsLimitWithLongNames() throws {
    let long = String(repeating: "Ω", count: 2_000)
    var timers = (1...3).map { timer("t\($0)") }
    for i in timers.indices {
      timers[i]["title"] = long
      timers[i]["client"] = long
      timers[i]["project"] = long
    }
    let state = make(block(timers))!
    let data = try JSONEncoder().encode(state)
    // Today ActivityKit refuses anything over 4 KB: a long name must not
    // take the activity with it.
    XCTAssertLessThan(
      data.count, 4096,
      "the state is \(data.count) bytes; long names must be cut before they reach ActivityKit")
  }
}
