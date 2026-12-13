import Foundation
import XCTest

#if canImport(WatchCore)
  @testable import WatchCore
#else
  @testable import InvoiceNinjaWatch
#endif

/// The phone's golden projections (test/fixtures/home_widgets), read by path:
/// `swift test` runs on the Mac, and the watchOS Simulator reads the Mac's
/// files too, so both runs read the very files the Dart tests write.
enum Fixtures {
  static var root: URL {
    URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()  // WatchCoreTests
      .deletingLastPathComponent()  // Tests
      .deletingLastPathComponent()  // WatchCore
      .deletingLastPathComponent()  // ios
      .deletingLastPathComponent()  // repo
      .appendingPathComponent("test/fixtures/home_widgets")
  }

  static func data(_ name: String) -> Data {
    (try? Data(contentsOf: root.appendingPathComponent(name))) ?? Data()
  }

  static func json(_ name: String) -> [String: Any] {
    ((try? JSONSerialization.jsonObject(with: data(name))) as? [String: Any]) ?? [:]
  }

  /// The fixture's write: 2026-10-14 11:30 UTC; t1 runs from 10:00.
  static let writtenAt: Int64 = 1_791_977_400_000
  static let t1Since: Int64 = 1_791_972_000_000

  static let utc = WatchFormat(locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "UTC")!)

  /// v1_watch.json, changed by [edit].
  static func projection(
    _ name: String = "v1_watch.json", _ edit: (inout [String: Any]) -> Void = { _ in }
  ) -> WatchProjection {
    var j = json(name)
    edit(&j)
    let data = (try? JSONSerialization.data(withJSONObject: j)) ?? Data()
    return WatchProjection.decode(data)!
  }

  /// An engine that has the fixture, as of 11:30.
  static func engine(
    _ name: String = "v1_watch.json", _ edit: (inout [String: Any]) -> Void = { _ in }
  ) -> WatchEngine {
    var e = WatchEngine(format: utc)
    e.receive(projection(name, edit), now: writtenAt)
    return e
  }

  /// Edits the `timer` block.
  static func timer(_ j: inout [String: Any], _ edit: (inout [String: Any]) -> Void) {
    var t = j["timer"] as? [String: Any] ?? [:]
    edit(&t)
    j["timer"] = t
  }

  static func secondTimer() -> [String: Any] {
    [
      "companyId": "co2", "taskId": "t9", "title": "Pantry app QA", "client": "Side projects",
      "project": "", "runningSince": t1Since + 4_000_000, "workedSoFar": 0, "canStop": true,
      "inForm": false,
    ]
  }

  /// The command [q] carries, decoded.
  static func body(_ q: QueuedCommand?) -> [String: Any] {
    guard let q else { return [:] }
    return ((try? JSONSerialization.jsonObject(with: Data(q.json.utf8))) as? [String: Any]) ?? [:]
  }

  static func int(_ v: Any?) -> Int64? { (v as? NSNumber)?.int64Value }
}
