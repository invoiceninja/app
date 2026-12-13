import Foundation
import WatchConnectivity

/// How the store reaches the iPhone. A protocol so the tests drive the store
/// without WatchConnectivity.
protocol WatchTransport: AnyObject {
  var reachable: Bool { get }
  /// Hands [command] to WatchConnectivity; false when the session can't take
  /// it yet (it stays unsent, and is sent on the next pass).
  func send(_ command: QueuedCommand) -> Bool
  /// The ids of the commands WatchConnectivity still holds as transfers.
  func outstandingIds() -> Set<String>
  func look()
}

/// The watch's side of WatchConnectivity (docs/watch-apps.md § The iPhone
/// relays through WatchConnectivity): the projection in (the application
/// context, or a message while reachable), commands out (`sendMessage` with a
/// reply when reachable, else `transferUserInfo`, which the system delivers
/// in order once it can), verdicts back, and a look (D3).
///
/// Every value is a JSON string, as the iPhone's relay sends it; anything
/// else is ignored. Nothing here can crash on what arrives.
final class WatchLink: NSObject, WCSessionDelegate, WatchTransport {
  static let shared = WatchLink()

  /// Set by the store: what arrived, on the main actor.
  @MainActor var onState: ((String) -> Void)?
  @MainActor var onReply: ((String) -> Void)?
  @MainActor var onReachability: (() -> Void)?
  /// A transfer WatchConnectivity gave up on: the command's id.
  @MainActor var onSendFailed: ((String) -> Void)?

  private var session: WCSession? { WCSession.isSupported() ? WCSession.default : nil }

  /// At launch, before anything can arrive.
  func activate() {
    guard let session, session.delegate == nil else { return }
    session.delegate = self
    session.activate()
  }

  var activated: Bool { session?.activationState == .activated }

  var reachable: Bool { activated && (session?.isReachable ?? false) }

  /// Content still on its way (a background refresh waits for it).
  var hasContentPending: Bool { session?.hasContentPending ?? false }

  /// The last application context the system delivered, if the delegate
  /// missed it (it arrived before activation finished).
  var receivedState: String? { session?.receivedApplicationContext["watchState"] as? String }

  func send(_ command: QueuedCommand) -> Bool {
    guard let session, activated else { return false }
    if session.isReachable {
      session.sendMessage(
        command.message,
        replyHandler: { [weak self] reply in
          if let text = reply["reply"] as? String { self?.deliver(reply: text) }
        },
        errorHandler: { [weak self] _ in self?.transfer(command) })
    } else {
      transfer(command)
    }
    return true
  }

  func outstandingIds() -> Set<String> {
    guard let session, activated else { return [] }
    return Set(session.outstandingUserInfoTransfers.compactMap { Self.id(of: $0.userInfo) })
  }

  /// The id inside a `["command": json]` dictionary.
  private static func id(of info: [String: Any]) -> String? {
    guard let text = info["command"] as? String,
      let json = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
    else { return nil }
    return json["id"] as? String
  }

  /// Queued by the system; skipped when the same command is already queued.
  private func transfer(_ command: QueuedCommand) {
    guard let session, activated else { return }
    let pending = session.outstandingUserInfoTransfers.contains {
      $0.userInfo["command"] as? String == command.json
    }
    if !pending { session.transferUserInfo(command.message) }
  }

  /// Asks the phone for its last projection, and its app (if running) for a
  /// fresh one. Only while reachable: never a poll.
  func look() {
    guard let session, activated, session.isReachable else { return }
    session.sendMessage(
      ["look": true],
      replyHandler: { [weak self] reply in
        if let state = reply["watchState"] as? String { self?.deliver(state: state) }
      },
      errorHandler: { _ in })
  }

  private func deliver(state: String) {
    Task { @MainActor in self.onState?(state) }
  }

  private func deliver(reply: String) {
    Task { @MainActor in self.onReply?(reply) }
  }

  private func handle(_ info: [String: Any]) {
    if let state = info["watchState"] as? String { deliver(state: state) }
    if let reply = info["reply"] as? String { deliver(reply: reply) }
  }

  // MARK: - WCSessionDelegate

  func session(
    _ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
    error: Error?
  ) {
    if let state = session.receivedApplicationContext["watchState"] as? String { deliver(state: state) }
    Task { @MainActor in self.onReachability?() }
  }

  func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
    handle(applicationContext)
  }

  func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
    handle(message)
  }

  func session(
    _ session: WCSession, didReceiveMessage message: [String: Any],
    replyHandler: @escaping ([String: Any]) -> Void
  ) {
    handle(message)
    replyHandler([:])
  }

  func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
    handle(userInfo)
  }

  func session(_ session: WCSession, didFinish userInfoTransfer: WCSessionUserInfoTransfer, error: Error?) {
    guard error != nil, let id = Self.id(of: userInfoTransfer.userInfo) else { return }
    Task { @MainActor in self.onSendFailed?(id) }
  }

  func sessionReachabilityDidChange(_ session: WCSession) {
    Task { @MainActor in self.onReachability?() }
  }
}
