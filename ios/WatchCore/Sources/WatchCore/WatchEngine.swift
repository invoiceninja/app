import Foundation

// The watch's state reducer: the last projection, the watch's own queue and
// what it did on the wrist that the projection doesn't show yet. Every tap is
// a function here that returns the command to send and updates what the
// screens show at once (a start runs from the tap, a stop is stopped at
// once); every projection and relay reply is folded in here. Pure: `now` is
// passed in, so the tests drive it through a day.

/// A start made on this watch, shown running until the projection has it.
struct LocalStart: Codable, Equatable {
  /// The id a result names: the quickStart, the switch, or the batch member.
  var commandId: String
  /// The queued command it went in (the batch's for Wrong task?).
  var envelopeId: String
  var kind: String
  var companyId: String
  var taskId: String
  var title: String
  var client: String
  /// The tap.
  var at: Int64
  /// Where it runs from: the tap, `switchAt`, or the booking's start.
  var runningSince: Int64
  var answer: String? = nil
  var booking: WatchProjection.Booking? = nil
  var workedSoFar: Int = 0
  var estimate: Int? = nil
  /// The phone's `runningSince` from an applied result (a rounded resume).
  var confirmedSince: Int64? = nil
  var applied = false
  var handledAt: Int64? = nil
  var refused = false
  var cancelled = false
  /// The `cancelStart` (or Wrong task?'s member) that cancelled it: a refusal
  /// of it shows the start running again, as the phone still runs it.
  var cancelCommandId: String? = nil

  var ref: TimerRef {
    TimerRef(companyId: companyId, taskId: taskId, runningSince: confirmedSince ?? runningSince)
  }

  /// The session as this watch made it: a `cancelStart` names the start by
  /// its own `from` (the tap or the booked start), whatever the phone
  /// resumed instead.
  var made: TimerRef { TimerRef(companyId: companyId, taskId: taskId, runningSince: runningSince) }
}

/// A stop made on this watch: the session is hidden from the running list,
/// and shown stopped (with Undo) for the 15-minute window.
struct LocalStop: Codable, Equatable {
  var commandId: String
  var envelopeId: String
  /// Stops made by one tap share it (Stop both).
  var group: String
  var ref: TimerRef
  var title: String
  var client: String
  /// The tap: what Undo sends as `stoppedAt`.
  var stoppedAt: Int64
  /// Where the session ends: `stopAt` ("Stopped at…") or the tap.
  var stopAt: Int64
  var workedSoFar: Int = 0
  var estimate: Int? = nil
  /// Stopped from the several-timers screen: its card stays in place.
  var fromSeveral = false
  /// The `from` of a switch: it never shows a stopped screen of its own.
  var bySwitch = false
  var undone = false
  var undoCommandId: String? = nil
  var refused = false
  var elsewhere = false
}

/// Keep going on the wrist: Still on it? moves on to [until].
struct KeepGoing: Codable, Equatable {
  var ref: TimerRef
  var until: Int64
}

/// A command the phone (or its relay) refused: the span it leaves unrecorded,
/// for the watch to post (D5, D11) and show.
struct Notice: Codable, Equatable, Identifiable {
  var id: String
  var from: Int64
  var to: Int64
  /// The task's name as the app showed it ("" under App Lock).
  var title: String
  /// `changed`, `expired`, `not_allowed`, `booking`, `missing`, `unreadable`.
  var reason: String
  var posted = false
  var seen = false
}

/// What the watch keeps across launches (with the last projection).
struct WatchLocal: Codable, Equatable {
  var userId = ""
  var queue: [QueuedCommand] = []
  var starts: [LocalStart] = []
  var stops: [LocalStop] = []
  var keepGoing: [KeepGoing] = []
  var notices: [Notice] = []
  /// Results and refusals already turned into a notice.
  var noticed: [String] = []
  /// The relay said `version`: the iPhone app needs an update.
  var phoneTooOld = false
  /// The first run's "Your timers are here" has been seen.
  var welcomed = false
  /// The one-time "Double Tap to stop" hint has been shown.
  var doubleTapHinted = false
  /// Which session each running task is in, for the screen's key.
  var sessions: [SessionToken] = []
}

/// A running task's session, for the screen's key (review round 3): the
/// same while the task runs from no later than a second after the latest
/// start seen (the phone rounding a start, resuming an earlier entry,
/// confirming one made here), new for a later start (stopped and started
/// again, even unseen between two writes), forgotten whenever the task
/// isn't running. It never depends on a start record's life.
struct SessionToken: Codable, Equatable {
  var companyId: String
  var taskId: String
  var token: String
  /// The latest start seen in this session.
  var since: Int64
}

/// Where a change is: the status box under a stop (DESIGN.md § Stopped).
enum TimeStatus: String, Equatable {
  /// Not yet on the iPhone.
  case waiting
  /// On the iPhone, not applied yet: the drain from a watch wake isn't built
  /// (spike 1), so it is applied when the app next runs.
  case opens
  /// Applied on the iPhone, in its outbox.
  case onPhone
  /// The server has it.
  case saved
  case notRecorded
  case elsewhere

  /// The worse of two, for a stop of several timers.
  func worse(_ other: TimeStatus) -> TimeStatus {
    let order: [TimeStatus] = [.notRecorded, .waiting, .opens, .onPhone, .elsewhere, .saved]
    return (order.firstIndex(of: self) ?? 0) <= (order.firstIndex(of: other) ?? 0) ? self : other
  }
}

struct WatchEngine {
  static let undoWindow: Int64 = 15 * 60_000
  /// Undo Stop appears with the stamp and takes taps only from here (D13).
  static let undoGuard: Int64 = 800
  /// The phone takes a Cancel only this soon after the start's tap
  /// (`kWatchCancelWindow`).
  static let cancelWindow: Int64 = 35_000
  /// Wrong task? / Cancel after a wrist start (D12); 30 s with VoiceOver.
  static let wrongTaskWindow: Int64 = 10_000
  static let wrongTaskWindowVoiceOver: Int64 = 30_000
  /// Double Tap stops only once the timer has run this long (D10).
  static let doubleTapAfter: Int64 = 5_000
  /// A wrist start is applied up to 36 hours after its tap.
  static let startKeep: Int64 = 36 * 3_600_000
  /// Every other command 7 days; so is the projection's word on names.
  static let commandKeep: Int64 = 7 * 86_400_000
  /// iOS ends a Live Activity after 8 hours: past it, ours leads (D8).
  static let liveActivityLife: Int64 = 8 * 3_600_000
  /// The phone re-confirms hourly while a timer runs: a projection older
  /// than this means its Live Activity isn't kept current either.
  static let staleAfter: Int64 = 90 * 60_000
  /// Still on it? without the phone's setting: 8 hours.
  static let defaultStillOnItAfter = 8 * 3600

  var local = WatchLocal()
  var projection: WatchProjection?
  var format = WatchFormat()

  init(local: WatchLocal = WatchLocal(), projection: WatchProjection? = nil, format: WatchFormat = WatchFormat()) {
    self.local = local
    self.projection = projection
    self.format = format
    trackSessions()
  }

  var signedIn: Bool {
    guard let p = projection else { return false }
    return p.signedIn && !p.tooNew && !p.userId.isEmpty
  }

  var factory: WatchCommandFactory { WatchCommandFactory(userId: local.userId) }

  var words: WatchWords { WatchWords(strings: projection?.strings ?? [:]) }

  // MARK: - In

  /// A projection from the phone (the application context, a message, a
  /// look's answer). An older one than the last is ignored.
  mutating func receive(_ p: WatchProjection, now: Int64) {
    defer { trackSessions() }
    if let old = projection, old.signedIn, p.signedIn, old.userId == p.userId,
      p.writtenAt < old.writtenAt, !p.tooNew
    {
      return
    }
    if p.tooNew {
      projection = p
      return
    }
    guard p.signedIn else {
      // Names, recents and the start list go at once; queued commands stay
      // for the same user only.
      projection = p
      forgetContent()
      return
    }
    if local.userId != p.userId {
      if !local.userId.isEmpty {
        local.queue.removeAll { $0.userId != p.userId }
        forgetContent()
      }
      local.userId = p.userId
    }
    local.phoneTooOld = false
    projection = p
    for r in p.results { fold(r, now: now) }
    prune(now: now)
  }

  /// The relay's reply to one command.
  mutating func receive(_ reply: RelayReply, now: Int64) {
    defer { trackSessions() }
    guard let i = local.queue.firstIndex(where: { $0.id == reply.id }) else { return }
    if reply.queued || reply.reason == "duplicate" {
      local.queue[i].state = .onPhone
      return
    }
    switch reply.reason {
    case nil, "notWritten":
      return  // sent again
    case "version":
      local.phoneTooOld = true
    default:
      let q = local.queue[i]
      local.queue[i].state = .refused
      local.queue[i].relayReason = reply.reason
      let reason = reply.reason == "expired" ? "expired" : "missing"
      for s in local.starts.indices where q.names(local.starts[s].commandId) && !local.starts[s].refused {
        local.starts[s].refused = true
        let start = local.starts[s]
        notice(q.id + start.commandId, from: start.runningSince, to: ownEnd(of: start.ref, now: now),
               title: start.title, reason: reason)
      }
      for s in local.starts.indices where local.starts[s].cancelCommandId.map(q.names) == true {
        local.starts[s].cancelled = false
        local.starts[s].cancelCommandId = nil
      }
      for s in local.stops.indices where q.names(local.stops[s].commandId) && !local.stops[s].refused {
        if local.stops[s].bySwitch {
          local.stops[s].undone = true  // a refused switch writes nothing
          continue
        }
        local.stops[s].refused = true
        let stop = local.stops[s]
        notice(q.id + stop.commandId, from: stop.ref.runningSince, to: stop.stopAt,
               title: stop.title, reason: reason)
      }
    }
  }

  private mutating func forgetContent() {
    local.starts = []
    local.stops = []
    local.keepGoing = []
    local.notices = []
  }

  /// One result of this watch's commands.
  private mutating func fold(_ r: WatchProjection.Result, now: Int64) {
    // A result keyed by a batch's own id (`unreadable`) is about every member.
    let members = local.queue.first { $0.id == r.id }?.memberIds ?? []
    let ids = Set([r.id] + members)
    for i in local.starts.indices where ids.contains(local.starts[i].commandId) {
      switch r.outcome {
      case "applied", "waiting":
        local.starts[i].applied = r.outcome == "applied"
        if let since = r.runningSince { local.starts[i].confirmedSince = since }
        local.starts[i].handledAt = r.handledAt
      case "refused" where !local.starts[i].refused:
        local.starts[i].refused = true
        let s = local.starts[i]
        notice(r.id + (s.commandId == r.id ? "" : s.commandId), from: r.from ?? s.runningSince, to: r.to ?? ownEnd(of: s.ref, now: now),
               title: s.title, reason: r.reason ?? "changed")
      default: break
      }
    }
    for i in local.starts.indices where local.starts[i].cancelCommandId.map(ids.contains) == true {
      if r.outcome == "refused" {
        // The phone still runs it.
        local.starts[i].cancelled = false
        local.starts[i].cancelCommandId = nil
      }
    }
    for i in local.stops.indices where ids.contains(local.stops[i].commandId) {
      switch r.outcome {
      case "refused" where local.stops[i].bySwitch:
        // The switch wrote nothing: `from` runs again.
        local.stops[i].undone = true
      case "refused" where !local.stops[i].refused:
        local.stops[i].refused = true
        let s = local.stops[i]
        notice(r.id + (s.commandId == r.id ? "" : s.commandId), from: r.from ?? s.ref.runningSince, to: r.to ?? s.stopAt, title: s.title,
               reason: r.reason ?? "changed")
      case "skipped":
        local.stops[i].elsewhere = true
      default: break
      }
    }
    for i in local.stops.indices where local.stops[i].undoCommandId.map(ids.contains) == true {
      if r.outcome == "refused" {
        // The stop stands; the time since it is not recorded.
        local.stops[i].undone = false
        local.stops[i].undoCommandId = nil
        let s = local.stops[i]
        notice(r.id, from: r.from ?? s.stopAt, to: r.to ?? now, title: s.title,
               reason: r.reason ?? "changed")
      }
    }
  }

  /// The end of a refused start's span: the watch's own stop of it, or now.
  private func ownEnd(of ref: TimerRef, now: Int64) -> Int64 {
    local.stops.first { $0.ref.same(ref) && !$0.undone }?.stopAt ?? now
  }

  private mutating func notice(
    _ id: String, from: Int64, to: Int64, title: String, reason: String
  ) {
    guard !local.noticed.contains(id) else { return }
    local.noticed.append(id)
    if local.noticed.count > 300 { local.noticed.removeFirst(local.noticed.count - 300) }
    let known = ["changed", "expired", "not_allowed", "booking", "missing", "unreadable"]
    local.notices.append(
      Notice(id: id, from: from, to: max(from, to), title: title,
             reason: known.contains(reason) ? reason : "missing"))
  }

  /// Drops what the projection has caught up with, and what is too old.
  mutating func prune(now: Int64) {
    defer { trackSessions() }
    let p = projection
    let listed = { (ref: TimerRef) in p?.timers.contains { $0.ref.same(ref) } ?? false }
    let listedTask = { (company: String, task: String) in
      p?.timers.contains { $0.companyId == company && $0.taskId == task } ?? false
    }
    let written = p?.writtenAt ?? 0
    local.starts.removeAll { s in
      if now - s.at > Self.startKeep { return true }
      // Kept a minute at least: Wrong task? reads it.
      if now - s.at < 60_000 { return false }
      if s.refused { return true }
      // Until the phone, written since, no longer lists it.
      if s.cancelled { return written > s.at && !listed(s.ref) }
      if written > s.at && listedTask(s.companyId, s.taskId) { return true }
      if s.applied, let h = s.handledAt, written > h, !listedTask(s.companyId, s.taskId) { return true }
      return false
    }
    local.stops.removeAll { s in
      if now - s.stoppedAt > Self.commandKeep { return true }
      guard now - s.stoppedAt > Self.undoWindow else { return false }
      if s.undone {
        if s.bySwitch { return true }
        // The phone shows it running again, or took the Undo and, written
        // since, no longer lists it (stopped elsewhere).
        if written > s.stoppedAt && listed(s.ref) { return true }
        if let u = s.undoCommandId, let r = p?.result(u), let h = r.handledAt {
          return written > h && !listed(s.ref)
        }
        return false
      }
      if s.refused || s.elsewhere { return true }
      if p?.result(s.commandId) != nil { return !listed(s.ref) || written > s.stoppedAt }
      if let q = local.queue.first(where: { $0.id == s.envelopeId }) {
        if q.state == .refused { return true }
        if q.waiting { return false }
      }
      return written > s.stoppedAt && !listed(s.ref)
    }
    local.keepGoing.removeAll { k in now - k.until > 86_400_000 || (written > k.until && !listed(k.ref)) }
    local.queue.removeAll { q in
      if now - q.at > Self.commandKeep { return true }
      guard !q.waiting, now - q.at > 86_400_000 else { return false }
      return !local.starts.contains { $0.envelopeId == q.id }
        && !local.stops.contains { $0.envelopeId == q.id }
    }
    local.notices.removeAll { $0.seen && $0.posted && now - $0.to > 86_400_000 }
  }

  // MARK: - What the screens show

  /// Names are shown only with the projection's word, and only for a week
  /// without word from the phone.
  func namesShown(now: Int64) -> Bool {
    guard let p = projection, p.names else { return false }
    return now - p.writtenAt < Self.commandKeep
  }

  /// Every running timer, newest first: the projection's, less what was
  /// stopped here, plus what was started (or reopened) here.
  func running(now: Int64) -> [RunningTimer] {
    guard signedIn, let p = projection else { return [] }
    let names = namesShown(now: now)
    // A refused stop wrote nothing: the timer runs on.
    let stopped = local.stops.filter { !$0.undone && !$0.refused }
    var out: [RunningTimer] = []
    for t in p.timers {
      if stopped.contains(where: { $0.ref.same(t.ref) }) { continue }
      if local.starts.contains(where: { $0.cancelled && $0.ref.same(t.ref) }) { continue }
      let mine = startRecord(for: t.ref)
      out.append(
        RunningTimer(
          ref: t.ref, title: names ? t.title : "", client: names ? t.client : "",
          company: p.companyName(t.companyId), workedSoFar: t.workedSoFar, estimate: t.estimate,
          canStop: t.canStop, stillOnItAt: stillOnItAt(t.ref, phone: t.stillOnItAt),
          startedHereAt: mine?.kind == "quickStart" ? mine?.at : nil,
          waiting: hasUnsent(ref: t.ref), session: sessionToken(t.ref)))
    }
    for s in local.starts where !s.cancelled && !s.refused {
      if out.contains(where: { $0.ref.companyId == s.companyId && $0.ref.taskId == s.taskId }) { continue }
      if let h = s.handledAt, s.applied, p.writtenAt > h { continue }
      if stopped.contains(where: { $0.ref.same(s.ref) }) { continue }
      let ask = p.stillOnItAfter.map { s.runningSince + Int64($0) * 1000 }
      out.append(
        RunningTimer(
          ref: s.ref, title: names ? s.title : "", client: names ? s.client : "",
          company: p.companyName(s.companyId), workedSoFar: s.workedSoFar, estimate: s.estimate,
          canStop: true, stillOnItAt: stillOnItAt(s.ref, phone: ask),
          startedHereAt: s.kind == "quickStart" ? s.at : nil,
          waiting: local.queue.contains { $0.id == s.envelopeId && $0.waiting }, session: sessionToken(s.ref)))
    }
    for s in local.stops where s.undone && !s.bySwitch && !s.refused {
      if out.contains(where: { $0.ref.same(s.ref) }) { continue }
      out.append(
        RunningTimer(
          ref: s.ref, title: names ? s.title : "", client: names ? s.client : "",
          company: p.companyName(s.ref.companyId), workedSoFar: s.workedSoFar,
          estimate: s.estimate, canStop: true,
          stillOnItAt: stillOnItAt(s.ref, phone: nil), startedHereAt: nil,
          waiting: hasUnsent(ref: s.ref), session: sessionToken(s.ref)))
    }
    return out.sorted { $0.ref.runningSince > $1.ref.runningSince }
  }

  /// The task's session token; before the first track, its start to the
  /// second.
  private func sessionToken(_ ref: TimerRef) -> String {
    local.sessions.first { $0.companyId == ref.companyId && $0.taskId == ref.taskId }?.token
      ?? "\(ref.runningSince / 1000)"
  }

  /// Brings the session tokens up to what runs now: run after every change.
  mutating func trackSessions() {
    let refs = running(now: projection?.writtenAt ?? 0).map(\.ref)
    var next: [SessionToken] = []
    for ref in refs {
      if var known = local.sessions.first(where: { $0.companyId == ref.companyId && $0.taskId == ref.taskId }),
        ref.runningSince <= known.since + 1_000
      {
        known.since = max(known.since, ref.runningSince)
        next.append(known)
      } else {
        next.append(SessionToken(
          companyId: ref.companyId, taskId: ref.taskId, token: "\(ref.runningSince / 1000)",
          since: ref.runningSince))
      }
    }
    if next != local.sessions { local.sessions = next }
  }

  private func startRecord(for ref: TimerRef) -> LocalStart? {
    local.starts.last { s in
      !s.cancelled && s.companyId == ref.companyId && s.taskId == ref.taskId
        && (abs(s.ref.runningSince - ref.runningSince) < 1000
          || abs(s.runningSince - ref.runningSince) < 1000)
    }
  }

  private func stillOnItAt(_ ref: TimerRef, phone: Int64?) -> Int64? {
    if let k = local.keepGoing.last(where: { $0.ref.same(ref) }) { return k.until }
    return phone
  }

  private func hasUnsent(ref: TimerRef) -> Bool {
    let ids = Set(
      local.stops.filter { $0.ref.same(ref) }.map(\.envelopeId)
        + local.starts.filter { $0.ref.same(ref) }.map(\.envelopeId))
    return local.queue.contains { ids.contains($0.id) && $0.waiting }
  }

  /// Changes not yet taken by the iPhone: "2 changes waiting for iPhone".
  var waitingCount: Int {
    local.queue.filter { $0.waiting && $0.userId == local.userId }.count
  }

  /// Seconds worked today, every company: the phone's finished time, the
  /// sessions running, and what was stopped here before the phone knew.
  func todaySeconds(now: Int64) -> Int {
    guard signedIn, let p = projection else { return 0 }
    let midnight = format.midnight(now)
    var done = p.day == format.iso(now) ? p.todayDone : 0
    for s in local.stops where !s.undone && !s.refused {
      let phoneRuns = p.timers.contains { $0.ref.same(s.ref) }
      let startedHere = local.starts.contains { $0.ref.same(s.ref) && !$0.applied }
      guard phoneRuns || startedHere else { continue }
      done += Int(max(0, s.stopAt - max(s.ref.runningSince, midnight)) / 1000)
    }
    for t in running(now: now) {
      done += Int(max(0, now - max(t.ref.runningSince, midnight)) / 1000)
    }
    return done
  }

  /// Where the change made by [commandId] (sent as [envelopeId]) is.
  func status(commandId: String, envelopeId: String) -> TimeStatus {
    if let r = projection?.result(commandId) ?? projection?.result(envelopeId) {
      switch r.outcome {
      case "refused": return .notRecorded
      case "skipped": return .elsewhere
      default: return r.saved ? .saved : .onPhone
      }
    }
    guard let q = local.queue.first(where: { $0.id == envelopeId }) else { return .opens }
    switch q.state {
    case .unsent, .handedOff: return .waiting
    case .onPhone: return .opens
    case .refused: return .notRecorded
    }
  }

  /// The start list: the active company's recent tasks not running (D16).
  func startRows(now: Int64) -> [StartRow] {
    guard signedIn, let p = projection, now - p.writtenAt < Self.commandKeep else { return [] }
    let names = namesShown(now: now)
    let running = running(now: now)
    return p.recent.compactMap { r in
      if !p.activeCompanyId.isEmpty && r.companyId != p.activeCompanyId { return nil }
      if running.contains(where: { $0.ref.companyId == r.companyId && $0.ref.taskId == r.taskId }) {
        return nil
      }
      var shown = r
      if !names {
        shown.title = ""
        shown.client = ""
        shown.project = ""
      }
      let kind: StartRow.Kind
      if !r.answers.isEmpty {
        let open = r.answers.filter { $0.wristUntil > now }
        kind = open.isEmpty ? .phone : .booked(open)
      } else if let until = r.wristUntil, until > now {
        kind = .quick
      } else {
        kind = .phone
      }
      return StartRow(recent: shown, kind: kind)
    }
  }

  /// The most pins the watch lists (`kTimerSurfacePins`).
  static let maxPins = 5

  /// The pinned timers (docs/pinned-timers.md, DECISIONS D46): the active
  /// company's, in the user's order, less any running, at most five, never
  /// without names. A row is the pin's title, with the client from the same
  /// task's recent entry when there is one. One taps a plain start naming the
  /// pin while the phone offers it; otherwise only the iPhone can start it
  /// (a pin never asks the booking question).
  func pinRows(now: Int64) -> [StartRow] {
    guard signedIn, let p = projection, now - p.writtenAt < Self.commandKeep, namesShown(now: now)
    else { return [] }
    let running = running(now: now)
    let rows: [StartRow] = p.pins.compactMap { pin in
      if !p.activeCompanyId.isEmpty && pin.companyId != p.activeCompanyId { return nil }
      if running.contains(where: { $0.ref.companyId == pin.companyId && $0.ref.taskId == pin.taskId }) {
        return nil
      }
      let quick = pin.wristUntil.map { $0 > now } ?? false
      var recent = pin.asRecent
      recent.client = p.recent.first { $0.companyId == pin.companyId && $0.taskId == pin.taskId }?.client ?? ""
      return StartRow(recent: recent, kind: quick ? .quick : .phone, pin: pin.pin)
    }
    return Array(rows.prefix(Self.maxPins))
  }

  /// The screen for [now].
  func screen(now: Int64, voiceOver: Bool = false) -> WatchScreen {
    guard let p = projection else { return .looking }
    if p.tooNew || local.phoneTooOld { return .updatePhone }
    guard signedIn else { return .signedOut }
    let running = running(now: now)
    let today = todaySeconds(now: now)
    let window = recentStops(now: now)
    let several = window.filter { $0.fromSeveral && !$0.bySwitch }
    let company = p.companies.count > 1
    if running.count >= 2 || (running.count == 1 && !several.isEmpty) {
      return .several(
        SeveralModel(
          timers: running, stopped: several.map { stopCard($0, now: now) }, today: today,
          showCompany: Set(running.map(\.ref.companyId)).count > 1, waiting: waitingCount))
    }
    if let t = running.first {
      let windowLength = voiceOver ? Self.wrongTaskWindowVoiceOver : Self.wrongTaskWindow
      let wrongUntil = t.startedHereAt.map { $0 + windowLength }.flatMap { $0 > now ? $0 : nil }
      let start = startRecord(for: t.ref)
      let model = RunningModel(
        timer: t, today: today, wrongTaskUntil: wrongUntil,
        startStatus: start.map { status(commandId: $0.commandId, envelopeId: $0.envelopeId) },
        // One timer: its client tells it apart; the company only on cards.
        switchRows: startRows(now: now), showCompany: false, waiting: waitingCount,
        doubleTapFrom: t.ref.runningSince + Self.doubleTapAfter)
      if let ask = t.stillOnItAt, ask <= now { return .stillOnIt(model) }
      return .running(model)
    }
    let groups = Dictionary(grouping: window.filter { !$0.bySwitch && !$0.fromSeveral }, by: \.group)
    let latest = groups.values.max { ($0.first?.stoppedAt ?? 0) < ($1.first?.stoppedAt ?? 0) }
    let stopped = latest.map { stops in stoppedModel(stops, now: now) }
    let rows = startRows(now: now)
    let pins = p.names ? pinRows(now: now) : []
    // A pin the wrist can start is a start too: no "as of" above it.
    let startable = (rows + pins).contains { $0.kind != .phone }
    return .idle(
      IdleModel(
        rows: rows, pins: pins, cards: several.map { stopCard($0, now: now) },
        today: today, locked: !p.names,
        heading: company ? words.own("starts_in", ["company": p.companyName(p.activeCompanyId)]) : nil,
        asOf: (!startable && now - p.writtenAt > 3_600_000) ? p.writtenAt : nil,
        waiting: waitingCount, stopped: stopped))
  }

  /// Stops still in their Undo window, not undone.
  private func recentStops(now: Int64) -> [LocalStop] {
    local.stops.filter { !$0.undone && !$0.refused && now - $0.stoppedAt < Self.undoWindow }
  }

  private func stopCard(_ s: LocalStop, now: Int64) -> StoppedRow {
    let names = namesShown(now: now)
    return StoppedRow(
      stop: s, title: names ? s.title : "", seconds: Int(max(0, s.stopAt - s.ref.runningSince) / 1000),
      status: status(commandId: s.commandId, envelopeId: s.envelopeId),
      undoFrom: s.stoppedAt + Self.undoGuard)
  }

  private func stoppedModel(_ stops: [LocalStop], now: Int64) -> StoppedModel {
    let rows = stops.sorted { $0.ref.runningSince > $1.ref.runningSince }.map { stopCard($0, now: now) }
    let status = rows.map(\.status).reduce(TimeStatus.saved) { $0.worse($1) }
    let tap = stops.map(\.stoppedAt).max() ?? now
    return StoppedModel(
      group: stops.first?.group ?? "", rows: rows, status: status,
      undoFrom: tap + Self.undoGuard, undoUntil: tap + Self.undoWindow)
  }

  /// The moments after [now] at which the screen changes by itself: Wrong
  /// task? ends, Double Tap arms, Still on it? asks, Undo takes taps and
  /// closes, a start offer runs out. The app redraws only then (the clocks
  /// are system text).
  func nextChanges(now: Int64, voiceOver: Bool = false) -> [Int64] {
    var out: Set<Int64> = []
    let window = voiceOver ? Self.wrongTaskWindowVoiceOver : Self.wrongTaskWindow
    for t in running(now: now) {
      if let at = t.startedHereAt { out.insert(at + window) }
      out.insert(t.since + Self.doubleTapAfter)
      if let ask = t.stillOnItAt { out.insert(ask) }
    }
    for s in local.stops where !s.undone {
      out.insert(s.stoppedAt + Self.undoGuard)
      out.insert(s.stoppedAt + Self.undoWindow)
    }
    for r in projection?.recent ?? [] {
      if let u = r.wristUntil { out.insert(u) }
      for a in r.answers { out.insert(a.wristUntil) }
    }
    for p in projection?.pins ?? [] {
      if let u = p.wristUntil { out.insert(u) }
    }
    return out.filter { $0 > now }.sorted().prefix(8).map { $0 }
  }

  // MARK: - Taps

  private mutating func enqueue(_ d: CommandDraft) -> QueuedCommand {
    let q = factory.queued(d)
    local.queue.append(q)
    return q
  }

  /// A ▶ on a start row: plain (before its `wristUntil`) or with one of a
  /// booked job's answers (before that answer's).
  @discardableResult
  mutating func start(_ row: StartRow, answer: WatchProjection.Answer? = nil, now: Int64) -> QueuedCommand? {
    defer { trackSessions() }
    guard signedIn, let r = original(row) else { return nil }
    if let answer {
      guard answer.wristUntil > now, r.answers.contains(answer), let booking = r.booking else { return nil }
      let d = factory.quickStart(
        companyId: r.companyId, taskId: r.taskId, at: now, answer: answer.answer,
        bookedStart: booking.start)
      local.starts.append(
        record(r, draft: d, envelope: d.id, at: now, since: since(of: answer, booking: booking, tap: now),
               answer: answer.answer))
      return enqueue(d)
    }
    guard r.answers.isEmpty, let until = r.wristUntil, until > now else { return nil }
    let d = factory.quickStart(companyId: r.companyId, taskId: r.taskId, at: now, pin: row.pin)
    local.starts.append(record(r, draft: d, envelope: d.id, at: now, since: now, answer: nil))
    return enqueue(d)
  }

  /// The projection's own entry for a (possibly name-blanked) row; a pin's
  /// as a plain start.
  private func original(_ row: StartRow) -> WatchProjection.Recent? {
    if let pin = row.pin {
      return projection?.pins.first {
        $0.pin == pin && $0.companyId == row.recent.companyId && $0.taskId == row.recent.taskId
      }?.asRecent
    }
    return projection?.recent.first { $0.companyId == row.recent.companyId && $0.taskId == row.recent.taskId }
  }

  private func since(of answer: WatchProjection.Answer, booking: WatchProjection.Booking, tap: Int64) -> Int64 {
    answer.answer == "booking" ? (answer.startAt ?? booking.start) : tap
  }

  private func record(
    _ r: WatchProjection.Recent, draft: CommandDraft, envelope: String, at: Int64, since: Int64,
    answer: String?, kind: String = "quickStart"
  ) -> LocalStart {
    LocalStart(
      commandId: draft.id, envelopeId: envelope, kind: kind, companyId: r.companyId,
      taskId: r.taskId, title: r.title, client: r.client, at: at, runningSince: since,
      answer: answer, booking: answer == nil ? nil : r.booking)
  }

  /// Stop, Stop now, or "Stop at 12:25 PM" ([stopAt], clamped to the session).
  @discardableResult
  mutating func stop(_ t: RunningTimer, stopAt: Int64? = nil, now: Int64, fromSeveral: Bool = false) -> QueuedCommand? {
    defer { trackSessions() }
    guard signedIn, t.canStop else { return nil }
    let end = stopAt.map { min(now, max(t.ref.runningSince, $0)) }
    let d = factory.stop(t.ref, at: now, stopAt: end)
    local.stops.append(stopRecord(t, id: d.id, envelope: d.id, group: d.id, now: now, end: end ?? now, fromSeveral: fromSeveral))
    return enqueue(d)
  }

  private func stopRecord(
    _ t: RunningTimer, id: String, envelope: String, group: String, now: Int64, end: Int64,
    fromSeveral: Bool = false, bySwitch: Bool = false
  ) -> LocalStop {
    LocalStop(
      commandId: id, envelopeId: envelope, group: group, ref: t.ref, title: rawTitle(t.ref) ?? t.title,
      client: t.client, stoppedAt: now, stopAt: end, workedSoFar: t.workedSoFar,
      estimate: t.estimate, fromSeveral: fromSeveral, bySwitch: bySwitch)
  }

  private func rawTitle(_ ref: TimerRef) -> String? {
    projection?.timers.first { $0.ref.same(ref) }?.title
      ?? local.starts.first { $0.ref.same(ref) }?.title
  }

  /// Stop both / Stop all: one command, one Undo.
  @discardableResult
  mutating func stopAll(_ all: [RunningTimer], now: Int64) -> QueuedCommand? {
    defer { trackSessions() }
    let timers = all.filter(\.canStop)
    guard signedIn, !timers.isEmpty else { return nil }
    let d = factory.stopAll(timers.map(\.ref), at: now)
    for t in timers {
      local.stops.append(stopRecord(t, id: d.id, envelope: d.id, group: d.id, now: now, end: now))
    }
    return enqueue(d)
  }

  /// Switch to [row] (with [answer] for a booked job), now or at [switchAt].
  @discardableResult
  mutating func switchTo(
    from t: RunningTimer, row: StartRow, answer: WatchProjection.Answer? = nil, switchAt: Int64? = nil,
    now: Int64
  ) -> QueuedCommand? {
    defer { trackSessions() }
    // A switch has no `pin` (DECISIONS D37): pins are never in Switch to.
    guard signedIn, row.pin == nil, let r = original(row) else { return nil }
    if let answer {
      guard answer.wristUntil > now, r.answers.contains(answer), r.booking != nil else { return nil }
    } else {
      guard r.answers.isEmpty, let until = r.wristUntil, until > now else { return nil }
    }
    let moment = switchAt.map { min(now, max(t.ref.runningSince, $0)) }
    let d = factory.switchTask(
      from: t.ref, toCompany: r.companyId, toTask: r.taskId, answer: answer?.answer,
      bookedStart: answer == nil ? nil : r.booking?.start, at: now, switchAt: moment)
    let startsAt = answer.flatMap { a in r.booking.map { self.since(of: a, booking: $0, tap: moment ?? now) } }
      ?? moment ?? now
    local.starts.append(
      record(r, draft: d, envelope: d.id, at: now, since: startsAt, answer: answer?.answer, kind: "switch"))
    local.stops.append(
      stopRecord(t, id: d.id, envelope: d.id, group: d.id, now: now, end: moment ?? now, bySwitch: true))
    return enqueue(d)
  }

  private func startIndex(for t: RunningTimer) -> Int? {
    local.starts.lastIndex { s in
      !s.cancelled && !s.refused && s.kind == "quickStart" && s.companyId == t.ref.companyId
        && s.taskId == t.ref.taskId
        && (abs(s.ref.runningSince - t.ref.runningSince) < 1000 || abs(s.runningSince - t.ref.runningSince) < 1000)
    }
  }

  private func unsentAlone(_ envelopeId: String) -> Int? {
    local.queue.firstIndex { $0.id == envelopeId && $0.state == .unsent && $0.kind != "batch" }
  }

  /// Cancel in the first seconds of a wrist start: a start still on the
  /// watch is deleted and nothing is sent; else a `cancelStart`.
  @discardableResult
  mutating func cancelStart(_ t: RunningTimer, now: Int64) -> QueuedCommand? {
    defer { trackSessions() }
    guard signedIn, let i = startIndex(for: t) else { return nil }
    let s = local.starts[i]
    if let q = unsentAlone(s.envelopeId) {
      local.queue.remove(at: q)
      local.starts.remove(at: i)
      return nil
    }
    // Only a start this watch made, in the phone's window after its tap.
    guard now - s.at <= Self.cancelWindow else { return nil }
    let cancel = factory.cancelStart(s.made, booking: s.answer == nil ? nil : s.booking, at: now)
    local.starts[i].cancelled = true
    local.starts[i].cancelCommandId = cancel.id
    return enqueue(cancel)
  }

  /// Wrong task?: the pick replaces the start and keeps its tap time.
  @discardableResult
  mutating func wrongTask(
    _ t: RunningTimer, pick row: StartRow, answer: WatchProjection.Answer? = nil, now: Int64
  ) -> QueuedCommand? {
    defer { trackSessions() }
    guard signedIn, let i = startIndex(for: t), let r = original(row) else { return nil }
    let s = local.starts[i]
    // Offered for the original tap.
    if let answer {
      guard answer.wristUntil > s.at, r.answers.contains(answer), r.booking != nil else { return nil }
    } else {
      guard r.answers.isEmpty, let until = r.wristUntil, until > s.at else { return nil }
    }
    let q = factory.quickStart(
      companyId: r.companyId, taskId: r.taskId, at: s.at, answer: answer?.answer,
      bookedStart: answer == nil ? nil : r.booking?.start, pin: row.pin)
    let startsAt = answer.flatMap { a in r.booking.map { self.since(of: a, booking: $0, tap: s.at) } } ?? s.at
    if let unsent = unsentAlone(s.envelopeId) {
      local.queue.remove(at: unsent)
      local.starts.remove(at: i)
      local.starts.append(record(r, draft: q, envelope: q.id, at: s.at, since: startsAt, answer: answer?.answer))
      return enqueue(q)
    }
    guard now - s.at <= Self.cancelWindow else { return nil }
    let cancel = factory.cancelStart(s.made, booking: s.answer == nil ? nil : s.booking, at: now)
    let batch = factory.batch([cancel, q], at: now)
    local.starts[i].cancelled = true
    local.starts[i].cancelCommandId = cancel.id
    local.starts.append(record(r, draft: q, envelope: batch.id, at: s.at, since: startsAt, answer: answer?.answer))
    return enqueue(batch)
  }

  /// Undo Stop (or Undo Stop both): from 800 ms after the tap, for 15 minutes.
  @discardableResult
  mutating func undoStop(group: String, now: Int64) -> QueuedCommand? {
    defer { trackSessions() }
    let idx = local.stops.indices.filter {
      local.stops[$0].group == group && !local.stops[$0].undone && !local.stops[$0].refused
    }
    guard signedIn, let first = idx.first else { return nil }
    let tap = local.stops[first].stoppedAt
    guard now - tap >= Self.undoGuard, now - tap < Self.undoWindow else { return nil }
    if let q = unsentAlone(local.stops[first].envelopeId), local.queue[q].kind != "switch" {
      // Still on the watch: deleted, nothing sent.
      local.queue.remove(at: q)
      for i in idx { local.stops[i].undone = true }
      local.stops.removeAll { $0.group == group }
      return nil
    }
    let drafts = idx.map { i in
      factory.undoStop(local.stops[i].ref, stoppedAt: local.stops[i].stoppedAt, at: now)
    }
    let d = drafts.count == 1 ? drafts[0] : factory.batch(drafts, at: now)
    for (n, i) in idx.enumerated() {
      local.stops[i].undone = true
      local.stops[i].undoCommandId = drafts[n].id
    }
    return enqueue(d)
  }

  /// Change end time: Undo the stop and stop again at [stopAt], one tap.
  @discardableResult
  mutating func changeEndTime(group: String, stopAt: Int64, now: Int64) -> QueuedCommand? {
    defer { trackSessions() }
    let idx = local.stops.indices.filter { local.stops[$0].group == group && !local.stops[$0].undone }
    guard signedIn, idx.count == 1, let i = idx.first else { return nil }
    let s = local.stops[i]
    guard now - s.stoppedAt < Self.undoWindow else { return nil }
    let end = min(now, max(s.ref.runningSince, stopAt))
    let stop = factory.stop(s.ref, at: now, stopAt: end)
    let d: CommandDraft
    if let q = unsentAlone(s.envelopeId), local.queue[q].kind == "stop" {
      local.queue.remove(at: q)
      d = stop
    } else {
      d = factory.batch([factory.undoStop(s.ref, stoppedAt: s.stoppedAt, at: now), stop], at: now)
    }
    local.stops[i].commandId = stop.id
    local.stops[i].envelopeId = d.id
    local.stops[i].group = d.id
    local.stops[i].stoppedAt = now
    local.stops[i].stopAt = end
    local.stops[i].elsewhere = false
    return enqueue(d)
  }

  /// Keep going on Still on it?: asks again after the phone's setting.
  @discardableResult
  mutating func keepGoing(_ t: RunningTimer, now: Int64) -> QueuedCommand? {
    defer { trackSessions() }
    guard signedIn else { return nil }
    let after = Int64(projection?.stillOnItAfter ?? Self.defaultStillOnItAfter) * 1000
    local.keepGoing.removeAll { $0.ref.same(t.ref) }
    local.keepGoing.append(KeepGoing(ref: t.ref, until: now + after))
    return enqueue(factory.keepGoing(t.ref, at: now))
  }

  /// [id] was handed to WatchConnectivity: from now on it is answered, never
  /// deleted.
  mutating func handedOff(_ id: String, now: Int64) {
    defer { trackSessions() }
    for i in local.queue.indices where local.queue[i].id == id && local.queue[i].state == .unsent {
      local.queue[i].state = .handedOff
      local.queue[i].handedAt = now
    }
  }

  /// WatchConnectivity gave [id] up (a transfer that finished with an error):
  /// send it again.
  mutating func sendFailed(_ id: String) {
    defer { trackSessions() }
    for i in local.queue.indices where local.queue[i].id == id && local.queue[i].state == .handedOff {
      local.queue[i].state = .unsent
    }
  }

  /// Handed off over a minute ago, no verdict, and not among the transfers
  /// WatchConnectivity still holds ([outstanding]): a message lost with the
  /// app, say. Sent again (the relay answers a second copy "duplicate").
  func resendable(now: Int64, outstanding: Set<String>) -> [QueuedCommand] {
    guard signedIn, !local.phoneTooOld else { return [] }
    return local.queue.filter {
      $0.state == .handedOff && $0.userId == local.userId && !outstanding.contains($0.id)
        && now - ($0.handedAt ?? 0) > 60_000
    }.sorted { $0.at < $1.at }
  }

  /// When Wrong task? stops being possible for [t] (the phone takes a Cancel
  /// only this soon after the start's tap); nil when it never was.
  func wrongTaskDeadline(_ t: RunningTimer) -> Int64? {
    guard let i = startIndex(for: t) else { return nil }
    return local.starts[i].at + Self.cancelWindow
  }

  /// What to send, oldest tap first: nothing while signed out, for another
  /// user, or to an iPhone app too old for this watch.
  func toSend() -> [QueuedCommand] {
    guard signedIn, !local.phoneTooOld else { return [] }
    return local.queue.filter { $0.state == .unsent && $0.userId == local.userId }
      .sorted { $0.at < $1.at }
  }

  // MARK: - Notices

  /// The notice screen's lines (DECISIONS D64): the span "5:04 PM – 6:56
  /// PM", "1h 52m on Logo refresh" ("a task" without names), and the
  /// reason's sentence with what to do.
  func noticeLines(_ n: Notice, names: Bool) -> (span: String, on: String, why: String) {
    let w = words
    let on = w.own(
      "not_recorded_on",
      [
        "duration": format.duration(Int(max(0, n.to - n.from) / 1000)),
        "task": names && !n.title.isEmpty ? n.title : w.own("a_task"),
      ])
    return (format.range(n.from, n.to), on, "\(w.own("not_recorded_why_\(n.reason)")) \(w.own("add_on_iphone"))")
  }

  /// The notice's text: "Not recorded · 9:14 – 11:06 AM (1h 52m) on Logo
  /// revisions: the task changed on another device". [names] false: no name.
  func text(_ n: Notice, names: Bool) -> String {
    let w = words
    return w.phone(
      "watch_not_recorded",
      [
        "span": format.span(n.from, n.to),
        "task": names && !n.title.isEmpty ? n.title : w.own("a_task"),
        "reason": w.phone("watch_not_recorded_\(n.reason)"),
      ])
  }

  mutating func markPosted(_ id: String) {
    for i in local.notices.indices where local.notices[i].id == id { local.notices[i].posted = true }
  }

  mutating func welcomed() { local.welcomed = true }

  mutating func markSeen(_ id: String) {
    for i in local.notices.indices where local.notices[i].id == id { local.notices[i].seen = true }
  }
}

// MARK: - Screen models

struct RunningTimer: Equatable, Identifiable {
  var ref: TimerRef
  var title: String
  var client: String
  var company: String
  var workedSoFar: Int
  var estimate: Int?
  var canStop: Bool
  var stillOnItAt: Int64?
  /// The tap, for a plain start made on this watch (Wrong task?).
  var startedHereAt: Int64?
  /// A change about it hasn't reached the iPhone.
  var waiting: Bool
  /// Which session of its task this is (`SessionToken`), for the key.
  var session: String = ""

  var id: String { "\(ref.companyId)|\(ref.taskId)|\(ref.runningSince)" }
  var since: Int64 { ref.runningSince }
  /// The task's whole worked time counts up from here.
  var taskStart: Int64 { ref.runningSince - Int64(workedSoFar) * 1000 }
}

struct StartRow: Equatable, Identifiable {
  enum Kind: Equatable {
    /// One tap starts it.
    case quick
    /// A booked job: the answers still open.
    case booked([WatchProjection.Answer])
    /// Only the iPhone can plan it.
    case phone
  }

  var recent: WatchProjection.Recent
  var kind: Kind
  /// A pinned timer's row: its pin's id, which its start names.
  var pin: String? = nil

  /// A booked job under way: it offers From the booking.
  var underWay: Bool {
    if case .booked(let answers) = kind { return answers.contains { $0.answer == "booking" } }
    return false
  }

  var id: String { pin.map { "pin|\($0)" } ?? "\(recent.companyId)|\(recent.taskId)" }
}

struct RunningModel: Equatable {
  var timer: RunningTimer
  var today: Int
  /// Wrong task? / Cancel until then.
  var wrongTaskUntil: Int64?
  /// Where a start made here is.
  var startStatus: TimeStatus?
  var switchRows: [StartRow]
  var showCompany: Bool
  var waiting: Int
  /// Double Tap stops from here (5 s into the session).
  var doubleTapFrom: Int64
}

struct StoppedRow: Equatable, Identifiable {
  var stop: LocalStop
  var title: String
  /// The session's frozen time.
  var seconds: Int
  var status: TimeStatus
  var undoFrom: Int64

  var id: String { stop.commandId + stop.ref.taskId }
}

struct StoppedModel: Equatable {
  var group: String
  var rows: [StoppedRow]
  var status: TimeStatus
  var undoFrom: Int64
  var undoUntil: Int64
}

struct SeveralModel: Equatable {
  var timers: [RunningTimer]
  var stopped: [StoppedRow]
  var today: Int
  var showCompany: Bool
  var waiting: Int

  /// One card per session, running or stopped here, each where it was:
  /// newest start first (review U12, D60). A stop never slides the next
  /// card's Stop under the finger.
  var items: [SeveralItem] {
    (timers.map { SeveralItem.running($0) } + stopped.map { SeveralItem.stopped($0) })
      .sorted { $0.since > $1.since }
  }
}

enum SeveralItem: Equatable, Identifiable {
  case running(RunningTimer)
  case stopped(StoppedRow)

  var since: Int64 {
    switch self {
    case .running(let t): t.ref.runningSince
    case .stopped(let s): s.stop.ref.runningSince
    }
  }

  var id: String {
    switch self {
    case .running(let t): "r|\(t.id)"
    case .stopped(let s): "s|\(s.id)"
    }
  }
}

struct IdleModel: Equatable {
  var rows: [StartRow]
  /// The pinned timers (none under App Lock).
  var pins: [StartRow] = []
  /// Cards stopped one by one on the several-timers screen, each with its
  /// own Undo, kept in place once the last one stops.
  var cards: [StoppedRow] = []
  var today: Int
  /// App Lock: no names; the list is Resume last task.
  var locked: Bool
  /// "Starts in Dev's Electric" with more than one company.
  var heading: String?
  /// "Nothing running as of Mon 6:40 PM" when the phone hasn't written lately
  /// and nothing can start here.
  var asOf: Int64?
  var waiting: Int
  /// The stop on top while its Undo lasts.
  var stopped: StoppedModel?

  /// A booking under way now (it offers From the booking): first, with no
  /// header (DECISIONS D43).
  var underWay: [StartRow] { rows.filter(\.underWay) }
  /// Every other start row, under "Recent" when there are pins.
  var recent: [StartRow] { rows.filter { !$0.underWay } }
}

enum WatchScreen: Equatable {
  /// No projection yet: the first run's "Looking for your iPhone…".
  case looking
  case updatePhone
  case signedOut
  case running(RunningModel)
  case stillOnIt(RunningModel)
  case several(SeveralModel)
  case idle(IdleModel)
}

extension WatchScreen {
  /// Which state this is, for the screen's cross-fade and its pages' reset
  /// (DECISIONS D12): a start, stop, switch, Undo or Keep going changes it.
  /// A timer is known by its company, task and session token
  /// (`SessionToken`): the phone rounding a start, resuming an earlier
  /// entry or confirming one made here keeps it; the phone stopping the
  /// task and starting it again makes a new one, so a picker open on the
  /// old session never acts on the new. Several is one screen whatever its
  /// cards: a stop there never rebuilds it under the next finger.
  var key: String {
    func task(_ t: RunningTimer) -> String { "\(t.ref.companyId)|\(t.ref.taskId)|\(t.session)" }
    switch self {
    case .looking: return "looking"
    case .updatePhone: return "update"
    case .signedOut: return "signedOut"
    case .running(let m): return "running|\(task(m.timer))"
    case .stillOnIt(let m): return "still|\(task(m.timer))"
    case .several: return "several"
    case .idle(let m): return "idle|\(m.stopped?.group ?? "")"
    }
  }
}

// MARK: - Decoding that survives an update

extension LocalStart {
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    commandId = try c.decode(String.self, forKey: .commandId)
    companyId = try c.decode(String.self, forKey: .companyId)
    taskId = try c.decode(String.self, forKey: .taskId)
    at = try c.decode(Int64.self, forKey: .at)
    envelopeId = c.value(.envelopeId, commandId)
    kind = c.value(.kind, "quickStart")
    title = c.value(.title, "")
    client = c.value(.client, "")
    runningSince = c.value(.runningSince, at)
    answer = c.value(.answer, nil)
    booking = c.value(.booking, nil)
    workedSoFar = c.value(.workedSoFar, 0)
    estimate = c.value(.estimate, nil)
    confirmedSince = c.value(.confirmedSince, nil)
    applied = c.value(.applied, false)
    handledAt = c.value(.handledAt, nil)
    refused = c.value(.refused, false)
    cancelled = c.value(.cancelled, false)
    cancelCommandId = c.value(.cancelCommandId, nil)
  }
}

extension LocalStop {
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    commandId = try c.decode(String.self, forKey: .commandId)
    ref = try c.decode(TimerRef.self, forKey: .ref)
    stoppedAt = try c.decode(Int64.self, forKey: .stoppedAt)
    envelopeId = c.value(.envelopeId, commandId)
    group = c.value(.group, commandId)
    title = c.value(.title, "")
    client = c.value(.client, "")
    stopAt = c.value(.stopAt, stoppedAt)
    workedSoFar = c.value(.workedSoFar, 0)
    estimate = c.value(.estimate, nil)
    fromSeveral = c.value(.fromSeveral, false)
    bySwitch = c.value(.bySwitch, false)
    undone = c.value(.undone, false)
    undoCommandId = c.value(.undoCommandId, nil)
    refused = c.value(.refused, false)
    elsewhere = c.value(.elsewhere, false)
  }
}

extension Notice {
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    from = c.value(.from, 0)
    to = c.value(.to, 0)
    title = c.value(.title, "")
    reason = c.value(.reason, "missing")
    posted = c.value(.posted, false)
    seen = c.value(.seen, false)
  }
}

extension WatchLocal {
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    userId = c.value(.userId, "")
    queue = c.list(.queue)
    starts = c.list(.starts)
    stops = c.list(.stops)
    keepGoing = c.list(.keepGoing)
    notices = c.list(.notices)
    noticed = c.list(.noticed)
    phoneTooOld = c.value(.phoneTooOld, false)
    welcomed = c.value(.welcomed, false)
    doubleTapHinted = c.value(.doubleTapHinted, false)
    sessions = c.list(.sessions)
  }
}
