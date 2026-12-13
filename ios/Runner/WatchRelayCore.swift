import Foundation

/// The phone half of the watch contract that needs no WatchConnectivity
/// (docs/watch-apps.md): the envelope check every message from the watch
/// passes before it becomes a queued command, the relay's memory of the ids
/// it took, and the replies. Pure Foundation, so
/// `tools/widget_snapshot_contract.sh` runs it against
/// `test/fixtures/home_widgets/watch_relay_cases.json` on any Mac (CI's
/// apple-ios job); the Kotlin twin is `WatchRelayCheck.kt`, run by the same
/// cases.
///
/// The relay checks the envelope; the app checks the meaning — whether the
/// start was offered, the session is the one shown, the booking the same — in
/// Dart, when it applies the command (`checkWatchStart`, the repository's
/// guards). Nothing here may throw or crash on what a watch sends.
enum WatchRelayCore {
  /// `v` of every message both ways; a watch that sends a newer one is told
  /// `version` and should ask the user to update the phone app.
  static let version = 1

  /// A message larger than this is refused unread.
  static let maxBytes = 16 * 1024

  /// The largest projection sent (`kWatchStateMaxBytes`).
  static let stateMaxBytes = 48 * 1024

  /// A tap older than this is refused (`kWidgetCommandMaxAge`).
  static let maxAgeMs: Int64 = 7 * 24 * 3600 * 1000

  /// The most commands in a batch (`kWidgetCommandBatchMax`).
  static let batchMax = 6

  /// The ids remembered, to refuse a second copy of a command.
  static let seenKept = 500

  /// What the watch may send. Not `start`: the widgets' open-the-app start
  /// needs the phone's screen.
  static let kinds: Set<String> = [
    "stop", "stopAll", "undoStop", "keepGoing", "quickStart", "switch",
    "cancelStart", "batch",
  ]

  /// The verdict on one message: `queued` with the command to write (its
  /// `at` clamped to the phone's clock and `source` set to `watch`), else
  /// the refusal's reason (`malformed`, `tooLarge`, `version`,
  /// `unknownKind`, `wrongUser`, `expired`, `duplicate`).
  struct Verdict {
    var reason: String
    var id: String?
    var command: [String: Any]?

    var queued: Bool { reason == "queued" }

    /// What goes back to the watch: `{v, id, status, reason}`. A duplicate
    /// is "queued": the first copy was.
    var reply: [String: Any] {
      var out: [String: Any] = [
        "v": WatchRelayCore.version,
        "status": queued || reason == "duplicate" ? "queued" : "refused",
      ]
      if let id { out["id"] = id }
      if !queued { out["reason"] = reason }
      return out
    }
  }

  static func check(
    _ data: Data, state: [String: Any]?, nowMs: Int64, seen: Set<String>
  ) -> Verdict {
    if data.count > maxBytes { return Verdict(reason: "tooLarge") }
    guard
      !data.isEmpty,
      let json = try? JSONSerialization.jsonObject(with: data),
      let raw = json as? [String: Any]
    else { return Verdict(reason: "malformed") }
    guard let v = raw["v"] as? NSNumber, !isBool(v), v.doubleValue == Double(version)
    else { return Verdict(reason: "version") }
    guard let id = raw["id"] as? String, isId(id) else { return Verdict(reason: "malformed") }
    guard let kind = raw["kind"] as? String, kinds.contains(kind) else {
      return Verdict(reason: "unknownKind", id: id)
    }
    guard let at = millis(raw["at"]) else { return Verdict(reason: "malformed", id: id) }
    var command = raw
    command["source"] = "watch"
    command["at"] = NSNumber(value: min(at, nowMs))
    if kind == "batch" {
      guard let list = raw["commands"] as? [Any], !list.isEmpty, list.count <= batchMax else {
        return Verdict(reason: "malformed", id: id)
      }
      var members: [[String: Any]] = []
      for item in list {
        guard let m = item as? [String: Any], let mid = m["id"] as? String, isId(mid) else {
          return Verdict(reason: "malformed", id: id)
        }
        guard let mk = m["kind"] as? String, mk != "batch", kinds.contains(mk) else {
          return Verdict(reason: "unknownKind", id: id)
        }
        guard let mat = millis(m["at"]) else { return Verdict(reason: "malformed", id: id) }
        var member = m
        member["at"] = NSNumber(value: min(mat, nowMs))
        members.append(member)
      }
      command["commands"] = members
    }
    guard
      state?["signedIn"] as? Bool == true,
      let user = state?["userId"] as? String, !user.isEmpty,
      raw["userId"] as? String == user
    else { return Verdict(reason: "wrongUser", id: id) }
    if nowMs - at > maxAgeMs { return Verdict(reason: "expired", id: id) }
    if seen.contains(id) { return Verdict(reason: "duplicate", id: id) }
    return Verdict(reason: "queued", id: id, command: command)
  }

  /// A command file name: the same rule as `WidgetFiles.isCommandName`.
  static func isId(_ id: String) -> Bool {
    id.range(of: "^[A-Za-z0-9-]{1,64}$", options: .regularExpression) != nil
  }

  /// Epoch ms, or nil for anything that isn't a finite, positive number in
  /// `DateTime`'s range.
  static func millis(_ value: Any?) -> Int64? {
    guard let n = value as? NSNumber, !isBool(n) else { return nil }
    let d = n.doubleValue
    guard d.isFinite, d > 0, d <= 8.64e15 else { return nil }
    return Int64(d)
  }

  private static func isBool(_ n: NSNumber) -> Bool {
    CFGetTypeID(n) == CFBooleanGetTypeID()
  }

  /// Whether the watch app's presence changed enough to tell the app
  /// ([previous] nil: never recorded). A first launch with no watch app is
  /// not a change: every iPhone user would otherwise pay a widget fetch.
  static func installedChanged(previous: Bool?, now: Bool) -> Bool {
    previous.map { $0 != now } ?? now
  }

  /// [seen] with [id] added, the newest [seenKept] kept (in order).
  static func remember(_ id: String, in seen: [String]) -> [String] {
    var out = seen.filter { $0 != id }
    out.append(id)
    if out.count > seenKept { out.removeFirst(out.count - seenKept) }
    return out
  }
}
