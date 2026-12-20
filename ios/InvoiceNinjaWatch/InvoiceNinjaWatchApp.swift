import SwiftUI
import WatchKit
import WidgetKit

/// Invoice Ninja on Apple Watch (docs/watch-apps.md § Apple Watch app): the
/// task timer on the wrist. It reads only the projection the iPhone app
/// sends, holds no token, never calls the server, and writes only the queued
/// commands the iPhone checks and applies through its outbox.
@main
struct InvoiceNinjaWatchApp: App {
  @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var delegate
  @Environment(\.scenePhase) private var phase
  @StateObject private var store = WatchStore.shared

  var body: some Scene {
    WindowGroup {
      #if DEBUG
        if let state = WatchShots.state {
          WatchShotView(state: state)
        } else {
          RootView().environmentObject(store)
        }
      #else
        RootView()
          .environmentObject(store)
      #endif
    }
    .onChange(of: phase, initial: true) { _, now in
      if now == .active { store.wake() }
    }
  }
}

final class WatchAppDelegate: NSObject, WKApplicationDelegate {
  /// Background refreshes kept until WatchConnectivity has delivered.
  private var pending: [WKRefreshBackgroundTask] = []

  func applicationDidFinishLaunching() {
    MainActor.assumeIsolated { Self.wire() }
  }

  @MainActor
  static func wire() {
    let store = WatchStore.shared
    let link = WatchLink.shared
    guard store.transport == nil else { return }
    if fixtureRun { store.notifier = nil }  // no permission prompt over the screenshots
    store.transport = link
    store.doubleTapWatch = WatchDevice.supportsDoubleTap
    link.onState = { [weak store] in store?.receive(stateJSON: $0) }
    link.onReply = { [weak store] in store?.receive(replyJSON: $0) }
    link.onReachability = { [weak store] in store?.reachabilityChanged() }
    link.onSendFailed = { [weak store] in store?.sendFailed($0) }
    if !fixtureRun { WatchNotifier.shared.install(words: store.engine.words) }
    WatchNotifier.shared.onAction = { [weak store] action, ref in
      guard let store else { return }
      let t = store.engine.running(now: store.now).first { $0.ref.same(ref) }
      // Never for a timer the user may not stop (as the app's Stop).
      guard let t, t.canStop || action != WatchNotifier.stopNowAction else { return }
      switch action {
      case WatchNotifier.stopNowAction: store.stop(t)
      case WatchNotifier.keepGoingAction: store.keepGoing(t)
      default: break
      }
    }
    WatchIntentHooks.stop = { [weak store] in store?.stopFromIntent() ?? 0 }
    link.activate()
    #if DEBUG
      // Screenshots and UI checks in the Simulator without a paired iPhone:
      // `-INWatchFixture <path>` loads a projection as if the phone sent it.
      let args = ProcessInfo.processInfo.arguments
      if let i = args.firstIndex(of: "-INWatchFixture"), i + 1 < args.count {
        do {
          let text = try String(contentsOfFile: args[i + 1], encoding: .utf8)
          store.receive(stateJSON: text)
          store.welcomeDone()
          NSLog("INWatchFixture: loaded, signed in: \(store.engine.signedIn)")
        } catch {
          NSLog("INWatchFixture: \(error)")
        }
      }
      if let dir = WatchShots.facesDir { WatchFaceBoards.write(to: dir) }
    #endif
  }

  /// A projection or a reply delivered with the app in the background
  /// (`WKWatchConnectivityRefreshBackgroundTask`): kept open until the
  /// session has nothing left to deliver, so the complications are current.
  func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
    MainActor.assumeIsolated { Self.wire() }
    for task in backgroundTasks {
      switch task {
      case let connectivity as WKWatchConnectivityRefreshBackgroundTask:
        pending.append(connectivity)
      case let snapshot as WKSnapshotRefreshBackgroundTask:
        snapshot.setTaskCompleted(restoredDefaultState: true, estimatedSnapshotExpiration: .distantFuture, userInfo: nil)
      default:
        MainActor.assumeIsolated { WatchStore.shared.refreshSideEffects() }
        task.setTaskCompletedWithSnapshot(false)
      }
    }
    finishWhenDelivered(attempt: 0)
  }

  /// Kept open until the session has activated and delivered everything
  /// pending, for at most 15 s.
  private func finishWhenDelivered(attempt: Int) {
    guard !pending.isEmpty else { return }
    let link = WatchLink.shared
    if (!link.activated || link.hasContentPending) && attempt < 30 {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.finishWhenDelivered(attempt: attempt + 1) }
      return
    }
    MainActor.assumeIsolated { WatchStore.shared.refreshSideEffects() }
    for task in pending { task.setTaskCompletedWithSnapshot(false) }
    pending = []
  }
}

/// A Simulator run on a fixture (`-INWatchFixture`, Debug builds only).
private var fixtureRun: Bool {
  #if DEBUG
    ProcessInfo.processInfo.arguments.contains("-INWatchFixture") || WatchShots.active
  #else
    false
  #endif
}

/// What the watch can do.
enum WatchDevice {
  /// Double Tap: Series 9 and later, Ultra 2 (watchOS 11 runs on the rest
  /// too, where `handGestureShortcut` does nothing). Read from the model
  /// identifier; only the one-time hint depends on it.
  static var supportsDoubleTap: Bool {
    var info = utsname()
    uname(&info)
    let id = withUnsafeBytes(of: &info.machine) { raw in
      String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
    }
    // Watch7,x (Series 9, Ultra 2) and later.
    guard id.hasPrefix("Watch"), let major = Int(id.dropFirst(5).prefix { $0.isNumber }) else { return false }
    return major >= 7
  }
}
