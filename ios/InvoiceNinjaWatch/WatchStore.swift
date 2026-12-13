import Combine
import Foundation
import SwiftUI
import WatchKit
import WidgetKit

/// The haptic each action plays at commit (DESIGN.md § Motion and haptics).
enum WatchHaptic {
  case start, stop, switched, undo, refused
}

/// What the ninja on the running app does: a pose, and a move to play into
/// it (`NinjaView`'s cue). Moves play only on an event, with the screen fully
/// on; the view checks Reduce Motion and Always-On itself.
struct NinjaStage: Equatable {
  var pose: NinjaBeat = .awake
  var cue = NinjaCue.none
  var moving = false
}

/// The watch app's one store: the engine (WatchCore), its files, the link to
/// the iPhone, and the side effects of each change — the haptic at commit,
/// the complications, Still on it? and the "Not recorded" notices. Every tap
/// is stamped here, queued, saved and sent oldest first.
@MainActor
final class WatchStore: ObservableObject {
  static let shared = WatchStore()

  @Published private(set) var engine: WatchEngine
  @Published private(set) var reachable = false
  @Published var stage = NinjaStage()
  /// The one-time "Next time: Double Tap to stop." after a tapped Stop.
  @Published var hint: String?
  /// When the app first looked for a projection (the first run's "Still
  /// looking" after 60 s).
  let launchedAt = Date()

  var transport: WatchTransport?
  var clock: () -> Date = { Date() }
  var haptic: (WatchHaptic) -> Void = WatchStore.play
  var notifier: WatchNotifying? = WatchNotifier.shared
  var reloadFaces: () -> Void = { WidgetCenter.shared.reloadAllTimelines() }
  var persist = true
  /// The watch supports Double Tap (Series 9 and later, Ultra 2).
  var doubleTapWatch = false

  private var cast = NinjaCast()
  private var cueId = 0
  /// The bytes of `local.json` as this store last wrote or read them: a
  /// different file means another process (the Stop timer Control in the
  /// widget extension) changed it, and it is adopted before anything here
  /// changes or saves it.
  private var savedLocal: Data?
  /// The face as last written, without the moment it was worked out.
  private var drawnFace: [FaceEntry]?

  init(engine: WatchEngine? = nil) {
    self.engine = engine ?? WatchFiles.engine()
    if engine == nil { savedLocal = WatchFiles.read(WatchFiles.localURL) }
  }

  var now: Int64 { clock().ms }

  /// At launch and on every return to the front: the files (a Stop timer
  /// from a Control may have changed them), then send what waits and look.
  func wake() {
    if persist { reloadFromFiles() }
    if let link = transport as? WatchLink, let state = link.receivedState { receive(stateJSON: state) }
    flush()
    // A message lost with the app (no reply, no transfer held): again.
    if let transport {
      for q in engine.resendable(now: now, outstanding: transport.outstandingIds()) {
        if transport.send(q) { engine.handedOff(q.id, now: now) }
      }
      save()
    }
    transport?.look()
    // Asked here, in the foreground, never from a background delivery.
    if engine.signedIn { notifier?.requestAuthorizationIfUndetermined() }
    refreshSideEffects()
  }

  /// Adopts `local.json` when another process changed it since this store
  /// last saw it (a Stop timer Control queued a stop there).
  private func adoptDisk() {
    guard persist, let data = WatchFiles.read(WatchFiles.localURL), data != savedLocal else { return }
    savedLocal = data
    if let local = try? JSONDecoder().decode(WatchLocal.self, from: data), local != engine.local {
      engine.local = local
    }
  }

  private func reloadFromFiles() {
    adoptDisk()
    // A projection saved by a background delivery this store didn't see.
    if let (p, _) = WatchFiles.loadProjection(), p.writtenAt > (engine.projection?.writtenAt ?? 0) {
      engine.receive(p, now: now)
      save()
    }
  }

  func reachabilityChanged() {
    reachable = transport?.reachable ?? false
    if reachable {
      flush()
      transport?.look()
    }
  }

  // MARK: - In

  func receive(stateJSON text: String) {
    let data = Data(text.utf8)
    guard let p = WatchProjection.decode(data) else { return }
    adoptDisk()
    let before = engine.local.notices.count
    let hadUser = engine.signedIn
    engine.receive(p, now: now)
    if engine.projection == p, persist { WatchFiles.saveProjection(data) }
    save()
    if engine.local.notices.count > before { haptic(.refused) }
    // The first projection, arriving while the app is on screen (the first
    // run's look): ask now rather than on the next open. Never from a
    // background delivery.
    if engine.signedIn && !hadUser && WKApplication.shared().applicationState == .active {
      notifier?.requestAuthorizationIfUndetermined()
    }
    flush()
    refreshSideEffects()
  }

  func receive(replyJSON text: String) {
    guard let reply = RelayReply.decode(text) else { return }
    adoptDisk()
    let before = engine.local.notices.count
    engine.receive(reply, now: now)
    save()
    if engine.local.notices.count > before { haptic(.refused) }
    refreshSideEffects()
  }

  /// Sends every unsent command, oldest tap first; each one handed over is
  /// marked so (answered from now on, never deleted).
  func flush() {
    guard let transport else { return }
    var handed = false
    for q in engine.toSend() where transport.send(q) {
      engine.handedOff(q.id, now: now)
      handed = true
    }
    if handed { save() }
  }

  /// A transfer WatchConnectivity gave up on.
  func sendFailed(_ id: String) {
    adoptDisk()
    engine.sendFailed(id)
    save()
    flush()
  }

  // MARK: - Taps

  func start(_ row: StartRow, answer: WatchProjection.Answer? = nil) {
    adoptDisk()
    let q = engine.start(row, answer: answer, now: now)
    commit(q, haptic: .start)
    if q != nil { play(.start(first: false), opening: .asleep, to: .awake) }
  }

  func stop(_ t: RunningTimer, stopAt: Int64? = nil, fromSeveral: Bool = false) {
    let ran = TimeInterval(max(0, now - t.since)) / 1000
    adoptDisk()
    let q = engine.stop(t, stopAt: stopAt, now: now, fromSeveral: fromSeveral)
    commit(q, haptic: .stop)
    if q != nil {
      play(.stopped(after: ran), opening: .wink, to: .stamped)
      if doubleTapWatch && !engine.local.doubleTapHinted {
        engine.local.doubleTapHinted = true
        hint = engine.words.own("double_tap_hint")
        save()
      }
    }
  }

  func stopAll(_ timers: [RunningTimer]) {
    adoptDisk()
    let q = engine.stopAll(timers, now: now)
    commit(q, haptic: .stop)
    if q != nil { play(.stopped(after: 0), opening: .wink, to: .stamped) }
  }

  func switchTo(from t: RunningTimer, row: StartRow, answer: WatchProjection.Answer? = nil, switchAt: Int64? = nil) {
    adoptDisk()
    let q = engine.switchTo(from: t, row: row, answer: answer, switchAt: switchAt, now: now)
    commit(q, haptic: .switched)
    if q != nil { play(.start(first: false), opening: .stamped, to: .awake) }
  }

  func cancelStart(_ t: RunningTimer) {
    adoptDisk()
    let had = engine.local
    let q = engine.cancelStart(t, now: now)
    commit(q, haptic: .stop, changed: had != engine.local)
  }

  /// False when it is too late to swap (the phone takes a Cancel only in
  /// the first seconds), so the picker can say so.
  @discardableResult
  func wrongTask(_ t: RunningTimer, pick row: StartRow, answer: WatchProjection.Answer? = nil) -> Bool {
    adoptDisk()
    let had = engine.local
    let q = engine.wrongTask(t, pick: row, answer: answer, now: now)
    commit(q, haptic: .start, changed: had != engine.local)
    return had != engine.local
  }

  func undoStop(group: String) {
    adoptDisk()
    let had = engine.local
    let q = engine.undoStop(group: group, now: now)
    commit(q, haptic: .undo, changed: had != engine.local)
    if had != engine.local { stage = NinjaStage(pose: .awake) }
  }

  func changeEndTime(group: String, stopAt: Int64) {
    adoptDisk()
    commit(engine.changeEndTime(group: group, stopAt: stopAt, now: now), haptic: .stop)
  }

  func keepGoing(_ t: RunningTimer) {
    adoptDisk()
    let q = engine.keepGoing(t, now: now)
    commit(q, haptic: .start)
    if q != nil { play(.start(first: false), opening: .crouch, to: .awake, move: .salute) }
  }

  /// The ninja tapped: the salute, play not an action (no haptic).
  func salute() {
    play(nil, opening: .crouch, to: stage.pose == .stamped ? .stamped : .awake, move: .salute)
  }

  func welcomeDone() {
    adoptDisk()
    engine.welcomed()
    save()
  }

  func clearHint() { hint = nil }

  func seen(_ notice: Notice) {
    adoptDisk()
    engine.markSeen(notice.id)
    save()
  }

  /// Stop timer from Siri, the Action button or a Control, in this process.
  func stopFromIntent() -> Int {
    adoptDisk()
    // Never a timer the user may not stop.
    let running = engine.running(now: now).filter(\.canStop)
    if running.count == 1 { stop(running[0]) } else if !running.isEmpty { stopAll(running) }
    return running.count
  }

  private func commit(_ q: QueuedCommand?, haptic kind: WatchHaptic, changed: Bool = false) {
    guard q != nil || changed else { return }
    // At commit (≤ 150 ms), before anything else.
    haptic(kind)
    save()
    if let q, engine.toSend().contains(where: { $0.id == q.id }), transport?.send(q) == true {
      engine.handedOff(q.id, now: now)
      save()
    }
    refreshSideEffects()
  }

  private func save() {
    guard persist, let data = try? JSONEncoder().encode(engine.local), data != savedLocal else { return }
    WatchFiles.write(data, to: WatchFiles.localURL)
    savedLocal = data
  }

  /// The complications, Still on it? and the notices, after any change.
  func refreshSideEffects() {
    let t = now
    adoptDisk()
    // The complications' reload budget is small: only when what they draw
    // changed, never for the moment it was worked out.
    let face = engine.faceTimeline(now: t)
    if face.drawn != drawnFace {
      drawnFace = face.drawn
      if persist { WatchFiles.saveFace(face) }
      reloadFaces()
    }
    guard let notifier else { return }
    notifier.scheduleStillOnIt(engine: engine, now: t)
    for n in engine.local.notices where !n.posted {
      notifier.post(n, engine: engine)
      engine.markPosted(n.id)
    }
    save()
  }

  // MARK: - Motion

  private func play(_ event: NinjaCast.Event?, opening: NinjaBeat, to end: NinjaBeat, move: NinjaMove? = nil) {
    var g = SystemRandomNumberGenerator()
    let chosen = move ?? event.map { cast.next(for: $0, at: clock(), using: &g) }
    stage = NinjaStage(pose: opening, cue: .none, moving: false)
    cueId += 1
    let id = cueId
    // The opening pose is drawn, then the move plays from it in one change.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
      guard let self, self.cueId == id else { return }
      if end == .stamped, let chosen {
        // The stop's beat: the wink (or the breath out), then the turn.
        self.stage = NinjaStage(pose: chosen.opening, cue: NinjaCue(move: chosen, id: id), moving: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
          guard let self, self.cueId == id else { return }
          self.stage = NinjaStage(pose: .stamped, cue: NinjaCue(move: chosen, id: id), moving: true)
        }
      } else {
        self.stage = NinjaStage(pose: end, cue: NinjaCue(move: chosen, id: id), moving: chosen != nil)
      }
    }
  }

  nonisolated static func play(_ kind: WatchHaptic) {
    let device = WKInterfaceDevice.current()
    switch kind {
    case .start, .switched, .undo: device.play(.start)
    case .stop: device.play(.success)
    case .refused: device.play(.failure)
    }
  }
}
