#if os(iOS)
  import ActivityKit
  import AppIntents
  import Foundation
  import Network
  import UIKit
  import UserNotifications

  // The iPhone's Live Activity (docs/timer-everywhere.md): one activity for
  // all of the user's running timers, started, updated and ended by the app's
  // process from the snapshot's `timer` block, and its buttons.
  //
  // Compiled into BOTH the Runner and the widget extension: the extension
  // draws the activity and needs the intents' types for its buttons, and
  // because the Runner has them too, iOS runs a LiveActivityIntent's
  // perform() in the app's process (launching it in the background if it was
  // killed — with no scene, so no Flutter engine). perform() only writes a
  // command file and updates the activity; the app applies the command
  // through the outbox when Dart next runs (at once if it is running).

  @available(iOS 17.0, *)
  struct TimerActivityAttributes: ActivityAttributes {
    typealias ContentState = TimerActivityState
    /// The signed-in user: another user's sign-in ends it.
    var userId: String
  }

  /// Runs the activity. An actor, so a snapshot write and a button's tap
  /// never interleave their reads and updates.
  @available(iOS 17.0, *)
  actor TimerActivityController {
    typealias A = Activity<TimerActivityAttributes>

    static let shared = TimerActivityController()

    /// Set by the Runner: runs [work] after perform() has returned, under a
    /// background-task assertion (UIApplication isn't reachable from code the
    /// extension compiles too). Unset, a plain Task.
    nonisolated(unsafe) static var detach: ((String, @escaping () async -> Void) -> Void)?

    /// Set by the Runner: whether the app is in front. A timer that vanishes
    /// from a snapshot written in front was stopped here; in the background,
    /// somewhere else.
    nonisolated(unsafe) static var isForeground: (() -> Bool)?

    /// How long the stamped back holds before `end()`, from when it is sent:
    /// the spike measured the Island collapsing ~0.2 s after a 0.8 s hold, so
    /// the stamp was barely seen; ≥ 1.5–2 s after it is drawn (~0.6 s after
    /// it is sent).
    static let stopHold: TimeInterval = 2.6

    /// The first-of-day alert's sound: a near-silent file in the app's bundle
    /// (ios/Runner), so the Island expands without a chime.
    static let alertSound = "timer_silence.caf"

    /// The activities a move is playing on (or waiting, for the app to leave
    /// the front), each with its turn: a newer move (a Stop during a start)
    /// takes the turn, and the older one stops where it is. While a move
    /// plays, a reconcile keeps its pose.
    private var moves: [String: Int] = [:]
    private var turns = 0

    /// A start made with the app in front, where the activity is hidden: it
    /// plays when the app leaves the front, as the Island appears.
    private var waiting: (id: String, steps: [NinjaMove.Step], moving: Bool, turn: Int, at: Date)?

    /// A start that waited longer than this for the app to leave the front is
    /// old news: it cuts to the running picture instead of waking.
    static let waitsFor: TimeInterval = 10 * 60

    /// How long after the app leaves the front a start that waited for it
    /// begins (`leftFront`).
    static let islandAppears: TimeInterval = 1.0

    /// How much later Keep going's salute begins: the fresh activity's own
    /// arrival in the Island.
    static let freshAppears: TimeInterval = 2.5

    private var cast = NinjaCast(
      played: UserDefaults.standard.stringArray(forKey: TimerActivityController.castKey) ?? [])
    private static let castKey = "timerActivity.cast.played"
    private static let lastStartKey = "timerActivity.lastStartDay"

    /// How long the stopped summary stays on the Lock Screen: the Undo window.
    static let summaryFor: TimeInterval = 15 * 60

    /// The 8-hour reminder's request id (iOS ends an activity after 8 hours).
    private static let reminderId = "com.invoiceninja.admin.timer.8h"

    // MARK: From the app

    /// Brings the activity in line with the snapshot file: called after every
    /// write that says `timer: true`, and when the app comes to the front
    /// (an activity can only be started then, and iOS may have ended ours).
    func reconcile() async {
      let data = WidgetFiles.readSnapshot()
      let snapshot = data.flatMap(WidgetSnapshot.parse)
      // A start from Siri or the Task Timer Control shows from its tap,
      // before the app has applied it (docs/timer-everywhere.md § Siri and
      // the Task Timer Control); queued stops are `stopping` below.
      let block = data.flatMap { TimerSurface.parse(snapshot: $0) }.map {
        TimerIntentsCore.withPendingStarts(
          $0, starts: WidgetFiles.pendingStarts(userId: snapshot?.userId ?? ""), stopping: [],
          now: Date())
      }
      guard
        let snapshot, snapshot.signedIn, !snapshot.tooNew,
        let block, block.enabled, !block.tooNew,
        ActivityAuthorizationInfo().areActivitiesEnabled
      else {
        await endAll()
        return
      }

      // Asked before the activities are read: the actor is reentrant at an
      // await, and one between reading them and requesting a new one let two
      // reconciles (the app coming to the front, and Dart writing) each
      // request one.
      let motion = await Self.motion(block.animate)
      // Another user's activity never survives a sign-in.
      for a in A.activities where a.attributes.userId != snapshot.userId {
        await a.end(nil, dismissalPolicy: .immediate)
      }
      let mine = A.activities.filter { $0.attributes.userId == snapshot.userId }
      let live = mine.first { $0.activityState == .active || $0.activityState == .stale }
      let queued = Set(WidgetFiles.pendingStops().keys)
      let now = Date()
      let built = TimerActivityState.make(
        block: block,
        companyNames: Dictionary(
          snapshot.companies.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }),
        strings: snapshot.strings, rtl: snapshot.rtl, stopping: queued, now: now)

      guard var built else {
        Self.noteStartDay(block.lastStartDay)
        // Nothing runs. A summary stopped here keeps its card; its line says
        // whether the app has taken the Stop yet.
        for a in mine where a.content.state.isSummary {
          var state = a.content.state.mergingSync(queued: queued)
          if moves[a.id] == nil {
            state.beat = nil
            state.moving = nil
          }
          guard state != a.content.state else { continue }
          if a.activityState == .ended {
            await finish(a, state)
          } else {
            // Mid-beat: the Stop's own task ends it after the hold.
            await a.update(ActivityContent(state: state, staleDate: nil))
          }
        }
        guard let live, !live.content.state.running.isEmpty else { return }
        if live.content.state.rows.contains(where: { $0.stoppedAt != nil }) {
          // A Stop from here is mid-beat; its own task ends it.
          return
        }
        if Self.isForeground?() ?? false {
          // Stopped in the app, which is in front: nothing to say.
          await live.end(nil, dismissalPolicy: .immediate)
        } else {
          // Stopped somewhere else (the app refreshed in the background).
          var state = live.content.state
          // Noticed later: a cut to the stamped back.
          state.beat = nil
          state.moving = nil
          for i in state.rows.indices where state.rows[i].running {
            state.rows[i].elsewhere = true
            state.rows[i].frozenAt = TimerActivityState.frozen(since: state.rows[i].since, tap: now)
          }
          await live.end(
            ActivityContent(state: state, staleDate: nil),
            dismissalPolicy: .after(now.addingTimeInterval(Self.summaryFor)))
        }
        Self.cancelReminder()
        return
      }

      built.animate = motion
      var state = built.merging(stoppedFrom: live?.content.state, queued: queued)
      if let live {
        Self.noteStartDay(block.lastStartDay)
        // The move and its cue stay as the controller last sent them: a
        // reconcile never sets a move off.
        state.move = live.content.state.move
        state.cue = live.content.state.cue
        if moves[live.id] != nil {
          // Mid-move: the pose it holds, and whether its last update was
          // moving (two updates close together may be drawn as one).
          state.beat = live.content.state.beat
          state.moving = live.content.state.moving
        }
        await live.update(ActivityContent(state: state, staleDate: state.staleDate))
      } else {
        // A new run of timers: it wakes, and the first of the day says so.
        let first = Self.isFirstStart(now)
        let move =
          motion && state.rows.count == 1
          ? pick(Self.debugMove() ?? cast.next(for: .start(first: first), at: now, using: &Self.random))
          : nil
        state.beat = move?.opening
        // A summary still on the Lock Screen goes — once the new one is up
        // (in the background iOS refuses it, and the summary stays until the
        // app is next in front).
        if let a = start(state, userId: snapshot.userId) {
          for old in mine { await old.end(nil, dismissalPolicy: .immediate) }
          Self.markStarted(now)
          var steps = move?.start(alert: first) ?? []
          if move == nil && first {
            // Motion off: the alert still comes, as a confirmation, on the
            // end pose (MOTION.md rule 2).
            steps = [NinjaMove.Step(after: 0.45, alert: true)]
          }
          play(steps, on: a.id, moving: move != nil, deferInFront: true)
        }
      }
    }

    /// The app left the front: a start made there plays now, as the Island
    /// appears (`TimerActivityHost`).
    func leftFront() {
      guard let w = waiting else { return }
      waiting = nil
      guard moves[w.id] == w.turn else { return }
      var steps = w.steps
      var moving = w.moving
      // The Island takes a while to show it once the app has gone: in the
      // Simulator its first frame came 0.6–1.4 s after, and a wake sent
      // sooner had played before anyone saw it.
      if !steps.isEmpty { steps[0].after += Self.islandAppears }
      if Date().timeIntervalSince(w.at) > Self.waitsFor {
        steps = [NinjaMove.Step(after: 0)]
        moving = false
      }
      Self.later("timer.start") { [steps, moving] in
        await TimerActivityController.shared.run(steps, on: w.id, moving: moving, turn: w.turn)
      }
    }

    // MARK: Moves

    private func pick(_ move: NinjaMove) -> NinjaMove {
      UserDefaults.standard.set(cast.played, forKey: Self.castKey)
      return move
    }

    /// Plays [steps] on activity [id], detached; with the app in front and
    /// [deferInFront], once it leaves.
    private func play(_ steps: [NinjaMove.Step], on id: String, moving: Bool, deferInFront: Bool) {
      turns += 1
      let turn = turns
      guard !steps.isEmpty else {
        moves[id] = nil
        return
      }
      moves[id] = turn
      if deferInFront, Self.isForeground?() ?? false {
        waiting = (id, steps, moving, turn, Date())
        return
      }
      Self.later("timer.move") {
        await TimerActivityController.shared.run(steps, on: id, moving: moving, turn: turn)
      }
    }

    /// [moving] false: the steps are cuts to the end pose (the first-of-day
    /// alert with motion off). A step that plays a move sets it off with a
    /// new cue; every other step is a cut, and the settle (no pose, no move)
    /// changes nothing drawn (docs/timer-everywhere.md § A move plays inside
    /// one update).
    private func run(_ steps: [NinjaMove.Step], on id: String, moving: Bool, turn: Int) async {
      for (i, step) in steps.enumerated() {
        try? await Task.sleep(nanoseconds: UInt64(step.after * 1_000_000_000))
        guard moves[id] == turn,
          let a = A.activities.first(where: { $0.id == id }),
          a.activityState == .active || a.activityState == .stale
        else { return }
        // In the Simulator only: the move's update never sent, as if the
        // system had dropped it, to see that the rest still ends at rest.
        if step.plays != nil, Self.simDrops { continue }
        var state = a.content.state
        state.beat = moving ? step.beat : nil
        if moving, let move = step.plays {
          state.move = move
          state.cue = (state.cue ?? 0) + 1
          state.moving = true
        } else {
          state.moving = nil
        }
        let content = ActivityContent(state: state, staleDate: state.staleDate)
        if step.alert {
          let row = state.running.first
          await a.update(
            content,
            alertConfiguration: AlertConfiguration(
              title: LocalizedStringResource(stringLiteral: state.label("timer_started")),
              body: LocalizedStringResource(
                stringLiteral: row.map { TimerActivityText.since($0.since, state) } ?? ""),
              sound: .named(Self.alertSound)))
        } else {
          await a.update(content)
        }
        if i == steps.count - 1, moves[id] == turn { moves[id] = nil }
      }
    }

    /// Animate the Icon (the snapshot's `animate`), unless Reduce Motion is
    /// on: checked here before anything is sent, and again by the view.
    private static func motion(_ animate: Bool) async -> Bool {
      guard animate else { return false }
      return await MainActor.run { !UIAccessibility.isReduceMotionEnabled }
    }

    /// The same, at a button's tap: the snapshot as it is now.
    private static func motionNow() async -> Bool {
      let block = WidgetFiles.readSnapshot().flatMap { TimerSurface.parse(snapshot: $0) }
      return await motion(block?.animate ?? true)
    }

    nonisolated(unsafe) private static var random = SystemRandomNumberGenerator()

    /// The first start of the day: the device's day differs from the last
    /// start it knows of — its own, or one the snapshot reported (decision
    /// D6, docs/timer-everywhere.md § The first start of the day).
    private static func isFirstStart(_ now: Date) -> Bool {
      #if targetEnvironment(simulator)
        if UserDefaults.standard.bool(forKey: "timerActivity.sim.first") { return true }
      #endif
      return (UserDefaults.standard.string(forKey: lastStartKey) ?? "") < WidgetText.iso(now)
    }

    private static func markStarted(_ now: Date) {
      UserDefaults.standard.set(WidgetText.iso(now), forKey: lastStartKey)
    }

    /// A start the snapshot knows of (in the app, on another device, with the
    /// activity off) counts, read whenever no start is being made.
    private static func noteStartDay(_ day: String) {
      let known = UserDefaults.standard.string(forKey: lastStartKey) ?? ""
      if day > known { UserDefaults.standard.set(day, forKey: lastStartKey) }
    }

    /// In the Simulator only, to record each move: `timerActivity.sim.start`
    /// and `timerActivity.sim.stop` force those moves, and
    /// `timerActivity.sim.first` makes every start the day's first.
    private static func debugMove(stop: Bool = false) -> NinjaMove? {
      #if targetEnvironment(simulator)
        let key = stop ? "timerActivity.sim.stop" : "timerActivity.sim.start"
        return UserDefaults.standard.string(forKey: key).flatMap(NinjaMove.init(rawValue:))
      #else
        return nil
      #endif
    }

    /// In the Simulator only: `timerActivity.sim.drop` leaves out every
    /// move's own update, as if the system had dropped it (a stop's wink is
    /// merged into its stamped back), to record that a move still ends at
    /// rest.
    private static var simDrops: Bool {
      #if targetEnvironment(simulator)
        UserDefaults.standard.bool(forKey: "timerActivity.sim.drop")
      #else
        false
      #endif
    }

    // MARK: From the buttons

    /// Stop all (Siri's Stop My Timer, the Task Timer Control): one queued
    /// `stopAll` for [timers] (D8), then each shown stopped at the tap — a
    /// cut, as a stop of several timers is — and after the hold the summary
    /// or the timers left. False when the command could not be written, and
    /// then nothing is shown stopped.
    /// [stopAt]: Stop My Timer At's chosen end, which the rows show and the
    /// command carries; the tap otherwise.
    @discardableResult
    func stopAll(
      userId: String, timers: [TimerIntentsCore.TimerRef], source: TimerIntentsCore.Source,
      stopAt: Date? = nil
    ) async -> Bool {
      guard !timers.isEmpty else { return false }
      let tap = Date()
      let at = min(stopAt ?? tap, tap)
      do {
        try WidgetFiles.queueCommand(
          TimerIntentsCore.stopAllCommand(
            userId: userId, timers: timers, at: tap, source: source, stopAt: stopAt))
      } catch {
        return false
      }
      Self.tellTheApp()
      let offline = await Self.isOffline()
      for a in A.activities where a.attributes.userId == userId && a.activityState != .ended {
        var state = a.content.state
        var stopped = 0
        for i in state.rows.indices where state.rows[i].running {
          let row = state.rows[i]
          guard
            timers.contains(where: {
              $0.companyId == row.companyId && $0.taskId == row.taskId
                && $0.runningSince == Int64(row.sinceMs)
            })
          else { continue }
          state.rows[i].stoppedAt = at
          state.rows[i].frozenAt = TimerActivityState.frozen(since: row.since, tap: at)
          state.rows[i].sync = offline ? .offline : .syncing
          stopped += 1
        }
        guard stopped > 0 else { continue }
        state.runningCount = max(0, state.runningCount - stopped)
        state.beat = nil
        state.moving = nil
        turns += 1
        moves[a.id] = nil
        if waiting?.id == a.id { waiting = nil }
        await a.update(ActivityContent(state: state, staleDate: state.staleDate))
        let id = a.id
        Self.later("timer.stopAll") {
          try? await Task.sleep(nanoseconds: UInt64(Self.stopHold * 1_000_000_000))
          await TimerActivityController.shared.afterStopAll(id)
        }
      }
      return true
    }

    private func afterStopAll(_ id: String) async {
      guard moves[id] == nil else { return }
      await afterStop(id)
    }

    /// Stop: the command first (at the tap's time), then the stopped beat,
    /// then — detached, after the hold — the summary or the remaining timers.
    func stop(userId: String, companyId: String, taskId: String, runningSince: Int) async {
      let at = Date()
      try? WidgetFiles.queueCommand(
        TimerCommand.stop(
          userId: userId, companyId: companyId, taskId: taskId, runningSince: runningSince,
          at: at))
      Self.tellTheApp()
      guard
        let found = find(companyId: companyId, taskId: taskId, runningSince: runningSince)
      else { return }
      let (a, i) = found
      let offline = await Self.isOffline()
      var state = a.content.state
      let row = state.rows[i]
      // Stop now, from "Still on it?", breathes out.
      let asked = state.askingRow?.sinceMs == row.sinceMs && (row.stillOnItAt.map { $0 <= at } ?? false)
      state.rows[i].stoppedAt = at
      state.rows[i].frozenAt = TimerActivityState.frozen(since: row.since, tap: at)
      state.rows[i].sync = offline ? .offline : .syncing
      state.runningCount = max(0, state.runningCount - 1)
      state.animate = await Self.motionNow()
      // The meaning first: the clock frozen and greyed, with the wink (or
      // the breath out); the stamped back follows. Several timers: a cut.
      var move: NinjaMove?
      if state.animate, state.rows.count == 1 {
        move =
          asked
          ? .exhale
          : pick(
            Self.debugMove(stop: true)
              ?? cast.next(for: .stopped(after: at.timeIntervalSince(row.since)), at: at, using: &Self.random))
      }
      turns += 1
      let turn = turns
      moves[a.id] = move == nil ? nil : turn
      if waiting?.id == a.id { waiting = nil }
      // The wink (or the breath out) plays whole in this one update, to a
      // whole, upright pose it holds until the stamped back; with no move,
      // a cut to the stamped back.
      state.beat = move?.opening
      // In the Simulator, `timerActivity.sim.drop` leaves the move out of
      // this update and plays it in the next, as if the system had merged
      // the two.
      let dropped = move != nil && Self.simDrops
      if let move, !dropped {
        state.move = move
        state.cue = (state.cue ?? 0) + 1
        state.moving = true
      } else {
        state.moving = nil
      }
      await a.update(ActivityContent(state: state, staleDate: state.staleDate))
      let id = a.id
      Self.later("timer.stop") {
        await TimerActivityController.shared.stamp(id, move: move, turn: turn, dropped: dropped)
      }
    }

    /// The stop's second update, `stampAfter` later: the stamped back, the
    /// stopped state's own picture (it keeps the move, so nothing else
    /// moves), then — after the hold — the summary.
    private func stamp(_ id: String, move: NinjaMove?, turn: Int, dropped: Bool) async {
      if let move {
        try? await Task.sleep(nanoseconds: UInt64(move.stampAfter * 1_000_000_000))
        if moves[id] == turn, let a = A.activities.first(where: { $0.id == id }),
          a.activityState != .ended
        {
          var state = a.content.state
          state.beat = nil
          state.moving = true
          if dropped {
            state.move = move
            state.cue = (state.cue ?? 0) + 1
          }
          await a.update(ActivityContent(state: state, staleDate: state.staleDate))
        }
      }
      try? await Task.sleep(nanoseconds: UInt64(Self.stopHold * 1_000_000_000))
      if moves[id] == turn { moves[id] = nil }
      await afterStop(id)
    }

    private func afterStop(_ id: String) async {
      guard let a = A.activities.first(where: { $0.id == id }), a.activityState != .ended
      else { return }
      var state = a.content.state
      state.beat = nil
      state.moving = nil
      let queued = Set(WidgetFiles.pendingStops().keys)
      if state.running.isEmpty {
        Self.cancelReminder()
        await finish(a, state.mergingSync(queued: queued))
      } else {
        // Others still run: the stopped one goes, they stay.
        state.rows.removeAll { !$0.running }
        await a.update(ActivityContent(state: state, staleDate: state.staleDate))
      }
    }

    /// Keep going: recorded for the app, and a fresh activity, so iOS's
    /// 8-hour limit starts again from now.
    func keepGoing(userId: String, companyId: String, taskId: String, runningSince: Int) async {
      let at = Date()
      try? WidgetFiles.queueCommand(
        TimerCommand.keepGoing(
          userId: userId, companyId: companyId, taskId: taskId, runningSince: runningSince,
          at: at))
      Self.tellTheApp()
      guard
        let found = find(companyId: companyId, taskId: taskId, runningSince: runningSince)
      else { return }
      let (a, i) = found
      var state = a.content.state
      state.rows[i].stillOnItAt = state.stillOnItAfter.map { at.addingTimeInterval(TimeInterval($0)) }
      // At your service: the fresh activity salutes.
      state.animate = await Self.motionNow()
      let salute = state.animate && state.rows.count == 1
      state.beat = salute ? NinjaMove.salute.opening : nil
      state.moving = nil
      if let fresh = await replace(a, with: state), salute {
        // In the Simulator the Island emptied for ~3 s while the fresh
        // activity took the old one's place: the salute waits for it.
        var steps = NinjaMove.salute.start(alert: false)
        steps[0].after += Self.freshAppears
        play(steps, on: fresh.id, moving: true, deferInFront: false)
      }
    }

    /// Undo Stop: the session goes on as if never stopped, in a fresh
    /// activity when the summary has already ended.
    func undoStop(
      userId: String, companyId: String, taskId: String, runningSince: Int, stoppedAt: Int
    ) async {
      let at = Date()
      guard at.timeIntervalSince1970 * 1000 - Double(stoppedAt) <= Self.summaryFor * 1000 else {
        return
      }
      try? WidgetFiles.queueCommand(
        TimerCommand.undoStop(
          userId: userId, companyId: companyId, taskId: taskId, runningSince: runningSince,
          stoppedAt: stoppedAt, at: at))
      Self.tellTheApp()
      guard
        let found = find(
          companyId: companyId, taskId: taskId, runningSince: runningSince, stopped: true)
      else { return }
      let (a, i) = found
      var state = a.content.state
      state.rows[i].stoppedAt = nil
      state.rows[i].frozenAt = nil
      state.rows[i].sync = nil
      state.rows.removeAll { !$0.running }
      state.runningCount = max(state.runningCount, 0) + 1
      // Today was frozen with the stop; as of now it can't be one countup.
      state.todayStart = nil
      state.todayValue = nil
      state.beat = nil
      state.moving = nil
      await replace(a, with: state)
    }

    // MARK: Helpers

    private func find(companyId: String, taskId: String, runningSince: Int, stopped: Bool = false)
      -> (A, Int)?
    {
      for a in A.activities.reversed() {
        if let i = a.content.state.rows.firstIndex(where: {
          $0.companyId == companyId && $0.taskId == taskId && $0.sinceMs == runningSince
            && $0.running != stopped
        }) {
          return (a, i)
        }
      }
      return nil
    }

    /// A new activity in place of [a] (new first, so the Island never
    /// empties), else an update of it when iOS refuses a new one; the one
    /// that now shows.
    @discardableResult
    private func replace(_ a: A, with state: TimerActivityState) async -> A? {
      moves[a.id] = nil
      var state = state
      // A fresh activity has played no move.
      (state.move, state.cue) = (nil, nil)
      if let fresh = start(state, userId: a.attributes.userId) {
        await a.end(nil, dismissalPolicy: .immediate)
        return fresh
      } else if a.activityState != .ended {
        await a.update(ActivityContent(state: state, staleDate: state.staleDate))
        return a
      }
      return nil
    }

    @discardableResult
    private func start(_ state: TimerActivityState, userId: String) -> A? {
      do {
        // A staleDate already past is left out: in the Simulator a request
        // carrying one put nothing on screen. The views draw the question
        // anyway once `asOf` is past it (`TimerFace`).
        let stale = state.staleDate.flatMap { $0 > Date() ? $0 : nil }
        let a = try A.request(
          attributes: TimerActivityAttributes(userId: userId),
          content: ActivityContent(state: state, staleDate: stale),
          pushType: nil)
        Self.scheduleReminder(state)
        return a
      } catch {
        // Not in front (and not from an intent), or Live Activities are off:
        // the next time the app comes to the front tries again.
        return nil
      }
    }

    /// Ends [a] on [state]: the summary stays on the Lock Screen for the
    /// Undo window (from the stop), then goes.
    private func finish(_ a: A, _ state: TimerActivityState) async {
      var state = state
      state.beat = nil
      state.moving = nil
      let stoppedAt = state.rows.compactMap(\.stoppedAt).max() ?? Date()
      await a.end(
        ActivityContent(state: state, staleDate: nil),
        dismissalPolicy: .after(stoppedAt.addingTimeInterval(Self.summaryFor)))
    }

    private func endAll() async {
      for a in A.activities { await a.end(nil, dismissalPolicy: .immediate) }
      Self.cancelReminder()
    }

    private static func later(_ name: String, _ work: @escaping () async -> Void) {
      if let detach { detach(name, work) } else { Task { await work() } }
    }

    /// The app, if it is running, applies the command at once
    /// (`HomeWidgetsBridge` listens for this).
    private static func tellTheApp() {
      CFNotificationCenterPostNotification(
        CFNotificationCenterGetDarwinNotifyCenter(),
        CFNotificationName(WidgetFiles.commandsQueuedNotification as CFString),
        nil, nil, true)
    }

    /// Whether there was no network at the tap ("Syncs when online").
    private static func isOffline() async -> Bool {
      await withCheckedContinuation { done in
        let monitor = NWPathMonitor()
        let queue = DispatchQueue(label: "com.invoiceninja.admin.timer.path")
        var answered = false
        let answer = { (offline: Bool) in
          queue.async {
            guard !answered else { return }
            answered = true
            monitor.cancel()
            done.resume(returning: offline)
          }
        }
        monitor.pathUpdateHandler = { answer($0.status != .satisfied) }
        monitor.start(queue: queue)
        // Unknown in time: say "Syncing", the hopeful line.
        queue.asyncAfter(deadline: .now() + 0.3) { answer(false) }
      }
    }

    /// iOS ends an activity after 8 hours. Where the user already lets the
    /// app notify, a local notification says so at that moment; a tap opens
    /// the app, which starts a fresh activity. The app never asks for the
    /// permission for this.
    private static func scheduleReminder(_ state: TimerActivityState) {
      let center = UNUserNotificationCenter.current()
      center.removePendingNotificationRequests(withIdentifiers: [reminderId])
      UserDefaults.standard.removeObject(forKey: leftToWatchKey)
      guard let row = state.running.first else { return }
      let title = state.label("timer_still_on_it")
      let body = TimerActivityText.since(row.since, state)
      let fireAt = Date().addingTimeInterval(8 * 60 * 60)
      // A watch app that has proven alive asks "Still on it?" itself: one
      // owner per notification (docs/watch-apps.md, decision D11). Kept
      // here, to be put back should the watch app go (`restoreReminder`).
      // The Live Activity still asks silently at its staleDate.
      let block = WidgetFiles.readSnapshot().flatMap { TimerSurface.parse(snapshot: $0) }
      if WatchReminderPolicy.leaveToWatch(block: block, heardAt: WidgetFiles.watchHeardAt(), now: Date()) {
        UserDefaults.standard.set(
          ["fireAt": fireAt.timeIntervalSince1970, "title": title, "body": body], forKey: leftToWatchKey)
        return
      }
      add(title: title, body: body, fireAt: fireAt)
    }

    private static func add(title: String, body: String, fireAt: Date) {
      let center = UNUserNotificationCenter.current()
      let wait = fireAt.timeIntervalSinceNow
      guard wait > 1 else { return }
      center.getNotificationSettings { settings in
        guard
          settings.authorizationStatus == .authorized
            || settings.authorizationStatus == .provisional
        else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.threadIdentifier = "timer"
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)
        center.add(UNNotificationRequest(identifier: reminderId, content: content, trigger: trigger))
      }
    }

    /// The watch app went (or stopped answering): the reminder left to it is
    /// scheduled after all, for the moment it was due.
    static func restoreReminder() {
      guard
        let kept = UserDefaults.standard.dictionary(forKey: leftToWatchKey),
        let fireAt = (kept["fireAt"] as? Double).map(Date.init(timeIntervalSince1970:)),
        let title = kept["title"] as? String, let body = kept["body"] as? String
      else { return }
      UserDefaults.standard.removeObject(forKey: leftToWatchKey)
      add(title: title, body: body, fireAt: fireAt)
    }

    /// The reminder a watch app was trusted with (`scheduleReminder`).
    private static let leftToWatchKey = "timerActivity.reminderLeftToWatch"

    private static func cancelReminder() {
      UserDefaults.standard.removeObject(forKey: leftToWatchKey)
      UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [
        reminderId
      ])
    }
  }

  extension TimerActivityState {
    /// The stopped rows' lines once the app has taken their Stop.
    func mergingSync(queued: Set<String>) -> TimerActivityState {
      var out = self
      for i in out.rows.indices where out.rows[i].sync == .syncing || out.rows[i].sync == .offline {
        if !queued.contains(WidgetFiles.stopKey(out.rows[i].taskId, out.rows[i].since)) {
          out.rows[i].sync = .done
        }
      }
      return out
    }
  }

  /// Text both the extension and the app's reminder use.
  enum TimerActivityText {
    /// "Since 9:42 AM", or "Since yesterday 11:40 PM" across midnight.
    static func since(_ date: Date, _ state: TimerActivityState, now: Date = Date()) -> String {
      let time = date.formatted(date: .omitted, time: .shortened)
      let key = Calendar.current.isDate(date, inSameDayAs: now) ? "timer_since" : "timer_since_yesterday"
      return WidgetText.fill(state.label(key), ["time": time])
    }
  }

  // MARK: - The buttons

  @available(iOS 17.0, *)
  struct TimerActivityStopIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Stop timer"
    static var isDiscoverable = false

    @Parameter(title: "User") var userId: String
    @Parameter(title: "Company") var companyId: String
    @Parameter(title: "Task") var taskId: String
    @Parameter(title: "Running since") var runningSince: Int

    init() {}

    init(userId: String, row: TimerActivityState.Row) {
      self.userId = userId
      companyId = row.companyId
      taskId = row.taskId
      runningSince = row.sinceMs
    }

    func perform() async throws -> some IntentResult {
      guard !userId.isEmpty, !companyId.isEmpty, !taskId.isEmpty, runningSince > 0 else {
        return .result()
      }
      await TimerActivityController.shared.stop(
        userId: userId, companyId: companyId, taskId: taskId, runningSince: runningSince)
      return .result()
    }
  }

  @available(iOS 17.0, *)
  struct TimerActivityKeepGoingIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Keep going"
    static var isDiscoverable = false

    @Parameter(title: "User") var userId: String
    @Parameter(title: "Company") var companyId: String
    @Parameter(title: "Task") var taskId: String
    @Parameter(title: "Running since") var runningSince: Int

    init() {}

    init(userId: String, row: TimerActivityState.Row) {
      self.userId = userId
      companyId = row.companyId
      taskId = row.taskId
      runningSince = row.sinceMs
    }

    func perform() async throws -> some IntentResult {
      guard !userId.isEmpty, !companyId.isEmpty, !taskId.isEmpty, runningSince > 0 else {
        return .result()
      }
      await TimerActivityController.shared.keepGoing(
        userId: userId, companyId: companyId, taskId: taskId, runningSince: runningSince)
      return .result()
    }
  }

  @available(iOS 17.0, *)
  struct TimerActivityUndoStopIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Undo"
    static var isDiscoverable = false

    @Parameter(title: "User") var userId: String
    @Parameter(title: "Company") var companyId: String
    @Parameter(title: "Task") var taskId: String
    @Parameter(title: "Running since") var runningSince: Int
    @Parameter(title: "Stopped at") var stoppedAt: Int

    init() {}

    init(userId: String, row: TimerActivityState.Row) {
      self.userId = userId
      companyId = row.companyId
      taskId = row.taskId
      runningSince = row.sinceMs
      stoppedAt = row.stoppedAt.map(TimerCommand.ms) ?? 0
    }

    func perform() async throws -> some IntentResult {
      guard
        !userId.isEmpty, !companyId.isEmpty, !taskId.isEmpty, runningSince > 0, stoppedAt > 0
      else { return .result() }
      await TimerActivityController.shared.undoStop(
        userId: userId, companyId: companyId, taskId: taskId, runningSince: runningSince,
        stoppedAt: stoppedAt)
      return .result()
    }
  }
#endif
