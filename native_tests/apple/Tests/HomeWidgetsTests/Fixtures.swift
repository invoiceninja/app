import Foundation

/// The golden snapshots the Dart builder writes (test/fixtures/home_widgets/,
/// widget_snapshot_builder_test.dart): the same files the Kotlin decoder and
/// tools/widget_snapshot_contract.swift read.
enum Fixtures {
  static let directory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()  // HomeWidgetsTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // apple
    .deletingLastPathComponent()  // native_tests
    .deletingLastPathComponent()  // the repo
    .appendingPathComponent("test/fixtures/home_widgets", isDirectory: true)

  static let names = ["v1_full.json", "v1_signed_out.json", "v1_timer.json", "v99_future.json"]

  static func data(_ name: String) -> Data {
    let url = directory.appendingPathComponent(name)
    guard let data = FileManager.default.contents(atPath: url.path) else {
      fatalError("missing fixture \(url.path)")
    }
    return data
  }

  static func json(_ name: String) -> [String: Any] {
    try! JSONSerialization.jsonObject(with: data(name)) as! [String: Any]
  }

  static func encode(_ object: Any) -> Data {
    try! JSONSerialization.data(withJSONObject: object)
  }

  /// Noon on the fixtures' day (2026-10-14), in the device's time zone.
  static var fixtureNoon: Date {
    WidgetDay.noon("2026-10-14")
  }
}

enum WidgetDay {
  static func noon(_ iso: String) -> Date {
    var c = DateComponents()
    let parts = iso.split(separator: "-").map { Int($0)! }
    (c.year, c.month, c.day, c.hour) = (parts[0], parts[1], parts[2], 12)
    return Calendar(identifier: .gregorian).date(from: c)!
  }
}

/// Every way a value can be the wrong type, for the "never crashes" sweeps.
enum Mutations {
  static let wrongValues: [Any] = [
    NSNull(), "", "x", 0, -1, 1.5, 1e300, -1e300, Int64.max, Int64.min, true, [Any](),
    [String: Any](), ["a", 1], ["k": "v"], String(repeating: "Ω", count: 10_000),
  ]

  /// [root] with the value at every path, one at a time, replaced by each of
  /// [wrongValues] (and removed), as JSON data.
  static func everyMutation(of root: Any, limit: Int = 20_000) -> [Data] {
    var out: [Data] = []
    func visit(_ path: [AnyHashable]) {
      guard out.count < limit else { return }
      let node = value(at: path, in: root)
      if let map = node as? [String: Any] {
        for key in map.keys.sorted() { visit(path + [key]) }
      } else if let list = node as? [Any] {
        for i in list.indices { visit(path + [i]) }
      }
      guard !path.isEmpty else { return }
      for wrong in wrongValues + [Removed.marker] {
        let mutated = replacing(path, with: wrong, in: root)
        if JSONSerialization.isValidJSONObject(mutated) {
          out.append(try! JSONSerialization.data(withJSONObject: mutated))
        }
      }
    }
    visit([])
    return out
  }

  enum Removed { case marker }

  private static func value(at path: [AnyHashable], in node: Any) -> Any? {
    guard let head = path.first else { return node }
    if let key = head as? String, let map = node as? [String: Any], let next = map[key] {
      return value(at: Array(path.dropFirst()), in: next)
    }
    if let i = head as? Int, let list = node as? [Any], list.indices.contains(i) {
      return value(at: Array(path.dropFirst()), in: list[i])
    }
    return nil
  }

  private static func replacing(_ path: [AnyHashable], with new: Any, in node: Any) -> Any {
    guard let head = path.first else { return new }
    let rest = Array(path.dropFirst())
    if let key = head as? String, var map = node as? [String: Any] {
      if rest.isEmpty, new is Removed {
        map[key] = nil
      } else if let child = map[key] {
        map[key] = replacing(rest, with: new, in: child)
      }
      return map
    }
    if let i = head as? Int, var list = node as? [Any], list.indices.contains(i) {
      if rest.isEmpty, new is Removed {
        list.remove(at: i)
      } else {
        list[i] = replacing(rest, with: new, in: list[i])
      }
      return list
    }
    return node
  }
}
