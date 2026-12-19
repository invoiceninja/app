import XCTest

@testable import HomeWidgets

/// Siri, the App Shortcuts and the Task Timer Control
/// (docs/timer-everywhere.md § Siri and the Task Timer Control): what a
/// phrase or a press does, from the snapshot alone.
final class TimerIntentsTests: XCTestCase {
  let now = Date(timeIntervalSince1970: 1_792_000_000)
  var later: Date { now.addingTimeInterval(3600) }

  func recent(
    _ task: String, quick: Bool = true, until: Date? = nil, bookedFrom: Date? = nil,
    title: String? = nil, worked: Int? = nil, estimate: Int? = nil
  ) -> TimerSurface.Recent {
    TimerSurface.Recent(
      companyId: "co1", taskId: task, title: title ?? "Task \(task)", client: "Acme",
      project: "Web", quickStart: quick, validUntil: quick ? (until ?? later) : nil,
      bookedFrom: bookedFrom, worked: worked, estimate: estimate)
  }

  func timer(
    _ task: String, company: String = "co1", since: Date? = nil, canStop: Bool = true,
    inForm: Bool = false
  ) -> TimerSurface.Timer {
    TimerSurface.Timer(
      companyId: company, taskId: task, title: "Task \(task)", client: "", project: "",
      runningSince: since ?? now.addingTimeInterval(-600), workedSoFar: 0, estimate: nil,
      canStop: canStop, inForm: inForm, stillOnItAt: nil)
  }

  func block(
    timers: [TimerSurface.Timer] = [], recent: [TimerSurface.Recent] = [],
    pins: [TimerSurface.Pin] = [], names: Bool = true, lockScreenNames: Bool = true,
    enabled: Bool = false, siri: Bool = true
  ) -> TimerSurface {
    TimerSurface(
      v: 1, tooNew: false, enabled: enabled, watch: false, siri: siri, names: names,
      lockScreenNames: lockScreenNames && names, animate: true, stillOnItAfter: 6 * 3600,
      day: WidgetText.iso(now), todayDone: 1800, todayStart: nil, lastStartDay: "",
      timers: timers, runningCount: timers.count, recent: recent, pins: pins)
  }

  func context(_ b: TimerSurface?, signedIn: Bool = true, strings: [String: String] = [:])
    -> TimerIntentsCore.Context
  {
    TimerIntentsCore.Context(
      signedIn: signedIn, tooNew: false, userId: "u1", block: b, strings: strings)
  }

  // MARK: The Control

  func testTheControlReadsRunningElseResumeElseChooseTask() {
    XCTAssertEqual(
      TimerIntentsCore.mode(context(block(timers: [timer("t1")], recent: [recent("t2")])), now: now),
      .running)
    XCTAssertEqual(TimerIntentsCore.mode(context(block(recent: [recent("t2")])), now: now), .resume)
    XCTAssertEqual(
      TimerIntentsCore.mode(context(block(recent: [recent("t2", quick: false)])), now: now),
      .choose)
    // A quick start past its validUntil is no longer one.
    XCTAssertEqual(
      TimerIntentsCore.mode(context(block(recent: [recent("t2", until: now)])), now: now), .choose)
    XCTAssertEqual(TimerIntentsCore.mode(context(block()), now: now), .choose)
  }

  func testSignedOutOrAnUnfilledBlockIsChooseTaskAndStartsNothing() {
    let b = block(recent: [recent("t2")])
    XCTAssertEqual(TimerIntentsCore.mode(context(b, signedIn: false), now: now), .choose)
    XCTAssertEqual(TimerIntentsCore.resume(context(b, signedIn: false), now: now), .unavailable)
    // Only the pins (Siri's fill off): nothing to act on.
    let off = block(recent: [recent("t2")], siri: false)
    XCTAssertEqual(TimerIntentsCore.mode(context(off), now: now), .choose)
    XCTAssertEqual(
      TimerIntentsCore.stop(context(block(timers: [timer("t1")], siri: false))), .unavailable,
      "a pins-only snapshot (just after an update) is no answer")
    XCTAssertEqual(
      TimerIntentsCore.reply(to: .unavailable, context(nil)), "Open Invoice Ninja, then try again.")
    XCTAssertEqual(
      TimerIntentsCore.stopReply(.unavailable, context(nil), at: now),
      "Open Invoice Ninja, then try again.")
    XCTAssertEqual(TimerIntentsCore.resume(context(nil), now: now), .unavailable)
  }

  // MARK: Starting

  func testResumeStartsInPlaceOnlyAQuickStart() {
    XCTAssertEqual(
      TimerIntentsCore.resume(context(block(recent: [recent("t2"), recent("t3")])), now: now),
      .quick(companyId: "co1", taskId: "t2", pin: "", title: "Task t2", resumed: true))
    let from = now.addingTimeInterval(1800)
    XCTAssertEqual(
      TimerIntentsCore.resume(
        context(block(recent: [recent("t2", quick: false, bookedFrom: from)])), now: now),
      .booked(companyId: "co1", taskId: "t2", pin: "", title: "Task t2", from: from))
    XCTAssertEqual(
      TimerIntentsCore.resume(context(block(recent: [recent("t2", quick: false)])), now: now),
      .cannot(companyId: "co1", taskId: "t2", pin: "", title: "Task t2"))
    XCTAssertEqual(TimerIntentsCore.resume(context(block()), now: now), .choose)
  }

  func testSirisOwnValidityRunsPastTheLiveActivitysMidnight() {
    // Last night's snapshot: the Live Activity's quick start ended at
    // midnight, Siri's (the watch's rule) still holds this morning.
    var r = recent("t2", quick: true, until: now.addingTimeInterval(-60))
    r.siriUntil = later
    XCTAssertEqual(TimerIntentsCore.mode(context(block(recent: [r])), now: now), .resume)
    XCTAssertEqual(
      TimerIntentsCore.resume(context(block(recent: [r])), now: now),
      .quick(companyId: "co1", taskId: "t2", pin: "", title: "Task t2", resumed: true))
    // Past both: an honest "open the app", not "can't be started".
    r.siriUntil = now.addingTimeInterval(-1)
    let expired = TimerIntentsCore.resume(context(block(recent: [r])), now: now)
    XCTAssertEqual(
      expired, .expired(companyId: "co1", taskId: "t2", pin: "", title: "Task t2"))
    XCTAssertEqual(
      TimerIntentsCore.reply(to: expired, context(block(recent: [r]))),
      "Open Invoice Ninja to start Task t2.")
    XCTAssertEqual(
      TimerIntentsCore.reply(to: expired, context(block(lockScreenNames: false))),
      "Open Invoice Ninja to start your timer.")
  }

  func testTheControlOpensTheTaskOrTheListItCantStartInPlace() {
    XCTAssertEqual(
      TimerIntentsCore.controlLink(.cannot(companyId: "co1", taskId: "t2", pin: "", title: ""))?
        .absoluteString, "invoiceninja://app/tasks/t2?company=co1")
    XCTAssertEqual(
      TimerIntentsCore.controlLink(
        .booked(companyId: "co1", taskId: "tmp_1", pin: "", title: "", from: nil))?
        .absoluteString, "invoiceninja://app/tasks?company=co1")
    XCTAssertEqual(
      TimerIntentsCore.controlLink(.choose)?.absoluteString, "invoiceninja://app/tasks")
    XCTAssertNil(
      TimerIntentsCore.controlLink(
        .quick(companyId: "co1", taskId: "t2", pin: "", title: "", resumed: true)))
    XCTAssertNil(TimerIntentsCore.controlLink(.running(title: "")))
  }

  func testStartMyTimerNeverStartsASecondTimer() {
    // Siri asked twice, or a Control drawn before the timer started.
    XCTAssertEqual(
      TimerIntentsCore.resume(context(block(timers: [timer("t1")], recent: [recent("t2")])), now: now),
      .running(title: "Task t1"))
    var two = block(timers: [timer("t1"), timer("t9", company: "co2")], recent: [recent("t2")])
    XCTAssertEqual(TimerIntentsCore.resume(context(two), now: now), .running(title: ""))
    // One listed, more running than the block lists: no one name.
    two = block(timers: [timer("t1")], recent: [recent("t2")])
    two.runningCount = 4
    XCTAssertEqual(TimerIntentsCore.resume(context(two), now: now), .running(title: ""))
  }

  func testAPinStartsWithItsIdAndOneNotOfferedIsUnavailable() {
    let pins = [
      TimerSurface.Pin(
        companyId: "co1", taskId: "t5", pin: "p1", title: "Standup", quickStart: true,
        validUntil: later),
      TimerSurface.Pin(
        companyId: "co1", taskId: "t1", pin: "p2", title: "Running one", quickStart: false,
        validUntil: nil),
    ]
    let c = context(block(timers: [timer("t1")], pins: pins))
    XCTAssertEqual(
      TimerIntentsCore.pin(c, id: "p1", now: now),
      .quick(companyId: "co1", taskId: "t5", pin: "p1", title: "Standup", resumed: false))
    XCTAssertEqual(TimerIntentsCore.pin(c, id: "p2", now: now), .running(title: "Running one"))
    XCTAssertEqual(TimerIntentsCore.pin(c, id: "gone", now: now), .pinUnavailable)
    XCTAssertEqual(TimerIntentsCore.pin(c, id: "", now: now), .pinUnavailable)
  }

  // MARK: Stopping

  func testStopNamesEveryOwnStoppableTimerButOneInItsForm() {
    let since = now.addingTimeInterval(-60)
    let c = context(
      block(timers: [
        timer("t1", since: since), timer("t9", company: "co2", since: since),
        timer("t3", inForm: true), timer("t4", canStop: false),
      ]))
    XCTAssertEqual(
      TimerIntentsCore.stop(c),
      .stop(
        timers: [
          .init(companyId: "co1", taskId: "t1", runningSince: WidgetJSON.ms(since)),
          .init(companyId: "co2", taskId: "t9", runningSince: WidgetJSON.ms(since)),
        ], title: "", left: 2))
    XCTAssertEqual(
      TimerIntentsCore.stop(context(block(timers: [timer("t1", since: since)]))),
      .stop(
        timers: [.init(companyId: "co1", taskId: "t1", runningSince: WidgetJSON.ms(since))],
        title: "Task t1", left: 0))
    XCTAssertEqual(
      TimerIntentsCore.stop(context(block(timers: [timer("t3", inForm: true)]))), .inForm)
    XCTAssertEqual(
      TimerIntentsCore.stop(context(block(timers: [timer("t4", canStop: false)]))), .notAllowed)
    XCTAssertEqual(TimerIntentsCore.stop(context(block())), .nothing)
  }

  func testMoreRunningThanTheBlockListsAreCountedAsLeft() {
    var b = block(timers: [timer("t1"), timer("t2"), timer("t3")])
    b.runningCount = 5
    guard case .stop(let timers, _, let left) = TimerIntentsCore.stop(context(b)) else {
      return XCTFail("stops the three listed")
    }
    XCTAssertEqual(timers.count, 3)
    XCTAssertEqual(left, 2)
  }

  // MARK: The commands

  func testTheCommandsAreTheContractsShape() {
    let q = TimerIntentsCore.quickStartCommand(
      userId: "u1", companyId: "co1", taskId: "t2", pin: "p1", at: now, source: .siri, id: "a")
    XCTAssertEqual(q["kind"] as? String, "quickStart")
    XCTAssertEqual(q["source"] as? String, "siri", "kept by the app as long as a stop")
    XCTAssertEqual(q["pin"] as? String, "p1")
    XCTAssertEqual(q["at"] as? Int, 1_792_000_000_000)
    XCTAssertEqual(q["v"] as? Int, 1)
    XCTAssertNil(
      TimerIntentsCore.quickStartCommand(
        userId: "u1", companyId: "co1", taskId: "t2", pin: "", at: now, source: .control)["pin"],
      "no pin, no field")
    let start = TimerIntentsCore.startCommand(
      userId: "u1", companyId: "co1", taskId: "t2", pin: "", at: now)
    XCTAssertEqual(start["kind"] as? String, "start")
    XCTAssertNil(start["source"], "the widgets' start, applied within ten minutes")
    let all = TimerIntentsCore.stopAllCommand(
      userId: "u1", timers: [.init(companyId: "co2", taskId: "t9", runningSince: 42)], at: now,
      source: .control)
    XCTAssertEqual(all["kind"] as? String, "stopAll")
    XCTAssertEqual(all["source"] as? String, "control")
    let timers = all["timers"] as? [[String: Any]]
    XCTAssertEqual(timers?.first?["runningSince"] as? Int64, 42)
    XCTAssertEqual(timers?.first?["companyId"] as? String, "co2")
    // Whole, valid JSON: queued as a file.
    XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: all))
  }

  // MARK: What is queued

  func testAQueuedStartShowsRunningFromItsTapUntilTheAppAppliesIt() {
    let tap = now.addingTimeInterval(-30)
    let b = block(recent: [recent("t2", worked: 5400, estimate: 7200), recent("t3")])
    let shown = TimerIntentsCore.withPendingStarts(
      b, starts: [.init(companyId: "co1", taskId: "t2", pin: "", at: tap)], stopping: [], now: now)
    XCTAssertEqual(shown.timers.map(\.taskId), ["t2"])
    let t = shown.timers[0]
    XCTAssertEqual(t.runningSince, tap)
    XCTAssertEqual(t.workedSoFar, 5400)
    XCTAssertEqual(t.estimate, 7200)
    XCTAssertTrue(t.canStop)
    XCTAssertEqual(t.stillOnItAt, tap.addingTimeInterval(6 * 3600))
    XCTAssertEqual(t.title, "Task t2")
    XCTAssertEqual(shown.runningCount, 1)
    XCTAssertEqual(shown.recent.map(\.taskId), ["t3"])
    let midnight = Calendar.current.startOfDay(for: now)
    XCTAssertEqual(shown.todayStart, max(tap, midnight).addingTimeInterval(-1800))
    XCTAssertEqual(
      TimerIntentsCore.mode(context(shown), now: now), .running, "the Control flips at once")
  }

  func testAQueuedStartTheBlockNoLongerOffersOrAlreadyRunsIsNotShownTwice() {
    let tap = now.addingTimeInterval(-30)
    let b = block(timers: [timer("t1")], recent: [recent("t2")])
    let shown = TimerIntentsCore.withPendingStarts(
      b,
      starts: [
        .init(companyId: "co1", taskId: "t1", pin: "", at: tap),  // applied: running already
        .init(companyId: "co1", taskId: "gone", pin: "", at: tap),  // not offered
        .init(companyId: "co1", taskId: "t2", pin: "", at: now.addingTimeInterval(-8 * 86_400)),
      ], stopping: [], now: now)
    XCTAssertEqual(shown.timers.map(\.taskId), ["t1"])
    XCTAssertEqual(shown.runningCount, 1)
    XCTAssertEqual(shown.recent.map(\.taskId), ["t2"])
  }

  func testAQueuedPinStartUsesThePin() {
    let pin = TimerSurface.Pin(
      companyId: "co1", taskId: "t5", pin: "p1", title: "Standup", quickStart: true,
      validUntil: later, worked: 60)
    let shown = TimerIntentsCore.withPendingStarts(
      block(pins: [pin]), starts: [.init(companyId: "co1", taskId: "t5", pin: "p1", at: now)],
      stopping: [], now: now)
    XCTAssertEqual(shown.timers.map(\.title), ["Standup"])
    XCTAssertEqual(shown.timers.first?.workedSoFar, 60)
  }

  func testAQueuedStopLeavesItsTimerOutSoTheControlIsNotRunning() {
    let since = now.addingTimeInterval(-600)
    let b = block(timers: [timer("t1", since: since)], recent: [recent("t2")])
    let shown = TimerIntentsCore.withPendingStarts(
      b, starts: [], stopping: [WidgetFiles.stopKey("t1", since)], now: now)
    XCTAssertTrue(shown.timers.isEmpty)
    XCTAssertEqual(shown.runningCount, 0)
    XCTAssertEqual(TimerIntentsCore.mode(context(shown), now: now), .resume)
  }

  func testAStartStoppedBeforeTheAppRanIsNotShownRunning() {
    let tap = now.addingTimeInterval(-600)
    let b = block(recent: [recent("t2"), recent("t3")])
    let shown = TimerIntentsCore.withPendingStarts(
      b, starts: [.init(companyId: "co1", taskId: "t2", pin: "", at: tap)],
      stopping: [WidgetFiles.stopKey("t2", tap)], now: now)
    XCTAssertTrue(shown.timers.isEmpty)
    XCTAssertEqual(shown.runningCount, 0)
    XCTAssertEqual(TimerIntentsCore.mode(context(shown), now: now), .resume)
  }

  func testAQueuedStartShowsNoLongerThanTheAppKeepsIt() {
    let b = block(recent: [recent("t2")])
    func shown(_ age: TimeInterval) -> [String] {
      TimerIntentsCore.withPendingStarts(
        b, starts: [.init(companyId: "co1", taskId: "t2", pin: "", at: now.addingTimeInterval(-age))],
        stopping: [], now: now
      ).timers.map(\.taskId)
    }
    // kWidgetCommandMaxAge for a source of siri / control (home_widget_commands.dart).
    XCTAssertEqual(TimerIntentsCore.maxPendingAge, 7 * 24 * 3600)
    XCTAssertEqual(shown(13 * 3600), ["t2"], "past the 12 hours of a plain quick start")
    XCTAssertEqual(shown(7 * 24 * 3600 - 60), ["t2"])
    XCTAssertEqual(shown(7 * 24 * 3600 + 60), [])
  }

  // MARK: What Siri says

  let en = Locale(identifier: "en_US")
  let utc = TimeZone(identifier: "UTC")!

  func testSiriNamesTheTaskOnlyWithShowNames() {
    let quick = TimerIntentsCore.Start.quick(
      companyId: "co1", taskId: "t2", pin: "", title: "Homepage redesign", resumed: true)
    XCTAssertEqual(
      TimerIntentsCore.reply(to: quick, context(block())), "Resumed Homepage redesign")
    XCTAssertEqual(
      TimerIntentsCore.reply(to: quick, context(block(lockScreenNames: false))),
      "Started your timer")
    XCTAssertEqual(
      TimerIntentsCore.reply(to: quick, context(block(names: false))), "Started your timer",
      "App Lock")
    let pin = TimerIntentsCore.Start.quick(
      companyId: "co1", taskId: "t5", pin: "p1", title: "Morning standup", resumed: false)
    XCTAssertEqual(TimerIntentsCore.reply(to: pin, context(block())), "Started Morning standup")
  }

  func testAlreadyRunningIsSaidSoNeverStarted() {
    XCTAssertEqual(
      TimerIntentsCore.reply(to: .running(title: "Homepage redesign"), context(block())),
      "Homepage redesign is already running")
    XCTAssertEqual(
      TimerIntentsCore.reply(
        to: .running(title: "Homepage redesign"), context(block(lockScreenNames: false))),
      "Your timer is already running")
    XCTAssertEqual(
      TimerIntentsCore.reply(to: .running(title: ""), context(block())),
      "Your timer is already running")
  }

  func testSiriSaysWhyItContinuesInTheApp() {
    let from = Date(timeIntervalSince1970: 1_791_973_800)  // 10:30 AM UTC
    let booked = TimerIntentsCore.Start.booked(
      companyId: "co1", taskId: "t2", pin: "", title: "Homepage redesign", from: from)
    let time = TimerIntentsCore.time(from, locale: en, timeZone: utc)
    XCTAssertTrue(time.hasPrefix("10:30"), time)
    XCTAssertEqual(
      TimerIntentsCore.reply(to: booked, context(block()), locale: en, timeZone: utc),
      "Homepage redesign is booked from \(time). Choose how to start it in the app.")
    XCTAssertEqual(
      TimerIntentsCore.reply(to: booked, context(block(lockScreenNames: false))),
      "Your timer's task is booked. Choose how to start it in the app.")
    let cannot = TimerIntentsCore.Start.cannot(
      companyId: "co1", taskId: "t2", pin: "", title: "Homepage redesign")
    XCTAssertEqual(
      TimerIntentsCore.reply(to: cannot, context(block())),
      "Homepage redesign can't be started from Siri. Open it in the app to see why.")
    XCTAssertEqual(
      TimerIntentsCore.reply(to: cannot, context(block(names: false))),
      "That timer can't be started from Siri. Open it in the app to see why.")
  }

  func testSiriSpeaksTheAppsLanguage() {
    let quick = TimerIntentsCore.Start.quick(
      companyId: "co1", taskId: "t2", pin: "", title: "Logo", resumed: true)
    XCTAssertEqual(
      TimerIntentsCore.reply(
        to: quick, context(block(), strings: ["siri_resumed": ":task fortgesetzt"])),
      "Logo fortgesetzt")
    // A blank translation is no translation.
    XCTAssertEqual(
      TimerIntentsCore.reply(to: quick, context(block(), strings: ["siri_resumed": " "])),
      "Resumed Logo")
  }

  func testStopReplies() {
    let at = Date(timeIntervalSince1970: 1_791_971_160)  // 9:46 AM UTC
    let time = TimerIntentsCore.time(at, locale: en, timeZone: utc)
    let ref = TimerIntentsCore.TimerRef(companyId: "c", taskId: "t", runningSince: 1)
    let one = TimerIntentsCore.Stop.stop(timers: [ref], title: "Homepage redesign", left: 0)
    func reply(_ stop: TimerIntentsCore.Stop, _ b: TimerSurface? = nil, queued: Bool = true)
      -> String
    {
      TimerIntentsCore.stopReply(
        stop, context(b ?? block()), at: at, queued: queued, locale: en, timeZone: utc)
    }
    // Stop runs on a locked phone: a name only with the Live Activity on.
    XCTAssertEqual(reply(one, block(enabled: true)), "Stopped Homepage redesign at \(time)")
    XCTAssertEqual(
      reply(one, block(lockScreenNames: false, enabled: true)), "Stopped your timer at \(time)")
    // Filled for Siri alone, the Show names row is hidden: never a name.
    XCTAssertEqual(reply(one), "Stopped your timer at \(time)")
    XCTAssertEqual(
      reply(.stop(timers: [ref, ref], title: "", left: 0)), "Stopped 2 timers at \(time)")
    XCTAssertEqual(
      reply(.stop(timers: [ref, ref, ref], title: "", left: 2)),
      "Stopped 3 timers at \(time). 2 more still running. Open Invoice Ninja to stop them.")
    XCTAssertEqual(reply(.nothing), "No timer is running")
    XCTAssertEqual(reply(.inForm), "Your timer is open in Invoice Ninja. Stop it there.")
    XCTAssertEqual(
      reply(.notAllowed), "That timer can't be stopped from Siri. Open Invoice Ninja to see why.")
    XCTAssertEqual(
      reply(one, queued: false), "That didn't work. Open Invoice Ninja to try again.",
      "a command that wasn't written stopped nothing")
  }

  // MARK: The files

  func testQueuedStartsAndStopAllsAreReadBack() throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("native-tests-\(UUID().uuidString)/commands", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent()) }
    try WidgetFiles.queueCommand(
      TimerIntentsCore.quickStartCommand(
        userId: "u1", companyId: "co1", taskId: "t2", pin: "p1", at: now, source: .control),
      in: dir)
    // The watch's starts are the watch's to show: neither its plain start
    // nor its booked answer.
    try WidgetFiles.queueCommand(
      [
        "id": "w2", "kind": "quickStart", "companyId": "co1", "taskId": "t4", "source": "watch",
        "at": 6,
      ], in: dir)
    try WidgetFiles.queueCommand(
      [
        "id": "w", "kind": "quickStart", "companyId": "co1", "taskId": "t3", "answer": "now",
        "at": 5,
      ], in: dir)
    try WidgetFiles.queueCommand(
      TimerIntentsCore.stopAllCommand(
        userId: "u1",
        timers: [
          .init(companyId: "co1", taskId: "t1", runningSince: 1_000),
          .init(companyId: "co2", taskId: "t9", runningSince: 2_000),
        ], at: now, source: .siri), in: dir)
    // Another user's file is never theirs to show.
    try WidgetFiles.queueCommand(
      TimerIntentsCore.quickStartCommand(
        userId: "u2", companyId: "co1", taskId: "t7", pin: "", at: now, source: .siri), in: dir)
    XCTAssertEqual(
      WidgetFiles.pendingStarts(userId: "u1", in: dir),
      [.init(companyId: "co1", taskId: "t2", pin: "p1", at: now)])
    XCTAssertEqual(WidgetFiles.pendingStarts(userId: "", in: dir), [])
    let stops = WidgetFiles.pendingStops(in: dir)
    XCTAssertEqual(Set(stops.keys), ["t1|1000", "t9|2000"])
  }

  func testTheGoldenBlockCarriesWhatSiriReads() {
    let golden = TimerSurface.parse(snapshot: Fixtures.data("v1_timer.json"))!
    XCTAssertTrue(golden.siri)
    XCTAssertEqual(golden.recent[0].worked, 5400)
    XCTAssertEqual(golden.recent[0].estimate, 7200)
    XCTAssertNotNil(golden.recent[0].siriUntil)
    XCTAssertNotNil(golden.recent[1].bookedFrom)
    XCTAssertNotNil(golden.pins[1].bookedFrom)
    XCTAssertEqual(golden.pins[1].worked, 0)
    // Junk is no booking, and no negative time.
    let junk = TimerSurface.parse([
      "v": 1, "names": true,
      "recent": [
        ["taskId": "t", "booking": "x", "worked": -5, "estimate": 0],  // no company: no start
        ["companyId": "co1", "taskId": "t", "booking": "x", "worked": -5, "estimate": 0],
      ],
      "pins": [["companyId": "", "taskId": "t", "pin": "p"]],
    ])!
    XCTAssertEqual(junk.recent.count, 1)
    XCTAssertTrue(junk.pins.isEmpty)
    XCTAssertNil(junk.recent[0].bookedFrom)
    XCTAssertEqual(junk.recent[0].worked, 0)
    XCTAssertNil(junk.recent[0].estimate)
  }
}
