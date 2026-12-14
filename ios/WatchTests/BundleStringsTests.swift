import Foundation
import XCTest

@testable import InvoiceNinjaWatch

/// The built watch app and its complications carry every language's `Watch`
/// table (tools/add_watch_localizations.rb puts it in both targets): the app
/// for its screens and the faces' labels, the extension for the Stop timer
/// Control's reply, which `own` looks up in the bundle it runs in.
final class BundleStringsTests: XCTestCase {
  private var regions: [String] {
    WatchStringsTests.regions("InvoiceNinjaWatch", "Watch.strings").sorted()
  }

  private func check(_ bundle: Bundle, _ name: String) {
    XCTAssertFalse(regions.isEmpty)
    for region in regions {
      guard let path = bundle.path(forResource: "Watch", ofType: "strings", inDirectory: nil, forLocalization: region),
        let table = NSDictionary(contentsOfFile: path) as? [String: String]
      else {
        XCTFail("\(name) has no \(region).lproj/Watch.strings")
        continue
      }
      XCTAssertEqual(Set(WatchWords.ownEnglish.keys).subtracting(table.keys).sorted(), [], "\(name) \(region): missing keys")
    }
  }

  func testTheAppCarriesEveryLanguage() {
    check(.main, "InvoiceNinjaWatch")
  }

  func testTheComplicationsCarryEveryLanguage() throws {
    let url = try XCTUnwrap(Bundle.main.builtInPlugInsURL?.appendingPathComponent("WatchWidgets.appex"))
    check(try XCTUnwrap(Bundle(url: url)), "WatchWidgets")
  }

  func testOwnAnswersInTheBundlesLanguage() throws {
    let path = try XCTUnwrap(Bundle.main.path(forResource: "ja", ofType: "lproj"))
    let words = WatchWords(bundle: try XCTUnwrap(Bundle(path: path)))
    let japanese = try XCTUnwrap(WatchStringsTests.table("ja"))
    XCTAssertEqual(words.own("nothing_running"), japanese["nothing_running"])
    XCTAssertNotEqual(words.own("nothing_running"), WatchWords.ownEnglish["nothing_running"])
  }
}
