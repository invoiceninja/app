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

  init(engine: WatchEngine? = nil) {
    self.engine = engine ?? WatchFiles.engine()
  }

  var now: Int64 { clock().ms }

  /// At launch and on every return to the front: the files (a Stop timer
  /// from a Control may have changed them), then send what waits and look.
  func wake() {
    if persist { reloadFromFiles() }
    if let link = transport as? WatchLink, let state = link.receivedState { receive(stateJSON: state) }
    flush()
    transport?.look()
    refreshSideEffects()
  }

  private func reloadFromFiles() {
    var fresh = WatchFiles.engine()
    // Keep a newer projection held in memory.
    if let mine = engine.projection, (fresh.projection?.writtenAt ?? 0) < mine.writtenAt {
      fresh.projection = mine
    }
    if fresh.local != engine.local || fresh.projection != engine.projection { engine = fresh }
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
    let before = engine.local.notices.count
    let hadUser = engine.signedIn
    engine.receive(p, now: now)
    if engine.projection == p, persist { WatchFiles.saveProjection(data) }
    save()
    if engine.local.notices.count > before { haptic(.refused) }
    if engine.signedIn && !hadUser { notifier?.requestAuthorization() }
    flush()
    refreshSideEffects()
  }

  func receive(replyJSON text: String) {
    guard let reply = RelayReply.decode(text) else { return }
    let before = engine.local.notices.count
    engine.receive(reply, now: now)
    save()
    if engine.local.notices.count > before { haptic(.refused) }
    refreshSideEffects()
  }

  /// Sends every unsent command, oldest tap first.
  func flush() {
    guard let transport else { return }
    for q in engine.toSend() { transport.send(q) }
  }

  // MARK: - Taps

  func start(_ row: StartRow, answer: WatchProjection.Answer? = nil) {
    let q = engine.start(row, answer: answer, now: now)
    commit(q, haptic: .start)
    if q != nil { play(.start(first: false), opening: .asleep, to: .awake) }
  }

  func stop(_ t: RunningTimer, stopAt: Int64? = nil, fromSeveral: Bool = false) {
    let ran = TimeInterval(max(0, now - t.since)) / 1000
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
    let q = engine.stopAll(timers, now: now)
    commit(q, haptic: .stop)
    if q != nil { play(.stopped(after: 0), opening: .wink, to: .stamped) }
  }

  func switchTo(from t: RunningTimer, row: StartRow, answer: WatchProjection.Answer? = nil, switchAt: Int64? = nil) {
    let q = engine.switchTo(from: t, row: row, answer: answer, switchAt: switchAt, now: now)
    commit(q, haptic: .switched)
    if q != nil { play(.start(first: false), opening: .stamped, to: .awake) }
  }

  func cancelStart(_ t: RunningTimer) {
    let had = engine.local
    let q = engine.cancelStart(t, now: now)
    commit(q, haptic: .stop, changed: had != engine.local)
  }

  func wrongTask(_ t: RunningTimer, pick row: StartRow, answer: WatchProjection.Answer? = nil) {
    let had = engine.local
    let q = engine.wrongTask(t, pick: row, answer: answer, now: now)
    commit(q, haptic: .start, changed: had != engine.local)
  }

  func undoStop(group: String) {
    let had = engine.local
    let q = engine.undoStop(group: group, now: now)
    commit(q, haptic: .undo, changed: had != engine.local)
    if had != engine.local { stage = NinjaStage(pose: .awake) }
  }

  func changeEndTime(group: String, stopAt: Int64) {
    commit(engine.changeEndTime(group: group, stopAt: stopAt, now: now), haptic: .stop)
  }

  func keepGoing(_ t: RunningTimer) {
    let q = engine.keepGoing(t, now: now)
    commit(q, haptic: .start)
    if q != nil { play(.start(first: false), opening: .crouch, to: .awake, move: .salute) }
  }

  /// The ninja tapped: the salute, play not an action (no haptic).
  func salute() {
    play(nil, opening: .crouch, to: stage.pose == .stamped ? .stamped : .awake, move: .salute)
  }

  func welcomeDone() {
    engine.welcomed()
    save()
  }

  func clearHint() { hint = nil }

  func seen(_ notice: Notice) {
    engine.markSeen(notice.id)
    save()
  }

  /// Stop timer from Siri, the Action button or a Control, in this process.
  func stopFromIntent() -> Int {
    let running = engine.running(now: now)
    if running.count == 1 { stop(running[0]) } else if !running.isEmpty { stopAll(running) }
    return running.count
  }

  private func commit(_ q: QueuedCommand?, haptic kind: WatchHaptic, changed: Bool = false) {
    guard q != nil || changed else { return }
    // At commit (≤ 150 ms), before anything else.
    haptic(kind)
    save()
    if let q, engine.toSend().contains(where: { $0.id == q.id }) { transport?.send(q) }
    refreshSideEffects()
  }

  private func save() {
    if persist { WatchFiles.saveLocal(engine.local) }
  }

  /// The complications, Still on it? and the notices, after any change.
  func refreshSideEffects() {
    let t = now
    if persist, WatchFiles.saveFace(engine.faceTimeline(now: t)) { reloadFaces() }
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
