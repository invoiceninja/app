import XCTest

@testable import HomeWidgets

/// The words and dates every widget shows (WidgetSnapshot.swift § Text,
/// WidgetViews.swift).
final class WidgetTextTests: XCTestCase {
  let s = WidgetSnapshot.parse(Data("{}".utf8))!

  func testFill() {
    XCTAssertEqual(WidgetText.fill(":count of :countdown", ["count": "3", "countdown": "10"]), "3 of 10")
    XCTAssertEqual(WidgetText.fill("no placeholders", ["count": "3"]), "no placeholders")
    XCTAssertEqual(WidgetText.fill(":missing", [:]), ":missing")
    XCTAssertEqual(WidgetText.fill("", ["a": "b"]), "")
    // Same-length names fill the same way every time.
    let tied = (0..<20).map { _ in WidgetText.fill(":ab :ba", ["ab": ":ba", "ba": "x"]) }
    XCTAssertEqual(Set(tied).count, 1, "deterministic")
  }

  func testDay() {
    XCTAssertNotNil(WidgetText.day("2026-10-14"))
    XCTAssertNotNil(WidgetText.day("2026-10-14T09:00:00Z"), "anything after the day is ignored")
    for bad in [nil, "", "2026-10", "garbage!!!", "2026-13-40", "yyyy-MM-dd"] {
      XCTAssertNil(WidgetText.day(bad), bad ?? "nil")
    }
    let noon = WidgetDay.noon("2026-10-14")
    XCTAssertEqual(WidgetText.iso(noon), "2026-10-14")
    XCTAssertEqual(WidgetText.day(WidgetText.iso(noon)).map(WidgetText.iso), "2026-10-14")
  }

  func testDays() {
    let a = WidgetDay.noon("2026-10-14")
    XCTAssertEqual(WidgetText.days(from: a, to: a), 0)
    XCTAssertEqual(WidgetText.days(from: a, to: WidgetDay.noon("2026-10-15")), 1)
    XCTAssertEqual(WidgetText.days(from: WidgetDay.noon("2026-10-15"), to: a), -1)
    // Across a change of clocks it is still whole days.
    XCTAssertEqual(WidgetText.days(from: WidgetDay.noon("2026-03-01"), to: WidgetDay.noon("2026-04-01")), 31)
    XCTAssertEqual(WidgetText.days(from: WidgetDay.noon("2026-10-20"), to: WidgetDay.noon("2026-11-10")), 21)
    // The extremes a stale snapshot could put on either side.
    _ = WidgetText.days(from: .distantPast, to: .distantFuture)
  }

  func testDaysLate() {
    let now = WidgetDay.noon("2026-10-14")
    XCTAssertEqual(WidgetText.daysLate(s, "2026-10-13", now: now), "1 day late")
    XCTAssertEqual(WidgetText.daysLate(s, "2026-10-04", now: now), "10 days late")
    XCTAssertEqual(WidgetText.daysLate(s, "2026-10-14", now: now), "1 day late", "late today is a day late")
    XCTAssertEqual(WidgetText.daysLate(s, "2026-12-01", now: now), "1 day late", "never 0 or less")
    XCTAssertNil(WidgetText.daysLate(s, nil, now: now))
    XCTAssertNil(WidgetText.daysLate(s, "soon", now: now))
    let translated = WidgetSnapshot.parse(
      Fixtures.encode(["strings": ["days_late_count_plural": ":count Tage überfällig"]]))!
    XCTAssertEqual(WidgetText.daysLate(translated, "2026-10-04", now: now), "10 Tage überfällig")
  }

  func testDueIn() {
    let now = WidgetDay.noon("2026-10-14")
    XCTAssertEqual(WidgetText.dueIn(s, "2026-10-14", now: now), "due today")
    XCTAssertEqual(WidgetText.dueIn(s, "2026-10-01", now: now), "due today", "past: today, not negative")
    XCTAssertEqual(WidgetText.dueIn(s, "2026-10-17", now: now), "due in 3 days")
    XCTAssertNil(WidgetText.dueIn(s, "", now: now))
  }

  func testPeriodEnded() {
    let now = WidgetDay.noon("2026-10-14")
    XCTAssertFalse(WidgetText.periodEnded("2026-10-31", now: now))
    XCTAssertFalse(WidgetText.periodEnded("2026-10-14", now: now), "its last day is not over")
    XCTAssertTrue(WidgetText.periodEnded("2026-10-13", now: now))
    XCTAssertFalse(WidgetText.periodEnded("", now: now), "unknown: not ended")
  }

  func testLinks() {
    XCTAssertEqual(
      WidgetLink.url("/invoices?filter=past_due", company: "c1").absoluteString,
      "invoiceninja://app/invoices?filter=past_due&company=c1")
    XCTAssertEqual(WidgetLink.url("/tasks", company: "").absoluteString, "invoiceninja://app/tasks")
    XCTAssertEqual(
      WidgetLink.url("/tasks?evil=1", company: "c").absoluteString, "invoiceninja://app/tasks?company=c",
      "only a filter rides along")
    XCTAssertEqual(
      WidgetLink.url("tasks", company: "c"), WidgetLink.app, "no leading slash: the dashboard")
    XCTAssertEqual(
      WidgetLink.url("/clients", company: "a&company=b").query, "company=a%26company%3Db",
      "a company id can't add a parameter")
    XCTAssertEqual(WidgetLink.taskRoute("t1"), "/tasks/t1")
    XCTAssertEqual(WidgetLink.taskRoute("tmp_abc"), "/tasks", "an unsynced task opens the list")
    XCTAssertEqual(WidgetLink.taskRoute(""), "/tasks")
  }

  func testHideAmounts() {
    XCTAssertTrue(HideAmountsOption.automatic.masks(appLock: true))
    XCTAssertFalse(HideAmountsOption.automatic.masks(appLock: false))
    XCTAssertTrue(HideAmountsOption.on.masks(appLock: false))
    XCTAssertFalse(HideAmountsOption.off.masks(appLock: true))
  }

  func testStateMessages() {
    XCTAssertNotNil(widgetStateMessage(nil, companyId: "", needsFigures: false), "no snapshot yet")
    let tooNew = WidgetSnapshot.parse(Fixtures.data("v99_future.json"))
    XCTAssertEqual(widgetStateMessage(tooNew, companyId: "", needsFigures: false)?.symbol, "arrow.up.circle")
    let out = WidgetSnapshot.parse(Fixtures.data("v1_signed_out.json"))
    XCTAssertEqual(widgetStateMessage(out, companyId: "", needsFigures: false)?.symbol, "person.crop.circle")
    let full = WidgetSnapshot.parse(Fixtures.data("v1_full.json"))!
    XCTAssertNil(widgetStateMessage(full, companyId: "", needsFigures: true))
    XCTAssertEqual(
      widgetStateMessage(full, companyId: "gone", needsFigures: false)?.symbol, "building.2",
      "a company the app no longer lists asks to choose")
    var noDashboard = full
    noDashboard.companies = noDashboard.companies.map { var c = $0; c.canViewDashboard = false; return c }
    XCTAssertEqual(widgetStateMessage(noDashboard, companyId: "", needsFigures: true)?.symbol, "lock")
    XCTAssertNil(
      widgetStateMessage(noDashboard, companyId: "", needsFigures: false), "the Timer widget still works")
  }

  func testNextBoundary() {
    let now = WidgetDay.noon("2026-10-14")
    let full = WidgetSnapshot.parse(Fixtures.data("v1_full.json"))
    let next = nextWidgetBoundary(full, now: now)
    XCTAssertGreaterThan(next, now)
    XCTAssertLessThanOrEqual(next.timeIntervalSince(now), 86_400 + 60, "by the next midnight at the latest")
    XCTAssertGreaterThan(nextWidgetBoundary(nil, now: now), now)
  }
}
