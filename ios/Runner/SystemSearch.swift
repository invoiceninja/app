#if os(iOS)
  import Flutter
  import UIKit
#else
  import FlutterMacOS
#endif
import CoreSpotlight
import Foundation
import app_links

/// The Apple half of `invoice_ninja/system_search` (`SystemSearchBridge` in
/// Dart), one file for iOS and macOS (the macOS Runner compiles it from
/// here): writes the user's records into Core Spotlight, keeps the ledger of
/// what it wrote, and opens a result (docs/system-search.md).
///
/// - Every index call runs on one serial queue and waits there for Core
///   Spotlight to journal it, so a delete-all sent after a batch lands after
///   that batch, whatever the timing.
/// - On iOS the index is a named index with `NSFileProtectionComplete`: its
///   contents can't be read while the device is locked.
/// - The ledger is a file beside the index, excluded from backups and (iOS)
///   complete-protected, holding identifiers and hashes only. A delete-all
///   starts it over; a ledger whose client state the index does not carry
///   (restored onto another device, or an index the OS rebuilt) reads as
///   unknown, and Dart empties the index and writes it again.
/// - No `NSUserActivity` is made eligible for search or prediction, and
///   nothing is donated: no record is offered before the user types.
/// - A result's identifier is the record's own link; only
///   `SystemSearchCore.openableLink` passes it to app_links, which hands it to
///   `DeepLinkRouter` like any other link (the lock gate, the guarded company
///   switch).
enum SystemSearch {
  private static var channel: FlutterMethodChannel?

  /// Every index and ledger call, one at a time.
  private static let queue = DispatchQueue(label: "invoice_ninja.system_search")

  /// How long one index call may take before it counts as failed.
  private static let callTimeout: DispatchTimeInterval = .seconds(30)

  private static let indexDelegate = IndexDelegate()

  private static let index: CSSearchableIndex = {
    #if os(iOS)
      let index = CSSearchableIndex(name: "invoice_ninja_records", protectionClass: .complete)
    #else
      let index = CSSearchableIndex(name: "invoice_ninja_records")
    #endif
    index.indexDelegate = indexDelegate
    return index
  }()

  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: SystemSearchCore.channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "state": run(result) { state() }
      case "ledger": run(result) { ledgerValue() }
      case "put": run(result) { put(args?["items"]) }
      case "delete": run(result) { delete(args?["ids"]) }
      case "deleteDomains": run(result) { deleteDomains(args?["domains"]) }
      case "deleteAll": run(result) { deleteAll() }
      default: result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }

  // MARK: Opening a result

  /// Hands a Spotlight result's link to app_links; false for any other
  /// activity, which goes on to whoever else handles it.
  @discardableResult
  static func open(_ activity: NSUserActivity) -> Bool {
    guard activity.activityType == CSSearchableItemActionType,
      let url = SystemSearchCore.openableLink(
        activity.userInfo?[CSSearchableItemActivityIdentifier] as? String)
    else { return false }
    #if os(iOS)
      AppLinks.shared.handleLink(url: url)
    #else
      AppLinks.shared.handleLink(link: url.absoluteString)
    #endif
    return true
  }

  #if os(iOS)
    /// Receives the scene's continued activities through the engine's plugin
    /// scene delegates (after app_links, which takes only web links): a
    /// result tapped while the app runs, and one that launched it.
    static let sceneDelegate = SceneHandler()

    final class SceneHandler: NSObject, FlutterSceneLifeCycleDelegate {
      func scene(
        _ scene: UIScene, willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions?
      ) -> Bool {
        guard let activities = connectionOptions?.userActivities else { return false }
        var handled = false
        for activity in activities where SystemSearch.open(activity) { handled = true }
        return handled
      }

      func scene(_ scene: UIScene, continue userActivity: NSUserActivity) -> Bool {
        SystemSearch.open(userActivity)
      }
    }
  #endif

  // MARK: The queue

  private static func run(_ result: @escaping FlutterResult, _ work: @escaping () -> Any?) {
    queue.async {
      let value = work()
      DispatchQueue.main.async { result(value) }
    }
  }

  /// Runs [calls] Core Spotlight calls and waits on this queue until each
  /// has completed; false when one failed or none answered in time.
  private static func waitFor(_ calls: Int, _ body: (@escaping (Error?) -> Void) -> Void) -> Bool {
    let group = DispatchGroup()
    let lock = NSLock()
    var failed = false
    for _ in 0..<calls { group.enter() }
    body { error in
      lock.lock()
      if error != nil { failed = true }
      lock.unlock()
      group.leave()
    }
    guard group.wait(timeout: .now() + callTimeout) == .success else { return false }
    lock.lock()
    defer { lock.unlock() }
    return !failed
  }

  // MARK: The calls (on the queue)

  private static func state() -> String {
    guard let ledger = loadLedger() else { return "" }
    var indexState: Data?
    let ok = waitFor(1) { done in
      index.fetchLastClientState { data, error in
        indexState = data
        done(error)
      }
    }
    guard ok, ledger.agrees(withIndexState: indexState) else {
      removeLedger()
      return ""
    }
    return ledger.state
  }

  private static func ledgerValue() -> Any? {
    guard !state().isEmpty, let ledger = loadLedger() else { return nil }
    return ledger.channelValue
  }

  /// One batch, which leaves a new client state in the index: the ledger
  /// moves to it only once the batch is journaled. A batch that failed may
  /// still have been written, so the ledger goes and the next pass starts
  /// over. Answers the new state, or "" when it failed.
  private static func batch(
    _ ledger: inout SystemSearchCore.Ledger,
    _ write: (@escaping (Error?) -> Void) -> Void
  ) -> String {
    let next = UUID().uuidString
    let ok = waitFor(2) { done in
      index.beginBatch()
      write(done)
      index.endBatch(withClientState: Data(next.utf8), completionHandler: done)
    }
    guard ok else {
      removeLedger()
      return ""
    }
    ledger.moved(to: next)
    return next
  }

  private static func put(_ raw: Any?) -> String {
    guard let list = raw as? [Any], var ledger = loadLedger() else { return "" }
    let items = list.compactMap(SystemSearchCore.Item.init)
    guard !items.isEmpty else { return ledger.state }
    let now = Date()
    let searchables = items.map { SystemSearchCore.searchableItem($0, now: now) }
    let state = batch(&ledger) { done in
      index.indexSearchableItems(searchables, completionHandler: done)
    }
    guard !state.isEmpty else { return "" }
    ledger.put(items, at: Int(now.timeIntervalSince1970))
    saveLedger(ledger)
    return state
  }

  private static func delete(_ raw: Any?) -> String {
    guard let ids = raw as? [String], var ledger = loadLedger() else { return "" }
    guard !ids.isEmpty else { return ledger.state }
    let state = batch(&ledger) { done in
      index.deleteSearchableItems(withIdentifiers: ids, completionHandler: done)
    }
    guard !state.isEmpty else { return "" }
    ledger.delete(ids)
    saveLedger(ledger)
    return state
  }

  private static func deleteDomains(_ raw: Any?) -> Bool {
    guard let domains = raw as? [String], !domains.isEmpty else { return true }
    let ok = waitFor(1) { done in
      index.deleteSearchableItems(withDomainIdentifiers: domains, completionHandler: done)
    }
    guard ok else { return false }
    if var ledger = loadLedger() {
      ledger.delete(domains: domains)
      saveLedger(ledger)
    }
    return true
  }

  /// Empties the app's whole index, never by the ledger's list, and starts
  /// the ledger over.
  private static func deleteAll() -> Bool {
    let ok = waitFor(1) { done in index.deleteAllSearchableItems(completionHandler: done) }
    if ok {
      saveLedger(.fresh())
    } else {
      removeLedger()
    }
    return ok
  }

  // MARK: The ledger file

  private static var ledgerURL: URL? {
    guard
      let support = try? FileManager.default.url(
        for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil,
        create: true)
    else { return nil }
    return support.appendingPathComponent("system_search", isDirectory: true)
      .appendingPathComponent("ledger.json")
  }

  private static func loadLedger() -> SystemSearchCore.Ledger? {
    guard let url = ledgerURL else { return nil }
    return SystemSearchCore.Ledger.decode(try? Data(contentsOf: url))
  }

  private static func saveLedger(_ ledger: SystemSearchCore.Ledger) {
    guard var url = ledgerURL, let data = ledger.encoded() else { return }
    let fm = FileManager.default
    try? fm.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    #if os(iOS)
      let options: Data.WritingOptions = [.atomic, .completeFileProtection]
    #else
      let options: Data.WritingOptions = [.atomic]
    #endif
    do {
      try data.write(to: url, options: options)
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try url.setResourceValues(values)
    } catch {
      // Unknown next time: the index is emptied and written again.
      try? fm.removeItem(at: url)
    }
  }

  private static func removeLedger() {
    guard let url = ledgerURL else { return }
    try? FileManager.default.removeItem(at: url)
  }

  // MARK: The OS asking for everything again

  /// Core Spotlight lost the index (or some items) and asks for them again.
  /// The ledger can't be trusted any more: it goes, and a running app is
  /// told, whose next pass starts over. Nothing is indexed from here: the
  /// records are Dart's, and no Dart runs for this.
  private final class IndexDelegate: NSObject, CSSearchableIndexDelegate {
    func searchableIndex(
      _ searchableIndex: CSSearchableIndex,
      reindexAllSearchableItemsWithAcknowledgementHandler acknowledgementHandler:
        @escaping () -> Void
    ) {
      SystemSearch.queue.async {
        SystemSearch.removeLedger()
        acknowledgementHandler()
        DispatchQueue.main.async { SystemSearch.channel?.invokeMethod("reindex", arguments: nil) }
      }
    }

    func searchableIndex(
      _ searchableIndex: CSSearchableIndex,
      reindexSearchableItemsWithIdentifiers identifiers: [String],
      acknowledgementHandler: @escaping () -> Void
    ) {
      SystemSearch.queue.async {
        if var ledger = SystemSearch.loadLedger() {
          ledger.delete(identifiers)
          SystemSearch.saveLedger(ledger)
        }
        acknowledgementHandler()
        DispatchQueue.main.async { SystemSearch.channel?.invokeMethod("reindex", arguments: nil) }
      }
    }
  }
}
