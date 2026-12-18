import XCTest

@testable import HomeWidgets

/// The snapshot and its `timer` block are decoded by a widget extension and
/// the Live Activity that the app can't restart: whatever the file holds, the
/// decoder answers, and what it answers can be used without a trap
/// (docs/home-screen-widgets.md § The snapshot contract, docs/native-tests.md).
final class SnapshotDecodingTests: XCTestCase {
  let now = Fixtures.fixtureNoon

  // MARK: Not a snapshot at all

  func testNonSnapshotsDecodeToNothing() {
    for text in ["", " ", "null", "[]", "[1,2]", "1", "\"x\"", "{", "{\"v\":", "\u{0}", "{}}"] {
      let data = Data(text.utf8)
      XCTAssertNil(WidgetSnapshot.parse(data).flatMap { $0.signedIn ? $0 : nil }, text)
      XCTAssertNil(TimerSurface.parse(snapshot: data), text)
    }
    XCTAssertNil(WidgetSnapshot.parse(Data([0xFF, 0xFE, 0x00, 0x81])))
  }

  func testAnEmptyObjectIsSignedOutNotTooNew() {
    let s = WidgetSnapshot.parse(Data("{}".utf8))
    XCTAssertEqual(s?.signedIn, false)
    XCTAssertEqual(s?.tooNew, false)
    XCTAssertEqual(s?.companies.isEmpty, true)
    XCTAssertNil(s?.company(""))
  }

  // MARK: The version

  func testVersions() {
    func v(_ value: Any) -> WidgetSnapshot? {
      WidgetSnapshot.parse(Fixtures.encode(["v": value, "signedIn": true]))
    }
    XCTAssertEqual(v(1)?.tooNew, false)
    XCTAssertEqual(v(2)?.tooNew, true)
    XCTAssertEqual(v(0)?.tooNew, false, "before versions: read as it is")
    XCTAssertEqual(v("2")?.tooNew, false, "a string is no version")
    XCTAssertEqual(v(1e300)?.tooNew, true, "a huge version is newer, never wrapped to an old one")
    XCTAssertEqual(v(Int64.max)?.tooNew, true)
    XCTAssertEqual(v(4_294_967_297)?.tooNew, true, "2^32 + 1 is not version 1")
  }

  // MARK: Every field the wrong type

  /// Every value of every fixture replaced, one at a time, by each wrong type
  /// (and removed): decoded, its timer block decoded, the Live Activity's
  /// state made from it, and every text helper run over the result.
  func testEveryMutationOfEveryFixtureDecodesAndIsUsable() {
    var count = 0
    for name in Fixtures.names {
      for data in Mutations.everyMutation(of: Fixtures.json(name)) {
        count += 1
        exercise(data)
      }
    }
    XCTAssertGreaterThan(count, 1000)
  }

  /// Huge, negative and fractional numbers where the snapshot has times and
  /// counts: the extremes a buggy writer or a corrupt file would give.
  func testExtremeNumbersEverywhere() {
    let extremes: [Any] = [
      1e300, -1e300, 1e19, -1e19, 9.3e18, Double(Int64.max), Int64.max, Int64.min, -1, 0, 0.4,
      8.64e15, 8.64e15 + 1, -8.64e15,
    ]
    let timeKeys = [
      "runningSince", "writtenAt", "fetchedAt", "todayStart", "stillOnItAt", "validUntil",
    ]
    let countKeys = [
      "v", "priorSeconds", "workedSoFar", "estimate", "todayDone", "doneSeconds", "runningCount",
      "unpaidCount", "pastDueCount", "deltaPct", "stillOnItAfter", "pastDueShare",
    ]
    for name in Fixtures.names {
      for value in extremes {
        exercise(Fixtures.encode(replacingAll(timeKeys + countKeys, with: value, in: Fixtures.json(name))))
        for key in timeKeys + countKeys {
          exercise(Fixtures.encode(replacingAll([key], with: value, in: Fixtures.json(name))))
        }
      }
    }
  }

  func testHugeInputs() {
    // Ten thousand timers, a thousand companies, a megabyte name.
    let title = String(repeating: "🥷", count: 250_000)
    var timer: [String: Any] = [
      "companyId": "co1", "taskId": "t1", "title": "Task", "client": "Client", "project": "",
      "runningSince": 1_791_972_000_000, "workedSoFar": 60, "canStop": true,
    ]
    var timers = Array(repeating: timer, count: 10_000)
    timer["title"] = title
    timers[0] = timer
    var json = Fixtures.json("v1_timer.json")
    var block = json["timer"] as! [String: Any]
    block["timers"] = timers
    block["recent"] = timers
    json["timer"] = block
    var companies = json["companies"] as! [[String: Any]]
    companies[0]["timers"] = Array(
      repeating: ["taskId": "t", "description": "Task", "runningSince": 1_791_972_000_000], count: 100)
    json["companies"] = Array(repeating: companies[0], count: 1_000)
    let data = Fixtures.encode(json)
    let state = exercise(data)
    XCTAssertEqual(state?.rows.count, 3, "the Live Activity holds three rows, however many run")
    XCTAssertEqual(state?.runningCount, 10_000)
  }

  func testDeeplyNestedJSONIsNotACrash() {
    let deep = String(repeating: "[", count: 100_000) + String(repeating: "]", count: 100_000)
    _ = WidgetSnapshot.parse(Data("{\"companies\":\(deep)}".utf8))
    _ = TimerSurface.parse(snapshot: Data("{\"timer\":{\"timers\":\(deep)}}".utf8))
  }

  // MARK: What a bad value becomes

  func testATimerWithNoUsableStartIsNotShown() {
    for since: Any in [0, -1, -1e300, 1e300, "1791972000000", NSNull()] {
      let s = WidgetSnapshot.parse(
        Fixtures.encode([
          "v": 1, "signedIn": true, "activeCompanyId": "c",
          "companies": [["id": "c", "timers": [["taskId": "t", "runningSince": since]]]],
        ]))
      XCTAssertEqual(s?.company("")?.timers.count, 0, "runningSince \(since): not running since 1970")
      let t = TimerSurface.parse(["v": 1, "timers": [["taskId": "t", "runningSince": since]]])
      XCTAssertEqual(t?.timers.count, 0, "timer block, runningSince \(since)")
    }
  }

  func testCountsAreNeverNegativeOrBelowWhatIsListed() {
    let t = TimerSurface.parse([
      "v": 1, "names": true, "todayDone": -5, "runningCount": -3, "stillOnItAfter": -1,
      "timers": [["taskId": "t", "runningSince": 1_791_972_000_000, "workedSoFar": -9, "estimate": 0]],
    ])!
    XCTAssertEqual(t.todayDone, 0)
    XCTAssertEqual(t.runningCount, 1)
    XCTAssertNil(t.stillOnItAfter, "Never")
    XCTAssertEqual(t.timers[0].workedSoFar, 0)
    XCTAssertNil(t.timers[0].estimate)
  }

  /// Pinned timers (docs/pinned-timers.md): the golden file's two, and none
  /// read without names or without a pin id.
  func testPinsAreReadOnlyWithNames() {
    let golden = TimerSurface.parse(snapshot: Fixtures.data("v1_timer.json"))!
    XCTAssertEqual(golden.pins.map(\.pin), ["pin1", "pin2"])
    XCTAssertEqual(golden.pins[0].title, "Daily standup")
    XCTAssertTrue(golden.pins[0].quickStart)
    XCTAssertNotNil(golden.pins[0].validUntil)
    XCTAssertFalse(golden.pins[1].quickStart)
    let pin: [String: Any] = ["companyId": "co1", "taskId": "t2", "pin": "p", "title": "Standup"]
    let hidden = TimerSurface.parse(["v": 1, "names": false, "pins": [pin]])!
    XCTAssertTrue(hidden.pins.isEmpty, "App Lock")
    let junk = TimerSurface.parse([
      "v": 1, "names": true, "pins": [["taskId": "t2", "title": "x"], 7, pin],
    ])!
    XCTAssertEqual(junk.pins.map(\.pin), ["p"])
  }

  func testPastDueShareIsClamped() {
    for (value, expected) in [(-1.0, 0.0), (0.25, 0.25), (7.0, 1.0)] {
      let s = WidgetSnapshot.parse(
        Fixtures.encode([
          "companies": [
            [
              "id": "c",
              "figures": ["outstanding": ["amount": ["text": "$1"], "pastDueShare": value]],
            ]
          ]
        ]))
      XCTAssertEqual(s?.companies.first?.figures?.outstanding?.pastDueShare, expected)
    }
  }

  func testMoneyAndRows() {
    let s = WidgetSnapshot.parse(
      Fixtures.encode([
        "companies": [
          [
            "id": "c",
            "figures": [
              "outstanding": ["amount": ["text": "$1,000.00", "compact": ""]],
              "attention": [
                "pastDue": [["id": "", "number": "1"], ["number": "2"], ["id": "i3", "lateSince": ""]],
                "nextDue": ["id": ""],
              ],
            ],
          ]
        ]
      ]))
    let f = s?.companies.first?.figures
    XCTAssertEqual(f?.outstanding?.amount.compact, "$1,000.00", "no compact form: the full one")
    XCTAssertEqual(f?.attention?.pastDue.map(\.id), ["i3"], "a row needs an id to open")
    XCTAssertNil(f?.attention?.pastDue.first?.lateSince, "an empty date is no date")
    XCTAssertNil(f?.attention?.nextDue)
  }

  func testStringsFallBackWhenBlank() {
    let s = WidgetSnapshot.parse(
      Fixtures.encode(["strings": ["a": "  ", "b": "B", "c": 3, "d": ""]]))!
    XCTAssertEqual(s.string("a", "A"), "A")
    XCTAssertEqual(s.string("b", "x"), "B")
    XCTAssertEqual(s.string("c", "C"), "C", "a mistyped string is absent")
    XCTAssertEqual(s.string("d", "D"), "D")
    XCTAssertEqual(s.string("missing", "M"), "M")
  }

  func testCompanyFallsBackToTheActiveOne() {
    let s = WidgetSnapshot.parse(Fixtures.data("v1_full.json"))!
    XCTAssertEqual(s.company("")?.id, s.activeCompanyId)
    XCTAssertNil(s.company("no-such-company"), "a pinned company the app no longer lists")
  }

  // MARK: Helpers

  /// Decodes [data] every way a widget or the Live Activity does and uses the
  /// result; a trap anywhere fails the run.
  @discardableResult
  func exercise(_ data: Data) -> TimerActivityState? {
    let s = WidgetSnapshot.parse(data)
    if let s {
      _ = nextWidgetBoundary(s, now: now)
      _ = widgetStateMessage(s, companyId: "", needsFigures: true)
      for c in s.companies {
        _ = notLoadedText(s, c)
        for row in (c.figures?.attention?.pastDue ?? []) + (c.figures?.attention?.dueSoon ?? []) {
          _ = WidgetText.daysLate(s, row.lateSince, now: now)
          _ = WidgetText.dueIn(s, row.dueOn, now: now)
        }
        for p in (c.figures?.periods ?? [:]).values { _ = WidgetText.periodEnded(p.endsOn, now: now) }
        if let f = c.figures?.fetchedAt { _ = updatedStamp(f, now: now) }
        for t in c.timers {
          _ = WidgetFiles.stopKey(t.taskId, t.runningSince)
          _ = WidgetLink.url(WidgetLink.taskRoute(t.taskId), company: c.id)
        }
      }
    }
    guard let block = TimerSurface.parse(snapshot: data) else { return nil }
    let names = Dictionary(
      (s?.companies ?? []).map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
    let stopping = Set(block.timers.prefix(1).map { WidgetFiles.stopKey($0.taskId, $0.runningSince) })
    var state: TimerActivityState?
    for day in [now, WidgetText.day(block.day)?.addingTimeInterval(3600) ?? now] {
      state = TimerActivityState.make(
        block: block, companyNames: names, strings: s?.strings ?? [:], rtl: false, stopping: [],
        now: day)
      _ = TimerActivityState.make(
        block: block, companyNames: names, strings: [:], rtl: true, stopping: stopping, now: day)
    }
    if var state {
      _ = state.staleDate
      _ = state.askingRow
      for row in state.rows {
        _ = row.sinceMs
        _ = TimerActivityState.frozen(since: row.since, tap: now)
        _ = TimerCommand.stop(
          userId: "u", companyId: row.companyId, taskId: row.taskId, runningSince: row.sinceMs,
          at: now)
      }
      state.rows[0].stoppedAt = now
      _ = state.merging(stoppedFrom: state, queued: [])
      _ = try? JSONDecoder().decode(
        TimerActivityState.self, from: JSONEncoder().encode(state))
    }
    return state
  }

  /// [json] with every value under one of [keys], at any depth, set to [value].
  func replacingAll(_ keys: [String], with value: Any, in json: Any) -> Any {
    if var map = json as? [String: Any] {
      for (k, v) in map {
        map[k] = keys.contains(k) ? value : replacingAll(keys, with: value, in: v)
      }
      return map
    }
    if let list = json as? [Any] { return list.map { replacingAll(keys, with: value, in: $0) } }
    return json
  }
}
