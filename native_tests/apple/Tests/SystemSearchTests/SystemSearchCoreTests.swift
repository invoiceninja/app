import CoreSpotlight
import Foundation
import XCTest

@testable import SystemSearch

/// The pure half of records in Spotlight (docs/system-search.md): only the
/// app's own record link opens, an item from Dart is bounded before it
/// reaches the index, and the ledger agrees with an index only when it should.
final class SystemSearchCoreTests: XCTestCase {
  typealias Core = SystemSearchCore

  static let link = "invoiceninja://app/clients/Wpmbk5ezJn?company=Xrtq1oa8Aq"

  static func raw(
    id: String = link, domain: String = "Xrtq1oa8Aq.client", title: String = "Acme",
    keywords: [Any] = ["0042"], updated: Any = 1_766_300_000
  ) -> [String: Any] {
    [
      "id": id, "domain": domain, "title": title, "description": "Client",
      "keywords": keywords, "updated": updated, "hash": "abc",
    ]
  }

  // MARK: Opening a result

  func testTheAppsOwnRecordLinkOpens() {
    XCTAssertEqual(Core.openableLink(Self.link)?.absoluteString, Self.link)
    XCTAssertNotNil(Core.openableLink("invoiceninja://app/purchase_orders/abc?company=x"))
    XCTAssertNotNil(Core.openableLink("invoiceninja://app/clients/abc"))
  }

  func testEveryOtherIdentifierIsRefused() {
    for bad in [
      nil, "", "https://invoicing.co/app/clients/a?company=b",
      "invoiceninja://share", "invoiceninja://calendar_connection/complete?handoff=x",
      "invoiceninja://app/", "invoiceninja://app", "other://app/clients/a",
      "invoiceninja://user:pw@app/clients/a", "invoiceninja://app:80/clients/a",
      "invoiceninja://app/clients/a#frag", "invoiceninja://app/clients/a?company=b&server=c",
      "invoiceninja://app/clients/a?server=https://evil.example",
      "invoiceninja://app/clients/a?company=", "invoiceninja://app//evil",
      "invoiceninja://app/clients/../settings", "invoiceninja://APP2/clients/a",
      String(repeating: "a", count: 3000),
    ] {
      XCTAssertNil(Core.openableLink(bad), bad ?? "nil")
    }
  }

  // MARK: Items from Dart

  func testAnItemIsReadAndBounded() throws {
    let item = try XCTUnwrap(Core.Item(Self.raw()))
    XCTAssertEqual(item.id, Self.link)
    XCTAssertEqual(item.domain, "Xrtq1oa8Aq.client")
    XCTAssertEqual(item.title, "Acme")
    XCTAssertEqual(item.keywords, ["0042"])
    XCTAssertEqual(item.updated, Date(timeIntervalSince1970: 1_766_300_000))

    let long = try XCTUnwrap(
      Core.Item(
        Self.raw(
          title: String(repeating: "é", count: 500) + "\nmore",
          keywords: Array(repeating: "k", count: 3) + (0..<20).map { "w\($0)" } + [7])))
    XCTAssertEqual(long.title.count, Core.maxText)
    XCTAssertFalse(long.title.contains("\n"))
    XCTAssertEqual(long.keywords.count, Core.maxKeywords)
    XCTAssertEqual(long.keywords.first, "k")
  }

  func testAMalformedItemIsDropped() {
    XCTAssertNil(Core.Item(nil))
    XCTAssertNil(Core.Item(["id": Self.link]))
    XCTAssertNil(Core.Item(Self.raw(id: "https://example.com/x")))
    XCTAssertNil(Core.Item(Self.raw(title: "  \n ")))
    // The domain must be the link's own company.
    XCTAssertNil(Core.Item(Self.raw(domain: "Other.client")))
    XCTAssertNil(Core.Item(Self.raw(domain: "Xrtq1oa8Aq")))
    XCTAssertNil(Core.Item(Self.raw(domain: "Xrtq1oa8Aq.Client!")))
  }

  func testAStampThatIsNoDateIsLeftOut() throws {
    for stamp: Any in [-1, 0, Double.nan, Double.infinity, 9_999_999_999_999, "soon"] {
      XCTAssertNil(try XCTUnwrap(Core.Item(Self.raw(updated: stamp))).updated, "\(stamp)")
    }
  }

  func testTheSearchableItemCarriesOnlyWhatDartSent() throws {
    let item = try XCTUnwrap(Core.Item(Self.raw()))
    let now = Date(timeIntervalSince1970: 1_766_300_000)
    let searchable = Core.searchableItem(item, now: now)
    XCTAssertEqual(searchable.uniqueIdentifier, Self.link)
    XCTAssertEqual(searchable.domainIdentifier, "Xrtq1oa8Aq.client")
    XCTAssertEqual(searchable.attributeSet.title, "Acme")
    XCTAssertEqual(searchable.attributeSet.contentDescription, "Client")
    XCTAssertEqual(searchable.attributeSet.keywords, ["0042"])
    XCTAssertEqual(searchable.expirationDate, now.addingTimeInterval(30 * 24 * 60 * 60))
    XCTAssertNil(searchable.attributeSet.thumbnailData)
  }

  // MARK: The ledger

  func testAFreshLedgerAgreesOnlyWithAnEmptiedIndex() {
    let ledger = Core.Ledger.fresh()
    XCTAssertTrue(ledger.empty)
    XCTAssertFalse(ledger.salt.isEmpty)
    XCTAssertNotEqual(ledger.salt, Core.Ledger.fresh().salt)
    // A delete-all resets the index's client state.
    XCTAssertTrue(ledger.agrees(withIndexState: nil))
    XCTAssertTrue(ledger.agrees(withIndexState: Data()))
    // A batch was journaled but its ledger write never happened.
    XCTAssertFalse(ledger.agrees(withIndexState: Data("other".utf8)))
  }

  func testALedgerAgreesOnlyWithTheIndexThatCarriesItsState() throws {
    var ledger = Core.Ledger.fresh()
    ledger.put([try XCTUnwrap(Core.Item(Self.raw()))], at: 10)
    ledger.moved(to: "batch-2")
    XCTAssertFalse(ledger.empty)
    XCTAssertEqual(ledger.state, "batch-2")
    XCTAssertTrue(ledger.agrees(withIndexState: Data("batch-2".utf8)))
    // The batch before: written, but this ledger moved on without it, or the
    // other way round. Either way the index is rebuilt.
    XCTAssertFalse(ledger.agrees(withIndexState: Data("batch-1".utf8)))
    // Restored onto another device, or an index the OS rebuilt.
    XCTAssertFalse(ledger.agrees(withIndexState: nil))
    XCTAssertFalse(ledger.agrees(withIndexState: Data("other".utf8)))
  }

  func testPutsDeletesAndCompanyDeletes() throws {
    var ledger = Core.Ledger.fresh()
    let a = try XCTUnwrap(Core.Item(Self.raw()))
    let b = try XCTUnwrap(
      Core.Item(
        Self.raw(
          id: "invoiceninja://app/invoices/i1?company=Xrtq1oa8Aq",
          domain: "Xrtq1oa8Aq.invoice")))
    let c = try XCTUnwrap(
      Core.Item(
        Self.raw(
          id: "invoiceninja://app/clients/c9?company=Xrtq1oa8AqZ", domain: "Xrtq1oa8AqZ.client")))
    ledger.put([a, b, c], at: 10)
    XCTAssertEqual(ledger.items.count, 3)
    ledger.delete([a.id])
    XCTAssertEqual(Set(ledger.items.keys), [b.id, c.id])
    // A company's domain takes every type of it, and never another company
    // whose id merely starts the same way.
    ledger.delete(domains: ["Xrtq1oa8Aq"])
    XCTAssertEqual(Set(ledger.items.keys), [c.id])
  }

  func testTheLedgerRoundTripsAndNeverHoldsATitle() throws {
    var ledger = Core.Ledger.fresh()
    ledger.put([try XCTUnwrap(Core.Item(Self.raw(title: "Secret Client Name")))], at: 10)
    let data = try XCTUnwrap(ledger.encoded())
    XCTAssertEqual(Core.Ledger.decode(data), ledger)
    XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("Secret"))
    XCTAssertNil(Core.Ledger.decode(Data("{".utf8)))
    XCTAssertNil(Core.Ledger.decode(nil))
    let value = ledger.channelValue
    XCTAssertEqual(value["state"] as? String, ledger.state)
    XCTAssertEqual(value["salt"] as? String, ledger.salt)
    let items = try XCTUnwrap(value["items"] as? [String: [Any]])
    XCTAssertEqual(items[Self.link]?.first as? String, "abc")
    XCTAssertEqual(items[Self.link]?.last as? Int, 10)
  }
}
