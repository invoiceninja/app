import Foundation

/// The pure half of `invoice_ninja/mileage_distance` (docs/mileage-distance.md):
/// what Dart may ask, what it gets back, and what each Core Location / MapKit
/// error means to the user. Foundation only, so `native_tests/apple` runs it as
/// it ships; `MileageDistance.swift` does the asking.
enum MileageDistanceCore {
  /// What a trip is measured in, by the ids Dart's `MileageUnit` stores.
  enum Unit: String {
    case km
    case mi

    /// Metres in one unit (the international mile).
    var metres: Double {
      switch self {
      case .km: return 1000
      case .mi: return 1609.344
      }
    }
  }

  /// Why there is no distance, by the codes Dart's `RoadDistanceException`
  /// reads.
  enum Failure: String {
    /// Arguments Dart should never send: a blank or overlong address.
    case invalid
    /// No connection, or Apple's rate limit (Core Location reports both as
    /// `CLError.network`).
    case offline
    /// An address Apple can't place, or no driving route between the two.
    case notFound = "not_found"
    case cancelled
    case failed
  }

  struct Request: Equatable {
    let from: String
    let to: String
    let unit: Unit
  }

  /// An address longer than this is not an address; it goes to Apple as
  /// typed otherwise. The same bound as Dart's `MileageVehicle.maxAddressLength`.
  static let maxAddressLength = 300

  /// The request in [args] (`{from, to, unit}`), or nil when any of it is
  /// missing, blank, overlong or of the wrong type.
  static func request(_ args: Any?) -> Request? {
    guard let args = args as? [String: Any],
      let from = address(args["from"]),
      let to = address(args["to"]),
      let unitId = args["unit"] as? String,
      let unit = Unit(rawValue: unitId)
    else { return nil }
    return Request(from: from, to: to, unit: unit)
  }

  private static func address(_ raw: Any?) -> String? {
    guard let text = raw as? String else { return nil }
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.count <= maxAddressLength else { return nil }
    return trimmed
  }

  /// [metres] in [unit] to a tenth, or nil for a length that is no route's
  /// (zero, negative, NaN, infinite). Rounded half away from zero, as Dart's
  /// `metresIn` rounds.
  static func distance(metres: Double, unit: Unit) -> Double? {
    guard metres.isFinite, metres > 0 else { return nil }
    let tenths = (metres / unit.metres * 10).rounded(.toNearestOrAwayFromZero)
    guard tenths.isFinite, tenths >= 1 else { return nil }
    return tenths / 10
  }

  /// What Dart receives for a route of [metres]: the length in metres, and
  /// in the unit asked for as text ("42.3"), so no binary fraction reaches
  /// Dart's `Decimal`. Nil when [metres] is no route's.
  static func response(metres: Double, unit: Unit) -> [String: Any]? {
    guard let value = distance(metres: metres, unit: unit) else { return nil }
    return ["metres": metres, "distance": String(format: "%.1f", locale: posix, value)]
  }

  private static let posix = Locale(identifier: "en_US_POSIX")

  // The error domains and codes, as Core Location and MapKit define them
  // (`CLError.Code`, `MKError.Code`); literal here so this file needs neither
  // framework. `MileageDistanceTests` pins each against the real constant.
  static let coreLocationDomain = "kCLErrorDomain"
  static let mapKitDomain = "MKErrorDomain"
  static let clNetwork = 2
  static let clGeocodeFoundNoResult = 8
  static let clGeocodeFoundPartialResult = 9
  static let clGeocodeCanceled = 10
  static let mkLoadingThrottled = 3
  static let mkPlacemarkNotFound = 4
  static let mkDirectionsNotFound = 5

  /// The URL errors that mean "no connection".
  static let offlineURLCodes: Set<Int> = [
    NSURLErrorNotConnectedToInternet,
    NSURLErrorNetworkConnectionLost,
    NSURLErrorTimedOut,
    NSURLErrorCannotFindHost,
    NSURLErrorCannotConnectToHost,
    NSURLErrorDNSLookupFailed,
    NSURLErrorInternationalRoamingOff,
    NSURLErrorDataNotAllowed,
  ]

  /// What [error] means to the user. A MapKit server failure is often a lost
  /// connection underneath, so the underlying errors are read first.
  static func failure(_ error: Error) -> Failure {
    var chain: [NSError] = []
    var next: NSError? = error as NSError
    while let current = next, chain.count < 8 {
      chain.append(current)
      next = current.userInfo[NSUnderlyingErrorKey] as? NSError
    }
    if chain.contains(where: { $0.domain == NSURLErrorDomain && offlineURLCodes.contains($0.code) }) {
      return .offline
    }
    let top = chain[0]
    switch (top.domain, top.code) {
    case (coreLocationDomain, clNetwork):
      return .offline
    case (coreLocationDomain, clGeocodeFoundNoResult),
      (coreLocationDomain, clGeocodeFoundPartialResult),
      (mapKitDomain, mkPlacemarkNotFound),
      (mapKitDomain, mkDirectionsNotFound):
      return .notFound
    case (coreLocationDomain, clGeocodeCanceled):
      return .cancelled
    case (NSCocoaErrorDomain, NSUserCancelledError):
      return .cancelled
    default:
      // MapKit's throttling (`mkLoadingThrottled`) among them: "try again".
      return .failed
    }
  }
}
