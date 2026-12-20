import Foundation

// The Apple Watch app's core (docs/watch-apps.md § Apple Watch app): Foundation
// only, so `swift test --package-path ios/WatchCore` runs it on any Mac and the
// watch app, its complications and its test bundle compile the same files.
// Nothing here may throw or crash on what the phone sends.

/// One running session, as every command about it carries it back: the
/// `runningSince` exactly as the projection (or a result) gave it.
struct TimerRef: Codable, Hashable {
  var companyId: String
  var taskId: String
  /// Epoch ms.
  var runningSince: Int64

  /// The phone compares a session to the whole second (docs/watch-apps.md §
  /// Every watch command is a queued command), so the watch does too.
  func same(_ other: TimerRef) -> Bool {
    taskId == other.taskId && companyId == other.companyId
      && abs(runningSince - other.runningSince) < 1000
  }
}

/// The projection the phone sends (`buildWatchState`, relayed verbatim as the
/// application context's `watchState`). Lenient: every field optional,
/// nothing force-unwrapped, every number checked; names are blanked here when
/// `names` is false, so no view can show one under App Lock.
struct WatchProjection: Equatable {
  /// `kWatchContractVersion`.
  static let version = 1
  /// `kWatchStateMaxBytes`: the relay never sends a larger one.
  static let maxBytes = 48 * 1024

  struct Company: Codable, Equatable {
    var id: String
    var name: String
  }

  struct Timer: Equatable {
    var companyId: String
    var taskId: String
    var title: String
    var client: String
    var project: String
    var runningSince: Int64
    /// Seconds worked on the task before this session.
    var workedSoFar: Int
    /// Seconds; nil for none.
    var estimate: Int?
    var canStop: Bool
    var inForm: Bool
    var stillOnItAt: Int64?

    var ref: TimerRef { TimerRef(companyId: companyId, taskId: taskId, runningSince: runningSince) }
  }

  struct Booking: Codable, Equatable {
    var start: Int64
    var end: Int64
  }

  /// A booked start worked out in advance (D4): `booking` (the booked entry
  /// keeps its start, `startAt`) or `now` (it runs from the tap).
  struct Answer: Codable, Equatable {
    var answer: String
    var startAt: Int64?
    var wristUntil: Int64
  }

  struct Recent: Equatable {
    var companyId: String
    var taskId: String
    var title: String
    var client: String
    var project: String
    var quickStart: Bool
    /// A plain one-tap start is valid for a tap before this (D15).
    var wristUntil: Int64?
    var lastWorked: Int64?
    var booking: Booking?
    var answers: [Answer]
  }

  /// A pinned timer (docs/pinned-timers.md): the active company's, in the
  /// user's order, known by its title (the pin's label, else the task's).
  /// Started with a plain `quickStart` naming [pin], tapped before
  /// [wristUntil]; without one (running, booked, invoiced) only the iPhone
  /// can start it. None under App Lock.
  struct Pin: Equatable {
    var companyId: String
    var taskId: String
    var pin: String
    var title: String
    var wristUntil: Int64?

    /// The pin as a start row's entry: no client, no booking, no answers.
    var asRecent: Recent {
      Recent(
        companyId: companyId, taskId: taskId, title: title, client: "", project: "",
        quickStart: false, wristUntil: wristUntil, lastWorked: nil, booking: nil, answers: [])
    }
  }

  /// The phone's verdict on one of this watch's commands.
  struct Result: Equatable {
    var id: String
    var kind: String
    /// `applied`, `refused`, `waiting`, `skipped`.
    var outcome: String
    var reason: String?
    var at: Int64
    var companyId: String
    var taskId: String
    var from: Int64?
    var to: Int64?
    var runningSince: Int64?
    var saved: Bool
    var handledAt: Int64?
  }

  var v: Int
  var writtenAt: Int64
  var signedIn: Bool
  var userId: String
  var activeCompanyId: String
  var rtl: Bool
  /// The app names tasks (false under App Lock).
  var names: Bool
  /// Complications, the Smart Stack and the watch's notifications name tasks.
  var faceNames: Bool
  var companies: [Company]
  var strings: [String: String]
  /// `timer.enabled`: the iPhone shows the Live Activity.
  var liveActivity: Bool
  var stillOnItAfter: Int?
  /// The local day `todayDone` is for (`yyyy-MM-dd`).
  var day: String
  var todayDone: Int
  var timers: [Timer]
  var recent: [Recent]
  var pins: [Pin] = []
  var results: [Result]

  /// A newer contract: the watch asks for the phone app to be updated and
  /// sends nothing.
  var tooNew: Bool { v > Self.version }

  func companyName(_ id: String) -> String {
    companies.first { $0.id == id }?.name ?? ""
  }

  func result(_ id: String) -> Result? { results.first { $0.id == id } }

  /// Nil for anything that isn't a projection at all (not JSON, no `v`).
  static func decode(_ data: Data) -> WatchProjection? {
    guard data.count <= maxBytes, !data.isEmpty,
      let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    else { return nil }
    return decode(json)
  }

  static func decode(_ j: [String: Any]) -> WatchProjection? {
    guard let v = int(j["v"]), v > 0 else { return nil }
    let signedIn = j["signedIn"] as? Bool ?? false
    var p = WatchProjection(
      v: v, writtenAt: ms(j["writtenAt"]) ?? 0, signedIn: signedIn,
      userId: string(j["userId"]), activeCompanyId: "", rtl: false, names: false,
      faceNames: false, companies: [], strings: [:], liveActivity: false, stillOnItAfter: nil,
      day: "", todayDone: 0, timers: [], recent: [], results: [])
    guard v <= version, signedIn, !p.userId.isEmpty else {
      // A newer contract, or signed out (a projection with no user is one):
      // nothing else is read.
      if v <= version {
        p.signedIn = false
        p.userId = ""
      }
      return p
    }
    let names = j["names"] as? Bool ?? false
    p.activeCompanyId = string(j["activeCompanyId"])
    p.rtl = j["rtl"] as? Bool ?? false
    p.names = names
    p.faceNames = names && (j["faceNames"] as? Bool ?? false)
    p.companies = objects(j["companies"]).compactMap { c in
      let id = string(c["id"])
      return id.isEmpty ? nil : Company(id: id, name: string(c["name"]))
    }
    if let s = j["strings"] as? [String: Any] {
      for (k, value) in s { if let value = value as? String { p.strings[k] = value } }
    }
    let t = j["timer"] as? [String: Any] ?? [:]
    p.liveActivity = t["enabled"] as? Bool ?? false
    p.stillOnItAfter = int(t["stillOnItAfter"]).flatMap { $0 > 0 ? $0 : nil }
    p.day = string(t["day"])
    p.todayDone = max(0, int(t["todayDone"]) ?? 0)
    let named = { (value: Any?) in names ? string(value) : "" }
    p.timers = objects(t["timers"]).compactMap { x in
      guard let since = ms(x["runningSince"]) else { return nil }
      let task = string(x["taskId"])
      guard !task.isEmpty else { return nil }
      return Timer(
        companyId: string(x["companyId"]), taskId: task, title: named(x["title"]),
        client: named(x["client"]), project: named(x["project"]), runningSince: since,
        workedSoFar: max(0, int(x["workedSoFar"]) ?? 0),
        estimate: int(x["estimate"]).flatMap { $0 > 0 ? $0 : nil },
        canStop: x["canStop"] as? Bool ?? false, inForm: x["inForm"] as? Bool ?? false,
        stillOnItAt: ms(x["stillOnItAt"]))
    }
    p.recent = objects(t["recent"]).compactMap { r in
      let task = string(r["taskId"])
      guard !task.isEmpty else { return nil }
      let b = r["booking"] as? [String: Any]
      let booking: Booking? = {
        guard let b, let start = ms(b["start"]), let end = ms(b["end"]) else { return nil }
        return Booking(start: start, end: end)
      }()
      let answers: [Answer] = objects(r["answers"]).compactMap { a in
        let kind = string(a["answer"])
        guard kind == "booking" || kind == "now", let until = ms(a["wristUntil"]) else {
          return nil
        }
        // From the booking needs the booked start it keeps.
        if kind == "booking" && (ms(a["startAt"]) == nil || booking == nil) { return nil }
        return Answer(answer: kind, startAt: ms(a["startAt"]), wristUntil: until)
      }
      return Recent(
        companyId: string(r["companyId"]), taskId: task, title: named(r["title"]),
        client: named(r["client"]), project: named(r["project"]),
        quickStart: r["quickStart"] as? Bool ?? false, wristUntil: ms(r["wristUntil"]),
        lastWorked: ms(r["lastWorked"]), booking: booking, answers: answers)
    }
    // A pin is known by its name: none at all without `names`.
    p.pins = !names ? [] : objects(t["pins"]).compactMap { x in
      let task = string(x["taskId"])
      let pin = string(x["pin"])
      let title = string(x["title"])
      guard !task.isEmpty, !pin.isEmpty, !title.isEmpty else { return nil }
      return Pin(
        companyId: string(x["companyId"]), taskId: task, pin: pin, title: title,
        wristUntil: ms(x["wristUntil"]))
    }
    p.results = objects(j["results"]).compactMap { r in
      let id = string(r["id"])
      let outcome = string(r["outcome"])
      guard !id.isEmpty, !outcome.isEmpty else { return nil }
      return Result(
        id: id, kind: string(r["kind"]), outcome: outcome,
        reason: (r["reason"] as? String).flatMap { $0.isEmpty ? nil : $0 },
        at: ms(r["at"]) ?? 0, companyId: string(r["companyId"]), taskId: string(r["taskId"]),
        from: ms(r["from"]), to: ms(r["to"]), runningSince: ms(r["runningSince"]),
        saved: r["saved"] as? Bool ?? false, handledAt: ms(r["handledAt"]))
    }
    return p
  }

  // MARK: - Lenient readers

  static func objects(_ v: Any?) -> [[String: Any]] {
    (v as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
  }

  static func string(_ v: Any?) -> String { v as? String ?? "" }

  static func int(_ v: Any?) -> Int? {
    guard let n = v as? NSNumber, !isBool(n) else { return nil }
    let d = n.doubleValue
    guard d.isFinite, abs(d) < 1e15 else { return nil }
    return Int(d)
  }

  /// Epoch ms: a finite, positive number in `DateTime`'s range, else nil.
  static func ms(_ v: Any?) -> Int64? {
    guard let n = v as? NSNumber, !isBool(n) else { return nil }
    let d = n.doubleValue
    guard d.isFinite, d > 0, d <= 8.64e15 else { return nil }
    return n.int64Value
  }

  static func isBool(_ n: NSNumber) -> Bool { CFGetTypeID(n) == CFBooleanGetTypeID() }
}

extension Date {
  init(ms: Int64) { self.init(timeIntervalSince1970: TimeInterval(ms) / 1000) }
  var ms: Int64 { Int64((timeIntervalSince1970 * 1000).rounded()) }
}
