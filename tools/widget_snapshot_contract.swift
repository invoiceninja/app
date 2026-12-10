// The Swift half of the home-screen widgets' app/widget contract test
// (docs/home-screen-widgets.md): decodes the golden snapshots the Dart builder
// writes (test/fixtures/home_widgets/, widget_snapshot_builder_test.dart) with
// the extension's own decoder, and fails on any drift. Android's twin is
// WidgetSnapshotTest.kt.
//
//   tools/widget_snapshot_contract.sh
//
// A plain executable rather than an XCTest target: the decoder is pure
// Foundation, and this runs anywhere `swiftc` does, in CI without a simulator.

import Foundation

var failures = 0

func check(_ ok: Bool, _ what: String, line: Int = #line) {
  if !ok {
    failures += 1
    print("FAIL (line \(line)): \(what)")
  }
}

let dir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "test/fixtures/home_widgets"

func fixture(_ name: String) -> WidgetSnapshot? {
  guard let data = FileManager.default.contents(atPath: "\(dir)/\(name)") else {
    print("FAIL: missing fixture \(dir)/\(name)")
    failures += 1
    return nil
  }
  return WidgetSnapshot.parse(data)
}

if let s = fixture("v1_full.json") {
  check(s.v == 1 && !s.tooNew, "version 1, not too new")
  check(s.signedIn, "signed in")
  check(s.userId == "u1", "userId")
  check(s.activeCompanyId == "co1", "activeCompanyId")
  let c = s.company("")
  check(c?.name == "Acme Studio", "current company resolves")
  check(c?.canViewDashboard == true, "canViewDashboard")
  let f = c?.figures
  check(f?.fetchedAt != nil, "figures.fetchedAt")
  check(f?.outstanding?.amount.text == "$12,431.50", "outstanding text")
  check(f?.outstanding?.unpaidCount == 4, "unpaidCount")
  check(f?.outstanding?.pastDueCount == 1, "pastDueCount")
  let month = f?.periods["this_month"]
  check(month?.name == "October", "period name")
  check(month?.endsOn == "2026-10-31", "period endsOn")
  check(month?.invoices?.deltaPct == 20, "invoices trend")
  check(month?.invoices?.good == true, "invoices good")
  check(f?.attention?.pastDue.first?.lateSince == "2026-10-02", "pastDue lateSince")
  check(f?.attention?.dueSoon.first?.dueOn == "2026-10-17", "dueSoon dueOn")
  check(c?.timers.first?.taskId == "t1", "timer task")
  check(c?.timers.first?.canStop == true, "timer canStop")
  check(c?.runningCount == 1, "running count")
  check(c?.today?.date == "2026-10-14", "today date")
  check(c?.figures?.outstanding?.pastDueShare == 0.01, "past-due share")
  check(c?.recentTasks.first?.taskId == "t2", "recent task")
}

if let s = fixture("v1_signed_out.json") {
  check(!s.signedIn, "signed out")
  check(s.companies.isEmpty, "no companies")
  check(s.strings["widget_sign_in"] != nil, "strings ride along")
}

if let s = fixture("v99_future.json") {
  check(s.tooNew, "a newer schema asks for an update")
}

let garbage = #"{"companies":[{"figures":{"outstanding":7}}],"v":"x"}"#.data(using: .utf8)!
let g = WidgetSnapshot.parse(garbage)
check(g != nil && g?.signedIn == false, "garbage decodes without crashing")
check(g?.companies.first?.figures?.outstanding == nil, "a mistyped field is just absent")

check(WidgetText.fill(":count of :countdown", ["count": "3", "countdown": "10"]) == "3 of 10",
  "placeholders fill longest first")

// The timer block (docs/timer-everywhere.md): the Live Activity's reader.
func timerFixture(_ name: String) -> (WidgetSnapshot, TimerSurface)? {
  guard let data = FileManager.default.contents(atPath: "\(dir)/\(name)") else {
    print("FAIL: missing fixture \(dir)/\(name)")
    failures += 1
    return nil
  }
  guard let s = WidgetSnapshot.parse(data), let t = TimerSurface.parse(snapshot: data) else {
    print("FAIL: \(name) has no timer block")
    failures += 1
    return nil
  }
  return (s, t)
}

if let (s, t) = timerFixture("v1_timer.json") {
  check(t.v == 1 && !t.tooNew, "timer block version 1")
  check(t.enabled && t.names && !t.lockScreenNames && t.animate, "timer flags")
  check(t.stillOnItAfter == 21600, "stillOnItAfter")
  check(t.day == "2026-10-14" && t.lastStartDay == "2026-10-14", "days")
  check(t.todayDone == 3600, "todayDone")
  check(t.todayStart?.timeIntervalSince1970 == 1_791_968_400, "todayStart")
  check(t.timers.count == 2 && t.runningCount == 2, "two timers")
  let a = t.timers[0]
  check(a.companyId == "co1" && a.taskId == "t1", "timer ids")
  check(a.title == "Homepage hero redesign" && a.client == "Bramble & Oak Coffee", "timer names")
  check(a.project == "Website", "timer project")
  check(a.runningSince.timeIntervalSince1970 == 1_791_972_000, "runningSince")
  check(a.workedSoFar == 7800 && a.estimate == 10800, "worked and estimate")
  check(a.canStop && !a.inForm, "canStop")
  check(a.stillOnItAt?.timeIntervalSince1970 == 1_791_993_600, "stillOnItAt")
  let b = t.timers[1]
  check(b.estimate == nil && b.stillOnItAt == nil, "no estimate, Never")
  check(!b.canStop && b.inForm, "in its form")
  check(t.recent.count == 2 && t.recent[0].quickStart, "recent")
  check(t.recent[0].validUntil?.timeIntervalSince1970 == 1_792_020_600, "validUntil")
  check(t.recent[1].validUntil == nil && !t.recent[1].quickStart, "not quick")

  // The Live Activity's state, as of the snapshot's day.
  var cal = Calendar(identifier: .gregorian)
  cal.timeZone = .current
  let now = WidgetText.day("2026-10-14")!.addingTimeInterval(12 * 3600)
  let state = TimerActivityState.make(
    block: t, companyNames: ["co1": "Acme Studio", "co2": "Globex"], strings: s.strings,
    rtl: false, stopping: [], now: now, calendar: cal)
  check(state?.rows.count == 2, "a row per timer")
  check(state?.rows[0].title == "Homepage hero redesign", "names carried")
  check(state?.rows[0].subtitle == "Bramble & Oak Coffee · Website", "client · project")
  check(state?.rows[0].company == "Acme Studio", "companies named when there are two")
  check(
    state?.rows[0].taskStart == a.runningSince.addingTimeInterval(-7800), "Task counts from its base")
  check(state?.todayStart == nil && state?.todayValue != nil, "two timers: Today as of the update")
  check(state?.staleDate == a.stillOnItAt, "staleDate is the first Still on it?")
  check(state?.label("timer_running") == "T:timer_running", "the app's words")
  check(state?.label("nope") == "nope", "an unknown key is itself")
  check(state?.lockScreenNames == false, "names hidden on the Lock Screen by default")

  // A Stop queued here leaves its session out; the other timer stays.
  let stopping = TimerActivityState.make(
    block: t, companyNames: [:], strings: [:], rtl: false,
    stopping: [WidgetFiles.stopKey("t1", a.runningSince)], now: now, calendar: cal)
  check(stopping?.rows.map(\.taskId) == ["t9"], "a queued Stop's session is left out")
  check(stopping?.rows.first?.company == "", "one company left: not named")

  // App Lock: no names anywhere, whatever the block carried.
  var locked = t
  locked.names = false
  let lockedState = TimerActivityState.make(
    block: locked, companyNames: [:], strings: [:], rtl: false, stopping: [], now: now,
    calendar: cal)
  check(lockedState?.rows.allSatisfy { $0.title.isEmpty && $0.subtitle.isEmpty } == true,
    "App Lock: no names")
  check(TimerSurface.parse(["v": 1, "enabled": true, "names": false, "lockScreenNames": true])?
    .lockScreenNames == false, "Show names never without names")

  // Nothing running: no activity.
  var idle = t
  idle.timers = []
  check(TimerActivityState.make(
    block: idle, companyNames: [:], strings: [:], rtl: false, stopping: [], now: now,
    calendar: cal) == nil, "nothing runs: no state")

  // Stopped here, then a newer snapshot without it: kept, its line updated.
  if var stopped = state {
    stopped.rows[0].stoppedAt = now
    stopped.rows[0].frozenAt = now
    stopped.rows[0].sync = .syncing
    let next = stopping!.merging(stoppedFrom: stopped, queued: [])
    check(next.rows.count == 2 && next.rows.last?.taskId == "t1", "the stopped row is carried")
    check(next.rows.last?.sync == .done, "the app took the Stop: no more Syncing")
    let still = stopping!.merging(
      stoppedFrom: stopped, queued: [WidgetFiles.stopKey("t1", a.runningSince)])
    check(still.rows.last?.sync == .syncing, "still queued: Syncing")
    check(still.isSummary == false && still.running.count == 1, "the other still runs")
  }
}

// The stopped clock freezes on the second it will show when drawn, rounded
// up — never a step back (spike 4b).
let since = Date(timeIntervalSince1970: 1000)
check(TimerActivityState.frozen(since: since, tap: since.addingTimeInterval(5.2)) == since
  .addingTimeInterval(6), "freeze rounds up past the landing")
check(TimerActivityState.frozen(since: since, tap: since.addingTimeInterval(5.5)) == since
  .addingTimeInterval(7), "freeze at the landing second")

// Commands in the contract's shape.
let stopCmd = TimerCommand.stop(
  userId: "u1", companyId: "co1", taskId: "t1", runningSince: 1_791_972_000_000,
  at: Date(timeIntervalSince1970: 1_791_980_000))
check(stopCmd["kind"] as? String == "stop" && stopCmd["v"] as? Int == 1, "stop kind")
check(stopCmd["at"] as? Int == 1_791_980_000_000, "stop at the tap, in ms")
check(stopCmd["runningSince"] as? Int == 1_791_972_000_000, "stop names its session")
check((stopCmd["id"] as? String)?.isEmpty == false, "a command has an id")
let undo = TimerCommand.undoStop(
  userId: "u1", companyId: "co1", taskId: "t1", runningSince: 1, stoppedAt: 2, at: Date())
check(undo["kind"] as? String == "undoStop" && undo["stoppedAt"] as? Int == 2, "undoStop")
let keep = TimerCommand.keepGoing(
  userId: "u1", companyId: "co1", taskId: "t1", runningSince: 1, at: Date())
check(keep["kind"] as? String == "keepGoing", "keepGoing")

// A state survives the round trip ActivityKit makes of it.
if let (s, t) = timerFixture("v1_timer.json"),
  let state = TimerActivityState.make(
    block: t, companyNames: [:], strings: s.strings, rtl: false, stopping: [], now: Date())
{
  let data = try! JSONEncoder().encode(state)
  check(try! JSONDecoder().decode(TimerActivityState.self, from: data) == state, "Codable")
  check(data.count < 4096, "under ActivityKit's 4 KB (\(data.count) bytes)")
}

if failures > 0 {
  print("\(failures) widget snapshot contract check(s) failed")
  exit(1)
}
print("Widget snapshot contract: OK")
