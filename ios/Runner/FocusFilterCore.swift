import Foundation

/// The pure half of the Focus filter (docs/focus-filter.md): the file its
/// intent writes and the app reads, and the companies it offers. Foundation
/// only, so `native_tests/apple` runs it as it ships; `FocusFilter.swift`
/// holds the intent, which both Runners compile.
///
/// The intent never switches anything. It writes `focus.json` in the App
/// Group, `{v, companyId, name, seq, at}`, and the app applies it the next
/// time it is in front, through its guarded company switch. `seq` names one
/// activation: it moves on only when the filter's company changes (a Focus
/// starting, ending, or set to another company), so the system calling the
/// intent again with the same company, or the app reconciling on every
/// return, is never a new activation the app would apply again.
enum FocusFilterCore {
  static let fileName = "focus.json"

  /// Posted after a change is written, so a running app reads it at once.
  static let changedNotification = "com.invoiceninja.admin.focusChanged"

  /// The file's own version; a newer one is read as no filter.
  static let version = 1

  /// Bounds on what is read back: a name is shown, never parsed.
  static let maxName = 200
  static let maxSeq = 9_007_199_254_740_991  // 2^53 - 1, Dart's safe integer

  struct State: Equatable {
    /// Empty: no Focus filter is on.
    var companyId: String = ""
    var name: String = ""
    var seq: Int = 0
    /// When this activation was written, epoch ms.
    var at: Int64 = 0

    var isOn: Bool { !companyId.isEmpty }

    /// What the bridge hands Dart (`FocusFilter.fromChannel`).
    var channel: [String: Any] {
      ["companyId": companyId, "name": name, "seq": seq, "at": at]
    }
  }

  /// A company id as the server mints them: a hashid, nothing that can carry
  /// a path or a newline.
  static func isCompanyId(_ id: String) -> Bool {
    // \A and \z, not ^ and $: ICU's $ also matches before a final newline.
    id.range(of: "\\A[A-Za-z0-9_-]{1,64}\\z", options: .regularExpression) != nil
  }

  /// The state in [data]; no filter for anything unreadable, a newer
  /// version, or a company id that isn't one.
  static func decode(_ data: Data?) -> State {
    guard
      let data,
      let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
      (json["v"] as? NSNumber)?.doubleValue == Double(version)
    else { return State() }
    var state = State()
    state.seq = bounded(json["seq"], max: maxSeq)
    state.at = Int64(bounded(json["at"], max: maxSeq))
    let id = json["companyId"] as? String ?? ""
    if isCompanyId(id) {
      state.companyId = id
      state.name = String((json["name"] as? String ?? "").prefix(maxName))
    }
    return state
  }

  static func encode(_ state: State) -> Data {
    let json: [String: Any] = [
      "v": version, "companyId": state.companyId, "name": state.name,
      "seq": state.seq, "at": state.at,
    ]
    return (try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])) ?? Data()
  }

  /// The state once the filter names [companyId] ([name] its display name;
  /// empty when the Focus ended): unchanged, `changed` false, when it already
  /// names that company, else the next activation.
  static func next(after old: State, companyId: String, name: String, now: Date) -> (
    state: State, changed: Bool
  ) {
    let id = isCompanyId(companyId) ? companyId : ""
    let shown = id.isEmpty ? "" : String(name.prefix(maxName))
    if id == old.companyId {
      // The same activation. A rename only refreshes the name Device Settings
      // shows; it is no new activation.
      var same = old
      same.name = shown
      return (same, false)
    }
    let seq = old.seq >= maxSeq ? 1 : old.seq + 1
    let at = Int64((now.timeIntervalSince1970 * 1000).rounded())
    return (State(companyId: id, name: shown, seq: seq, at: at), true)
  }

  static func read(in dir: URL?) -> State {
    guard let dir else { return State() }
    return decode(try? Data(contentsOf: dir.appendingPathComponent(fileName)))
  }

  /// Records what the filter names in [dir] and says whether it changed.
  /// Atomic; never thrown past: a filter that can't write leaves the app in
  /// the company it is in.
  @discardableResult
  static func record(companyId: String, name: String, in dir: URL?, now: Date = Date()) -> (
    state: State, changed: Bool
  ) {
    // The intent and the bridge's reconcile both write, from different
    // threads of the one process: one read-modify-write at a time.
    lock.lock()
    defer { lock.unlock() }
    let old = read(in: dir)
    let (state, changed) = next(after: old, companyId: companyId, name: name, now: now)
    guard let dir, state != old else { return (state, changed) }
    do {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      #if os(iOS)
        // Readable after the first unlock since boot: a Focus can start on
        // a locked phone, and the app is launched in the background for it.
        try encode(state).write(
          to: dir.appendingPathComponent(fileName),
          options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
      #else
        try encode(state).write(to: dir.appendingPathComponent(fileName), options: [.atomic])
      #endif
    } catch {
      return (old, false)
    }
    return (state, changed)
  }

  /// The companies the filter offers: every company the app's snapshot lists,
  /// once each, and never "Current company" (a Focus that follows the active
  /// company would change nothing).
  static func companies(_ listed: [(id: String, name: String)]) -> [(id: String, name: String)] {
    var seen = Set<String>()
    return listed.filter { isCompanyId($0.id) && seen.insert($0.id).inserted }
  }

  private static let lock = NSLock()

  /// Whether [state] was written within [window] of [now]: the intent may
  /// still be running, and the system's record may not have caught up, so
  /// the reconcile leaves it alone.
  static func isFresh(_ state: State, now: Date, window: TimeInterval = 10) -> Bool {
    guard state.at > 0 else { return false }
    let ms = (now.timeIntervalSince1970 * 1000).rounded()
    return ms - Double(state.at) < window * 1000
  }

  private static func bounded(_ raw: Any?, max: Int) -> Int {
    guard let d = (raw as? NSNumber)?.doubleValue, d.isFinite, d > 0 else { return 0 }
    return d >= Double(max) ? max : Int(d)
  }
}
