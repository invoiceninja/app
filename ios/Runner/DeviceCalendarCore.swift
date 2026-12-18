import Foundation

/// The Foundation-only half of the device calendar reader
/// (`DeviceCalendar.swift`; `ChannelDeviceCalendar` in Dart): reading the
/// channel's arguments and turning EventKit's values into the channel's
/// words. No EventKit here, so `native_tests/apple` runs it on any Mac
/// (docs/device-meetings.md).
enum DeviceCalendarCore {
  /// The longest window one `events` call reads: a month view and its edges.
  static let maxDays: Double = 62

  /// The most calendars one call reads.
  static let maxCalendars = 100

  struct EventsRequest: Equatable {
    var from: Date
    var to: Date
    var calendarIds: [String]
  }

  /// `{from, to (epoch ms), calendarIds}`, or nil for anything unusable. A
  /// window past [maxDays] is cut to it.
  static func eventsRequest(_ arguments: Any?) -> EventsRequest? {
    guard let args = arguments as? [String: Any],
      let fromMs = number(args["from"]), let toMs = number(args["to"]),
      toMs > fromMs,
      let ids = args["calendarIds"] as? [Any]
    else { return nil }
    let calendarIds = ids.compactMap { $0 as? String }.filter { !$0.isEmpty }
    if calendarIds.isEmpty { return nil }
    let from = Date(timeIntervalSince1970: fromMs / 1000)
    let to = min(
      Date(timeIntervalSince1970: toMs / 1000), from.addingTimeInterval(maxDays * 86_400))
    return EventsRequest(
      from: from, to: to, calendarIds: Array(calendarIds.prefix(maxCalendars)))
  }

  private static func number(_ v: Any?) -> Double? {
    guard let n = v as? NSNumber else { return nil }
    let d = n.doubleValue
    return d.isFinite && abs(d) < 8.64e15 ? d : nil
  }

  /// Where access stands, as the channel says it.
  enum Access: String {
    case notAsked, granted, writeOnly, denied, restricted
  }

  /// `EKParticipantStatus` (by raw value) as the channel's answer: 2
  /// accepted, 3 declined, 4 tentative; anything else is no answer.
  static func response(participantStatus raw: Int) -> String {
    switch raw {
    case 2: return "accepted"
    case 3: return "declined"
    case 4: return "tentative"
    default: return "none"
    }
  }

  /// A calendar's type for the classifier in Dart, from `EKCalendarType`
  /// (0 local, 1 CalDAV, which iCloud and Google are too, 2 Exchange,
  /// 3 subscription, 4 birthday).
  static func calendarType(type raw: Int) -> String {
    switch raw {
    case 4: return "birthday"
    case 3: return "subscription"
    case 2: return "exchange"
    case 1: return "caldav"
    default: return "local"
    }
  }

  /// `EKEventStatus.canceled` (raw 3).
  static func isCancelled(status raw: Int) -> Bool { raw == 3 }

  /// An all-day event's end as the midnight after its last day, as Android
  /// sends it: EventKit gives 23:59:59 of the last day.
  static func allDayEnd(_ end: Date, calendar: Calendar = .current) -> Date {
    let midnight = calendar.startOfDay(for: end)
    return midnight == end ? end : calendar.date(byAdding: .day, value: 1, to: midnight) ?? end
  }

  /// The email in an attendee's `mailto:` URL, lowercased, or nil.
  static func email(fromURL url: String) -> String? {
    guard url.lowercased().hasPrefix("mailto:") else { return nil }
    let raw = String(url.dropFirst("mailto:".count))
    let address = (raw.removingPercentEncoding ?? raw)
      .split(separator: "?").first.map(String.init) ?? ""
    let trimmed = address.trimmingCharacters(in: .whitespaces).lowercased()
    guard let at = trimmed.firstIndex(of: "@"), at != trimmed.startIndex,
      trimmed.index(after: at) != trimmed.endIndex
    else { return nil }
    return trimmed
  }

  /// RGBA components (0...1) as one ARGB integer, as Flutter's `Color` takes.
  static func argb(red: Double, green: Double, blue: Double, alpha: Double) -> Int {
    func byte(_ v: Double) -> Int { Int((max(0, min(1, v)) * 255).rounded()) }
    return (byte(alpha) << 24) | (byte(red) << 16) | (byte(green) << 8) | byte(blue)
  }

  /// Epoch milliseconds, as the channel sends instants.
  static func millis(_ date: Date) -> Int64 {
    Int64((date.timeIntervalSince1970 * 1000).rounded())
  }
}
