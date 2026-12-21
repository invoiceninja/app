import AVFoundation
import CoreBluetooth
import CoreLocation
import Flutter
import ImageIO
import ProximityReader
import UIKit
import UserNotifications
import Vision
import VisionKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    if #available(iOS 17.0, *) {
      TimerActivityHost.install()
      // Siri and the Task Timer Control open the app on a link when a start
      // needs it (TimerIntents.swift).
      installTimerIntentLinks()
    }
    // The time-tracking reminders (flutter_local_notifications): the plugin
    // answers through the app delegate, which forwards to it. The router
    // answers every other notification itself (`NotificationRouter`).
    NotificationRouter.shared.flutter = self as? UNUserNotificationCenterDelegate
    UNUserNotificationCenter.current().delegate = NotificationRouter.shared
    // The Apple Watch relay (docs/watch-apps.md): activated at every launch,
    // including the background one WatchConnectivity makes to deliver a
    // command, before any message can arrive.
    WatchRelay.shared.activate()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ShareIntake") {
      ShareIntake.register(messenger: registrar.messenger())
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ReceiptOcr") {
      ReceiptOcr.register(messenger: registrar.messenger())
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "HomeWidgets") {
      HomeWidgetsBridge.register(messenger: registrar.messenger())
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "StripeTerminal") {
      StripeTerminalBridge.register(messenger: registrar.messenger())
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "BarcodeScanner") {
      BarcodeScanner.register(messenger: registrar.messenger())
    }
    // Get distance in the Mileage dialog (MileageDistance.swift, shared with
    // macOS; docs/mileage-distance.md).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MileageDistance") {
      MileageDistance.register(messenger: registrar.messenger())
    }
    // Meetings to log, from the device's calendar (DeviceCalendar.swift,
    // shared with macOS; docs/device-meetings.md).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "DeviceCalendar") {
      DeviceCalendar.register(messenger: registrar.messenger())
    }
    // Records in Spotlight, and opening a result (SystemSearch.swift, shared
    // with macOS; docs/system-search.md). Its scene delegate comes after
    // app_links's, which takes only web links.
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "SystemSearch") {
      SystemSearch.register(messenger: registrar.messenger())
      registrar.addSceneDelegate(SystemSearch.sceneDelegate)
    }
  }
}

/// The notification center's one delegate. flutter_local_notifications'
/// own notifications go to the Flutter app delegate, which forwards them to
/// the plugin; every other one (TimerActivity's timer reminder) is answered
/// here, since the plugin returns without calling the completion handler for
/// a notification it didn't post. A foreign one is not shown in the
/// foreground and its tap only opens the app, as before the plugin came.
/// `FlutterAppDelegate` doesn't declare these methods to Swift, so they can't
/// be overridden in `AppDelegate`.
final class NotificationRouter: NSObject, UNUserNotificationCenterDelegate {
  static let shared = NotificationRouter()

  weak var flutter: UNUserNotificationCenterDelegate?

  /// The keys flutter_local_notifications puts on every notification it posts
  /// (its `isAFlutterLocalNotification`).
  static func isPlugin(_ userInfo: [AnyHashable: Any]) -> Bool {
    ["NotificationId", "presentAlert", "presentSound", "presentBadge", "payload"]
      .allSatisfy { userInfo[$0] != nil }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler:
      @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if Self.isPlugin(notification.request.content.userInfo),
      let forward = flutter?.userNotificationCenter(_:willPresent:withCompletionHandler:)
    {
      forward(center, notification, completionHandler)
    } else {
      completionHandler([])
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    if Self.isPlugin(response.notification.request.content.userInfo),
      let forward = flutter?.userNotificationCenter(_:didReceive:withCompletionHandler:)
    {
      forward(center, response, completionHandler)
    } else {
      completionHandler()
    }
  }
}

/// The app's half of the iOS share target (invoiceninja/app#173).
///
/// The Share Extension can't write into this app's sandbox, so it leaves each
/// share in the App Group container — the files in `SharedIntake/<uuid>/`, and
/// a `SharedIntake/<uuid>.json` listing them, written last. `takeShares` moves
/// every listed share into `Application Support/shared_intake/<uuid>/` (what
/// Dart's `getApplicationSupportDirectory()` returns — `SharedIntakeFiles`), so
/// the outbox's `local_path` points into the app's own sandbox, and returns
/// them as `{path, name, issue?}`. Dart pulls (`AppShareIntake`): at start, on
/// every resume, and when the extension opens `invoiceninja://share`.
enum ShareIntake {
  /// Also in both entitlements files and `ShareViewController.swift` —
  /// `test/lint/share_target_wiring_test.dart` keeps them in step.
  static let appGroup = "group.com.invoiceninja.admin"

  /// The extension's folder in the group container.
  private static let inboxFolder = "SharedIntake"

  /// Same name as `SharedIntakeFiles.kFolderName`.
  private static let intakeFolder = "shared_intake"

  /// Same name as `AppShareIntake.kChannel`. Held so the handler outlives
  /// this call.
  private static var channel: FlutterMethodChannel?

  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "invoice_ninja/share_intake", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "takeShares": result(takeShares())
      default: result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }

  private static func takeShares() -> [[String: Any]] {
    let fm = FileManager.default
    guard
      let container = fm.containerURL(forSecurityApplicationGroupIdentifier: appGroup),
      let support = try? fm.url(
        for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil,
        create: true)
    else { return [] }
    let inbox = container.appendingPathComponent(inboxFolder, isDirectory: true)
    guard
      let listed = try? fm.contentsOfDirectory(
        at: inbox, includingPropertiesForKeys: [.creationDateKey])
    else { return [] }
    let manifests = listed.filter { $0.pathExtension == "json" }.sorted { a, b in
      let da = (try? a.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
      let db = (try? b.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
      return da < db
    }

    var out: [[String: Any]] = []
    for manifest in manifests {
      let shareId = manifest.deletingPathExtension().lastPathComponent
      let source = inbox.appendingPathComponent(shareId, isDirectory: true)
      let target = support
        .appendingPathComponent(intakeFolder, isDirectory: true)
        .appendingPathComponent(shareId, isDirectory: true)
      defer {
        try? fm.removeItem(at: manifest)
        try? fm.removeItem(at: source)
      }
      guard
        let data = try? Data(contentsOf: manifest),
        let entries = (try? JSONSerialization.jsonObject(with: data)) as? [[String: String]]
      else { continue }
      for entry in entries {
        guard let name = entry["name"], !name.isEmpty else { continue }
        var item: [String: Any] = ["name": name, "path": ""]
        if let issue = entry["issue"] { item["issue"] = issue }
        if let relative = entry["path"], !relative.isEmpty {
          let file = inbox.appendingPathComponent(relative).standardizedFileURL
          // Only ever a file of this share's own folder.
          guard file.path.hasPrefix(source.standardizedFileURL.path + "/") else { continue }
          let destination = target.appendingPathComponent(file.lastPathComponent)
          do {
            try fm.createDirectory(at: target, withIntermediateDirectories: true)
            if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
            try fm.moveItem(at: file, to: destination)
            item["path"] = destination.path
            item["name"] = destination.lastPathComponent
          } catch {
            item["issue"] = "unreadable"
          }
        }
        out.append(item)
      }
    }
    pruneOrphans(in: inbox, listed: listed)
    return out
  }

  /// What an extension killed mid-share leaves behind, which nothing will
  /// ever claim: a share folder whose manifest was never written, and the
  /// temporary file of an interrupted atomic manifest write. A day's grace, so
  /// a share being written right now is never touched.
  private static func pruneOrphans(in inbox: URL, listed: [URL]) {
    let fm = FileManager.default
    let manifests = Set(
      listed.filter { $0.pathExtension == "json" }
        .map { $0.deletingPathExtension().lastPathComponent })
    let cutoff = Date().addingTimeInterval(-24 * 60 * 60)
    for entry in listed where entry.pathExtension != "json" {
      guard !manifests.contains(entry.lastPathComponent),
        let values = try? entry.resourceValues(forKeys: [.contentModificationDateKey]),
        let modified = values.contentModificationDate,
        modified < cutoff
      else { continue }
      try? fm.removeItem(at: entry)
    }
  }
}

/// The iOS half of `invoice_ninja/receipt_ocr` (`ReceiptTextRecognizer`,
/// docs/receipt-ocr.md): Apple Vision reads a receipt photo or a rasterised
/// PDF page on the device. Off the main thread; replies on it.
enum ReceiptOcr {
  /// Held so the handler outlives the registration call.
  private static var channel: FlutterMethodChannel?

  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "invoice_ninja/receipt_ocr", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in handle(call, result) }
    self.channel = channel
  }

  private static let queue = DispatchQueue(label: "receipt_ocr", qos: .userInitiated)

  /// The longest side Vision is handed. A 48 MP photo decoded whole is
  /// ~190 MB; a receipt reads fine at this size.
  private static let maxPixelSize = 3000

  /// `[{text, x, y, w, h}]` in normalised top-left coordinates, or a
  /// `FlutterError` whose code says why (`unsupported_image`, `failed`).
  /// Never the recognised text in an error: a receipt is personal data.
  static func recognize(path: String?, bytes: Data?) -> Any {
    let source: CGImageSource?
    if let path = path {
      source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil)
    } else if let bytes = bytes {
      source = CGImageSourceCreateWithData(bytes as CFData, nil)
    } else {
      source = nil
    }
    // The thumbnail path applies the photo's EXIF orientation and downsamples
    // in one step — a portrait receipt is read upright.
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
    ]
    // The primary image, not index 0: a HEIC's first image can be a
    // thumbnail or a depth map.
    guard let source = source,
          let image = CGImageSourceCreateThumbnailAtIndex(
            source, CGImageSourceGetPrimaryImageIndex(source), options as CFDictionary)
    else {
      return FlutterError(code: "unsupported_image", message: nil, details: nil)
    }
    func read(languages: [String]?) -> VNRecognizeTextRequest? {
      let request = VNRecognizeTextRequest()
      request.recognitionLevel = .accurate
      request.usesLanguageCorrection = true
      if let languages = languages {
        request.recognitionLanguages = languages
      } else if #available(iOS 16.0, macOS 13.0, *) {
        request.automaticallyDetectsLanguage = true
      }
      do {
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return request
      } catch {
        return nil
      }
    }
    var languages: [String]? = nil
    if #unavailable(iOS 16.0, macOS 13.0) {
      languages = visionLanguages()
    }
    // A language list Vision turns down after all fails the whole request:
    // once more in English before giving up.
    guard let request = read(languages: languages)
            ?? (languages == nil ? nil : read(languages: ["en-US"]))
    else {
      return FlutterError(code: "failed", message: nil, details: nil)
    }
    return (request.results ?? []).compactMap { observation -> [String: Any]? in
      guard let top = observation.topCandidates(1).first else { return nil }
      let box = observation.boundingBox  // normalised, bottom-left origin
      return [
        "text": top.string,
        "x": Double(box.minX), "y": Double(1 - box.maxY),
        "w": Double(box.width), "h": Double(box.height),
      ]
    }
  }

  /// The user's languages as Vision names them, for an OS that can't
  /// detect the language itself. Matched by language, not by exact tag — a
  /// French-Canadian device prefers `fr-CA`, Vision has `fr-FR` — and for
  /// Chinese by script. English last, always.
  private static func visionLanguages() -> [String] {
    let supported =
      (try? VNRecognizeTextRequest().supportedRecognitionLanguages()) ?? ["en-US"]
    func match(_ preferred: String) -> String? {
      if supported.contains(preferred) { return preferred }
      let parts = preferred.split(separator: "-").map(String.init)
      guard let language = parts.first else { return nil }
      if language == "zh" {
        let traditional = parts.contains("Hant") || parts.contains("TW")
          || parts.contains("HK") || parts.contains("MO")
        let tag = traditional ? "zh-Hant" : "zh-Hans"
        return supported.contains(tag) ? tag : nil
      }
      return supported.first { $0.split(separator: "-").first.map(String.init) == language }
    }
    var out: [String] = []
    for tag in Locale.preferredLanguages.compactMap(match) + ["en-US"]
    where !out.contains(tag) && supported.contains(tag) {
      out.append(tag)
    }
    return out.isEmpty ? ["en-US"] : out
  }

  fileprivate static func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch call.method {
    case "isAvailable":
      result(true)
    case "recognize":
      let args = call.arguments as? [String: Any]
      let path = args?["path"] as? String
      let bytes = (args?["bytes"] as? FlutterStandardTypedData)?.data
      queue.async {
        // Each read's decoded image and Vision buffers go when it does, not
        // when the queue's thread next drains.
        let outcome = autoreleasepool { recognize(path: path, bytes: bytes) }
        DispatchQueue.main.async { result(outcome) }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}

/// The iOS half of `invoice_ninja/stripe_terminal` (`StripeTerminal` in
/// store_services, whose Android half is `StripeTerminalPlugin`). Stripe's
/// SDK may prompt for location itself at a moment the app doesn't choose, so
/// the app asks first, before discovering a reader
/// (docs/in-person-payments.md).
///
/// - `deviceSupport`: Bluetooth readers work on every iPhone; Tap to Pay on
///   iPhone needs the entitlement, iOS 15.4 and an iPhone Apple says can.
///   Below iOS 17.6 it answers `osUpdateRequired` (App Review 1.4: say to
///   update iOS) rather than hiding the feature.
/// - `requestPermissions {kind}` → `granted`, `denied` or `blocked`: location
///   while in use, and for a Bluetooth reader no refusal of Bluetooth (iOS
///   asks for that itself when a scan starts). iOS never asks twice, so a
///   refusal is `blocked`.
/// - `permissionStatus {kind}` → the same answers without ever prompting:
///   `denied` is "not asked yet"; location services switched off is
///   `blocked`.
/// - `symbolImage {name, size}` → an SF Symbol as PNG bytes, black on
///   transparent, for the app to tint (Apple's `wave.3.right.circle`).
/// - `openSettings` opens this app's page in Settings.
final class StripeTerminalBridge: NSObject, CLLocationManagerDelegate {
  private static let shared = StripeTerminalBridge()
  private static var channel: FlutterMethodChannel?

  private let manager = CLLocationManager()
  private var pending: [(kind: String?, result: FlutterResult)] = []

  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "invoice_ninja/stripe_terminal", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "deviceSupport": shared.deviceSupport(result)
      case "showHowToTap": shared.showHowToTap(result)
      case "requestPermissions":
        let kind = (call.arguments as? [String: Any])?["kind"] as? String
        shared.requestPermissions(kind: kind, result)
      case "permissionStatus":
        let kind = (call.arguments as? [String: Any])?["kind"] as? String
        shared.permissionStatus(kind: kind, result)
      case "symbolImage":
        let args = call.arguments as? [String: Any]
        result(
          StripeTerminalBridge.symbolImage(
            name: args?["name"] as? String ?? "wave.3.right.circle",
            pointSize: CGFloat((args?["size"] as? Double) ?? 64)))
      case "openSettings":
        guard let url = URL(string: UIApplication.openSettingsURLString) else {
          return result(false)
        }
        UIApplication.shared.open(url) { result($0) }
      default: result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }

  private func deviceSupport(_ result: @escaping FlutterResult) {
    let blocker = tapToPayBlocker()
    var osUpdateRequired = false
    if #unavailable(iOS 17.6) { osUpdateRequired = blocker == nil }
    // locationServicesEnabled blocks, so it stays off the main thread.
    DispatchQueue.global(qos: .userInitiated).async {
      let enabled = CLLocationManager.locationServicesEnabled()
      DispatchQueue.main.async {
        result([
          "tapToPay": blocker == nil,
          "bluetooth": true,
          "nfcEnabled": true,
          "locationServicesEnabled": enabled,
          "tapToPayBlocker": blocker.map { $0 as Any } ?? NSNull(),
          "osUpdateRequired": osUpdateRequired,
        ])
      }
    }
  }

  /// Why this phone can't take Tap to Pay, or nil when it can. The build must be
  /// signed with the entitlement (Info.plist INTapToPayEntitled, from the
  /// IN_TAP_TO_PAY_ENTITLED build setting: Debug only until Apple grants the
  /// distribution entitlement); ProximityReader needs iOS 15.4; and Apple says
  /// which iPhones can (XS or later, not the simulator). Below iOS 17.6 the
  /// phone still counts, and `osUpdateRequired` says to update.
  private func tapToPayBlocker() -> String? {
    let entitled = Bundle.main.object(forInfoDictionaryKey: "INTapToPayEntitled") as? String
    guard entitled == "YES" else { return "entitlementMissing" }
    guard #available(iOS 15.4, *) else { return "unsupportedOs" }
    return PaymentCardReader.isSupported ? nil : "unsupportedDevice"
  }

  /// [requestPermissions]'s answer without asking: location services off is
  /// `blocked` (only Settings can turn them back on).
  private func permissionStatus(kind: String?, _ result: @escaping FlutterResult) {
    // locationServicesEnabled blocks, so it stays off the main thread.
    DispatchQueue.global(qos: .userInitiated).async {
      let enabled = CLLocationManager.locationServicesEnabled()
      DispatchQueue.main.async { [self] in
        result(enabled ? answer(kind: kind) : "blocked")
      }
    }
  }

  /// [name] drawn black on a transparent square, as PNG; nil when iOS has no
  /// such symbol.
  private static func symbolImage(name: String, pointSize: CGFloat) -> Any {
    let configuration = UIImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
    guard
      let symbol = UIImage(systemName: name, withConfiguration: configuration)?
        .withTintColor(.black, renderingMode: .alwaysOriginal)
    else { return NSNull() }
    let side = max(symbol.size.width, symbol.size.height)
    let format = UIGraphicsImageRendererFormat()
    format.opaque = false
    let image = UIGraphicsImageRenderer(
      size: CGSize(width: side, height: side), format: format
    ).image { _ in
      symbol.draw(
        in: CGRect(
          x: (side - symbol.size.width) / 2, y: (side - symbol.size.height) / 2,
          width: symbol.size.width, height: symbol.size.height))
    }
    guard let png = image.pngData() else { return NSNull() }
    return FlutterStandardTypedData(bytes: png)
  }

  /// Apple's "How to Tap" merchant education, which App Review requires before
  /// Tap to Pay is used (ProximityReaderDiscovery, iOS 18+). Answers true when
  /// shown; false on an older iOS or a failure, and the app shows its own.
  private func showHowToTap(_ result: @escaping FlutterResult) {
    guard #available(iOS 18.0, *) else { return result(false) }
    Task { @MainActor in
      do {
        let discovery = ProximityReaderDiscovery()
        let content = try await discovery.content(for: .payment(.howToTap))
        guard let root = UIApplication.shared.connectedScenes
          .compactMap({ ($0 as? UIWindowScene)?.keyWindow?.rootViewController })
          .first
        else { return result(false) }
        var top = root
        while let presented = top.presentedViewController { top = presented }
        try await discovery.presentContent(content, from: top)
        result(true)
      } catch {
        result(false)
      }
    }
  }

  private func requestPermissions(kind: String?, _ result: @escaping FlutterResult) {
    if manager.authorizationStatus == .notDetermined {
      pending.append((kind, result))
      manager.delegate = self
      manager.requestWhenInUseAuthorization()
      // No answer when the prompt can't be shown (the app isn't active).
      DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak self] in
        self?.answerPending()
      }
    } else {
      result(answer(kind: kind))
    }
  }

  private func answer(kind: String?) -> String {
    switch manager.authorizationStatus {
    case .authorizedWhenInUse, .authorizedAlways:
      if kind == "bluetooth" {
        switch CBManager.authorization {
        case .denied, .restricted: return "blocked"
        default: break
        }
      }
      return "granted"
    case .notDetermined: return "denied"
    default: return "blocked"
    }
  }

  private func answerPending() {
    let waiting = pending
    pending = []
    waiting.forEach { $0.result(answer(kind: $0.kind)) }
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    if manager.authorizationStatus == .notDetermined { return }
    answerPending()
  }
}

/// The iOS half of `invoice_ninja/barcode_scanner` (`BarcodeScanner`,
/// docs/barcode-scanning.md): VisionKit's live scanner, full screen over the
/// app, closed on the first code it reads. iOS 16+ on a device VisionKit
/// supports; elsewhere `isAvailable` is false and the scan button hides.
///
/// `scan {title}` → the code, or nil when the user cancels. Errors carry a
/// code only (`no_camera`, `busy`, `failed`), never what was scanned.
enum BarcodeScanner {
  /// Held so the handler outlives the registration call.
  private static var channel: FlutterMethodChannel?

  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "invoice_ninja/barcode_scanner", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "isAvailable":
        if #available(iOS 16.0, *) {
          result(DataScannerViewController.isSupported)
        } else {
          result(false)
        }
      case "scan":
        guard #available(iOS 16.0, *) else {
          return result(FlutterError(code: "failed", message: nil, details: nil))
        }
        let title = (call.arguments as? [String: Any])?["title"] as? String ?? ""
        BarcodeScanSession.start(title: title, result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }
}

/// One scan: asks for the camera if it hasn't been asked yet, shows the
/// scanner with a Cancel button, and answers exactly once.
@available(iOS 16.0, *)
final class BarcodeScanSession: NSObject, DataScannerViewControllerDelegate {
  private static var current: BarcodeScanSession?

  private var result: FlutterResult?
  private var scanner: DataScannerViewController?

  private init(result: @escaping FlutterResult) {
    self.result = result
  }

  static func start(title: String, result: @escaping FlutterResult) {
    guard current == nil else {
      return result(FlutterError(code: "busy", message: nil, details: nil))
    }
    let session = BarcodeScanSession(result: result)
    current = session
    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .authorized:
      session.present(title: title)
    case .notDetermined:
      AVCaptureDevice.requestAccess(for: .video) { granted in
        DispatchQueue.main.async {
          if granted { session.present(title: title) } else { session.finish(error: "no_camera") }
        }
      }
    default:
      session.finish(error: "no_camera")
    }
  }

  private func present(title: String) {
    // isAvailable is false without camera access or under a restriction.
    guard DataScannerViewController.isAvailable,
      let root = UIApplication.shared.connectedScenes
        .compactMap({ ($0 as? UIWindowScene)?.keyWindow?.rootViewController })
        .first
    else { return finish(error: "no_camera") }
    var top = root
    while let presented = top.presentedViewController { top = presented }

    let scanner = DataScannerViewController(
      recognizedDataTypes: [.barcode()],
      qualityLevel: .balanced,
      recognizesMultipleItems: false,
      isHighFrameRateTrackingEnabled: false,
      isPinchToZoomEnabled: true,
      isGuidanceEnabled: true,
      isHighlightingEnabled: true)
    scanner.delegate = self
    scanner.title = title
    scanner.navigationItem.leftBarButtonItem = UIBarButtonItem(
      systemItem: .cancel,
      primaryAction: UIAction { [weak self] _ in self?.finish(code: nil) })
    self.scanner = scanner
    let nav = UINavigationController(rootViewController: scanner)
    nav.modalPresentationStyle = .fullScreen
    top.present(nav, animated: true) { [weak self] in
      do {
        try scanner.startScanning()
      } catch {
        self?.finish(error: "failed")
      }
    }
  }

  func dataScanner(
    _ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
    allItems: [RecognizedItem]
  ) {
    for item in addedItems {
      if case .barcode(let code) = item, let value = code.payloadStringValue, !value.isEmpty {
        return finish(code: value)
      }
    }
  }

  func dataScanner(
    _ dataScanner: DataScannerViewController,
    becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable
  ) {
    finish(error: "no_camera")
  }

  private func finish(code: String?) {
    reply(code)
  }

  private func finish(error: String) {
    reply(FlutterError(code: error, message: nil, details: nil))
  }

  /// Answers once, then closes the scanner if it is showing.
  private func reply(_ value: Any?) {
    guard let result = result else { return }
    self.result = nil
    BarcodeScanSession.current = nil
    scanner?.stopScanning()
    if let nav = scanner?.navigationController, nav.presentingViewController != nil {
      nav.dismiss(animated: true) { result(value) }
    } else {
      result(value)
    }
    scanner = nil
  }
}
