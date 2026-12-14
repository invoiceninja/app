import Foundation
import XCTest

#if canImport(WatchCore)
  @testable import WatchCore
#else
  @testable import InvoiceNinjaWatch
#endif

/// The watch's own words in every language (docs/watch-apps.md, Words):
/// ios/InvoiceNinjaWatch/<lang>.lproj/Watch.strings, read by path like the
/// fixtures, so `swift test` on the Mac and the Simulator run check the files
/// the app builds from. A key added to `WatchWords.ownEnglish` fails here
/// until every language has it.
final class WatchStringsTests: XCTestCase {
  static var ios: URL {
    URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()  // WatchCoreTests
      .deletingLastPathComponent()  // Tests
      .deletingLastPathComponent()  // WatchCore
      .deletingLastPathComponent()  // ios
  }

  /// The regions of `<dir>/*.lproj/<file>`.
  static func regions(_ dir: String, _ file: String) -> Set<String> {
    let root = ios.appendingPathComponent(dir)
    let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
    return Set(
      names.filter { $0.hasSuffix(".lproj") }
        .filter { FileManager.default.fileExists(atPath: root.appendingPathComponent("\($0)/\(file)").path) }
        .map { String($0.dropLast(".lproj".count)) })
  }

  static func table(_ region: String) -> [String: String]? {
    let url = ios.appendingPathComponent("InvoiceNinjaWatch/\(region).lproj/Watch.strings")
    guard let data = try? Data(contentsOf: url) else { return nil }
    return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: String]
  }

  static func placeholders(_ s: String) -> [String] {
    let regex = try! NSRegularExpression(pattern: ":[a-z_]+")
    return regex.matches(in: s, range: NSRange(s.startIndex..., in: s))
      .map { String(s[Range($0.range, in: s)!]) }
      .sorted()
  }

  func testEveryLanguageOfTheIPhoneAppHasTheWatchsWords() {
    let phone = Self.regions("Runner", "AppShortcuts.strings")
    XCTAssertFalse(phone.isEmpty, "no ios/Runner/*.lproj/AppShortcuts.strings at \(Self.ios.path)")
    XCTAssertEqual(Self.regions("InvoiceNinjaWatch", "Watch.strings"), phone)
  }

  func testEveryTableHasEveryKeyWithItsPlaceholders() {
    let english = WatchWords.ownEnglish
    for region in Self.regions("InvoiceNinjaWatch", "Watch.strings").sorted() {
      guard let table = Self.table(region) else {
        XCTFail("\(region).lproj/Watch.strings does not parse")
        continue
      }
      XCTAssertEqual(Set(english.keys).subtracting(table.keys).sorted(), [], "\(region): missing keys")
      XCTAssertEqual(Set(table.keys).subtracting(english.keys).sorted(), [], "\(region): keys not in ownEnglish")
      for (key, en) in english {
        guard let s = table[key] else { continue }
        XCTAssertFalse(s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(region).\(key) is blank")
        XCTAssertEqual(Self.placeholders(s), Self.placeholders(en), "\(region).\(key): placeholders")
        if !en.contains("—") { XCTAssertFalse(s.contains("—"), "\(region).\(key): an em dash") }
      }
    }
  }

  func testTheEnglishTableIsTheCatalog() {
    XCTAssertEqual(Self.table("en"), WatchWords.ownEnglish)
  }

  func testOwnReadsTheBundlesTable() throws {
    // A bundle holding only a German table: `own` answers in German, and
    // fills its placeholders.
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("WatchStringsTests-\(UUID().uuidString)")
    let lproj = dir.appendingPathComponent("de.lproj")
    try FileManager.default.createDirectory(at: lproj, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try Data(contentsOf: Self.ios.appendingPathComponent("InvoiceNinjaWatch/de.lproj/Watch.strings"))
      .write(to: lproj.appendingPathComponent("Watch.strings"))
    let bundle = try XCTUnwrap(Bundle(path: lproj.path))
    let words = WatchWords(bundle: bundle)
    let german = try XCTUnwrap(Self.table("de"))
    XCTAssertEqual(words.own("cancel"), german["cancel"])
    XCTAssertEqual(words.own("stop_at", ["time": "9:14"]), german["stop_at"]?.replacingOccurrences(of: ":time", with: "9:14"))
    XCTAssertFalse(words.own("stop_at", ["time": "9:14"]).contains(":time"))
  }
}
