#if os(iOS)
  import Flutter
  import UIKit
#else
  import FlutterMacOS
#endif
import Foundation
import WidgetKit

/// The Apple half of `invoice_ninja/home_widgets` (`HomeWidgetBridge` in Dart),
/// one file for iOS and macOS (the macOS Runner compiles it from here):
/// writes the snapshot the widgets read, reports which widgets are placed,
/// and hands Dart the commands a widget queued (docs/home-screen-widgets.md).
///
/// The file rules live in `WidgetFiles` (ios/HomeWidgets/), compiled into
/// this target too.
enum HomeWidgetsBridge {
  /// Same name as `HomeWidgetBridge.kChannelName`. Held so the handler
  /// outlives `register`.
  private static var channel: FlutterMethodChannel?

  /// Every write in arrival order: a sign-out's stub written after a
  /// rebuild's figures must also land after them, or the previous user's
  /// figures stay on screen.
  private static let queue = DispatchQueue(label: "com.invoiceninja.admin.homewidgets")

  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "invoice_ninja/home_widgets", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "write":
        guard let json = args["json"] as? String, let data = json.data(using: .utf8) else {
          result(FlutterError(code: "home_widgets", message: "no json", details: nil))
          return
        }
        queue.async {
          do {
            try WidgetFiles.writeSnapshot(data)
            reload(args["reload"] as? [String])
            if args["timer"] as? Bool == true { timerChanged() }
            // The watch projection (docs/watch-apps.md), relayed verbatim.
            #if os(iOS)
              if let watch = (args["watch"] as? String)?.data(using: .utf8) {
                WatchRelay.shared.publish(watch)
              }
            #endif
            DispatchQueue.main.async { result(nil) }
          } catch {
            DispatchQueue.main.async {
              result(FlutterError(code: "home_widgets", message: "\(error)", details: nil))
            }
          }
        }
      case "installed":
        installed { result($0) }
      case "takeCommands":
        queue.async {
          let commands = WidgetFiles.commands()
          DispatchQueue.main.async { result(commands) }
        }
      case "deleteCommand":
        queue.async {
          WidgetFiles.deleteCommand(args["fileId"] as? String ?? "")
          // A "Stopped · syncs…" label goes with its command.
          WidgetCenter.shared.reloadTimelines(ofKind: WidgetFiles.kindTimer)
          DispatchQueue.main.async { result(nil) }
        }
      case "siriPhrases":
        #if os(iOS)
          result(siriPhrases())
        #else
          result(nil)
        #endif
      case "focusFilter":
        // docs/focus-filter.md: what the Focus filter names, reconciled with
        // the system's own record first. Unsupported below iOS 17 / macOS 14.
        if #available(iOS 17.0, macOS 14.0, *) {
          Task {
            let state = await FocusFilterHost.current(
              reconcile: args["reconcile"] as? Bool ?? true)
            let answer = state.channel.merging(["supported": true]) { _, new in new }
            DispatchQueue.main.async { result(answer) }
          }
        } else {
          result(["supported": false])
        }
      case "deleteAllCommands":
        queue.async {
          WidgetFiles.deleteAllCommands()
          DispatchQueue.main.async { result(nil) }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
    observeQueuedCommands()
    observeFocusFilter()
    #if os(iOS)
      // A watch app opened (decision D3), or one was installed or removed.
      WatchRelay.shared.onLook = {
        HomeWidgetsBridge.channel?.invokeMethod("watchLook", arguments: nil)
      }
      WatchRelay.shared.onWatchChanged = {
        HomeWidgetsBridge.channel?.invokeMethod("widgetsChanged", arguments: nil)
      }
    #endif
  }

  /// A widget's Stop or Start posts a Darwin notification once its command is
  /// written, and the app applies it at once instead of at its next
  /// activation: a Mac app is usually running when Stop is tapped, and a
  /// Start opens the app — which may already be past its resume pass when
  /// the intent's file lands.
  private static var observing = false

  private static func observeQueuedCommands() {
    guard !observing else { return }
    observing = true
    CFNotificationCenterAddObserver(
      CFNotificationCenterGetDarwinNotifyCenter(), nil,
      { _, _, _, _, _ in
        DispatchQueue.main.async {
          HomeWidgetsBridge.channel?.invokeMethod("commandsQueued", arguments: nil)
        }
      },
      WidgetFiles.commandsQueuedNotification as CFString, nil, .deliverImmediately)
  }

  /// The Focus filter's intent wrote a change (docs/focus-filter.md): Dart
  /// reads it now, and applies it when the app is next in front.
  private static var observingFocus = false

  private static func observeFocusFilter() {
    guard !observingFocus else { return }
    observingFocus = true
    CFNotificationCenterAddObserver(
      CFNotificationCenterGetDarwinNotifyCenter(), nil,
      { _, _, _, _, _ in
        DispatchQueue.main.async {
          HomeWidgetsBridge.channel?.invokeMethod("focusChanged", arguments: nil)
        }
      },
      FocusFilterCore.changedNotification as CFString, nil, .deliverImmediately)
  }

  #if os(iOS)
    /// Device Settings' "Siri and Shortcuts" card: a few phrases in the
    /// phone's language (AppShortcuts.strings, as Siri reads them), with the
    /// app's name in place of `${applicationName}`.
    static let siriPhraseKeys = [
      "Start my timer in ${applicationName}",
      "Stop my timer in ${applicationName}",
      "How long have I worked today in ${applicationName}",
      "Draft an invoice in ${applicationName}",
      "What's outstanding in ${applicationName}",
      "What did I spend this month in ${applicationName}",
    ]

    /// The phrases Siri may answer with "Invoice Ninja or Wallet?" (an
    /// invoice, measured on iOS 26.6): the card notes it under them.
    static let walletPhraseKeys: Set<String> = ["Draft an invoice in ${applicationName}"]

    /// `{language, phrases}`: the phrase files' language (the one the app
    /// resolved from the phone's), so the card lays them out in its
    /// direction.
    private static func siriPhrases() -> [String: Any] {
      let name =
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Invoice Ninja"
      return [
        "language": Bundle.main.preferredLocalizations.first ?? "en",
        "phrases": siriPhraseKeys.map { key -> [String: Any] in
          [
            "text": Bundle.main.localizedString(forKey: key, value: key, table: "AppShortcuts")
              .replacingOccurrences(of: "${applicationName}", with: name),
            "mayAskApp": walletPhraseKeys.contains(key),
          ]
        },
      ]
    }
  #endif

  /// The snapshot's `timer` block changed: the iPhone's Live Activity
  /// follows it (docs/timer-everywhere.md). Nothing on macOS.
  private static func timerChanged() {
    #if os(iOS)
      if #available(iOS 17.0, *) {
        Task { await TimerActivityController.shared.reconcile() }
        // Siri's pins and the Task Timer Control follow the block
        // (docs/timer-everywhere.md § Siri and the Task Timer Control).
        InvoiceNinjaShortcuts.updateAppShortcutParameters()
        TimerIntents.reloadControl()
      }
    #endif
  }

  /// Reloads the widgets of [kinds] — all of them when nil; none for an empty
  /// list (iOS budgets reloads; the widget reads the file at its next one).
  private static func reload(_ kinds: [String]?) {
    guard let kinds else {
      WidgetCenter.shared.reloadAllTimelines()
      return
    }
    for kind in kinds { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
  }

  /// `{kinds, companyIds, periods, watch}` of the placed widgets, and
  /// whether a watch app is installed (docs/watch-apps.md).
  private static func installed(_ done: @escaping ([String: Any]) -> Void) {
    WidgetCenter.shared.getCurrentConfigurations { outcome in
      var kinds = Set<String>()
      var companies = Set<String>()
      var periods = Set<String>()
      if case .success(let infos) = outcome {
        for info in infos {
          kinds.insert(info.kind)
          if #available(iOS 17.0, macOS 14.0, *) {
            if let c = info.widgetConfigurationIntent(of: SnapshotConfigIntent.self) {
              if let id = c.company?.id, !id.isEmpty { companies.insert(id) }
              periods.insert(c.period.rawValue)
            }
            if let c = info.widgetConfigurationIntent(of: AttentionConfigIntent.self),
              let id = c.company?.id, !id.isEmpty
            {
              companies.insert(id)
            }
            if let c = info.widgetConfigurationIntent(of: TimerConfigIntent.self),
              let id = c.company?.id, !id.isEmpty
            {
              companies.insert(id)
            }
          }
        }
      }
      #if os(iOS)
        let watch = WatchRelay.shared.isWatchAppInstalled
      #else
        let watch = false
      #endif
      DispatchQueue.main.async {
        done([
          "kinds": Array(kinds), "companyIds": Array(companies), "periods": Array(periods),
          "watch": watch,
        ])
      }
    }
  }
}

#if os(iOS)
  /// The app's side of the Live Activity (docs/timer-everywhere.md), set up
  /// at every launch — including the background launch iOS makes to run a
  /// Live Activity button, which brings up no scene and no Flutter engine.
  @available(iOS 17.0, *)
  enum TimerActivityHost {
    private static var observer: NSObjectProtocol?
    private static var background: NSObjectProtocol?

    static func install() {
      // A button's perform() returns after its first update; the rest (the
      // stopped beat's hold, then end()) finishes under a background task.
      TimerActivityController.detach = { name, work in
        DispatchQueue.main.async {
          var id = UIBackgroundTaskIdentifier.invalid
          id = UIApplication.shared.beginBackgroundTask(withName: name) {
            UIApplication.shared.endBackgroundTask(id)
            id = .invalid
          }
          Task {
            await work()
            await MainActor.run {
              if id != .invalid { UIApplication.shared.endBackgroundTask(id) }
            }
          }
        }
      }
      TimerActivityController.isForeground = {
        let read = { UIApplication.shared.applicationState == .active }
        return Thread.isMainThread ? read() : DispatchQueue.main.sync(execute: read)
      }
      // In front is the only time an activity can be started (and iOS may
      // have ended ours: the 8-hour limit, a swipe): every return re-reads
      // the snapshot.
      guard observer == nil else { return }
      observer = NotificationCenter.default.addObserver(
        forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
      ) { _ in
        Task { await TimerActivityController.shared.reconcile() }
      }
      // The activity is hidden while the app is in front: a start made there
      // wakes as the Island appears.
      background = NotificationCenter.default.addObserver(
        forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
      ) { _ in
        Task { await TimerActivityController.shared.leftFront() }
      }
    }
  }
#endif
