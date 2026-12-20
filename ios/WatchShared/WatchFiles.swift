import Foundation

/// Where the Apple Watch app keeps what it knows (docs/watch-apps.md § Apple
/// Watch app): the last projection, its queue and wrist state, and the face
/// the complications draw — in the App Group container its complications
/// (and the Stop timer control) can read. The same group id as the iPhone's,
/// but on the watch: a container of its own there.
///
/// Compiled into the watch app and its widget extension.
enum WatchFiles {
  static let appGroup = "group.com.invoiceninja.admin"

  /// The widget `kind` of the complications and the Smart Stack card.
  static let faceKind = "com.invoiceninja.admin.watch.timer"

  static var root: URL? {
    let base =
      FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
      // An unsigned Simulator build has no group: its own support folder.
      ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
    return base?.appendingPathComponent("WatchTimer", isDirectory: true)
  }

  static var projectionURL: URL? { root?.appendingPathComponent("projection.json") }
  static var localURL: URL? { root?.appendingPathComponent("local.json") }
  static var faceURL: URL? { root?.appendingPathComponent("face.json") }

  static func read(_ url: URL?) -> Data? {
    guard let url else { return nil }
    return try? Data(contentsOf: url)
  }

  /// Atomic, and readable after the first unlock (a complication may read
  /// it with the watch locked on the wrist); never in a backup.
  static func write(_ data: Data, to url: URL?) {
    guard let root, let url else { return }
    do {
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
      var folder = root
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try? folder.setResourceValues(values)
      try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    } catch {
      // Nothing to do: the next change writes it again.
    }
  }

  static func loadLocal() -> WatchLocal {
    guard let data = read(localURL), let local = try? JSONDecoder().decode(WatchLocal.self, from: data)
    else { return WatchLocal() }
    return local
  }

  static func saveLocal(_ local: WatchLocal) {
    guard let data = try? JSONEncoder().encode(local) else { return }
    write(data, to: localURL)
  }

  static func loadProjection() -> (WatchProjection, Data)? {
    guard let data = read(projectionURL), let p = WatchProjection.decode(data) else { return nil }
    return (p, data)
  }

  static func saveProjection(_ data: Data) { write(data, to: projectionURL) }

  static func loadFace() -> [FaceEntry] {
    guard let data = read(faceURL), let entries = try? JSONDecoder().decode([FaceEntry].self, from: data)
    else { return [] }
    return entries
  }

  /// Writes [entries]; false when they are what is there already, so the
  /// caller spares the complications' reload budget.
  @discardableResult
  static func saveFace(_ entries: [FaceEntry]) -> Bool {
    guard let data = try? JSONEncoder().encode(entries) else { return false }
    if read(faceURL) == data { return false }
    write(data, to: faceURL)
    return true
  }

  /// The engine as the files have it.
  /// Built with its projection, so the persisted session tokens are matched
  /// against the running timers, not cleared by an engine that has none yet.
  static func engine() -> WatchEngine {
    WatchEngine(local: loadLocal(), projection: loadProjection()?.0)
  }
}
