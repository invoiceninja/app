import Foundation

/// Where the home-screen widgets' files live, in the App Group container both
/// the app and the widget extension can reach: the snapshot the app writes,
/// and the commands a widget queues for the app (docs/home-screen-widgets.md).
///
/// Compiled into BOTH the Runner (the channel that writes) and the
/// HomeWidgets extension (which reads, and queues a Stop) — one copy of the
/// paths and the file rules.
enum WidgetFiles {
  /// iOS shares the Share Extension's group. macOS needs its own,
  /// team-prefixed (a sandboxed Mac App Store app below macOS 15).
  #if os(macOS)
    static let appGroup = "NPC44Y2C98.com.invoiceninja.admin.widgets"
  #else
    static let appGroup = "group.com.invoiceninja.admin"
  #endif

  private static let folder = "HomeWidgets"
  private static let snapshotName = "snapshot.json"
  private static let commandsFolder = "commands"

  /// The Darwin notification a widget posts after queueing a command, so a
  /// running Mac app applies it at once (`HomeWidgetsBridge`).
  static let commandsQueuedNotification = "com.invoiceninja.admin.widgetCommandsQueued"

  /// The widget `kind` strings — the same as Dart's `WidgetKind.wire`.
  static let kindSnapshot = "snapshot"
  static let kindAttention = "attention"
  static let kindTimer = "timer"

  static var root: URL? {
    FileManager.default
      .containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
      .appendingPathComponent(folder, isDirectory: true)
  }

  static var snapshotURL: URL? { root?.appendingPathComponent(snapshotName) }

  static var commandsURL: URL? {
    root?.appendingPathComponent(commandsFolder, isDirectory: true)
  }

  /// Replaces the snapshot atomically. `.completeUntilFirstUserAuthentication`
  /// so a widget can read it while the phone is locked (after the first unlock
  /// since boot).
  static func writeSnapshot(_ data: Data) throws {
    guard let root, let url = snapshotURL else { throw CocoaError(.fileNoSuchFile) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    // Not in device backups: a copy of the user's figures and task names must
    // not travel to another device in an iCloud / Finder backup.
    var folder = root
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? folder.setResourceValues(values)
    #if os(iOS)
      try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    #else
      try data.write(to: url, options: [.atomic])
    #endif
  }

  static func readSnapshot() -> Data? {
    guard let url = snapshotURL else { return nil }
    return try? Data(contentsOf: url)
  }

  /// The watch projection Dart last wrote (docs/watch-apps.md), which the
  /// watch relay sends and checks commands against, and the ids it took.
  static var watchStateURL: URL? { root?.appendingPathComponent("watch.json") }
  static var watchRelayURL: URL? { root?.appendingPathComponent("watch_relay.json") }

  static func writeWatchState(_ data: Data) throws {
    guard let root, let url = watchStateURL else { throw CocoaError(.fileNoSuchFile) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    #if os(iOS)
      try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    #else
      try data.write(to: url, options: [.atomic])
    #endif
  }

  static func readWatchState() -> Data? {
    guard let url = watchStateURL else { return nil }
    return try? Data(contentsOf: url)
  }

  private static func readWatchRelay() -> [String: Any] {
    guard
      let url = watchRelayURL, let data = try? Data(contentsOf: url),
      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return [:] }
    return json
  }

  private static func updateWatchRelay(_ change: (inout [String: Any]) -> Void) {
    var json = readWatchRelay()
    change(&json)
    guard let url = watchRelayURL, let data = try? JSONSerialization.data(withJSONObject: json)
    else { return }
    try? data.write(to: url, options: [.atomic])
  }

  static func readWatchRelaySeen() -> [String] {
    (readWatchRelay()["seen"] as? [Any])?.compactMap { $0 as? String } ?? []
  }

  static func writeWatchRelaySeen(_ seen: [String]) {
    updateWatchRelay { $0["seen"] = seen }
  }

  /// When the watch app last sent anything (a look or a command): proof it
  /// is alive, for `WatchReminderPolicy`.
  static func watchHeardAt() -> Date? {
    guard let ms = (readWatchRelay()["heardAt"] as? NSNumber)?.doubleValue, ms > 0 else { return nil }
    return Date(timeIntervalSince1970: ms / 1000)
  }

  static func recordWatchHeard(_ at: Date = Date()) {
    updateWatchRelay { $0["heardAt"] = NSNumber(value: Int64(at.timeIntervalSince1970 * 1000)) }
  }

  /// A command file name: a UUID and `.json`, nothing that can path out.
  static func isCommandName(_ name: String) -> Bool {
    name.range(of: "^[A-Za-z0-9-]{1,64}\\.json$", options: .regularExpression) != nil
  }

  /// Queues a command for the app (written by the extension's Stop intent).
  /// Named by its `id` when that makes a command name, else by a fresh UUID:
  /// a file `commands()` would never list could never be applied or deleted.
  /// [dir] is for tests (docs/native-tests.md).
  static func queueCommand(_ command: [String: Any], in dir: URL? = commandsURL) throws {
    guard let dir else { throw CocoaError(.fileNoSuchFile) }
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    var id = (command["id"] as? String) ?? ""
    if !isCommandName("\(id).json") { id = UUID().uuidString }
    let data = try JSONSerialization.data(withJSONObject: command)
    try data.write(to: dir.appendingPathComponent("\(id).json"), options: [.atomic])
  }

  /// Every queued command as `{fileId, json}`, oldest tap first.
  ///
  /// Ordered by the command's own `at`, not the file's creation date: a file
  /// timestamp is a "required reason" API (it would need a privacy manifest),
  /// and the tap time is the order that matters anyway.
  static func commands(in dir: URL? = commandsURL) -> [[String: String]] {
    guard
      let dir,
      let files = try? FileManager.default.contentsOfDirectory(
        at: dir, includingPropertiesForKeys: nil)
    else { return [] }
    let entries: [(at: Int64, entry: [String: String])] = files
      .filter { isCommandName($0.lastPathComponent) }
      .compactMap { url in
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let json =
          (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
        let at = (json?["at"] as? NSNumber)?.int64Value ?? 0
        return (at, ["fileId": url.lastPathComponent, "json": text])
      }
    return entries.sorted { $0.at < $1.at }.map(\.entry)
  }

  /// `taskId|runningSince` → stop time (epoch ms: its `stopAt`, else the
  /// tap) for every queued Stop — the
  /// widget shows that session as stopped already. Keyed by the session, not
  /// the task: a stop still waiting (deferred for another company) must not
  /// mark a later, restarted session of the same task as stopped.
  ///
  /// A Stop all (the Task Timer Control, Siri's Stop My Timer, the watch)
  /// counts for each timer it names.
  static func pendingStops(in dir: URL? = commandsURL) -> [String: Int64] {
    var out: [String: Int64] = [:]
    for json in queuedJSON(in: dir) {
      // A chosen end ("Stopped at…", Stop My Timer At) is when it stopped,
      // never after the tap.
      let tap = (json["at"] as? NSNumber)?.int64Value ?? 0
      let at = (json["stopAt"] as? NSNumber).map { min($0.int64Value, tap) } ?? tap
      switch json["kind"] as? String {
      case "stop":
        guard let task = json["taskId"] as? String else { continue }
        let since = (json["runningSince"] as? NSNumber)?.int64Value ?? 0
        out[stopKey(task, since)] = at
      case "stopAll":
        for t in (json["timers"] as? [Any] ?? []).compactMap({ $0 as? [String: Any] }) {
          guard let task = t["taskId"] as? String else { continue }
          let since = (t["runningSince"] as? NSNumber)?.int64Value ?? 0
          out[stopKey(task, since)] = at
        }
      default:
        continue
      }
    }
    return out
  }

  /// Every quick start Siri or the Task Timer Control queued (`source`
  /// `siri` / `control`, `TimerIntentsCore.Source`) that the app hasn't
  /// applied yet. The Live Activity and the Control show it running from its
  /// tap (`TimerIntentsCore.withPendingStarts`); the app keeps exactly these
  /// as long as a stop. A watch's start is the watch's to show.
  /// Only [userId]'s: another user's file is never applied to this one.
  static func pendingStarts(userId: String, in dir: URL? = commandsURL) -> [PendingStart] {
    queuedJSON(in: dir).compactMap { json in
      guard
        !userId.isEmpty, json["userId"] as? String == userId,
        json["kind"] as? String == "quickStart", json["answer"] == nil,
        ["siri", "control"].contains(json["source"] as? String ?? ""),
        let company = json["companyId"] as? String, !company.isEmpty,
        let task = json["taskId"] as? String, !task.isEmpty,
        let at = WidgetJSON.date(json["at"])
      else { return nil }
      return PendingStart(
        companyId: company, taskId: task, pin: json["pin"] as? String ?? "", at: at)
    }
  }

  /// A queued quick start, as `pendingStarts` reads it.
  struct PendingStart: Equatable {
    var companyId: String
    var taskId: String
    var pin: String
    var at: Date
  }

  private static func queuedJSON(in dir: URL?) -> [[String: Any]] {
    commands(in: dir).compactMap { entry in
      guard let data = entry["json"]?.data(using: .utf8) else { return nil }
      return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
  }

  static func stopKey(_ taskId: String, _ runningSinceMs: Int64) -> String {
    "\(taskId)|\(runningSinceMs)"
  }

  static func stopKey(_ taskId: String, _ runningSince: Date) -> String {
    stopKey(taskId, WidgetJSON.ms(runningSince))
  }

  static func deleteCommand(_ fileId: String, in dir: URL? = commandsURL) {
    guard isCommandName(fileId), let dir else { return }
    try? FileManager.default.removeItem(at: dir.appendingPathComponent(fileId))
  }

  static func deleteAllCommands() {
    guard let dir = commandsURL else { return }
    try? FileManager.default.removeItem(at: dir)
  }
}
