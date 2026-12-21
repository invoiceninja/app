import Cocoa
import FlutterMacOS
import app_links

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    // The menu bar timer keeps the app, with its window hidden
    // (docs/menu-bar-timer.md).
    return !(ninjaWindow?.keptByMenuBarTimer ?? false)
  }

  private var ninjaWindow: MainFlutterWindow? { mainFlutterWindow as? MainFlutterWindow }

  /// The Dock icon brings a closed window back.
  override func applicationShouldHandleReopen(
    _ sender: NSApplication, hasVisibleWindows flag: Bool
  ) -> Bool {
    if let window = ninjaWindow, !window.isVisible { window.bringBack() }
    return true
  }

  /// So does anything else that brings the app forward: a link, a widget, ⌘Tab.
  override func applicationDidBecomeActive(_ notification: Notification) {
    // No `super`: `FlutterAppDelegate` doesn't implement it, and Swift compiles
    // the call anyway.
    if let window = ninjaWindow, window.hiddenByClose { window.bringBack() }
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  /// Hands a universal link to `app_links`, which cannot receive one on macOS:
  /// its own `application(_:continue:restorationHandler:)` is commented out in
  /// the shipped package (AppLinksMacosPlugin.swift), and unlike iOS the macOS
  /// embedder has no built-in deep linking to fall back on — there is no
  /// `FlutterDeepLinkingEnabled` in the macOS engine at all. Custom-scheme links
  /// are unaffected; the plugin handles those through NSAppleEventManager.
  ///
  /// Without this the associated-domains entitlement would be worse than
  /// nothing: macOS would take the click away from the browser and then do
  /// nothing at all. The two must be added — and reverted — together.
  ///
  /// See docs/upstream-workarounds.md.
  override func application(
    _ application: NSApplication,
    continue userActivity: NSUserActivity,
    restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void
  ) -> Bool {
    // A Spotlight result: its identifier is the record's own link, handed to
    // app_links like any other (ios/Runner/SystemSearch.swift).
    if SystemSearch.open(userActivity) { return true }
    guard userActivity.activityType == NSUserActivityTypeBrowsingWeb,
          let url = userActivity.webpageURL
    else {
      return false
    }
    AppLinks.shared.handleLink(link: url.absoluteString)
    return true
  }
}
