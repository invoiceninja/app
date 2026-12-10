#if os(iOS)
  import ActivityKit
  import AppIntents
  import Foundation
  import Network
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

    /// How long the stopped beat holds before `end()`: the spike measured the
    /// Island collapsing ~0.2 s after a 0.8 s hold, so the stamp was barely
    /// seen; ≥ 1.5–2 s after it is drawn (~0.6 s after it is sent).
    static let stopHold: UInt64 = 2_600_000_000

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
      let block = data.flatMap { TimerSurface.parse(snapshot: $0) }
      guard
        let snapshot, snapshot.signedIn, !snapshot.tooNew,
        let block, block.enabled, !block.tooNew,
        ActivityAuthorizationInfo().areActivitiesEnabled
      else {
        await endAll()
        return
      }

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

      guard let built else {
        // Nothing runs. A summary stopped here keeps its card; its line says
        // whether the app has taken the Stop yet.
        for a in mine where a.content.state.isSummary {
          let state = a.content.state.mergingSync(queued: queued)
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

      let state = built.merging(stoppedFrom: live?.content.state, queued: queued)
      if let live {
        await live.update(ActivityContent(state: state, staleDate: state.staleDate))
      } else {
        // A new run of timers: a summary still on the Lock Screen goes —
        // once the new one is up (in the background iOS refuses it, and the
        // summary stays until the app is next in front).
        if start(state, userId: snapshot.userId) != nil {
          for a in mine { await a.end(nil, dismissalPolicy: .immediate) }
        }
      }
    }

    // MARK: From the buttons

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
      state.rows[i].stoppedAt = at
      state.rows[i].frozenAt = TimerActivityState.frozen(since: state.rows[i].since, tap: at)
      state.rows[i].sync = offline ? .offline : .syncing
      state.runningCount = max(0, state.runningCount - 1)
      await a.update(ActivityContent(state: state, staleDate: state.staleDate))
      let id = a.id
      Self.later("timer.stop") {
        try? await Task.sleep(nanoseconds: Self.stopHold)
        await TimerActivityController.shared.afterStop(id)
      }
    }

    private func afterStop(_ id: String) async {
      guard let a = A.activities.first(where: { $0.id == id }), a.activityState != .ended
      else { return }
      var state = a.content.state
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
      await replace(a, with: state)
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
    /// empties), else an update of it when iOS refuses a new one.
    private func replace(_ a: A, with state: TimerActivityState) async {
      if start(state, userId: a.attributes.userId) != nil {
        await a.end(nil, dismissalPolicy: .immediate)
      } else if a.activityState != .ended {
        await a.update(ActivityContent(state: state, staleDate: state.staleDate))
      }
    }

    @discardableResult
    private func start(_ state: TimerActivityState, userId: String) -> A? {
      do {
        let a = try A.request(
          attributes: TimerActivityAttributes(userId: userId),
          content: ActivityContent(state: state, staleDate: state.staleDate),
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
      guard let row = state.running.first else { return }
      center.getNotificationSettings { settings in
        guard
          settings.authorizationStatus == .authorized
            || settings.authorizationStatus == .provisional
        else { return }
        let content = UNMutableNotificationContent()
        content.title = state.label("timer_still_on_it")
        content.body = TimerActivityText.since(row.since, state)
        content.threadIdentifier = "timer"
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 8 * 60 * 60, repeats: false)
        center.add(UNNotificationRequest(identifier: reminderId, content: content, trigger: trigger))
      }
    }

    private static func cancelReminder() {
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
