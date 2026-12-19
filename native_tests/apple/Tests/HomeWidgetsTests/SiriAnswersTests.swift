import XCTest

@testable import HomeWidgets

/// Siri's answers and Stop My Timer At (docs/timer-everywhere.md § Siri's
/// answers): what is said, and what Shortcuts gets, from the snapshot alone.
final class SiriAnswersTests: XCTestCase {
  let utc = TimeZone(identifier: "UTC")!
  let en = Locale(identifier: "en_US")
  /// 2026-12-19 12:00 UTC.
  let now = Date(timeIntervalSince1970: 1_797_681_600)

  func ms(_ d: Date) -> Int { Int(d.timeIntervalSince1970 * 1000) }

  /// "9:00 AM" as the formatter writes it (a narrow no-break space).
  func t(_ d: Date) -> String { TimerIntentsCore.time(d, locale: en, timeZone: utc) }

  func snapshot(
    appLock: Bool = false, canView: Bool = true, figures: [String: Any]? = nil,
    signedIn: Bool = true, expensesOff: Bool = false
  ) -> WidgetSnapshot {
    var company: [String: Any] = [
      "id": "co1", "name": "Acme", "canViewDashboard": canView, "expensesOff": expensesOff,
    ]
    if let figures { company["figures"] = figures }
    return WidgetSnapshot.parse([
      "v": 1, "signedIn": signedIn, "userId": "u1", "appLock": appLock,
      "activeCompanyId": "co1", "companies": [company],
    ])
  }

  func money(_ text: String, _ value: String?, _ currency: String = "USD") -> [String: Any] {
    var m: [String: Any] = ["text": text, "compact": text]
    if let value { m["value"] = value; m["currency"] = currency }
    return m
  }

  // MARK: Amounts

  func testAnAmountIsADecimalStringWithAThreeLetterCode() {
    let a = WidgetJSON.amount("12400.50", currency: "usd")
    XCTAssertEqual(a?.value, Decimal(string: "12400.50"))
    XCTAssertEqual(a?.currency, "USD")
    XCTAssertEqual(WidgetJSON.amount("-3", currency: "EUR")?.value, -3)
    for bad: Any? in [nil, 12.5, "", "1e5", "1,000", "12.", ".5", "--1", "１２", "1000000000000000"] {
      XCTAssertNil(WidgetJSON.amount(bad, currency: "USD"), "\(String(describing: bad))")
    }
    XCTAssertNil(WidgetJSON.amount("12", currency: "US"))
    XCTAssertNil(WidgetJSON.amount("12", currency: nil))
    let parsed = snapshot(figures: ["outstanding": ["amount": money("$5.00", "5"), "unpaidCount": 1]])
    XCTAssertEqual(parsed.companies[0].figures?.outstanding?.amount.value, 5)
    XCTAssertEqual(parsed.companies[0].figures?.outstanding?.amount.currency, "USD")
  }

  // MARK: Outstanding

  func testOutstandingSaysTheAmountThePastDueShareAndWhenItWasFetched() {
    let s = snapshot(figures: [
      "fetchedAt": ms(now.addingTimeInterval(-3 * 3600)),
      "outstanding": [
        "amount": money("$12,400.00", "12400"), "unpaidCount": 7,
        "pastDueAmount": money("$3,100.00", "3100"),
      ],
    ])
    let a = SiriAnswers.outstanding(s, now: now, locale: en, timeZone: utc)
    XCTAssertEqual(a.text, "You're owed $12,400.00. $3,100.00 of it is past due. As of \(t(now.addingTimeInterval(-3 * 3600))).")
    XCTAssertEqual(a.amount, SiriAnswers.Amount(value: 12400, currency: "USD"))
  }

  func testOutstandingIsAsOfItsOwnFetchAndThePastDueListsOnlyWhenSaid() {
    let outAt = now.addingTimeInterval(-3600)
    let listAt = now.addingTimeInterval(-2 * 3600)
    // An older This Month (the figures' oldest stamp) never dates it.
    var figures: [String: Any] = [
      "fetchedAt": ms(now.addingTimeInterval(-5 * 3600)),
      "outstanding": [
        "amount": money("$80.00", "80"), "unpaidCount": 1, "fetchedAt": ms(outAt),
        "pastDueFetchedAt": ms(listAt),
      ],
    ]
    XCTAssertEqual(
      SiriAnswers.outstanding(snapshot(figures: figures), now: now, locale: en, timeZone: utc).text,
      "You're owed $80.00. As of \(t(outAt)).")
    figures["outstanding"] = [
      "amount": money("$80.00", "80"), "unpaidCount": 1, "fetchedAt": ms(outAt),
      "pastDueFetchedAt": ms(listAt), "pastDueAmount": money("$30.00", "30"), "pastDueShare": 0.38,
    ]
    XCTAssertEqual(
      SiriAnswers.outstanding(snapshot(figures: figures), now: now, locale: en, timeZone: utc).text,
      "You're owed $80.00. $30.00 of it is past due. As of \(t(listAt)).")
  }

  func testAPastDueSumInAnotherCurrencyIsNotSaidAsAShareOfOutstanding() {
    let s = snapshot(figures: [
      "outstanding": [
        "amount": money("€12,400.00", "12400", "EUR"), "unpaidCount": 7,
        "pastDueAmount": money("$3,100.00", "3100", "USD"),
      ]
    ])
    XCTAssertEqual(
      SiriAnswers.outstanding(s, now: now, locale: en, timeZone: utc).text,
      "You're owed €12,400.00.")
  }

  func testOutstandingOnAnotherDayGivesTheDateAndNoPastDueWithoutProof() {
    let s = snapshot(figures: [
      "fetchedAt": ms(now.addingTimeInterval(-2 * 86400)),
      "outstanding": ["amount": money("$80.00", "80"), "unpaidCount": 1],
    ])
    XCTAssertEqual(
      SiriAnswers.outstanding(s, now: now, locale: en, timeZone: utc).text,
      "You're owed $80.00. As of Dec 17.")
  }

  func testNothingOutstanding() {
    let s = snapshot(figures: ["outstanding": ["amount": money("$0.00", "0"), "unpaidCount": 0]])
    let a = SiriAnswers.outstanding(s, now: now, locale: en, timeZone: utc)
    XCTAssertEqual(a.text, "Nothing is outstanding.")
    XCTAssertEqual(a.amount?.value, 0)
  }

  func testNoFigureIsSaidUnderAppLockWithoutPermissionOrBeforeLoading() {
    let figures: [String: Any] = ["outstanding": ["amount": money("$1.00", "1"), "unpaidCount": 1]]
    let locked = SiriAnswers.outstanding(snapshot(appLock: true, figures: figures), now: now)
    XCTAssertEqual(locked.text, "App Lock is on. Open Invoice Ninja to see your figures.")
    XCTAssertNil(locked.amount)
    XCTAssertEqual(
      SiriAnswers.outstanding(snapshot(canView: false, figures: figures), now: now).text,
      "Your role can't view dashboard figures")
    XCTAssertEqual(
      SiriAnswers.outstanding(snapshot(), now: now).text,
      "Your figures aren't loaded yet. Open the Invoice Ninja dashboard, then try again.")
    XCTAssertEqual(
      SiriAnswers.outstanding(snapshot(figures: figures, signedIn: false), now: now).text,
      "Open Invoice Ninja, then try again.")
    XCTAssertEqual(SiriAnswers.outstanding(nil, now: now).text, "Open Invoice Ninja, then try again.")
  }

  func testAnAnswerIsInTheAppsLanguage() {
    var s = snapshot(figures: ["outstanding": ["amount": money("12 400,00 €", "12400", "EUR"), "unpaidCount": 2]])
    s.strings = ["siri_owed": "Man schuldet Ihnen :amount."]
    XCTAssertEqual(SiriAnswers.outstanding(s, now: now).text, "Man schuldet Ihnen 12 400,00 €.")
  }

  // MARK: Spent this month

  func testSpentThisMonthAndLastMonthOnceTheMonthHasTurned() {
    let period: (String, String) -> [String: Any] = { endsOn, name in
      [
        "label": "This Month", "name": name, "endsOn": endsOn,
        "fetchedAt": self.ms(self.now.addingTimeInterval(-600)),
        "expenses": self.money("$940.00", "940"),
      ]
    }
    let current = snapshot(figures: ["periods": ["this_month": period("2026-12-31", "December")]])
    let a = SiriAnswers.spentThisMonth(current, now: now, locale: en, timeZone: utc)
    XCTAssertEqual(a.text, "You've spent $940.00 this month. As of \(t(now.addingTimeInterval(-600))).")
    XCTAssertEqual(a.amount, SiriAnswers.Amount(value: 940, currency: "USD"))
    let turned = snapshot(figures: ["periods": ["this_month": period("2026-11-30", "November")]])
    XCTAssertEqual(
      SiriAnswers.spentThisMonth(turned, now: now, locale: en, timeZone: utc).text,
      "You spent $940.00 in November. As of \(t(now.addingTimeInterval(-600))).")
    // The module off is said so; a month the cache doesn't hold, or holds
    // without its totals, is not loaded, never "can't view".
    let off = snapshot(
      figures: [
        "periods": ["this_month": ["label": "This Month", "name": "December", "endsOn": "2026-12-31"]]
      ], expensesOff: true)
    XCTAssertEqual(
      SiriAnswers.spentThisMonth(off, now: now).text, "Expenses are turned off for this company.")
    // Known with nothing cached at all.
    XCTAssertEqual(
      SiriAnswers.spentThisMonth(snapshot(expensesOff: true), now: now).text,
      "Expenses are turned off for this company.")
    XCTAssertEqual(
      SiriAnswers.spentThisMonth(snapshot(), now: now).text,
      "This month's spending isn't loaded yet. Open the dashboard on This Month, then try again.")
    let notLoaded =
      "This month's spending isn't loaded yet. Open the dashboard on This Month, then try again."
    let empty = snapshot(figures: [
      "periods": ["this_month": ["label": "This Month", "name": "December", "endsOn": "2026-12-31"]]
    ])
    XCTAssertEqual(SiriAnswers.spentThisMonth(empty, now: now).text, notLoaded)
    let other = snapshot(figures: [
      "outstanding": ["amount": money("$1.00", "1"), "unpaidCount": 1]
    ])
    XCTAssertEqual(SiriAnswers.spentThisMonth(other, now: now).text, notLoaded)
  }

  // MARK: Today

  func block(
    timers: [TimerSurface.Timer] = [], done: Int = 5400, day: String = "2026-12-19",
    names: Bool = true, running: Int? = nil, appLock: Bool = false,
    stopped: [(since: Date, until: Date)] = []
  ) -> TimerIntentsCore.Context {
    TimerIntentsCore.Context(
      signedIn: true, tooNew: false, userId: "u1",
      block: TimerSurface(
        v: 1, tooNew: false, enabled: false, watch: false, siri: true, names: names,
        lockScreenNames: names, animate: true, stillOnItAfter: nil, day: day, todayDone: done,
        todayStart: nil, lastStartDay: "", timers: timers,
        runningCount: running ?? timers.count, recent: []),
      strings: [:], appLock: appLock, stopped: stopped)
  }

  func timer(_ since: Date) -> TimerSurface.Timer {
    TimerSurface.Timer(
      companyId: "co1", taskId: "t1", title: "Homepage", client: "", project: "",
      runningSince: since, workedSoFar: 0, estimate: nil, canStop: true, inForm: false,
      stillOnItAt: nil)
  }

  func testTodayAddsTheRunningTimersShareOfTheDay() {
    // Started at 23:00 yesterday: only today's 12 hours count.
    let running = block(timers: [timer(now.addingTimeInterval(-13 * 3600))])
    let a = SiriAnswers.today(running, now: now, locale: en, timeZone: utc)
    XCTAssertEqual(a.seconds, 5400 + 12 * 3600)
    XCTAssertEqual(a.text, "You've tracked 13 hours, 30 minutes today. Homepage is running.")
    XCTAssertEqual(
      SiriAnswers.today(block(timers: [timer(now)], names: false), now: now, locale: en, timeZone: utc)
        .text,
      "You've tracked 1 hour, 30 minutes today. Your timer is running.")
  }

  func testTodayCountsAStopNotAppliedYetAndSaysWhatItLeavesOut() {
    // Stopped from Siri at 11:00, started at 10:00: the hour still counts.
    let c = block(stopped: [(now.addingTimeInterval(-7200), now.addingTimeInterval(-3600))])
    XCTAssertEqual(SiriAnswers.today(c, now: now, locale: en, timeZone: utc).seconds, 5400 + 3600)
    // Four running, three listed: the total leaves one out, and Shortcuts
    // gets no number rather than a short one.
    let many = block(timers: [timer(now)], running: 4)
    let a = SiriAnswers.today(many, now: now, locale: en, timeZone: utc)
    XCTAssertNil(a.seconds)
    XCTAssertEqual(
      a.text,
      "You've tracked 1 hour, 30 minutes today. 4 timers are running. "
        + "That leaves out 3 of them. Open Invoice Ninja for the full total.")
  }

  func testTodayIsNotSaidUnderAppLock() {
    let a = SiriAnswers.today(block(appLock: true), now: now, locale: en, timeZone: utc)
    XCTAssertEqual(a.text, "App Lock is on. Open Invoice Ninja to see your time.")
    XCTAssertNil(a.seconds)
  }

  func testAStopNotAppliedYetIsSpannedToItsStopTime() {
    let t = timer(now.addingTimeInterval(-7200))
    let raw = TimerSurface(
      v: 1, tooNew: false, enabled: false, watch: false, siri: true, names: true,
      lockScreenNames: true, animate: true, stillOnItAfter: nil, day: "2026-12-19", todayDone: 0,
      todayStart: nil, lastStartDay: "", timers: [t], runningCount: 1, recent: [])
    let key = WidgetFiles.stopKey(t.taskId, t.runningSince)
    let spans = TimerIntentsCore.stoppedSpans(raw, stops: [key: Int64(ms(now) - 60_000)])
    XCTAssertEqual(spans.count, 1)
    XCTAssertEqual(spans[0].since, t.runningSince)
    XCTAssertEqual(spans[0].until, now.addingTimeInterval(-60))
    XCTAssertTrue(TimerIntentsCore.stoppedSpans(raw, stops: [:]).isEmpty)
    // A Siri start stopped before the app ran: only in the queued files.
    let tap = now.addingTimeInterval(-1800)
    let start = WidgetFiles.PendingStart(companyId: "co1", taskId: "t9", pin: "", at: tap)
    let queued = TimerIntentsCore.stoppedSpans(
      nil, stops: [WidgetFiles.stopKey("t9", tap): Int64(ms(now) - 600_000)], starts: [start])
    XCTAssertEqual(queued.count, 1)
    XCTAssertEqual(queued[0].since, tap)
    XCTAssertEqual(queued[0].until, now.addingTimeInterval(-600))
    XCTAssertEqual(
      SiriAnswers.today(block(done: 0, stopped: queued), now: now, locale: en, timeZone: utc)
        .seconds, 1200)
  }

  func testADaysWorthOfDoneTimeIsBoundedOnRead() {
    let s = WidgetSnapshot.parse([
      "v": 1, "signedIn": true,
      "companies": [["id": "c", "today": ["date": "2026-12-19", "doneSeconds": Int64.min]]],
    ])
    XCTAssertEqual(s.companies[0].today?.doneSeconds, 0)
    let block = TimerSurface.parse(["v": 1, "todayDone": Int64.max])
    XCTAssertEqual(block?.todayDone, 604_800)
  }

  func testTodayFromYesterdaysBlockCountsNoneOfItsFinishedTime() {
    let a = SiriAnswers.today(block(day: "2026-12-18"), now: now, locale: en, timeZone: utc)
    XCTAssertEqual(a.seconds, 0)
    XCTAssertEqual(a.text, "You haven't tracked any time today.")
    XCTAssertEqual(
      SiriAnswers.today(block(done: 42), now: now, locale: en, timeZone: utc).text,
      "You've tracked 42 seconds today.")
    let none = TimerIntentsCore.Context(
      signedIn: false, tooNew: false, userId: "", block: nil, strings: [:])
    XCTAssertNil(SiriAnswers.today(none, now: now).seconds)
  }

  // MARK: Stop My Timer At

  func testStopAtStopsOnlyTimersRunningBeforeTheTime() {
    let early = timer(now.addingTimeInterval(-3 * 3600))
    var late = timer(now.addingTimeInterval(-600))
    late.taskId = "t2"
    let c = block(timers: [early, late])
    let at = now.addingTimeInterval(-3600)
    let stop = TimerIntentsCore.stop(c, at: at, now: now)
    guard case .stop(let timers, let title, let left, let later, let when) = stop
    else { return XCTFail("no stop") }
    XCTAssertEqual(timers.map(\.taskId), ["t1"])
    XCTAssertEqual(title, "")
    XCTAssertEqual(left, 0)
    XCTAssertEqual(later, 1)
    XCTAssertEqual(when, at)
    XCTAssertEqual(
      TimerIntentsCore.stopAtReply(stop, c, now: now, locale: en, timeZone: utc),
      "Stopped your timer at \(t(at)). 1 more started after that time and kept running")
    XCTAssertEqual(
      TimerIntentsCore.stop(c, at: now.addingTimeInterval(-7 * 3600), now: now),
      .startedLater(at: now.addingTimeInterval(-7 * 3600)))
    XCTAssertEqual(
      TimerIntentsCore.stopAtReply(
        .startedLater(at: now.addingTimeInterval(-7 * 3600)), c, now: now, locale: en,
        timeZone: utc),
      "Your timer started after \(t(now.addingTimeInterval(-7 * 3600))).")
    // A time ahead is now.
    guard case .stop(_, _, _, _, let clamped) = TimerIntentsCore.stop(c, at: now.addingTimeInterval(60), now: now)
    else { return XCTFail("no stop") }
    XCTAssertEqual(clamped, now)
    XCTAssertEqual(TimerIntentsCore.stop(block(), at: now, now: now), .other(.nothing))
  }

  func testStopAtCarriesTheChosenEndNoLaterThanTheTap() {
    let ref = TimerIntentsCore.TimerRef(companyId: "co1", taskId: "t1", runningSince: 1)
    let c = TimerIntentsCore.stopAllCommand(
      userId: "u1", timers: [ref], at: now, source: .siri, stopAt: now.addingTimeInterval(-60), id: "x")
    XCTAssertEqual(c["stopAt"] as? Int, ms(now) - 60_000)
    let ahead = TimerIntentsCore.stopAllCommand(
      userId: "u1", timers: [ref], at: now, source: .siri, stopAt: now.addingTimeInterval(60), id: "x")
    XCTAssertEqual(ahead["stopAt"] as? Int, ms(now))
    XCTAssertNil(
      TimerIntentsCore.stopAllCommand(userId: "u1", timers: [ref], at: now, source: .siri, id: "x")[
        "stopAt"])
  }

  func testAPickedTimeIsItsHourAndMinuteTodayOrYesterday() {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = utc
    // 18:00 asked at 12:00: yesterday's 18:00, said as yesterday.
    let tonight = now.addingTimeInterval(6 * 3600)
    let yesterday = now.addingTimeInterval(-18 * 3600)
    XCTAssertEqual(TimerIntentsCore.pastMoment(tonight, now: now, calendar: cal), yesterday)
    // A time carrying another date (a week ago, 11:30) is today's 11:30.
    let stale = now.addingTimeInterval(-7 * 86400 - 1800)
    XCTAssertEqual(
      TimerIntentsCore.pastMoment(stale, now: now, calendar: cal), now.addingTimeInterval(-1800))
    let ref = TimerIntentsCore.TimerRef(companyId: "co1", taskId: "t1", runningSince: 1)
    XCTAssertEqual(
      TimerIntentsCore.stopAtReply(
        .stop(timers: [ref], title: "", left: 0, later: 0, at: yesterday), block(), now: now,
        locale: en, timeZone: utc),
      "Stopped your timer yesterday at \(t(yesterday))")
    XCTAssertEqual(
      TimerIntentsCore.stopAtReply(.startedLater(at: yesterday), block(), now: now, locale: en, timeZone: utc),
      "Your timer started after \(t(yesterday)) yesterday.")
  }
}
