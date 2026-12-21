import CoreSpotlight
import Foundation
import UniformTypeIdentifiers

/// The pure half of the device's search index (`SystemSearch.swift`), one file
/// for iOS and macOS (the macOS Runner compiles it from here) and tested in
/// native_tests/apple: which links a Spotlight result may open, how an item
/// from Dart is read and bounded, what goes into Core Spotlight, and the
/// ledger of what the index holds (docs/system-search.md).
///
/// Nothing here reads a record: Dart builds every item from rows the app
/// already holds, and only names, numbers and dates ever reach it.
enum SystemSearchCore {
  /// Same name as `SystemSearchBridge.kChannelName`.
  static let channelName = "invoice_ninja/system_search"

  /// The longest title or description kept; Dart bounds them first.
  static let maxText = 300

  /// At most this many keywords, each at most [maxKeyword] long.
  static let maxKeywords = 8
  static let maxKeyword = 100

  /// An item leaves Spotlight on its own this long after it was last written,
  /// so an install that is never opened again stops showing names within a
  /// month. The app rewrites what it keeps every week.
  static let expiry: TimeInterval = 30 * 24 * 60 * 60

  /// The latest modification date believed (2100-01-01); anything past it, a
  /// negative stamp or a non-number is no date at all.
  static let latestStamp: Double = 4_102_444_800

  /// The link a result opens, or nil for anything but the app's own record
  /// link: `invoiceninja://app/<route>?company=<id>`, with no user, password,
  /// port or fragment, a route, and no query but `company`. The same check
  /// the quick actions make (`SceneDelegate.open`), stricter.
  static func openableLink(_ identifier: String?) -> URL? {
    guard let identifier = identifier, !identifier.isEmpty, identifier.count <= 2048,
      let components = URLComponents(string: identifier),
      components.scheme == "invoiceninja", components.host == "app",
      components.user == nil, components.password == nil, components.port == nil,
      components.fragment == nil,
      components.path.count > 1, components.path.hasPrefix("/"),
      !components.path.contains("//"), !components.path.contains("..")
    else { return nil }
    let query = components.queryItems ?? []
    guard query.allSatisfy({ $0.name == "company" && !($0.value ?? "").isEmpty }),
      query.count <= 1
    else { return nil }
    return components.url
  }

  /// The company a record link names, or nil.
  static func companyOf(_ link: String) -> String? {
    URLComponents(string: link)?.queryItems?.first { $0.name == "company" }?.value
  }

  /// One item as Dart sends it (`SystemSearchItem.toChannel`), read and
  /// bounded; nil for one that is not an item of ours.
  struct Item: Equatable {
    let id: String
    let domain: String
    let title: String
    let description: String
    let keywords: [String]
    let updated: Date?
    let hash: String

    init?(_ raw: Any?) {
      guard let map = raw as? [String: Any],
        let id = map["id"] as? String, openableLink(id) != nil,
        let domain = map["domain"] as? String,
        let company = companyOf(id), SystemSearchCore.domain(domain, isOf: company),
        let title = map["title"] as? String,
        let hash = map["hash"] as? String, !hash.isEmpty, hash.count <= 64
      else { return nil }
      let shownTitle = SystemSearchCore.bounded(title, maxText)
      guard !shownTitle.isEmpty else { return nil }
      self.id = id
      self.domain = domain
      self.title = shownTitle
      self.description = SystemSearchCore.bounded(map["description"] as? String ?? "", maxText)
      var keywords: [String] = []
      for case let word as String in (map["keywords"] as? [Any] ?? []) {
        let kept = SystemSearchCore.bounded(word, maxKeyword)
        if !kept.isEmpty, !keywords.contains(kept) { keywords.append(kept) }
        if keywords.count == maxKeywords { break }
      }
      self.keywords = keywords
      if let stamp = (map["updated"] as? NSNumber)?.doubleValue, stamp.isFinite, stamp > 0,
        stamp <= latestStamp
      {
        self.updated = Date(timeIntervalSince1970: stamp)
      } else {
        self.updated = nil
      }
      self.hash = hash
    }
  }

  /// Whether [domain] is `<company>.<type>`, a type being lowercase words.
  static func domain(_ domain: String, isOf company: String) -> Bool {
    guard domain.hasPrefix(company + ".") else { return false }
    let type = domain.dropFirst(company.count + 1)
    return !type.isEmpty && type.allSatisfy { $0 == "_" || ("a"..."z").contains($0) }
  }

  /// Trimmed, on one line, cut at [limit] characters (never inside one).
  static func bounded(_ value: String, _ limit: Int) -> String {
    let oneLine = value.components(separatedBy: .newlines).joined(separator: " ")
      .trimmingCharacters(in: .whitespaces)
    return oneLine.count <= limit ? oneLine : String(oneLine.prefix(limit))
  }

  /// What Core Spotlight is given: plain content, the title, the line under
  /// it, the keywords and the record's modification date. No thumbnail
  /// (Spotlight shows the app's icon), and nothing that offers it to Siri.
  static func searchableItem(_ item: Item, now: Date) -> CSSearchableItem {
    let attributes = CSSearchableItemAttributeSet(contentType: UTType.content)
    attributes.title = item.title
    attributes.contentDescription = item.description
    attributes.keywords = item.keywords
    attributes.contentModificationDate = item.updated
    let searchable = CSSearchableItem(
      uniqueIdentifier: item.id, domainIdentifier: item.domain, attributeSet: attributes)
    searchable.expirationDate = now.addingTimeInterval(expiry)
    return searchable
  }

  /// What the index holds, kept beside it so the two start over together.
  /// Identifiers and hashes only, never a title, and the hashes are keyed
  /// with [salt] (Dart takes them), so the file can't confirm a guessed name.
  /// `state` is the client state the last batch left in the index, new for
  /// every batch: a ledger restored without its index (a backup onto another
  /// device), an index the OS rebuilt, or a batch written without its ledger
  /// entry (a crash between the two) all read as a ledger the index does not
  /// agree with.
  struct Ledger: Codable, Equatable {
    struct Entry: Codable, Equatable {
      var hash: String
      var at: Int
      var domain: String
    }

    var state: String
    var salt: String
    /// Set by a delete-all, until the next batch: the index is known empty,
    /// and carries no client state (a delete-all resets it).
    var empty: Bool
    var items: [String: Entry]

    static func fresh() -> Ledger {
      Ledger(state: UUID().uuidString, salt: UUID().uuidString, empty: true, items: [:])
    }

    var clientState: Data { Data(state.utf8) }

    /// Whether this ledger describes the index whose client state is
    /// [indexState].
    func agrees(withIndexState indexState: Data?) -> Bool {
      if empty {
        return items.isEmpty && (indexState == nil || indexState!.isEmpty)
      }
      return indexState == clientState
    }

    /// After a batch the index journaled with the client state [next].
    mutating func moved(to next: String) {
      state = next
      empty = false
    }

    mutating func put(_ written: [Item], at: Int) {
      for item in written { items[item.id] = Entry(hash: item.hash, at: at, domain: item.domain) }
    }

    mutating func delete(_ ids: [String]) {
      for id in ids { items.removeValue(forKey: id) }
    }

    /// Core Spotlight deletes domains recursively: `<company>` takes every
    /// `<company>.<type>`.
    mutating func delete(domains: [String]) {
      items = items.filter { _, entry in
        !domains.contains { entry.domain == $0 || entry.domain.hasPrefix($0 + ".") }
      }
    }

    /// What Dart reads (`SystemSearchBridge.ledger`).
    var channelValue: [String: Any] {
      ["state": state, "salt": salt, "items": items.mapValues { [$0.hash, $0.at] as [Any] }]
    }

    func encoded() -> Data? { try? JSONEncoder().encode(self) }

    static func decode(_ data: Data?) -> Ledger? {
      guard let data = data else { return nil }
      return try? JSONDecoder().decode(Ledger.self, from: data)
    }
  }
}
