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

extension WatchEngine {
  /// The face at [now] (the state the complications draw).
  func face(now: Int64) -> FaceState {
    var f = FaceState(asOf: now)
    guard signedIn, let p = projection else { return f }
    let w = words
    for key in FaceState.labelKeys { f.labels[key] = w.phone(key) }
    for key in ["nothing_running", "timer", "timers_count", "status_waiting", "more_timers", "stopped_duration"] {
      f.labels[key] = w.own(key)
    }
    let running = running(now: now)
    f.todaySeconds = todaySeconds(now: now)
    f.todayTicks = running.count == 1
    f.waiting = waitingCount
    f.count = running.count
    let longRun: (RunningTimer) -> Bool = { now - $0.since > 8 * 3_600_000 }
    // The phone re-confirms hourly while a timer runs: older, the iPhone's
    // card is no longer kept current either.
    let stale = now - p.writtenAt > 90 * 60_000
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
    }
    for s in local.stops where !s.undone {
      let end = s.stoppedAt + WatchEngine.undoWindow
      if end > now, end < midnight { dates.insert(end) }
    }
    dates.insert(midnight)
    return dates.sorted().map { FaceEntry(date: $0, state: face(now: $0)) }
  }
}
