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

// An activity started by the build before the moves still decodes: the
// move's fields are optional.
if let (_, t) = timerFixture("v1_timer.json"),
  var state = TimerActivityState.make(
    block: t, companyNames: [:], strings: [:], rtl: false, stopping: [], now: Date())
{
  state.beat = .wink
  state.moving = true
  state.move = .wink
  state.cue = 3
  let data = try! JSONEncoder().encode(state)
  check(try! JSONDecoder().decode(TimerActivityState.self, from: data) == state, "a move round-trips")
  var old = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
  old["beat"] = nil
  old["moving"] = nil
  old["move"] = nil
  old["cue"] = nil
  let decoded = try? JSONDecoder().decode(
    TimerActivityState.self, from: try! JSONSerialization.data(withJSONObject: old))
  check(decoded != nil && decoded?.beat == nil && decoded?.move == nil, "a state with no move decodes")
  // The build before one-update moves held a passing pose; it still decodes.
  var older = old
  older["beat"] = "pop"
  older["moving"] = true
  let held = try? JSONDecoder().decode(
    TimerActivityState.self, from: try! JSONSerialization.data(withJSONObject: older))
  check(held?.beat == .pop && held?.beat?.held == false, "an older build's beat decodes, undrawn")
}

// The ninja's moves (docs/timer-everywhere.md § The ninja moves only on an
// event): the Mac's cast, cut to the phone's.
struct Seeded: RandomNumberGenerator {
  var state: UInt64
  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }
}

func at(_ hour: Int, month: Int = 10, day: Int = 14) -> Date {
  var c = DateComponents()
  (c.year, c.month, c.day, c.hour) = (2026, month, day, hour)
  return Calendar.current.date(from: c)!
}

/// [n] draws, each from a cast that has played nothing ([fresh]) or from one
/// cast that remembers them.
func draws(_ event: NinjaCast.Event, at date: Date, _ n: Int = 400, fresh: Bool = false)
  -> [NinjaMove: Int]
{
  var cast = NinjaCast()
  var random = Seeded(state: 7)
  var seen: [NinjaMove: Int] = [:]
  for _ in 0..<n {
    if fresh { cast = NinjaCast() }
    seen[cast.next(for: event, at: date, using: &random), default: 0] += 1
  }
  return seen
}

let starts = draws(.start(first: false), at: at(9))
check(Set(starts.keys) == [.wake, .neck], "a start wakes or cracks its neck")
check(abs((starts[.wake] ?? 0) - (starts[.neck] ?? 0)) < 80, "both favourites, alike")
let mornings = draws(.start(first: true), at: at(9), fresh: true)
check(
  (mornings[.sunrise] ?? 0) > 120 && (mornings[.sunrise] ?? 0) < 280,
  "the first start before noon: sunrise about half the time")
check(draws(.start(first: true), at: at(14))[.sunrise] == nil, "no sunrise after noon")
check(draws(.start(first: true), at: at(3))[.sunrise] == nil, "nor in the small hours")
check(draws(.start(first: false), at: at(9))[.sunrise] == nil, "nor on a later start")
check(Set(draws(.stopped(after: 600), at: at(15)).keys) == [.wink], "a stop winks")
check((draws(.stopped(after: 5 * 3600), at: at(15))[.exhale] ?? 0) > 0, "hours: a breath out")
var r = Seeded(state: 1)
check(
  (0..<50).allSatisfy { _ in
    var c = NinjaCast(played: ["exhale"])
    return c.next(for: .stopped(after: 5 * 3600), at: at(15), using: &r) == .wink
  }, "once is charming: no breath out right after one")
let ninjaDay = draws(.start(first: true), at: at(9, month: 12, day: 5), 600)
check(Set(ninjaDay.keys) == [.sunrise, .wake, .neck], "Ninja Day: anything goes")

// A move plays inside one update, and the view rests on the state's own
// picture whatever is dropped (docs/timer-everywhere.md § A move plays inside
// one update; the resting pose comes from the timer's state, never the last
// beat).
for move in NinjaMove.allCases {
  for alert in [false, true] {
    let steps = move.start(alert: alert)
    check(steps.filter { $0.plays != nil }.count == 1, "\(move): the move is one update")
    check(steps.first { $0.plays != nil }?.plays == move, "\(move): it plays itself")
    check(steps.first { $0.plays != nil }?.beat == nil, "\(move): played to the state's picture")
    check(
      steps.last?.beat == nil && steps.last?.plays == nil && !(steps.last?.alert ?? true),
      "\(move): ends on a settle to the state's picture")
    check(steps.dropFirst().allSatisfy { $0.after >= NinjaMove.gap }, "\(move): updates ≥ 1.2 s apart")
    check(
      (steps.last?.after ?? 0) >= move.length + 0.6, "\(move): the settle waits for the move")
    check(steps.reduce(0) { $0 + $1.after } <= 4.5, "\(move): short")
    check(steps.filter(\.alert).count == (alert ? 1 : 0), "\(move): the alert only when asked")
    if alert {
      check(
        steps.first?.alert == true && steps.first?.beat == move.opening
          && steps.first?.plays == nil,
        "\(move): the Island opens on the opening pose, still")
    }
  }
  // It plays out within 1 s of its update (in the Simulator a move with a
  // part due at 1.3 s drew as a cut, every part at once), and the stop's
  // stamped back waits for it.
  check(move.length <= 1.0, "\(move): plays out within 1 s (\(move.length))")
  check(move.stampAfter >= NinjaMove.gap && move.stampAfter >= move.length, "\(move): stamp after it")
}
check(NinjaMove.wink.opening == .wink && NinjaMove.exhale.opening == .exhale, "a stop holds its pose")
check(NinjaMove.allCases.filter(\.stops) == [.wink, .exhale], "the stops")
check(NinjaMove.wake.opening == .asleep && NinjaMove.sunrise.opening == .dawn, "a start opens asleep")
check(NinjaMove.neck.opening == .nod, "crack neck opens nodded off")
check(NinjaMove.salute.opening == .crouch, "Keep going opens crouched")
check(
  [NinjaBeat.asleep, .nod, .dawn, .crouch, .awake, .wink, .exhale].allSatisfy(\.held),
  "held poses are drawn")
check(
  [NinjaBeat.pop, .crack, .sunUp, .salute].allSatisfy { !$0.held },
  "an older build's passing frames are drawn as the state's picture")

// The watch relay (docs/watch-apps.md): the projection it sends, and the
// envelope check on every message from the watch, against the shared cases
// the Kotlin relay and the Dart parser also run.
func jsonFile(_ name: String) -> [String: Any]? {
  guard
    let data = FileManager.default.contents(atPath: "\(dir)/\(name)"),
    let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
  else {
    print("FAIL: missing or unreadable fixture \(dir)/\(name)")
    failures += 1
    return nil
  }
  return json
}

if let state = jsonFile("v1_watch.json") {
  check(state["v"] as? Int == WatchRelayCore.version, "watch projection version")
  check(state["signedIn"] as? Bool == true && state["userId"] as? String == "u1", "the user")
  check(state["names"] as? Bool == true && state["faceNames"] as? Bool == false, "names")
  let t = TimerSurface.parse(state["timer"] as? [String: Any])
  check(t?.watch == true && t?.enabled == true, "the block, for a watch")
  check(t?.timers.first?.taskId == "t1", "its running timer")
  check(t?.recent.count == 3, "its starts")
  let data = try? JSONSerialization.data(withJSONObject: state)
  check((data?.count ?? .max) < WatchRelayCore.stateMaxBytes, "the projection fits")
}

func caseData(_ c: [String: Any]) -> Data {
  if let text = c["payloadText"] as? String { return Data(text.utf8) }
  var payload = c["payload"] as? [String: Any] ?? [:]
  if payload["pad"] as? String == "PAD_TO_17000" {
    payload["pad"] = String(repeating: "x", count: 17_000)
  }
  return (try? JSONSerialization.data(withJSONObject: payload)) ?? Data()
}

if let cases = jsonFile("watch_relay_cases.json"),
  let state = jsonFile((cases["state"] as? String) ?? "v1_watch.json"),
  let now = (cases["now"] as? NSNumber)?.int64Value,
  let list = cases["cases"] as? [[String: Any]]
{
  var seen: [String] = []
  for c in list {
    let name = c["name"] as? String ?? "?"
    let verdict = WatchRelayCore.check(caseData(c), state: state, nowMs: now, seen: Set(seen))
    check(verdict.reason == c["expect"] as? String, "relay: \(name) → \(verdict.reason)")
    if verdict.queued, let id = verdict.id {
      seen = WatchRelayCore.remember(id, in: seen)
      check(verdict.command?["source"] as? String == "watch", "relay: \(name) is marked the watch's")
      if let at = (c["queuedAt"] as? NSNumber)?.int64Value {
        check((verdict.command?["at"] as? NSNumber)?.int64Value == at, "relay: \(name) clamped")
      }
    }
    let reply = verdict.reply
    check(reply["v"] as? Int == 1, "relay: \(name) reply has a version")
    check(
      (reply["status"] as? String) == (verdict.queued || verdict.reason == "duplicate" ? "queued" : "refused"),
      "relay: \(name) reply status")
  }
  if let signedOut = cases["signedOut"] as? [String: Any],
    let outState = jsonFile(signedOut["state"] as? String ?? "")
  {
    let verdict = WatchRelayCore.check(caseData(signedOut), state: outState, nowMs: now, seen: [])
    check(verdict.reason == signedOut["expect"] as? String, "relay: signed out → \(verdict.reason)")
    let none = WatchRelayCore.check(caseData(signedOut), state: nil, nowMs: now, seen: [])
    check(none.reason == "wrongUser", "relay: no projection yet → \(none.reason)")
  }
  // Whatever arrives, nothing crashes.
  for junk in ["null", "1", "\"x\"", "{\"v\":1e400}", "{\"v\":true,\"id\":\"a\"}", "{\"v\":1,\"id\":\"a\",\"kind\":\"stop\",\"at\":-1}"] {
    let verdict = WatchRelayCore.check(Data(junk.utf8), state: state, nowMs: now, seen: [])
    check(!verdict.queued, "relay: junk \(junk) refused")
  }
  print("Watch relay cases: \(list.count)")
  var many: [String] = []
  for i in 0..<(WatchRelayCore.seenKept + 10) { many = WatchRelayCore.remember("id\(i)", in: many) }
  check(many.count == WatchRelayCore.seenKept && many.last == "id\(WatchRelayCore.seenKept + 9)", "relay: seen ids capped")
}

// Review fix 4: the iPhone leaves its 8-hour "Still on it?" to the watch only
// once the watch has proven alive lately, and never with Still on it? = Never.
do {
  let now = Date(timeIntervalSince1970: 1_791_977_400)
  var block = TimerSurface.parse(["v": 1, "enabled": true, "watch": true, "stillOnItAfter": 21600])
  check(
    WatchReminderPolicy.leaveToWatch(block: block, heardAt: now.addingTimeInterval(-3600), now: now),
    "reminder: a watch heard from an hour ago asks itself")
  check(
    !WatchReminderPolicy.leaveToWatch(block: block, heardAt: nil, now: now),
    "reminder: a watch app never heard from (auto-installed, never opened) doesn't")
  check(
    !WatchReminderPolicy.leaveToWatch(
      block: block, heardAt: now.addingTimeInterval(-8 * 24 * 3600), now: now),
    "reminder: a watch silent for over a week doesn't")
  block = TimerSurface.parse(["v": 1, "enabled": true, "watch": true])
  check(
    !WatchReminderPolicy.leaveToWatch(block: block, heardAt: now, now: now),
    "reminder: Still on it? = Never: the watch never asks, so the iPhone does")
  block = TimerSurface.parse(["v": 1, "enabled": true, "stillOnItAfter": 21600])
  check(
    !WatchReminderPolicy.leaveToWatch(block: block, heardAt: now, now: now),
    "reminder: no watch app")
  check(!WatchReminderPolicy.leaveToWatch(block: nil, heardAt: now, now: now), "reminder: no block")
}

// Review fix 7: only a real change in the watch app's presence asks the app
// to rebuild (a widget fetch), not every launch's activation.
check(!WatchRelayCore.installedChanged(previous: nil, now: false), "installed: none, as before")
check(WatchRelayCore.installedChanged(previous: nil, now: true), "installed: first seen")
check(!WatchRelayCore.installedChanged(previous: true, now: true), "installed: unchanged")
check(WatchRelayCore.installedChanged(previous: true, now: false), "installed: removed")
check(WatchRelayCore.installedChanged(previous: false, now: true), "installed: added")

// The Apple Watch app's side (ios/WatchCore): every command it builds, from
// its own reducer over the golden projection, passes the iPhone relay's
// envelope check — the two Swift halves of one contract agree.
if let stateData = FileManager.default.contents(atPath: "\(dir)/v1_watch.json"),
  let state = try? JSONSerialization.jsonObject(with: stateData) as? [String: Any],
  let projection = WatchProjection.decode(stateData)
{
  let tap = projection.writtenAt + 5_000
  var engine = WatchEngine(projection: nil)
  engine.receive(projection, now: tap)
  var built: [QueuedCommand] = []
  let t = engine.running(now: tap)
  check(t.count == 1, "watch: the fixture's running timer")
  for row in engine.startRows(now: tap) {
    var e = engine
    if case .booked(let answers) = row.kind {
      for a in answers {
        var f = engine
        if let q = f.start(row, answer: a, now: tap) { built.append(q) }
        if let first = t.first, let q = f.switchTo(from: first, row: row, answer: a, now: tap) { built.append(q) }
      }
    } else if let q = e.start(row, now: tap) {
      built.append(q)
      if let running = e.running(now: tap).first(where: { $0.ref.taskId == row.recent.taskId }) {
        e.receive(RelayReply(id: q.id, queued: true, reason: nil), now: tap)
        if let c = e.cancelStart(running, now: tap + 1_000) { built.append(c) }
      }
    }
  }
  // A pinned timer's start names the pin (docs/watch-apps.md).
  var pinned = 0
  for row in engine.pinRows(now: tap) {
    var e = engine
    if let q = e.start(row, now: tap) {
      built.append(q)
      pinned += 1
    }
  }
  check(pinned == 1, "watch: the fixture's offered pin starts (\(pinned))")
  if let first = t.first {
    var e = engine
    if let q = e.stop(first, stopAt: tap - 60_000, now: tap) {
      built.append(q)
      e.receive(RelayReply(id: q.id, queued: true, reason: nil), now: tap)
      if let group = e.local.stops.first?.group {
        if let b = e.changeEndTime(group: group, stopAt: tap - 120_000, now: tap + 2_000) { built.append(b) }
      }
    }
    var f = engine
    if let q = f.stopAll([first], now: tap) {
      built.append(q)
      f.receive(RelayReply(id: q.id, queued: true, reason: nil), now: tap)
      if let group = f.local.stops.first?.group, let u = f.undoStop(group: group, now: tap + 1_000) {
        built.append(u)
      }
    }
    var g = engine
    if let q = g.keepGoing(first, now: tap) { built.append(q) }
  }
  let kinds = Set(built.map(\.kind))
  check(
    kinds == ["quickStart", "switch", "cancelStart", "stop", "batch", "stopAll", "undoStop", "keepGoing"],
    "watch: every kind built (\(kinds.sorted()))")
  for q in built {
    let verdict = WatchRelayCore.check(Data(q.json.utf8), state: state, nowMs: tap + 3_000, seen: [])
    check(verdict.queued, "watch: its \(q.kind) passes the relay (\(verdict.reason))")
  }
  print("Watch app commands checked: \(built.count)")
}

if failures > 0 {
  print("\(failures) widget snapshot contract check(s) failed")
  exit(1)
}
print("Widget snapshot contract: OK")
