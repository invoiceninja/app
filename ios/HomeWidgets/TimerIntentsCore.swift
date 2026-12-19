import Foundation

/// Siri, the App Shortcuts and the Task Timer Control (docs/timer-everywhere.md
/// § Siri and the Task Timer Control): what a phrase or a press does, worked
/// out from the snapshot alone, and what Siri says about it.
///
/// Foundation only, so native_tests/apple runs it. The intents that use it
/// (`TimerIntents.swift`) hold no token and touch no network: they queue a
/// command that only the app's own code applies, through the outbox.
enum TimerIntentsCore {
  /// What the snapshot says, as the intents read it.
  struct Context {
    var signedIn: Bool
    var tooNew: Bool
    var userId: String
    /// The `timer` block with the quick starts still queued shown running
    /// and the stops still queued left out (`withPendingStarts`).
    var block: TimerSurface?
    var strings: [String: String]

    /// A block the intents may act on: signed in, a contract this build
    /// reads, and filled.
    var usable: Bool {
      guard signedIn, !tooNew, !userId.isEmpty, let block, !block.tooNew else { return false }
      return block.enabled || block.watch || block.siri
    }

    /// Siri names a task only with Show names (never under App Lock).
    var speaksNames: Bool { block?.lockScreenNames ?? false }

    /// Stop My Timer runs on a locked phone (`.alwaysAllowed`), so it names a
    /// task only where the Lock Screen already does: with the Live Activity
    /// on, whose Show names row the user can see. Filled for Siri alone, that
    /// row is hidden, so its stored value must not speak a name to whoever
    /// holds a locked phone.
    var speaksNamesLocked: Bool { (block?.enabled ?? false) && speaksNames }

    func string(_ key: String, _ fallback: String) -> String {
      if let s = strings[key], !s.trimmingCharacters(in: .whitespaces).isEmpty { return s }
      return fallback
    }
  }

  // MARK: The Control

  /// The Task Timer Control's three faces (board 12, D8). It never names a
  /// task: Control Center and the Lock Screen are reachable on a locked phone.
  enum Mode: Equatable {
    /// `recent[0]` starts in place.
    case resume
    /// Nothing to resume in place: a press continues in the app.
    case choose
    /// Any of the user's own timers runs, in any company.
    case running
  }

  static func mode(_ c: Context, now: Date) -> Mode {
    guard c.usable, let block = c.block else { return .choose }
    if block.runningCount > 0 || !block.timers.isEmpty { return .running }
    if let r = block.recent.first,
      let until = quickUntil(r.quickStart, r.validUntil, r.siriUntil), now < until
    {
      return .resume
    }
    return .choose
  }

  /// Until when Siri and the Control may start it in place: its own
  /// `siriUntil` (the watch's rule, past midnight), else the Live
  /// Activity's quick start; nil when it never could.
  static func quickUntil(_ quickStart: Bool, _ validUntil: Date?, _ siriUntil: Date?) -> Date? {
    siriUntil ?? (quickStart ? validUntil : nil)
  }

  // MARK: Starting

  enum Start: Equatable {
    /// Starts in place: a `quickStart` (with the pin, for a pin).
    case quick(companyId: String, taskId: String, pin: String, title: String, resumed: Bool)
    /// Its booking needs the app's question: continue there.
    case booked(companyId: String, taskId: String, pin: String, title: String, from: Date?)
    /// Can't start in place (invoiced, deleted, not the user's, the plan
    /// changed since the snapshot): continue in the app, which says why.
    case cannot(companyId: String, taskId: String, pin: String, title: String)
    /// It was a quick start, but the snapshot is too old to say it still is
    /// (the app hasn't run for a day or more): continue in the app.
    case expired(companyId: String, taskId: String, pin: String, title: String)
    /// Nothing to resume: choose a task in the app.
    case choose
    /// The pin is not in the snapshot (removed, App Lock, another company).
    case pinUnavailable
    /// Already running: nothing to start. [title] only for one timer.
    case running(title: String)
    /// Signed out, or a snapshot this build can't read or that isn't filled
    /// for Siri yet (just after an update): open the app, then try again.
    case unavailable
  }

  /// Start My Timer, and the Control's Resume: `recent[0]` — never alongside
  /// a timer already running (a stale Control, or Siri asked twice).
  static func resume(_ c: Context, now: Date) -> Start {
    guard c.usable, let block = c.block else { return .unavailable }
    if block.runningCount > 0 || !block.timers.isEmpty {
      let one = block.timers.count == 1 && block.runningCount <= 1
      return .running(title: one ? block.timers[0].title : "")
    }
    guard let r = block.recent.first else { return .choose }
    return plan(
      companyId: r.companyId, taskId: r.taskId, pin: "", title: r.title,
      until: quickUntil(r.quickStart, r.validUntil, r.siriUntil), bookedFrom: r.bookedFrom,
      resumed: true, block: block, now: now)
  }

  /// Start a Pinned Timer: the pin named [pinId] of the active company.
  static func pin(_ c: Context, id pinId: String, now: Date) -> Start {
    guard c.usable, let block = c.block else { return .unavailable }
    guard !pinId.isEmpty, let p = block.pins.first(where: { $0.pin == pinId }) else {
      return .pinUnavailable
    }
    return plan(
      companyId: p.companyId, taskId: p.taskId, pin: p.pin, title: p.title,
      until: quickUntil(p.quickStart, p.validUntil, p.siriUntil), bookedFrom: p.bookedFrom,
      resumed: false, block: block, now: now)
  }

  private static func plan(
    companyId: String, taskId: String, pin: String, title: String, until: Date?,
    bookedFrom: Date?, resumed: Bool, block: TimerSurface, now: Date
  ) -> Start {
    if block.timers.contains(where: { $0.companyId == companyId && $0.taskId == taskId }) {
      return .running(title: title)
    }
    if let until, now < until {
      return .quick(companyId: companyId, taskId: taskId, pin: pin, title: title, resumed: resumed)
    }
    if let bookedFrom {
      return .booked(companyId: companyId, taskId: taskId, pin: pin, title: title, from: bookedFrom)
    }
    if until != nil {
      return .expired(companyId: companyId, taskId: taskId, pin: pin, title: title)
    }
    return .cannot(companyId: companyId, taskId: taskId, pin: pin, title: title)
  }

  // MARK: Stopping

  /// One timer a Stop all names, as the snapshot showed it.
  struct TimerRef: Equatable {
    var companyId: String
    var taskId: String
    var runningSince: Int64
  }

  /// What Stop My Timer and the Control's Running press do (D8).
  enum Stop: Equatable {
    /// Stops [timers]: every own timer the block lists that the user may
    /// stop, in every company, except a task open in its edit form. [title]
    /// only for one; [left] still run after it (in a form, not the user's to
    /// stop, or past the block's `kTimerSurfaceMaxTimers`).
    case stop(timers: [TimerRef], title: String, left: Int)
    /// Nothing runs.
    case nothing
    /// Timers run, but each is open in its edit form: stop it there.
    case inForm
    /// Timers run, but none is the user's to stop (or the block doesn't
    /// list the ones running).
    case notAllowed
    /// No snapshot to go by (signed out, or not filled for Siri yet).
    case unavailable
  }

  static func stop(_ c: Context) -> Stop {
    guard c.usable, let block = c.block else { return .unavailable }
    let running = max(block.runningCount, block.timers.count)
    guard running > 0 else { return .nothing }
    let timers = block.timers.filter { $0.canStop && !$0.inForm }
    guard !timers.isEmpty else {
      return block.timers.contains(where: \.inForm) ? .inForm : .notAllowed
    }
    return .stop(
      timers: timers.map {
        TimerRef(
          companyId: $0.companyId, taskId: $0.taskId,
          runningSince: WidgetJSON.ms($0.runningSince))
      },
      title: timers.count == 1 ? timers[0].title : "",
      left: running - timers.count)
  }

  // MARK: The commands (docs/timer-everywhere.md § Every timer command is a queued file)

  /// Who queued a command: Siri or the Shortcuts app, or the Control. The
  /// app keeps their quick starts as long as a stop (`kWidgetCommandMaxAge`),
  /// and only theirs are shown before it applies them ([pendingSources]).
  enum Source: String {
    case siri, control
  }

  static let pendingSources: Set<String> = [Source.siri.rawValue, Source.control.rawValue]

  static func quickStartCommand(
    userId: String, companyId: String, taskId: String, pin: String, at: Date,
    source: Source, id: String = UUID().uuidString
  ) -> [String: Any] {
    var c: [String: Any] = [
      "v": 1, "id": id, "kind": "quickStart", "userId": userId, "companyId": companyId,
      "taskId": taskId, "at": Int(WidgetJSON.ms(at)), "source": source.rawValue,
    ]
    if !pin.isEmpty { c["pin"] = pin }
    return c
  }

  /// The widgets' open-the-app start: the app opens the task and starts it
  /// there, asking its booking question.
  static func startCommand(
    userId: String, companyId: String, taskId: String, pin: String, at: Date,
    id: String = UUID().uuidString
  ) -> [String: Any] {
    var c = quickStartCommand(
      userId: userId, companyId: companyId, taskId: taskId, pin: pin, at: at, source: .siri,
      id: id)
    c["kind"] = "start"
    // The widgets' start: applied within ten minutes, as theirs.
    c["source"] = nil
    return c
  }

  static func stopAllCommand(
    userId: String, timers: [TimerRef], at: Date, source: Source,
    id: String = UUID().uuidString
  ) -> [String: Any] {
    [
      "v": 1, "id": id, "kind": "stopAll", "userId": userId, "at": Int(WidgetJSON.ms(at)),
      "source": source.rawValue,
      "timers": timers.map {
        ["companyId": $0.companyId, "taskId": $0.taskId, "runningSince": $0.runningSince]
          as [String: Any]
      },
    ]
  }

  // MARK: Links

  /// `invoiceninja://app<route>?company=<id>`, as the widgets link (WidgetLink).
  static func link(_ route: String, company: String = "") -> URL {
    var c = URLComponents()
    c.scheme = "invoiceninja"
    c.host = "app"
    c.path = route
    if !company.isEmpty { c.queryItems = [URLQueryItem(name: "company", value: company)] }
    return c.url ?? URL(string: "invoiceninja://app/tasks")!
  }

  /// A task's record, or the list for one still on a `tmp_` id.
  static func taskLink(companyId: String, taskId: String) -> URL {
    link(taskId.isEmpty || taskId.hasPrefix("tmp_") ? "/tasks" : "/tasks/\(taskId)", company: companyId)
  }

  /// Where the Control opens the app (iOS 18.2 on) for a press it can't do
  /// in place: the task for one, else the Tasks list. Nil for nothing to open.
  static func controlLink(_ start: Start) -> URL? {
    switch start {
    case .booked(let company, let task, _, _, _), .cannot(let company, let task, _, _),
      .expired(let company, let task, _, _):
      return taskLink(companyId: company, taskId: task)
    case .choose, .unavailable:
      return link("/tasks")
    case .quick, .running, .pinUnavailable:
      return nil
    }
  }

  // MARK: What is queued, shown before the app applies it

  /// [block] with each queued quick start of Siri's or the Control's shown
  /// running from its tap, and each session with a Stop queued ([stopping],
  /// `WidgetFiles.stopKey`) left out — a start stopped before the app ran
  /// included — so the Control flips at once, and the Live Activity shows a
  /// start from Siri before the app has run. A start is shown only for a
  /// task the block still offers (in `recent` or the pins) that isn't
  /// running; the app plans it again when it applies it, and the next
  /// snapshot is the truth.
  static func withPendingStarts(
    _ block: TimerSurface, starts: [WidgetFiles.PendingStart], stopping: Set<String>,
    now: Date, calendar: Calendar = .current
  ) -> TimerSurface {
    var out = block
    let stopped = out.timers.filter {
      stopping.contains(WidgetFiles.stopKey($0.taskId, $0.runningSince))
    }
    out.timers.removeAll { stopping.contains(WidgetFiles.stopKey($0.taskId, $0.runningSince)) }
    out.runningCount = max(out.timers.count, out.runningCount - stopped.count)
    var added = 0
    for s in starts.sorted(by: { $0.at < $1.at }) {
      // A start the app would drop by now, or one from the future.
      guard now.timeIntervalSince(s.at) <= maxPendingAge, s.at <= now.addingTimeInterval(60)
      else { continue }
      // Started, then stopped, before the app ran.
      guard !stopping.contains(WidgetFiles.stopKey(s.taskId, s.at)) else { continue }
      guard !out.timers.contains(where: { $0.companyId == s.companyId && $0.taskId == s.taskId })
      else { continue }
      let recent = out.recent.first { $0.companyId == s.companyId && $0.taskId == s.taskId }
      let pin = out.pins.first {
        $0.companyId == s.companyId && $0.taskId == s.taskId && (s.pin.isEmpty || $0.pin == s.pin)
      }
      guard recent != nil || pin != nil else { continue }
      out.timers.append(
        TimerSurface.Timer(
          companyId: s.companyId, taskId: s.taskId,
          title: recent?.title ?? pin?.title ?? "",
          client: recent?.client ?? "", project: recent?.project ?? "",
          runningSince: s.at, workedSoFar: recent?.worked ?? pin?.worked ?? 0,
          estimate: recent?.estimate ?? pin?.estimate, canStop: true, inForm: false,
          stillOnItAt: out.stillOnItAfter.map { s.at.addingTimeInterval(TimeInterval($0)) }))
      out.recent.removeAll { $0.companyId == s.companyId && $0.taskId == s.taskId }
      added += 1
    }
    guard added > 0 || !stopped.isEmpty else { return out }
    out.runningCount += added
    out.timers.sort { $0.runningSince > $1.runningSince }
    // Today counts up from one start only with exactly one timer.
    if out.runningCount == 1, let t = out.timers.first {
      let midnight = calendar.startOfDay(for: now)
      out.todayStart = max(t.runningSince, midnight).addingTimeInterval(-TimeInterval(out.todayDone))
    } else {
      out.todayStart = nil
    }
    if added > 0 { out.lastStartDay = max(out.lastStartDay, WidgetText.iso(now)) }
    return out
  }

  /// `kWidgetCommandMaxAge`: the app keeps Siri's and the Control's quick
  /// starts this long (as a stop), so they show running no longer.
  static let maxPendingAge: TimeInterval = 7 * 24 * 3600

  // MARK: What Siri says

  static func time(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
    let f = DateFormatter()
    f.locale = locale
    f.timeZone = timeZone
    f.dateStyle = .none
    f.timeStyle = .short
    return f.string(from: date)
  }

  /// Siri's reply to a start (docs/timer-everywhere.md § Siri's replies):
  /// the task named only with Show names.
  static func reply(
    to start: Start, _ c: Context, locale: Locale = .current, timeZone: TimeZone = .current
  ) -> String {
    let names = c.speaksNames
    func named(_ title: String) -> Bool { names && !title.isEmpty }
    switch start {
    case .quick(_, _, _, let title, let resumed):
      guard named(title) else { return c.string("siri_started_hidden", "Started your timer") }
      return resumed
        ? WidgetText.fill(c.string("siri_resumed", "Resumed :task"), ["task": title])
        : WidgetText.fill(c.string("siri_started", "Started :task"), ["task": title])
    case .booked(_, _, _, let title, let from):
      guard named(title), let from else {
        return c.string(
          "siri_booked_hidden", "Your timer's task is booked. Choose how to start it in the app.")
      }
      return WidgetText.fill(
        c.string("siri_booked", ":task is booked from :time. Choose how to start it in the app."),
        ["task": title, "time": time(from, locale: locale, timeZone: timeZone)])
    case .cannot(_, _, _, let title):
      guard named(title) else {
        return c.string(
          "siri_cannot_start_hidden",
          "That timer can't be started from Siri. Open it in the app to see why.")
      }
      return WidgetText.fill(
        c.string(
          "siri_cannot_start", ":task can't be started from Siri. Open it in the app to see why."),
        ["task": title])
    case .expired(_, _, _, let title):
      guard named(title) else {
        return c.string("siri_open_to_start_hidden", "Open Invoice Ninja to start your timer.")
      }
      return WidgetText.fill(
        c.string("siri_open_to_start", "Open Invoice Ninja to start :task."), ["task": title])
    case .choose:
      return c.string("siri_choose_task", "Choose a task to start in the app.")
    case .pinUnavailable:
      return c.string(
        "siri_pin_unavailable", "That pinned timer isn't available. Open Invoice Ninja to start it.")
    case .running(let title):
      guard named(title) else {
        return c.string("siri_already_running_hidden", "Your timer is already running")
      }
      return WidgetText.fill(
        c.string("siri_already_running", ":task is already running"), ["task": title])
    case .unavailable:
      return unavailable(c)
    }
  }

  /// Siri's reply to Stop My Timer: the task named only with Show names,
  /// "Stopped 2 timers" whatever the setting, and what still runs. [queued]
  /// false: the command could not be written, so nothing stopped.
  static func stopReply(
    _ stop: Stop, _ c: Context, at: Date, queued: Bool = true,
    locale: Locale = .current, timeZone: TimeZone = .current
  ) -> String {
    switch stop {
    case .nothing:
      return c.string("siri_nothing_running", "No timer is running")
    case .inForm:
      return c.string("siri_stop_in_app", "Your timer is open in Invoice Ninja. Stop it there.")
    case .notAllowed:
      return c.string(
        "siri_stop_not_allowed",
        "That timer can't be stopped from Siri. Open Invoice Ninja to see why.")
    case .unavailable:
      return unavailable(c)
    case .stop(let timers, let title, let left):
      guard queued else { return failed(c) }
      let when = time(at, locale: locale, timeZone: timeZone)
      let said: String
      if timers.count > 1 {
        said = WidgetText.fill(
          c.string("siri_stopped_count_at", "Stopped :count timers at :time"),
          ["count": "\(timers.count)", "time": when])
      } else if c.speaksNamesLocked, !title.isEmpty {
        said = WidgetText.fill(
          c.string("siri_stopped_at", "Stopped :task at :time"), ["task": title, "time": when])
      } else {
        said = WidgetText.fill(
          c.string("siri_stopped_hidden_at", "Stopped your timer at :time"), ["time": when])
      }
      guard left > 0 else { return said }
      return said + ". "
        + WidgetText.fill(
          c.string(
            "siri_still_running", ":count more still running. Open Invoice Ninja to stop them."),
          ["count": "\(left)"])
    }
  }

  /// No snapshot to go by: the app writes it when it runs.
  static func unavailable(_ c: Context) -> String {
    c.string("siri_unavailable", "Open Invoice Ninja, then try again.")
  }

  /// A command that could not be written: nothing happened.
  static func failed(_ c: Context) -> String {
    c.string("siri_failed", "That didn't work. Open Invoice Ninja to try again.")
  }
}
