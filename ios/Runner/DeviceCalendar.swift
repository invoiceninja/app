#if os(iOS)
  import Flutter
  import UIKit
#else
  import FlutterMacOS
  import AppKit
#endif
import EventKit
import Foundation

/// The Apple half of `invoice_ninja/device_calendar` (`ChannelDeviceCalendar`
/// in Dart), one file for iOS and macOS (the macOS Runner compiles it from
/// here): the user's own calendars and the meetings on them, read through
/// EventKit, for Tasks' "Meetings to log" (docs/device-meetings.md).
///
/// Read only: nothing is ever written to a calendar. Full access is asked
/// only when the user taps Show meetings, after the app's own explanation
/// (`NSCalendarsFullAccessUsageDescription`, with the older
/// `NSCalendarsUsageDescription` for iOS 15 and 16). An event's notes are
/// never read; attendee emails go to Dart only to pick the client, and never
/// leave the device. The pure parts are `DeviceCalendarCore`, tested in
/// native_tests/apple.
enum DeviceCalendar {
  /// Same name as `ChannelDeviceCalendar.kChannel`.
  static let channelName = "invoice_ninja/device_calendar"

  /// Held so the handler outlives `register`.
  private static var channel: FlutterMethodChannel?

  /// Replaced once access is granted: a store made before then can go on
  /// listing no calendars.
  private static var store = EKEventStore()

  /// Reads run off the main thread: a month of events can take a moment.
  private static let queue = DispatchQueue(label: "invoice_ninja.device_calendar")

  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "access":
        result(access().rawValue)
      case "request":
        request(result)
      case "calendars":
        guard access() == .granted else { return result([]) }
        queue.async {
          let list = calendars()
          DispatchQueue.main.async { result(list) }
        }
      case "events":
        guard access() == .granted,
          let req = DeviceCalendarCore.eventsRequest(call.arguments)
        else { return result([]) }
        queue.async {
          let list = events(req)
          DispatchQueue.main.async { result(list) }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }

  private static func access() -> DeviceCalendarCore.Access {
    let status = EKEventStore.authorizationStatus(for: .event)
    if #available(iOS 17.0, macOS 14.0, *) {
      switch status {
      case .fullAccess: return .granted
      case .writeOnly: return .writeOnly
      case .denied: return .denied
      case .restricted: return .restricted
      case .notDetermined: return .notAsked
      @unknown default: return .denied
      }
    }
    switch status {
    case .authorized: return .granted
    case .denied: return .denied
    case .restricted: return .restricted
    case .notDetermined: return .notAsked
    default: return .denied
    }
  }

  private static func request(_ result: @escaping FlutterResult) {
    // Decided before: the system shows nothing, so say where it stands.
    if access() != .notAsked { return result(access().rawValue) }
    let done: (Bool, Error?) -> Void = { granted, _ in
      DispatchQueue.main.async {
        if granted { store = EKEventStore() }
        result(access().rawValue)
      }
    }
    if #available(iOS 17.0, macOS 14.0, *) {
      store.requestFullAccessToEvents(completion: done)
    } else {
      store.requestAccess(to: .event, completion: done)
    }
  }

  private static func calendars() -> [[String: Any]] {
    store.calendars(for: .event).map { c in
      var entry: [String: Any] = [
        "id": c.calendarIdentifier,
        "name": c.title,
        "account": c.source?.title ?? "",
        "type": DeviceCalendarCore.calendarType(type: c.type.rawValue),
        "readOnly": !c.allowsContentModifications,
      ]
      if let color = argb(c.cgColor) { entry["color"] = color }
      return entry
    }
  }

  private static func argb(_ color: CGColor?) -> Int? {
    guard let color,
      let srgb = CGColorSpace(name: CGColorSpace.sRGB),
      let converted = color.converted(to: srgb, intent: .defaultIntent, options: nil),
      let c = converted.components, c.count >= 3
    else { return nil }
    return DeviceCalendarCore.argb(
      red: Double(c[0]), green: Double(c[1]), blue: Double(c[2]),
      alpha: Double(c.count > 3 ? c[3] : 1))
  }

  private static func events(_ req: DeviceCalendarCore.EventsRequest) -> [[String: Any]] {
    let wanted = Set(req.calendarIds)
    let chosen = store.calendars(for: .event).filter { wanted.contains($0.calendarIdentifier) }
    if chosen.isEmpty { return [] }
    let predicate = store.predicateForEvents(withStart: req.from, end: req.to, calendars: chosen)
    return store.events(matching: predicate).compactMap { e in
      // The same on every device, and shared by every occurrence.
      let id = e.calendarItemExternalIdentifier ?? e.eventIdentifier ?? ""
      if id.isEmpty { return nil }
      let me = e.attendees?.first { $0.isCurrentUser }
      return [
        "id": id,
        "calendarId": e.calendar.calendarIdentifier,
        "calendarName": e.calendar.title,
        "title": e.title ?? "",
        "location": e.location ?? "",
        "start": DeviceCalendarCore.millis(e.startDate),
        "end": DeviceCalendarCore.millis(
          e.isAllDay ? DeviceCalendarCore.allDayEnd(e.endDate) : e.endDate),
        "allDay": e.isAllDay,
        "free": e.availability == .free,
        "cancelled": DeviceCalendarCore.isCancelled(status: e.status.rawValue),
        "response": DeviceCalendarCore.response(
          participantStatus: me?.participantStatus.rawValue ?? 0),
        "attendees": (e.attendees ?? [])
          .filter { !$0.isCurrentUser }
          .compactMap { DeviceCalendarCore.email(fromURL: $0.url.absoluteString) },
      ]
    }
  }
}
