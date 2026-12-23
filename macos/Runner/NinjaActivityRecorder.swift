import AppKit
import CoreGraphics
import Security

/// Where the span a quit was in the middle of waits for the next launch.
protocol NinjaPendingStore {
  func read() -> Data?
  func write(_ data: Data)
  func delete()
}

/// The Keychain, on this Mac only: the span names an app and a window, and the
/// user was told what is recorded is stored encrypted, so never the app's
/// defaults, a plain file. A write that fails keeps nothing.
struct NinjaPendingKeychain: NinjaPendingStore {
  private var query: [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "com.invoiceninja.admin.activity",
      kSecAttrAccount as String: "pendingSpans",
      kSecUseDataProtectionKeychain as String: true,
    ]
  }

  func read() -> Data? {
    var item: CFTypeRef?
    let q = query.merging([kSecReturnData as String: true]) { _, new in new }
    guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess else { return nil }
    return item as? Data
  }

  func write(_ data: Data) {
    delete()
    let q = query.merging([
      kSecValueData as String: data,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]) { _, new in new }
    SecItemAdd(q as CFDictionary, nil)
  }

  func delete() { SecItemDelete(query as CFDictionary) }
}

/// Automatic timesheets' recorder on the Mac (docs/automatic-timesheets.md
/// § The Mac recorder). Runs only while Dart has started it: the app in front
/// from NSWorkspace's activation notifications, its window title from
/// `CGWindowListCopyWindowInfo` only (never ScreenCaptureKit, never an image,
/// never a browser's), idle from `CGEventSource`, and sleep, a locked screen
/// and another user's session as away. It never asks for a permission on its
/// own: `requestScreenRecording` is for the consent step's button.
final class NinjaActivityRecorder: NSObject {
  /// Finished spans for Dart, and whether titles can be read now.
  var send: (_ spans: [[String: Any]], _ titles: Bool) -> Void = { _, _ in }

  private var builder = NinjaActivitySpanBuilder()
  private var running = false
  private var titlesWanted = false
  /// The apps the user never wants recorded: never looked at.
  private var excluded: [String] = []
  private var titlesSeen: Bool?
  private var observers: [(NotificationCenter, NSObjectProtocol)] = []
  private var ticker: Timer?
  /// Who is recording: the quit's span is kept for them alone.
  private var owner = ""
  /// Holds off App Nap while recording, or a hidden window's ticker slows to
  /// a crawl. It lets the Mac sleep.
  private var awake: NSObjectProtocol?
  var holdsActivity: Bool { awake != nil }

  /// The span a quit was in the middle of, handed to Dart at the next start.
  private let pending: NinjaPendingStore

  /// The apps macOS offers for opening web links, by id and by path: browsers,
  /// whatever their name. Read again when an app not seen before comes forward.
  private var webApps: Set<String> = []
  private var seenApps: Set<String> = []

  /// How often idle and the front window's title are read.
  private static let tickSeconds: TimeInterval = 15

  /// Seconds since the last keyboard, mouse or trackpad input:
  /// `CGEventSource`'s combined session state, readable from the sandbox with
  /// no Accessibility permission, and never what the input was. The "You were
  /// away" prompt reads the same (docs/idle-detection.md).
  static func secondsSinceInput() -> TimeInterval? {
    guard let any = CGEventType(rawValue: ~0) else { return nil }
    return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any)
  }

  var isRunning: Bool { running }

  /// Quitting stops recording, the span it was in kept for the next launch.
  /// A notification, not `applicationWillTerminate`, which `FlutterAppDelegate`
  /// forwards to the plugins and a Swift override would take from them.
  private var quitObserver: NSObjectProtocol?

  init(pending: NinjaPendingStore = NinjaPendingKeychain()) {
    self.pending = pending
    super.init()
    quitObserver = NotificationCenter.default.addObserver(
      forName: NSApplication.willTerminateNotification, object: nil, queue: .main
    ) { [weak self] _ in self?.stopForQuit() }
  }

  /// Starts recording, or while it records takes the new settings.
  func start(titles: Bool, excluded: [String] = [], owner: String) {
    titlesWanted = titles
    self.excluded = excluded
    self.owner = owner
    guard !running else { return }
    running = true
    awake = ProcessInfo.processInfo.beginActivity(
      options: .userInitiatedAllowingIdleSystemSleep, reason: "Recording automatic timesheets")
    builder = NinjaActivitySpanBuilder()
    observe()
    readFront()
    let timer = Timer(timeInterval: Self.tickSeconds, repeats: true) { [weak self] _ in self?.tick() }
    timer.tolerance = 2
    RunLoop.main.add(timer, forMode: .common)
    ticker = timer
  }

  /// Stops recording and returns what was still open. A quit's kept span goes
  /// too: whatever stops recording here (a pause, a sign-out, a wipe) has
  /// already been handed what it needs.
  func stop() -> [[String: Any]] {
    discardPending()
    guard running else { return [] }
    running = false
    if let awake = awake { ProcessInfo.processInfo.endActivity(awake) }
    awake = nil
    ticker?.invalidate()
    ticker = nil
    for (center, token) in observers { center.removeObserver(token) }
    observers = []
    DistributedNotificationCenter.default().removeObserver(self)
    return builder.finish(at: Date()).map(\.map)
  }

  /// Quitting stops recording: the open span is kept for the next launch,
  /// since Dart may not get to store it before the process ends.
  func stopForQuit() {
    // Not recording, a quit does nothing, the Keychain included: this runs
    // for every user of the Mac app.
    guard running else { return }
    let spans = stop()
    guard let data = NinjaActivityCore.encodePending(spans, owner: owner) else { return }
    pending.write(data)
  }

  /// The spans the last quit kept, once, if [owner] recorded them.
  func takePending(owner: String) -> [[String: Any]] {
    let data = pending.read()
    discardPending()
    return NinjaActivityCore.decodePending(data, owner: owner)
  }

  /// Forgets a quit's kept span: a sign-out or a wipe of the local data.
  func discardPending() {
    pending.delete()
  }

  /// Whether window titles can be read: what the window list shows when it
  /// can tell, else the preflight (the titles spike).
  func status() -> [String: Any] {
    let preflight = CGPreflightScreenCaptureAccess()
    let seen = NinjaActivityCore.titlesReadable(windows(), ownPid: getpid())
    if seen != nil { titlesSeen = seen }
    return ["preflight": preflight, "titles": seen ?? preflight]
  }

  /// The consent step's button only: asks macOS once, and answers whether
  /// access is granted now.
  func requestScreenRecording() -> Bool { CGRequestScreenCaptureAccess() }

  // MARK: -

  private func observe() {
    let workspace = NSWorkspace.shared.notificationCenter
    func on(_ center: NotificationCenter, _ name: Notification.Name, _ run: @escaping () -> Void) {
      let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in run() }
      observers.append((center, token))
    }
    on(workspace, NSWorkspace.didActivateApplicationNotification) { [weak self] in self?.readFront() }
    on(workspace, NSWorkspace.willSleepNotification) { [weak self] in self?.away(.sleep) }
    on(workspace, NSWorkspace.didWakeNotification) { [weak self] in self?.back(.sleep) }
    on(workspace, NSWorkspace.screensDidSleepNotification) { [weak self] in self?.away(.display) }
    on(workspace, NSWorkspace.screensDidWakeNotification) { [weak self] in self?.back(.display) }
    on(workspace, NSWorkspace.sessionDidResignActiveNotification) { [weak self] in self?.away(.session) }
    on(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { [weak self] in self?.back(.session) }
    // Observed only (a sandboxed app may listen; it posts nothing). At once:
    // by default macOS holds a distributed notification back while the app is
    // not in front, which is whenever the user works in another, and an unlock
    // held back would leave them away.
    let distributed = DistributedNotificationCenter.default()
    distributed.addObserver(
      self, selector: #selector(screenLocked), name: Self.lockedName, object: nil,
      suspensionBehavior: .deliverImmediately)
    distributed.addObserver(
      self, selector: #selector(screenUnlocked), name: Self.unlockedName, object: nil,
      suspensionBehavior: .deliverImmediately)
  }

  private static let lockedName = Notification.Name("com.apple.screenIsLocked")
  private static let unlockedName = Notification.Name("com.apple.screenIsUnlocked")

  @objc private func screenLocked() { away(.locked) }
  @objc private func screenUnlocked() { back(.locked) }

  private func away(_ reason: NinjaActivitySpanBuilder.AwayReason) {
    deliver(builder.away(reason, at: Date()))
  }

  private func back(_ reason: NinjaActivitySpanBuilder.AwayReason) {
    deliver(builder.back(reason, at: Date()))
    readFront()
  }

  private func tick() {
    guard running else { return }
    let now = Date()
    if let idle = Self.secondsSinceInput() {
      deliver(builder.tick(secondsSinceInput: idle, at: now))
      if builder.isAway {
        _ = builder.seenWhileAway(
          secondsSinceInput: idle,
          frontAppId: NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "", at: now)
      }
    }
    // A title changes with no notification (another document in the same
    // app): read again, unless the user is not there to change it.
    if !builder.isIdle && !builder.isAway { readFront() }
  }

  private func readFront() {
    guard running, !builder.isAway,
          let app = NSWorkspace.shared.frontmostApplication
    else { return }
    let rawId = app.bundleIdentifier ?? app.executableURL?.lastPathComponent ?? ""
    // An excluded app is noted only as the marker. With it or a browser in
    // front no window is looked at; behind another app their windows are in
    // the list macOS hands over, and only the front app's title is taken.
    let shown = NinjaActivityCore.shown(
      appId: rawId, appName: app.localizedName ?? rawId, excluded: excluded,
      opensWebLinks: titlesWanted && opensWebLinks(app, id: rawId))
    var title: String?
    if titlesWanted && shown.readTitle {
      let list = windows()
      if let seen = NinjaActivityCore.titlesReadable(list, ownPid: getpid()) { titlesSeen = seen }
      title = NinjaActivityCore.frontWindowTitle(list, pid: app.processIdentifier)
    }
    deliver(builder.front(appId: shown.id, appName: shown.name, title: title, at: Date()))
  }

  /// Whether macOS offers [app] for opening web links (Launch Services; no
  /// permission needed).
  private func opensWebLinks(_ app: NSRunningApplication, id: String) -> Bool {
    if seenApps.insert(id).inserted, let link = URL(string: "https://example.com") {
      webApps = []
      for url in NSWorkspace.shared.urlsForApplications(toOpen: link) {
        webApps.insert(url.standardizedFileURL.path)
        if let handler = Bundle(url: url)?.bundleIdentifier { webApps.insert(handler.lowercased()) }
      }
    }
    if NinjaActivityCore.covered(id, by: webApps) { return true }
    guard let path = app.bundleURL?.standardizedFileURL.path else { return false }
    return webApps.contains(path)
  }

  /// The apps open now, for Never recorded's Add app: an app can be excluded
  /// before anything of it is recorded. Never this app.
  static func runningApps() -> [[String: String]] {
    NSWorkspace.shared.runningApplications.compactMap { app in
      guard app.activationPolicy == .regular, app.processIdentifier != getpid(),
            let id = app.bundleIdentifier
      else { return nil }
      return ["id": id, "name": app.localizedName ?? id]
    }
  }

  /// The on-screen windows, front to back: owner, layer and, only with Screen
  /// Recording granted, the name. No pixels are read.
  private func windows() -> [[String: Any]] {
    CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
      as? [[String: Any]] ?? []
  }

  private func deliver(_ spans: [NinjaActivitySpan]) {
    guard !spans.isEmpty else { return }
    send(spans.map(\.map), titlesSeen ?? CGPreflightScreenCaptureAccess())
  }
}
