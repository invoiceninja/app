#if os(iOS)
  import AppIntents
  import Foundation
  import WidgetKit

  // Siri, the App Shortcuts and the Task Timer Control
  // (docs/timer-everywhere.md § Siri and the Task Timer Control).
  //
  // Compiled into BOTH the Runner and the widget extension, like
  // TimerActivity.swift: because the Runner has them, iOS runs these
  // LiveActivityIntents in the app's process — launched in the background
  // with no scene, so no Flutter engine — where a start may begin the Live
  // Activity. The extension needs only the Control's intent and value; the
  // Siri intents are the Runner's alone (`HOME_WIDGETS_EXTENSION`, set by
  // HomeWidgets.xcconfig). None holds a token or touches the network: each
  // queues a command that only the app's own code applies, through the
  // outbox, when Dart next runs (at once if it is running). What they decide
  // is `TimerIntentsCore`, which the native tests run.

  @available(iOS 17.0, *)
  enum TimerIntents {
    /// Set by the Runner: hands an `invoiceninja://app/…` link to the app
    /// (app_links), once an intent has brought the app to the front.
    nonisolated(unsafe) static var openLink: ((URL) async -> Void)?

    /// The Control's kind, for its reloads.
    static let controlKind = "com.invoiceninja.admin.control.taskTimer"

    /// The snapshot as the intents read it: what is queued counts already.
    static func context(now: Date = Date()) -> TimerIntentsCore.Context {
      let data = WidgetFiles.readSnapshot()
      let snapshot = data.flatMap(WidgetSnapshot.parse)
      let raw = data.flatMap { TimerSurface.parse(snapshot: $0) }
      let stops = WidgetFiles.pendingStops()
      let starts = WidgetFiles.pendingStarts(userId: snapshot?.userId ?? "")
      let block = raw.map {
        TimerIntentsCore.withPendingStarts(
          $0, starts: starts, stopping: Set(stops.keys), now: now)
      }
      return TimerIntentsCore.Context(
        signedIn: snapshot?.signedIn ?? false, tooNew: snapshot?.tooNew ?? false,
        userId: snapshot?.userId ?? "", block: block, strings: snapshot?.strings ?? [:],
        appLock: snapshot?.appLock ?? false,
        stopped: TimerIntentsCore.stoppedSpans(raw, stops: stops, starts: starts))
    }

    /// Queues a start in place and shows it on the Live Activity (when it is
    /// on) and the Control. False when the command could not be written.
    static func startHere(
      _ c: TimerIntentsCore.Context, companyId: String, taskId: String, pin: String,
      source: TimerIntentsCore.Source
    ) async -> Bool {
      do {
        try WidgetFiles.queueCommand(
          TimerIntentsCore.quickStartCommand(
            userId: c.userId, companyId: companyId, taskId: taskId, pin: pin, at: Date(),
            source: source))
      } catch {
        return false
      }
      tellTheApp()
      await TimerActivityController.shared.reconcile()
      reloadControl()
      return true
    }

    /// The open-the-app start: the app opens the task and starts it there,
    /// asking its booking question (`startFromWidget`). Queued only once the
    /// app is coming forward, so a start the user didn't continue is never
    /// applied later.
    static func startInApp(
      _ c: TimerIntentsCore.Context, companyId: String, taskId: String, pin: String
    ) {
      try? WidgetFiles.queueCommand(
        TimerIntentsCore.startCommand(
          userId: c.userId, companyId: companyId, taskId: taskId, pin: pin, at: Date()))
      tellTheApp()
    }

    /// False when the command could not be written.
    static func stopAll(
      _ c: TimerIntentsCore.Context, _ timers: [TimerIntentsCore.TimerRef],
      source: TimerIntentsCore.Source, stopAt: Date? = nil
    ) async -> Bool {
      let queued = await TimerActivityController.shared.stopAll(
        userId: c.userId, timers: timers, source: source, stopAt: stopAt)
      reloadControl()
      return queued
    }

    /// The Tasks list, where a task is chosen (as the Live Activity's
    /// Switch… opens it).
    static func openTasks() async {
      guard let url = URL(string: "invoiceninja://app/tasks") else { return }
      await openLink?(url)
    }

    static func reloadControl() {
      if #available(iOS 18.0, *) {
        ControlCenter.shared.reloadControls(ofKind: controlKind)
      }
    }

    /// The app, if it is running, applies the command at once.
    static func tellTheApp() {
      CFNotificationCenterPostNotification(
        CFNotificationCenterGetDarwinNotifyCenter(),
        CFNotificationName(WidgetFiles.commandsQueuedNotification as CFString),
        nil, nil, true)
    }

    /// The reply as it is (interpolated, so it is never a catalog key).
    static func dialog(_ text: String) -> IntentDialog {
      IntentDialog("\(text)")
    }
  }

  // MARK: - Siri and the Shortcuts app (the Runner only)

  #if !HOME_WIDGETS_EXTENSION
    /// Brings the app forward to finish there: iOS 26's `continueInForeground`
    /// (`supportedModes`), before it `ForegroundContinuableIntent`'s error —
    /// both documented for Siri and the Shortcuts app.
    @available(iOS 17.0, *)
    extension ForegroundContinuableIntent {
      /// Before iOS 26 this throws, and the system asks, then runs [then] in
      /// the app; on 26 it returns once the app is in front.
      func continueInApp(
        _ dialog: IntentDialog?, then: @escaping @MainActor () async -> Void
      ) async throws {
        if #available(iOS 26.0, *) {
          try await continueInForeground(dialog, alwaysConfirm: true)
          await then()
        } else {
          throw needsToContinueInForegroundError(dialog) { await then() }
        }
      }

      /// Runs [start]: in place, else in the app. Returns what Siri says
      /// after it: empty when the reply was already the prompt that brought
      /// the app forward, so it is said once.
      func run(_ start: TimerIntentsCore.Start, _ c: TimerIntentsCore.Context) async throws
        -> String
      {
        let reply = TimerIntentsCore.reply(to: start, c)
        switch start {
        case .quick(let company, let task, let pin, _, _):
          let queued = await TimerIntents.startHere(
            c, companyId: company, taskId: task, pin: pin, source: .siri)
          return queued ? reply : TimerIntentsCore.failed(c)
        case .booked(let company, let task, let pin, _, _),
          .cannot(let company, let task, let pin, _),
          .expired(let company, let task, let pin, _):
          try await continueInApp(TimerIntents.dialog(reply)) {
            TimerIntents.startInApp(c, companyId: company, taskId: task, pin: pin)
          }
          return ""
        case .choose:
          try await continueInApp(TimerIntents.dialog(reply)) {
            await TimerIntents.openTasks()
          }
          return ""
        case .pinUnavailable, .running, .unavailable:
          return reply
        }
      }
    }

    /// "Start my timer in Invoice Ninja": `recent[0]`, in place when the app
    /// worked out a quick start for it, else in the app; never a second timer.
    @available(iOS 17.0, *)
    struct StartMyTimerIntent: LiveActivityIntent, ForegroundContinuableIntent {
      static var title: LocalizedStringResource = "Start My Timer"
      static var description = IntentDescription("Resumes the task you worked on last.")
      static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

      // Computed, not Apple's `static let`: a stored property can't carry
      // the iOS 26 availability this iOS 17 target needs.
      @available(iOS 26.0, *)
      static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

      init() {}

      func perform() async throws -> some IntentResult & ProvidesDialog {
        let c = TimerIntents.context()
        let reply = try await run(TimerIntentsCore.resume(c, now: Date()), c)
        return .result(dialog: TimerIntents.dialog(reply))
      }
    }

    /// A pinned timer (docs/pinned-timers.md) as Siri knows it: the active
    /// company's pins in the snapshot, none under App Lock.
    @available(iOS 17.0, *)
    struct PinnedTimerEntity: AppEntity {
      /// The pin's id in the app's pin store.
      var id: String
      var title: String

      static var typeDisplayRepresentation: TypeDisplayRepresentation = "Pinned Timer"
      static var defaultQuery = PinnedTimerQuery()

      var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
    }

    @available(iOS 17.0, *)
    struct PinnedTimerQuery: EntityQuery {
      private func all() -> [PinnedTimerEntity] {
        guard let block = TimerIntents.context().block else { return [] }
        return block.pins.map { PinnedTimerEntity(id: $0.pin, title: $0.title) }
      }

      func entities(for identifiers: [PinnedTimerEntity.ID]) async throws -> [PinnedTimerEntity] {
        let known = all()
        // A pin no longer offered keeps its id, so the start says it isn't
        // available rather than starting another.
        return identifiers.map { id in
          known.first { $0.id == id } ?? PinnedTimerEntity(id: id, title: "")
        }
      }

      func suggestedEntities() async throws -> [PinnedTimerEntity] { all() }
    }

    /// "Start <pin> in Invoice Ninja": the pin's task with its description and
    /// Billable, which the app reads from its own pin store.
    @available(iOS 17.0, *)
    struct StartPinnedTimerIntent: LiveActivityIntent, ForegroundContinuableIntent {
      static var title: LocalizedStringResource = "Start a Pinned Timer"
      static var description = IntentDescription("Starts one of your pinned timers.")
      static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

      // Computed, not Apple's `static let`: a stored property can't carry
      // the iOS 26 availability this iOS 17 target needs.
      @available(iOS 26.0, *)
      static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

      @Parameter(title: "Pinned timer") var pin: PinnedTimerEntity

      init() {}

      func perform() async throws -> some IntentResult & ProvidesDialog {
        let c = TimerIntents.context()
        let reply = try await run(TimerIntentsCore.pin(c, id: pin.id, now: Date()), c)
        return .result(dialog: TimerIntents.dialog(reply))
      }
    }

    /// "Stop my timer in Invoice Ninja": every own timer, as the Control's
    /// press while running (D8).
    @available(iOS 17.0, *)
    struct StopMyTimerIntent: LiveActivityIntent {
      static var title: LocalizedStringResource = "Stop My Timer"
      static var description = IntentDescription("Stops your running timers.")
      /// Runs on a locked phone, as the Live Activity's Stop does, so a
      /// "when I leave work" automation can stop the timer: a stop only ends
      /// the clock, and its reply names a task only with the Live Activity on
      /// and Show names, as the Lock Screen does (`speaksNamesLocked`,
      /// docs/timer-everywhere.md).
      static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

      init() {}

      func perform() async throws -> some IntentResult & ProvidesDialog {
        let c = TimerIntents.context()
        let stop = TimerIntentsCore.stop(c)
        var queued = true
        if case .stop(let timers, _, _) = stop {
          queued = await TimerIntents.stopAll(c, timers, source: .siri)
        }
        return .result(
          dialog: TimerIntents.dialog(
            TimerIntentsCore.stopReply(stop, c, at: Date(), queued: queued)))
      }
    }

    /// "I forgot to stop my timer": a Shortcuts action (no phrase), every
    /// own timer stopped at a chosen time, as a watch's "Stopped at…". The
    /// app clamps the time to each entry when it applies the stop.
    @available(iOS 17.0, *)
    struct StopMyTimerAtIntent: LiveActivityIntent {
      static var title: LocalizedStringResource = "Stop My Timer At"
      static var description = IntentDescription(
        "Stops your running timers at the time you choose, for a timer you forgot to stop.")
      static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

      @Parameter(title: "Time", kind: .time) var time: Date

      static var parameterSummary: some ParameterSummary {
        Summary("Stop my timer at \(\.$time)")
      }

      init() {}

      func perform() async throws -> some IntentResult & ProvidesDialog {
        let c = TimerIntents.context()
        let now = Date()
        // A time-only pick is today's; one later than now meant yesterday's.
        let when = TimerIntentsCore.pastMoment(time, now: now)
        let stop = TimerIntentsCore.stop(c, at: when, now: now)
        var queued = true
        if case .stop(let timers, _, _, _, let at) = stop {
          queued = await TimerIntents.stopAll(c, timers, source: .siri, stopAt: at)
        }
        return .result(
          dialog: TimerIntents.dialog(
            TimerIntentsCore.stopAtReply(stop, c, queued: queued, now: now)))
      }
    }

    /// "How long have I worked today in Invoice Ninja": today's tracked time
    /// across the user's own tasks, from the timer block; the duration for
    /// Shortcuts.
    @available(iOS 17.0, *)
    struct TimeTodayIntent: AppIntent {
      static var title: LocalizedStringResource = "Time Tracked Today"
      static var description = IntentDescription("Says how long you've tracked today.")
      static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

      init() {}

      func perform() async throws
        -> some IntentResult & ReturnsValue<Measurement<UnitDuration>?> & ProvidesDialog
      {
        let answer = SiriAnswers.today(TimerIntents.context(), now: Date())
        return .result(
          value: answer.seconds.map { Measurement(value: Double($0), unit: UnitDuration.seconds) },
          dialog: TimerIntents.dialog(answer.text))
      }
    }
  #endif

  // MARK: - The Task Timer Control (iOS 18)

  /// What the Control draws: its mode, and the word for it in the app's
  /// language. It never names a task.
  @available(iOS 18.0, *)
  struct TaskTimerValue {
    var mode: TimerIntentsCore.Mode
    var text: String

    static func current() -> TaskTimerValue {
      let c = TimerIntents.context()
      let mode = TimerIntentsCore.mode(c, now: Date())
      let text =
        switch mode {
        case .resume: c.string("resume", "Resume")
        case .choose: c.string("timer_choose_task", "Choose task")
        case .running: c.string("running", "Running")
        }
      return TaskTimerValue(mode: mode, text: text)
    }
  }

  @available(iOS 18.0, *)
  struct TaskTimerValueProvider: ControlValueProvider {
    var previewValue: TaskTimerValue { TaskTimerValue(mode: .resume, text: "Resume") }

    func currentValue() async throws -> TaskTimerValue { .current() }
  }

  /// The app brought to the front on a link: New Invoice's and New Task's
  /// press, and what a Task Timer press it can't do in place opens.
  /// `openAppWhenRun`, compiled into the app and the extension (Apple's rule
  /// for a control that opens its app), so it runs in the app's process and
  /// hands the link to the deep-link pipeline once the app is in front. An
  /// `OpenURLIntent` of the `invoiceninja://` link did nothing on iOS 26.6:
  /// the app was launched suspended, in the background.
  @available(iOS 18.0, *)
  struct OpenInAppIntent: AppIntent {
    static var title: LocalizedStringResource = "Open in Invoice Ninja"
    static var isDiscoverable = false
    static var openAppWhenRun = true

    @Parameter(title: "Link") var link: String

    init() {}
    init(_ url: URL) { link = url.absoluteString }

    func perform() async throws -> some IntentResult {
      if let url = URL(string: link), url.scheme == "invoiceninja" {
        await TimerIntents.openLink?(url)
      }
      return .result()
    }
  }

  /// The Control's press. On (Resume) starts `recent[0]` in place; off
  /// (Running) stops every own timer. A press it can't do in place (Choose
  /// task, a booking, a task that can't start here, no snapshot yet) opens
  /// the app from iOS 18.2 (`.result(opensIntent:)`, the same result type
  /// as `.result()`): the task's own record, or the Tasks list. It never
  /// queues a start for that. On 18.0 and 18.1 such a press does nothing.
  /// A press that no longer matches (a stale Control) does nothing.
  @available(iOS 18.0, *)
  struct TaskTimerToggleIntent: SetValueIntent, LiveActivityIntent {
    static var title: LocalizedStringResource = "Task Timer"
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    static var isDiscoverable = false

    @Parameter(title: "Running") var value: Bool

    init() {}

    /// `& OpensIntent`, though most presses open nothing: iOS checks the
    /// result against the declared type (its metadata's `outputFlags`), and
    /// dropped every `opensIntent` of a plain `some IntentResult` with
    /// "perform() returned types not declared" — a Choose task press did
    /// nothing. `.result()` is the same `IntentResultContainer`, which is
    /// always `OpensIntent`, so the presses that open nothing still compile.
    func perform() async throws -> some IntentResult & OpensIntent {
      defer { TimerIntents.reloadControl() }
      let c = TimerIntents.context()
      guard value else {
        if case .stop(let timers, _, _) = TimerIntentsCore.stop(c) {
          _ = await TimerIntents.stopAll(c, timers, source: .control)
        }
        return .result()
      }
      let start = TimerIntentsCore.resume(c, now: Date())
      if case .quick(let company, let task, let pin, _, _) = start {
        _ = await TimerIntents.startHere(
          c, companyId: company, taskId: task, pin: pin, source: .control)
        return .result()
      }
      if #available(iOS 18.2, *), let url = TimerIntentsCore.controlLink(start) {
        // Not OpenURLIntent: on iOS 26.6 it launched the app suspended, in
        // the background, and the press seemed to do nothing.
        return .result(opensIntent: OpenInAppIntent(url))
      }
      return .result()
    }
  }
#endif
