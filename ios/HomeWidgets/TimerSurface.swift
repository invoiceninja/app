import Foundation

/// The snapshot's `timer` block — the Swift twin of
/// `lib/domain/home_widgets/timer_surface.dart` (docs/timer-everywhere.md).
///
/// Lenient like `WidgetSnapshot`: every field optional, nothing
/// force-unwrapped. Pure Foundation, so `tools/widget_snapshot_contract.sh`
/// decodes the golden fixture with it on any Mac.
struct TimerSurface {
  static let version = 1

  struct Timer: Hashable {
    var companyId: String
    var taskId: String
    var title: String
    var client: String
    var project: String
    var runningSince: Date
    /// Seconds worked on the task before this session.
    var workedSoFar: Int
    /// Seconds; nil for none.
    var estimate: Int?
    var canStop: Bool
    var inForm: Bool
    var stillOnItAt: Date?
  }

  struct Recent: Hashable {
    var companyId: String
    var taskId: String
    var title: String
    var client: String
    var project: String
    var quickStart: Bool
    var validUntil: Date?
    /// When a booking it would claim begins ("booked from 10:30 AM"); Siri's
    /// block only.
    var bookedFrom: Date? = nil
    /// Seconds worked so far, and the estimate: Siri's block only, for the
    /// Live Activity a start from Siri shows before the app applies it.
    var worked: Int? = nil
    var estimate: Int? = nil
    /// Until when Siri and the Task Timer Control may start it in place (the
    /// watch's rule, past midnight): Siri's block only.
    var siriUntil: Date? = nil
  }

  /// A pinned timer (docs/pinned-timers.md): a start names it by `pin`, and
  /// the app reads its description and Billable from its own store.
  struct Pin: Hashable {
    var companyId: String
    var taskId: String
    var pin: String
    var title: String
    var quickStart: Bool
    var validUntil: Date?
    var bookedFrom: Date? = nil
    var worked: Int? = nil
    var estimate: Int? = nil
    var siriUntil: Date? = nil
  }

  var v: Int
  var tooNew: Bool
  var enabled: Bool
  /// A watch app is installed (docs/watch-apps.md): the block is filled with
  /// `enabled` false too, and the watch owns "Still on it?" (D11).
  var watch: Bool
  /// Siri, the App Shortcuts and the Task Timer Control want the content
  /// (docs/timer-everywhere.md § Siri and the Task Timer Control): filled
  /// with `enabled` false too.
  var siri: Bool = false
  var names: Bool
  var lockScreenNames: Bool
  var animate: Bool
  /// Seconds; nil for Never.
  var stillOnItAfter: Int?
  var day: String
  var todayDone: Int
  var todayStart: Date?
  var lastStartDay: String
  var timers: [Timer]
  var runningCount: Int
  var recent: [Recent]
  /// The active company's pins, none under App Lock (a pin is known by its
  /// name), so none is read without names either.
  var pins: [Pin] = []

  /// The block of a whole snapshot (`{..., "timer": {...}}`), or nil when it
  /// has none — which the native side reads as "end everything".
  static func parse(snapshot data: Data) -> TimerSurface? {
    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      return nil
    }
    return parse(json["timer"] as? [String: Any])
  }

  static func parse(_ j: [String: Any]?) -> TimerSurface? {
    guard let j else { return nil }
    let v = int(j["v"]) ?? 0
    let names = j["names"] as? Bool ?? false
    let timers: [Timer] = objects(j["timers"]).compactMap { t in
      guard let since = date(t["runningSince"]) else { return nil }
      return Timer(
        companyId: t["companyId"] as? String ?? "",
        taskId: t["taskId"] as? String ?? "",
        title: names ? t["title"] as? String ?? "" : "",
        client: names ? t["client"] as? String ?? "" : "",
        project: names ? t["project"] as? String ?? "" : "",
        runningSince: since,
        workedSoFar: max(0, int(t["workedSoFar"]) ?? 0),
        estimate: int(t["estimate"]).flatMap { $0 > 0 ? $0 : nil },
        canStop: t["canStop"] as? Bool ?? false,
        inForm: t["inForm"] as? Bool ?? false,
        stillOnItAt: date(t["stillOnItAt"]))
    }
    return TimerSurface(
      v: v,
      tooNew: v > version,
      enabled: j["enabled"] as? Bool ?? false,
      watch: j["watch"] as? Bool ?? false,
      siri: j["siri"] as? Bool ?? false,
      names: names,
      // Never true without names (App Lock).
      lockScreenNames: names && (j["lockScreenNames"] as? Bool ?? false),
      animate: j["animate"] as? Bool ?? true,
      stillOnItAfter: int(j["stillOnItAfter"]).flatMap { $0 > 0 ? $0 : nil },
      day: j["day"] as? String ?? "",
      // Bounded: Siri adds the running share to it (`SiriAnswers.today`).
      todayDone: min(604_800, max(0, int(j["todayDone"]) ?? 0)),
      todayStart: date(j["todayStart"]),
      lastStartDay: j["lastStartDay"] as? String ?? "",
      timers: timers,
      runningCount: max(int(j["runningCount"]) ?? timers.count, timers.count),
      // A recent task or pin without its company or task is no start (as
      // Kotlin's TimerBlock reads it).
      recent: objects(j["recent"]).compactMap { r in
        guard let company = r["companyId"] as? String, !company.isEmpty,
          let task = r["taskId"] as? String, !task.isEmpty
        else { return nil }
        return Recent(
          companyId: company,
          taskId: task,
          title: names ? r["title"] as? String ?? "" : "",
          client: names ? r["client"] as? String ?? "" : "",
          project: names ? r["project"] as? String ?? "" : "",
          quickStart: r["quickStart"] as? Bool ?? false,
          validUntil: date(r["validUntil"]),
          bookedFrom: date((r["booking"] as? [String: Any])?["start"]),
          worked: int(r["worked"]).map { max(0, $0) },
          estimate: int(r["estimate"]).flatMap { $0 > 0 ? $0 : nil },
          siriUntil: date(r["siriUntil"]))
      },
      pins: names
        ? objects(j["pins"]).compactMap { p in
          guard let pin = p["pin"] as? String, !pin.isEmpty,
            let company = p["companyId"] as? String, !company.isEmpty,
            let task = p["taskId"] as? String, !task.isEmpty
          else { return nil }
          return Pin(
            companyId: company,
            taskId: task,
            pin: pin,
            title: p["title"] as? String ?? "",
            quickStart: p["quickStart"] as? Bool ?? false,
            validUntil: date(p["validUntil"]),
            bookedFrom: date((p["booking"] as? [String: Any])?["start"]),
            worked: int(p["worked"]).map { max(0, $0) },
            estimate: int(p["estimate"]).flatMap { $0 > 0 ? $0 : nil },
            siriUntil: date(p["siriUntil"]))
        } : [])
  }

  private static func objects(_ v: Any?) -> [[String: Any]] {
    (v as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
  }

  private static func int(_ v: Any?) -> Int? { WidgetJSON.int(v) }

  private static func date(_ v: Any?) -> Date? { WidgetJSON.date(v) }
}

// MARK: - The Live Activity's content

/// What the Live Activity draws: built from the `timer` block by the app's
/// process, and the activity's `ContentState` (`TimerActivityAttributes`).
/// Self-contained — the names, the bases Task and Today tick from, and the
/// words in the app's language — so a push could later carry the same thing
/// (docs/timer-everywhere.md § Push is held).
///
/// Foundation only, so the contract test can build one on a Mac.
struct TimerActivityState: Codable, Hashable {
  enum Sync: String, Codable, Hashable {
    /// Queued here, not yet applied by the app.
    case syncing
    /// Queued here with no network at the tap.
    case offline
    /// The app has applied it.
    case done
  }

  struct Row: Codable, Hashable {
    var companyId: String
    var taskId: String
    /// The task and "client · project": empty under App Lock.
    var title: String
    var subtitle: String
    /// The company's name, only when the timers are in more than one company.
    var company: String
    /// This session's start: the big clock counts from here.
    var since: Date
    /// The task's whole worked time counts up from here.
    var taskStart: Date
    var estimate: Int?
    var canStop: Bool
    var inForm: Bool
    var stillOnItAt: Date?
    /// Set once stopped: the tap, and the second the clock froze on.
    var stoppedAt: Date?
    var frozenAt: Date?
    var sync: Sync?
    /// Stopped somewhere else: noticed when a snapshot dropped it.
    var elsewhere: Bool = false

    var running: Bool { stoppedAt == nil && !elsewhere }

    /// More than a line can show; `fitted` cuts shorter where it must.
    static let longestName = 80

    func cut(to length: Int) -> Row {
      func short(_ s: String) -> String { s.count > length ? String(s.prefix(length - 1)) + "…" : s }
      var row = self
      row.title = short(title)
      row.subtitle = short(subtitle)
      row.company = short(company)
      return row
    }

    /// Milliseconds, as the commands carry it.
    var sinceMs: Int { Int(WidgetJSON.ms(since)) }
  }

  var rows: [Row]
  var runningCount: Int
  /// False under App Lock: no names anywhere.
  var names: Bool
  /// Show names on the Lock Screen (and so the Smart Stack and CarPlay).
  var lockScreenNames: Bool
  var animate: Bool
  var stillOnItAfter: Int?
  /// The local day `todayStart` / `todayValue` are for.
  var day: String
  /// Today counts up from here (exactly one timer running).
  var todayStart: Date?
  /// Today as of `asOf`, when it can't be one countup.
  var todayValue: Int?
  var asOf: Date
  var rtl: Bool
  var labels: [String: String]
  /// A pose this update holds instead of the state's own picture: a start's
  /// opening pose, or a stop's upright wink (or breath out)
  /// (docs/timer-everywhere.md § A move plays inside one update). Optional,
  /// like the three below, so an activity started by an older build still
  /// decodes.
  var beat: NinjaBeat? = nil
  /// This update animates; anything else is a cut.
  var moving: Bool? = nil
  /// The last move played on this activity (whose springs its parts take),
  /// and that move's update: a new `cue` is what sets a move off.
  var move: NinjaMove? = nil
  var cue: Int? = nil

  var running: [Row] { rows.filter(\.running) }

  /// Every row stopped: the stopped summary.
  var isSummary: Bool { !rows.isEmpty && running.isEmpty }

  /// The activity's `staleDate`: the first "Still on it?".
  var staleDate: Date? { running.compactMap(\.stillOnItAt).min() }

  /// The running row the "Still on it?" is about.
  var askingRow: Row? {
    running.filter { $0.stillOnItAt != nil }.min { $0.stillOnItAt! < $1.stillOnItAt! }
  }

  /// The words the Live Activity draws (docs/timer-everywhere.md § the
  /// snapshot's `strings`).
  static let labelKeys = [
    "timer_running", "timer_running_count", "timer_since", "timer_since_yesterday",
    "timer_task_of_estimate", "timer_stopped_at", "timer_tap_to_undo",
    "timer_syncs_when_online", "timer_stopped_elsewhere", "timer_still_on_it",
    "timer_keep_going", "timer_stop_now", "timer_stopped_earlier", "timer_open_task",
    "timer_switch", "timer_started", "timer_undo_stop", "task", "today", "stop", "undo",
    "syncing",
  ]

  static let englishLabels: [String: String] = [
    "timer_running": "Timer running",
    "timer_running_count": ":count timers running",
    "timer_since": "Since :time",
    "timer_since_yesterday": "Since yesterday :time",
    "timer_task_of_estimate": "Task :worked of :estimate est.",
    "timer_stopped_at": "Stopped at :time",
    "timer_tap_to_undo": "Tap to open the task",
    "timer_syncs_when_online": "Syncs when online",
    "timer_stopped_elsewhere": "Stopped on another device",
    "timer_still_on_it": "Still on it?",
    "timer_keep_going": "Keep going",
    "timer_stop_now": "Stop now",
    "timer_stopped_earlier": "Stopped earlier? Pick the time",
    "timer_open_task": "Open task",
    "timer_switch": "Switch…",
    "timer_started": "Timer started",
    "timer_undo_stop": "Undo Stop",
    "task": "Task",
    "today": "Today",
    "stop": "Stop",
    "undo": "Undo",
    "syncing": "Syncing…",
  ]

  /// `key` in the app's language, else English.
  func label(_ key: String) -> String {
    if let s = labels[key], !s.trimmingCharacters(in: .whitespaces).isEmpty { return s }
    return Self.englishLabels[key] ?? key
  }

  /// The state for [block], or nil when nothing runs. [stopping] are the
  /// sessions (`WidgetFiles.stopKey`) with a Stop queued here and not yet
  /// applied: they are left out, since the activity shows them stopped
  /// already.
  static func make(
    block: TimerSurface,
    companyNames: [String: String],
    strings: [String: String],
    rtl: Bool,
    stopping: Set<String>,
    now: Date,
    calendar: Calendar = .current
  ) -> TimerActivityState? {
    let timers = block.timers.filter {
      !stopping.contains(WidgetFiles.stopKey($0.taskId, $0.runningSince))
    }
    guard !timers.isEmpty else { return nil }
    let manyCompanies = Set(timers.map(\.companyId)).count > 1
    let rows = timers.map { t in
      Row(
        companyId: t.companyId, taskId: t.taskId,
        title: block.names ? t.title : "",
        subtitle: block.names ? [t.client, t.project].filter { !$0.isEmpty }.joined(separator: " · ") : "",
        company: manyCompanies ? companyNames[t.companyId] ?? "" : "",
        since: t.runningSince,
        taskStart: t.runningSince.addingTimeInterval(-TimeInterval(t.workedSoFar)),
        estimate: t.estimate, canStop: t.canStop, inForm: t.inForm,
        stillOnItAt: t.stillOnItAt)
    }
    let today = WidgetText.iso(now)
    var todayStart: Date?
    var todayValue: Int?
    if block.day == today {
      // One countup only when exactly one timer runs (the block says so by
      // carrying todayStart); else Today as of this update.
      if let start = block.todayStart, block.runningCount == 1 {
        todayStart = start
      } else {
        let midnight = calendar.startOfDay(for: now)
        todayValue =
          block.todayDone
          + timers.reduce(0) { sum, t in
            sum + max(0, Int(now.timeIntervalSince(max(t.runningSince, midnight))))
          }
      }
    }
    var labels: [String: String] = [:]
    for key in labelKeys {
      if let s = strings[key], !s.isEmpty { labels[key] = s }
    }
    return TimerActivityState(
      rows: Array(rows.prefix(3)).map { $0.cut(to: Row.longestName) },
      runningCount: max(block.runningCount - stopping.count, rows.count),
      names: block.names,
      lockScreenNames: block.lockScreenNames,
      animate: block.animate,
      stillOnItAfter: block.stillOnItAfter,
      day: block.day,
      todayStart: todayStart,
      todayValue: todayValue,
      asOf: now,
      rtl: rtl,
      labels: labels
    ).fitted()
  }

  /// ActivityKit refuses a state over 4 KB, attributes included, and the
  /// activity then never shows: a task's description can be paragraphs. Every
  /// name is drawn on one line (`lineLimit(1)`), so a cut loses nothing, and
  /// this cuts the names shorter until the state fits.
  static let maxBytes = 3_584

  func fitted() -> TimerActivityState {
    var out = self
    var longest = Row.longestName
    while longest > 8, (try? JSONEncoder().encode(out))?.count ?? 0 > Self.maxBytes {
      longest /= 2
      out.rows = out.rows.map { $0.cut(to: longest) }
    }
    return out
  }

  /// The second a stopped clock freezes on: the one the screen will be
  /// showing when the update lands (~0.6 s after it is sent), rounded up —
  /// frozen at the tap it stepped back a second (spike 4b). The command keeps
  /// the true tap time.
  static func frozen(since: Date, tap: Date, landing: TimeInterval = 0.6) -> Date {
    since.addingTimeInterval(max(0, (tap.timeIntervalSince(since) + landing).rounded(.up)))
  }

  /// Rows carried over from [previous] into a state built from a newer
  /// snapshot: a session stopped here stays shown as stopped (its summary,
  /// or the beat before it goes) instead of vanishing, and its line says
  /// whether the app has taken the Stop yet.
  func merging(stoppedFrom previous: TimerActivityState?, queued: Set<String>) -> TimerActivityState {
    guard let previous else { return self }
    var out = self
    let mine = Set(rows.map { WidgetFiles.stopKey($0.taskId, $0.since) })
    for var row in previous.rows where !row.running {
      let key = WidgetFiles.stopKey(row.taskId, row.since)
      guard !mine.contains(key) else { continue }
      if row.sync != nil, !queued.contains(key) { row.sync = .done }
      out.rows.append(row)
    }
    return out.fitted()
  }
}

// MARK: - Commands

/// The commands the Live Activity's buttons queue (docs/timer-everywhere.md §
/// Every timer command is a queued file), in the contract's shape.
enum TimerCommand {
  static func ms(_ date: Date) -> Int { Int(WidgetJSON.ms(date)) }

  static func stop(userId: String, companyId: String, taskId: String, runningSince: Int, at: Date)
    -> [String: Any]
  {
    base("stop", userId: userId, at: at).merging(
      ["companyId": companyId, "taskId": taskId, "runningSince": runningSince]
    ) { $1 }
  }

  static func keepGoing(
    userId: String, companyId: String, taskId: String, runningSince: Int, at: Date
  ) -> [String: Any] {
    base("keepGoing", userId: userId, at: at).merging(
      ["companyId": companyId, "taskId": taskId, "runningSince": runningSince]
    ) { $1 }
  }

  static func undoStop(
    userId: String, companyId: String, taskId: String, runningSince: Int, stoppedAt: Int,
    at: Date
  ) -> [String: Any] {
    base("undoStop", userId: userId, at: at).merging(
      [
        "companyId": companyId, "taskId": taskId, "runningSince": runningSince,
        "stoppedAt": stoppedAt,
      ]
    ) { $1 }
  }

  private static func base(_ kind: String, userId: String, at: Date) -> [String: Any] {
    ["v": 1, "id": UUID().uuidString, "kind": kind, "userId": userId, "at": ms(at)]
  }
}

/// Whether the iPhone leaves its 8-hour "Still on it?" reminder to the watch
/// (one owner per notification, D11; docs/watch-apps.md). Only when the
/// watch app has proven alive lately — it sent a look or a command within
/// [aliveWindow] — so a watch app that installed itself and never ran costs
/// nobody the reminder; and never with "Still on it?" set to Never, since
/// the watch then never asks while the Live Activity still ends at 8 hours.
enum WatchReminderPolicy {
  static let aliveWindow: TimeInterval = 7 * 24 * 3600

  static func leaveToWatch(block: TimerSurface?, heardAt: Date?, now: Date) -> Bool {
    guard let block, block.watch, block.stillOnItAfter != nil, let heardAt else { return false }
    let since = now.timeIntervalSince(heardAt)
    return since <= aliveWindow && since >= -300
  }
}
