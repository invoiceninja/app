import AppIntents
import Foundation
import WidgetKit

/// What a Stop timer from Siri, the Action button or a Control does in the
/// process it runs in. The watch app sets it at launch (its store stops the
/// timer and sends at once); in the widget extension, which has no
/// WatchConnectivity, it stays nil and the stop is queued in the files for the
/// app to send when it next runs.
enum WatchIntentHooks {
  @MainActor static var stop: (@MainActor () -> Int)?
}

/// The one "Stop timer" App Intent (DESIGN.md D18): Siri ("stop my timer"),
/// the Ultra's Action button, and on watchOS 26 a Control. It queues the same
/// `stop` the app's Stop button does, stamped now: every running timer of
/// the user's (one command, Stop all, with several). It never opens the app.
struct WatchStopTimerIntent: AppIntent {
  static var title: LocalizedStringResource = "Stop timer"
  static var description = IntentDescription("Stops your running timer.")
  static var openAppWhenRun = false

  init() {}

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let stopped: Int
    if let hook = WatchIntentHooks.stop {
      stopped = hook()
    } else {
      stopped = Self.stopInFiles(now: Date().ms)
      WidgetCenter.shared.reloadAllTimelines()
    }
    let words = WatchWords(strings: WatchFiles.loadProjection()?.0.strings ?? [:])
    return .result(dialog: IntentDialog(stringLiteral: words.own(stopped > 0 ? "timer_stopped" : "no_timer_running")))
  }

  /// Stops every running timer in the files' engine; how many it stopped.
  static func stopInFiles(now: Int64) -> Int {
    var engine = WatchFiles.engine()
    // Never a timer the user may not stop.
    let running = engine.running(now: now).filter(\.canStop)
    guard !running.isEmpty else { return 0 }
    if running.count == 1 {
      engine.stop(running[0], now: now)
    } else {
      engine.stopAll(running, now: now)
    }
    WatchFiles.saveLocal(engine.local)
    WatchFiles.saveFace(engine.faceTimeline(now: now))
    return running.count
  }
}
