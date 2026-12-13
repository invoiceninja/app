import Foundation
import UserNotifications

protocol WatchNotifying: AnyObject {
  func requestAuthorizationIfUndetermined()
  func scheduleStillOnIt(engine: WatchEngine, now: Int64)
  func post(_ notice: Notice, engine: WatchEngine)
}

/// The watch's own notifications (D11, one owner per notification): Still on
/// it? at each running timer's `stillOnItAt` — the iPhone schedules none
/// while a watch app is installed — and "Not recorded" for a command of this
/// watch's the phone refused. A task is named only with Show names
/// (`faceNames`); nothing relies on iOS de-duplicating a shared identifier
/// (spike 15).
final class WatchNotifier: NSObject, WatchNotifying, UNUserNotificationCenterDelegate {
  static let shared = WatchNotifier()

  static let stillOnItCategory = "STILL_ON_IT"
  static let stopNowAction = "STOP_NOW"
  static let keepGoingAction = "KEEP_GOING"
  static let refusedCategory = "NOT_RECORDED"
  private static let stillOnItPrefix = "still-on-it-"

  /// Set by the app: a notification's action, about the session it names.
  var onAction: ((String, TimerRef) -> Void)?

  private var center: UNUserNotificationCenter { .current() }
  private var lastSchedule: [String: Int64] = [:]

  func install(words: WatchWords) {
    center.delegate = self
    let stop = UNNotificationAction(
      identifier: Self.stopNowAction, title: words.phone("timer_stop_now"), options: [.destructive])
    let keep = UNNotificationAction(identifier: Self.keepGoingAction, title: words.phone("timer_keep_going"))
    center.setNotificationCategories([
      UNNotificationCategory(identifier: Self.stillOnItCategory, actions: [stop, keep], intentIdentifiers: []),
      UNNotificationCategory(identifier: Self.refusedCategory, actions: [], intentIdentifiers: []),
    ])
  }

  /// Asks once, from the foreground (the store's `wake`), while the user
  /// hasn't answered.
  func requestAuthorizationIfUndetermined() {
    center.getNotificationSettings { [weak self] settings in
      guard settings.authorizationStatus == .notDetermined else { return }
      self?.requestAuthorization()
    }
  }

  private func requestAuthorization() {
    center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
      // Schedule again on the next change, now that it can.
      if granted { DispatchQueue.main.async { self.lastSchedule = [:] } }
    }
  }

  /// One Still on it? per running timer, at its time; moved by Keep going,
  /// gone with the timer.
  func scheduleStillOnIt(engine: WatchEngine, now: Int64) {
    var want: [String: (Int64, RunningTimer)] = [:]
    for t in engine.running(now: now) {
      guard let at = t.stillOnItAt, at > now else { continue }
      want[Self.stillOnItPrefix + t.id] = (at, t)
    }
    let plan = want.mapValues(\.0)
    guard plan != lastSchedule else { return }
    lastSchedule = plan
    let words = engine.words
    let format = engine.format
    let names = engine.projection?.faceNames ?? false
    whenAllowed { center in
      center.getPendingNotificationRequests { pending in
        let stale = pending.map(\.identifier).filter { $0.hasPrefix(Self.stillOnItPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: stale)
        for (id, (at, t)) in want {
          let content = UNMutableNotificationContent()
          content.title = words.phone("timer_still_on_it")
          let since = WatchFormat.fill(words.phone("timer_since"), ["time": format.time(t.since)])
          content.body = names && !t.title.isEmpty ? "\(t.title) · \(since)" : since
          content.categoryIdentifier = Self.stillOnItCategory
          content.userInfo = ["companyId": t.ref.companyId, "taskId": t.ref.taskId, "runningSince": t.ref.runningSince]
          content.sound = .default
          let delay = max(1, TimeInterval(at - Date().ms) / 1000)
          let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
          center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
      }
    }
  }

  /// Only once the user has allowed notifications: adding one never asks.
  private func whenAllowed(_ body: @escaping (UNUserNotificationCenter) -> Void) {
    let center = self.center
    center.getNotificationSettings { settings in
      switch settings.authorizationStatus {
      case .authorized, .provisional, .ephemeral: body(center)
      default: break
      }
    }
  }

  func post(_ notice: Notice, engine: WatchEngine) {
    let content = UNMutableNotificationContent()
    content.title = engine.words.own("not_recorded_title")
    content.body = engine.text(notice, names: engine.projection?.faceNames ?? false)
    content.categoryIdentifier = Self.refusedCategory
    content.sound = .default
    whenAllowed { center in
      center.add(UNNotificationRequest(identifier: "not-recorded-\(notice.id)", content: content, trigger: nil))
    }
  }

  // MARK: - UNUserNotificationCenterDelegate

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .sound])
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let info = response.notification.request.content.userInfo
    if let company = info["companyId"] as? String, let task = info["taskId"] as? String,
      let since = (info["runningSince"] as? NSNumber)?.int64Value
    {
      let ref = TimerRef(companyId: company, taskId: task, runningSince: since)
      let action = response.actionIdentifier
      DispatchQueue.main.async { self.onAction?(action, ref) }
    }
    completionHandler()
  }
}
