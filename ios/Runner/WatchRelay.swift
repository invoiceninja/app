import Foundation
import WatchConnectivity

/// The iPhone's relay to the Apple Watch app (docs/watch-apps.md): the
/// projection Dart writes goes to the watch verbatim, and the watch's
/// commands come back into the queued-command path the Lock Screen already
/// uses. No Dart runs for a relay: a command is checked
/// (`WatchRelayCore.check`), written as `commands/<id>.json` and the app told
/// with the same Darwin notification a Live Activity button posts; Dart
/// applies it through the outbox when it next runs (at once if it is).
///
/// Message keys (WatchConnectivity dictionaries, every value a JSON string so
/// both ends decode one way):
/// - phone → watch, `updateApplicationContext(["watchState": json])`: the
///   last projection, delivered even to a watch app that isn't running; also
///   sent with `sendMessage` while the watch is reachable, for speed.
/// - watch → phone, `sendMessage(["command": json], replyHandler:)` when
///   reachable, else `transferUserInfo(["command": json])` (queued by the
///   system, delivered in order).
/// - phone → watch, the verdict: the reply handler's `["reply": json]`, or
///   `transferUserInfo(["reply": json])` for a command that came as user
///   info.
/// - watch → phone, `sendMessage(["look": true], replyHandler:)` (decision
///   D3): answered with the last projection at once, and the app, if it is
///   running, writes a fresh one.
final class WatchRelay: NSObject, WCSessionDelegate {
  static let shared = WatchRelay()

  /// Set by `HomeWidgetsBridge`: asks the running app for a fresh look, and
  /// tells it a watch app came or went.
  var onLook: (() -> Void)?
  var onWatchChanged: (() -> Void)?

  private let queue = DispatchQueue(label: "com.invoiceninja.admin.watchrelay")
  private var session: WCSession? {
    WCSession.isSupported() ? WCSession.default : nil
  }

  /// At every launch (AppDelegate), before any message can arrive.
  func activate() {
    guard let session, session.delegate == nil else { return }
    session.delegate = self
    session.activate()
  }

  /// A watch app is installed on the paired watch. False until the session
  /// has activated.
  var isWatchAppInstalled: Bool {
    guard let session, session.activationState == .activated else { return false }
    return session.isPaired && session.isWatchAppInstalled
  }

  /// Dart wrote a new projection: keep it, and send it.
  func publish(_ data: Data) {
    queue.async {
      try? WidgetFiles.writeWatchState(data)
      self.send(data)
    }
  }

  private func send(_ data: Data) {
    guard
      let session, session.activationState == .activated,
      session.isWatchAppInstalled,
      data.count <= WatchRelayCore.stateMaxBytes,
      let json = String(data: data, encoding: .utf8)
    else { return }
    try? session.updateApplicationContext(["watchState": json])
    if session.isReachable {
      session.sendMessage(["watchState": json], replyHandler: nil, errorHandler: nil)
    }
  }

  // MARK: - Commands

  /// Checks [message]'s command and queues it; the verdict to send back.
  private func accept(_ message: [String: Any]) -> [String: Any] {
    guard let text = message["command"] as? String else {
      return WatchRelayCore.Verdict(reason: "malformed").reply
    }
    let state = WidgetFiles.readWatchState()
      .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    var seen = WidgetFiles.readWatchRelaySeen()
    let verdict = WatchRelayCore.check(
      Data(text.utf8), state: state,
      nowMs: Int64(Date().timeIntervalSince1970 * 1000), seen: Set(seen))
    if verdict.queued, let command = verdict.command, let id = verdict.id {
      do {
        try WidgetFiles.queueCommand(command)
        seen = WatchRelayCore.remember(id, in: seen)
        WidgetFiles.writeWatchRelaySeen(seen)
        CFNotificationCenterPostNotification(
          CFNotificationCenterGetDarwinNotifyCenter(),
          CFNotificationName(WidgetFiles.commandsQueuedNotification as CFString),
          nil, nil, true)
      } catch {
        return WatchRelayCore.Verdict(reason: "notWritten", id: id).reply
      }
    }
    return verdict.reply
  }

  private func replyText(_ reply: [String: Any]) -> String {
    (try? JSONSerialization.data(withJSONObject: reply)).flatMap {
      String(data: $0, encoding: .utf8)
    } ?? "{}"
  }

  func session(
    _ session: WCSession, didReceiveMessage message: [String: Any],
    replyHandler: @escaping ([String: Any]) -> Void
  ) {
    queue.async {
      if message["look"] as? Bool == true {
        let state = WidgetFiles.readWatchState().flatMap { String(data: $0, encoding: .utf8) }
        replyHandler(state.map { ["watchState": $0] } ?? [:])
        DispatchQueue.main.async { self.onLook?() }
        return
      }
      replyHandler(["reply": self.replyText(self.accept(message))])
    }
  }

  func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
    queue.async {
      if message["look"] as? Bool == true {
        if let data = WidgetFiles.readWatchState() { self.send(data) }
        DispatchQueue.main.async { self.onLook?() }
        return
      }
      let reply = self.accept(message)
      session.transferUserInfo(["reply": self.replyText(reply)])
    }
  }

  func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
    queue.async {
      let reply = self.accept(userInfo)
      session.transferUserInfo(["reply": self.replyText(reply)])
    }
  }

  // MARK: - Session life

  func session(
    _ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
    error: Error?
  ) {
    guard activationState == .activated else { return }
    queue.async {
      if let data = WidgetFiles.readWatchState() { self.send(data) }
    }
    DispatchQueue.main.async { self.onWatchChanged?() }
  }

  /// Paired, unpaired, the watch app installed or removed: the app rebuilds
  /// with `timer.watch` changed.
  func sessionWatchStateDidChange(_ session: WCSession) {
    DispatchQueue.main.async { self.onWatchChanged?() }
  }

  func sessionDidBecomeInactive(_ session: WCSession) {}

  /// A switch to another watch: activate again for the new one.
  func sessionDidDeactivate(_ session: WCSession) {
    session.activate()
  }
}
