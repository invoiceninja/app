import Foundation

/// What the complications and the Smart Stack widget draw: worked out by the
/// watch app (the only process with the projection and the queue) and
/// written to the App Group as a few timeline entries, at state changes only
/// (a start, Still on it?, a stop and its +15 min, midnight). The clocks in
/// them are system text, so nothing ticks a timeline.
struct FaceState: Codable, Equatable {
  enum Kind: String, Codable {
    /// No projection yet, or signed out: the doze face, no words of a timer.
    case none
    case idle
    case running
    case several
    case stillOnIt
    case stopped
  }

  var kind: Kind = .none
  /// The newest running session's start; the clocks count from here.
  var since: Int64? = nil
  /// The task's whole worked time counts up from here.
  var taskStart: Int64? = nil
  /// Seconds.
  var estimate: Int? = nil
  var stillOnItAt: Int64? = nil
  /// Timers running.
  var count = 0
  /// The next newest, for "+1 more · 12m".
  var otherSince: Int64? = nil
  /// A stop on the wrist: its tap, and the session's frozen seconds.
  var stoppedAt: Int64? = nil
  var stoppedSeconds: Int? = nil
  /// Today as of [asOf]; with exactly one timer it counts up from there.
  var todaySeconds = 0
  var todayTicks = false
  /// With exactly one timer, Today counts up from here.
  var todayFrom: Int64? = nil
  /// The task's name, only with Show names (`faceNames`), never otherwise.
  var name = ""
  /// Changes not yet on the iPhone.
  var waiting = 0
  /// Lead the Smart Stack: the mirrored Live Activity isn't the truth (D8).
  var boost = false
  var asOf: Int64 = 0
  /// The words, in the app's language where the phone sent them.
  var labels: [String: String] = [:]

  func label(_ key: String) -> String {
    if let s = labels[key], !s.isEmpty { return s }
    return WatchWords.phoneEnglish[key] ?? WatchWords.ownEnglish[key] ?? key
  }

  /// The keys a face uses.
  static let labelKeys = [
    "timer_running", "timer_since", "timer_since_yesterday", "timer_still_on_it", "today", "task",
    "timer_stopped_at",
  ]
}

struct FaceEntry: Codable, Equatable {
  var date: Int64
  var state: FaceState
}

extension Array where Element == FaceEntry {
  /// How long entry [i]'s Smart Stack boost lasts. WidgetKit considers a
  /// relevance only for `duration` seconds after its entry's date (there is
  /// no "until the next entry"), so it lasts until the next entry, where the
  /// state changes; the last one for 8 hours.
  func boostSeconds(at i: Int) -> TimeInterval {
    guard indices.contains(i) else { return 0 }
    guard i + 1 < count else { return 8 * 3600 }
    return Swift.max(60, TimeInterval(self[i + 1].date - self[i].date) / 1000)
  }

  /// The entries from [now], with one a minute for [minutes] while a timer
  /// runs, each on the minute of the running session (since + k minutes,
  /// review R4) so a face's fixed "1h 24m" turns with the app's clock. Each
  /// is `fixed` (its minutes drawn as fixed text a face can fit, review U8)
  /// except the last and anything past the hour: those tick as system text,
  /// so a face whose reload WidgetKit defers never freezes.
  func minuteByMinute(from now: Int64, for minutes: Int = 60) -> [FaceMoment] {
    let minute: Int64 = 60_000
    let horizon = now + Int64(minutes) * minute
    var out: [FaceEntry] = []
    if let start = last(where: { $0.date <= now }) { out.append(FaceEntry(date: now, state: start.state)) }
    for e in self where e.date > now { out.append(e) }
    var times = Set(out.map(\.date))
    var stamped: [FaceEntry] = []
    for (i, e) in out.enumerated() {
      let k = e.state.kind
      guard k == .running || k == .stillOnIt || k == .several, let since = e.state.since else { continue }
      let end = Swift.min(horizon, i + 1 < out.count ? out[i + 1].date : horizon)
      // The next minute of the session after this entry.
      var t = since + ((Swift.max(e.date, since) - since) / minute + 1) * minute
      while t < end {
        if !times.contains(t) {
          stamped.append(FaceEntry(date: t, state: e.state))
          times.insert(t)
        }
        t += minute
      }
    }
    let all = (out + stamped).sorted { $0.date < $1.date }
    // Fixed text only where a later entry before the horizon takes over: the
    // last minute before it ticks, so a reload WidgetKit defers never
    // freezes the face (review round 3, F1).
    return all.enumerated().map { i, e in
      FaceMoment(entry: e, fixed: i + 1 < all.count && all[i + 1].date < horizon)
    }
  }

  /// What the complications would draw, without the moment it was worked
  /// out (the first entry's date, `asOf`, a Today that ticks, to the
  /// minute): two timelines with the same `drawn` need no reload.
  var drawn: [FaceEntry] {
    enumerated().map { i, e in
      var s = e.state
      s.asOf = 0
      if s.todayTicks {
        s.todaySeconds = 0
        s.todayFrom = s.todayFrom.map { ($0 + 30_000) / 60_000 }
      }
      return FaceEntry(date: i == 0 ? 0 : e.date, state: s)
    }
  }
}

extension WatchEngine {
  /// The face at [now] (the state the complications draw).
  func face(now: Int64) -> FaceState {
    var f = FaceState(asOf: now)
    // In the watch's language even with no projection ("Invoice Ninja").
    f.labels["app_name"] = words.own("app_name")
    guard signedIn, let p = projection else { return f }
    let w = words
    for key in FaceState.labelKeys { f.labels[key] = w.phone(key) }
    for key in [
      "nothing_running", "timer", "timers_count", "status_waiting", "more_timers", "stopped_duration",
      "stopped_row", "tap_to_start", "app_name",
    ] {
      f.labels[key] = w.own(key)
    }
    let running = running(now: now)
    f.todaySeconds = todaySeconds(now: now)
    f.todayTicks = running.count == 1
    if f.todayTicks { f.todayFrom = now - Int64(f.todaySeconds) * 1000 }
    f.waiting = waitingCount
    f.count = running.count
    let longRun: (RunningTimer) -> Bool = { now - $0.since >= WatchEngine.liveActivityLife }
    // The phone re-confirms hourly while a timer runs: older, the iPhone's
    // card is no longer kept current either.
    let stale = now - p.writtenAt >= WatchEngine.staleAfter
    if let t = running.first {
      f.since = t.since
      f.taskStart = t.taskStart
      f.estimate = t.estimate
      f.stillOnItAt = t.stillOnItAt
      f.otherSince = running.dropFirst().first?.since
      f.name = p.faceNames && namesShown(now: now) ? t.title : ""
      if running.count > 1 {
        f.kind = .several
      } else if let ask = t.stillOnItAt, ask <= now {
        f.kind = .stillOnIt
      } else {
        f.kind = .running
      }
      f.boost = !p.liveActivity || stale || running.contains(where: longRun) || running.contains(where: \.waiting)
      return f
    }
    let recent = local.stops
      .filter { !$0.undone && !$0.refused && !$0.bySwitch && now - $0.stoppedAt < WatchEngine.undoWindow }
      .max { $0.stoppedAt < $1.stoppedAt }
    if let s = recent {
      f.kind = .stopped
      f.stoppedAt = s.stoppedAt
      f.stoppedSeconds = Int(max(0, s.stopAt - s.ref.runningSince) / 1000)
      f.name = p.faceNames && namesShown(now: now) ? s.title : ""
      f.boost = status(commandId: s.commandId, envelopeId: s.envelopeId) == .waiting
      return f
    }
    f.kind = .idle
    return f
  }

  /// Entries from [now] to the next midnight, one per state change.
  func faceTimeline(now: Int64) -> [FaceEntry] {
    var dates: Set<Int64> = [now]
    let midnight = format.nextMidnight(now)
    for t in running(now: now) {
      if let ask = t.stillOnItAt, ask > now, ask < midnight { dates.insert(ask) }
      // The boost turns on when iOS ends the Live Activity.
      let ended = t.since + WatchEngine.liveActivityLife
      if ended > now, ended < midnight { dates.insert(ended) }
    }
    if let p = projection, !running(now: now).isEmpty {
      let stale = p.writtenAt + WatchEngine.staleAfter
      if stale > now, stale < midnight { dates.insert(stale) }
    }
    for s in local.stops where !s.undone {
      let end = s.stoppedAt + WatchEngine.undoWindow
      if end > now, end < midnight { dates.insert(end) }
    }
    dates.insert(midnight)
    return dates.sorted().map { FaceEntry(date: $0, state: face(now: $0)) }
  }
}

/// A face timeline entry and how it draws its minutes: fixed text as of its
/// date, or ticking system text.
struct FaceMoment: Equatable {
  var entry: FaceEntry
  var fixed: Bool
}
