import XCTest

@testable import DeviceCalendar

/// The device calendar reader's pure half (docs/device-meetings.md): the
/// channel's arguments, and EventKit's values in the channel's words.
final class DeviceCalendarCoreTests: XCTestCase {
  func testAnEventsRequestNeedsAWindowAndCalendars() {
    let ok = DeviceCalendarCore.eventsRequest([
      "from": 1_773_700_000_000, "to": 1_773_786_400_000, "calendarIds": ["a", "", 7, "b"],
    ])
    XCTAssertEqual(ok?.calendarIds, ["a", "b"])
    XCTAssertEqual(ok?.from, Date(timeIntervalSince1970: 1_773_700_000))
    XCTAssertNil(DeviceCalendarCore.eventsRequest(nil))
    XCTAssertNil(DeviceCalendarCore.eventsRequest(["from": 2, "to": 1, "calendarIds": ["a"]]))
    XCTAssertNil(DeviceCalendarCore.eventsRequest(["from": 1, "to": 2, "calendarIds": []]))
    XCTAssertNil(
      DeviceCalendarCore.eventsRequest(["from": Double.nan, "to": 2, "calendarIds": ["a"]]))
  }

  func testAWindowPastTwoMonthsIsCut() {
    let year: Double = 365 * 86_400_000
    let r = DeviceCalendarCore.eventsRequest(["from": 0.0, "to": year, "calendarIds": ["a"]])!
    XCTAssertEqual(r.to.timeIntervalSince(r.from), DeviceCalendarCore.maxDays * 86_400)
  }

  func testTheAnswerToTheInvitation() {
    XCTAssertEqual(DeviceCalendarCore.response(participantStatus: 2), "accepted")
    XCTAssertEqual(DeviceCalendarCore.response(participantStatus: 3), "declined")
    XCTAssertEqual(DeviceCalendarCore.response(participantStatus: 4), "tentative")
    XCTAssertEqual(DeviceCalendarCore.response(participantStatus: 1), "none")
    XCTAssertEqual(DeviceCalendarCore.response(participantStatus: 99), "none")
  }

  func testCalendarTypes() {
    XCTAssertEqual(DeviceCalendarCore.calendarType(type: 4), "birthday")
    XCTAssertEqual(DeviceCalendarCore.calendarType(type: 3), "subscription")
    XCTAssertEqual(DeviceCalendarCore.calendarType(type: 2), "exchange")
    XCTAssertEqual(DeviceCalendarCore.calendarType(type: 1), "caldav")
    XCTAssertEqual(DeviceCalendarCore.calendarType(type: 0), "local")
    XCTAssertTrue(DeviceCalendarCore.isCancelled(status: 3))
    XCTAssertFalse(DeviceCalendarCore.isCancelled(status: 1))
  }

  func testAnAllDayEventEndsAtTheMidnightAfter() {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "America/New_York")!
    let last = cal.date(
      from: DateComponents(year: 2026, month: 3, day: 17, hour: 23, minute: 59, second: 59))!
    let next = cal.date(from: DateComponents(year: 2026, month: 3, day: 18))!
    XCTAssertEqual(DeviceCalendarCore.allDayEnd(last, calendar: cal), next)
    XCTAssertEqual(DeviceCalendarCore.allDayEnd(next, calendar: cal), next)
  }

  func testAttendeeEmailsFromTheirURLs() {
    XCTAssertEqual(DeviceCalendarCore.email(fromURL: "mailto:Jo%40Acme.com"), "jo@acme.com")
    XCTAssertEqual(DeviceCalendarCore.email(fromURL: "MAILTO:jo@acme.com?subject=x"), "jo@acme.com")
    XCTAssertNil(DeviceCalendarCore.email(fromURL: "urn:uuid:1234"))
    XCTAssertNil(DeviceCalendarCore.email(fromURL: "mailto:"))
    XCTAssertNil(DeviceCalendarCore.email(fromURL: "mailto:@acme.com"))
    XCTAssertNil(DeviceCalendarCore.email(fromURL: "mailto:jo@"))
  }

  func testColoursAsARGB() {
    XCTAssertEqual(
      DeviceCalendarCore.argb(red: 0x2F / 255.0, green: 0x7D / 255.0, blue: 0xC3 / 255.0, alpha: 1),
      0xFF2F_7DC3)
    XCTAssertEqual(DeviceCalendarCore.argb(red: 2, green: -1, blue: 0, alpha: 0), 0x00FF_0000)
  }
}
