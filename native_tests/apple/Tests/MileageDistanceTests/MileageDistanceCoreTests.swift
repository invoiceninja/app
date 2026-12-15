import CoreLocation
import Foundation
import MapKit
import XCTest

@testable import MileageDistance

/// The pure half of Get distance (docs/mileage-distance.md): what Dart may
/// send, what it gets back, and what each Apple error tells the user.
final class MileageDistanceCoreTests: XCTestCase {
  typealias Core = MileageDistanceCore

  func testARequestIsTwoAddressesAndAUnit() {
    XCTAssertEqual(
      Core.request(["from": "  200 Pine St, San Francisco ", "to": "1 Infinite Loop\n", "unit": "mi"]),
      Core.Request(from: "200 Pine St, San Francisco", to: "1 Infinite Loop", unit: .mi))
    XCTAssertEqual(Core.request(["from": "a", "to": "b", "unit": "km"])?.unit, .km)
  }

  func testAnythingElseIsRefused() {
    let good: [String: Any] = ["from": "a", "to": "b", "unit": "km"]
    XCTAssertNil(Core.request(nil))
    XCTAssertNil(Core.request("a"))
    XCTAssertNil(Core.request([1, 2]))
    for key in ["from", "to", "unit"] {
      var missing = good
      missing.removeValue(forKey: key)
      XCTAssertNil(Core.request(missing), key)
      for wrong: Any in ["", "   ", 7, NSNull(), ["x"], String(repeating: "x", count: 301)] {
        var bad = good
        bad[key] = wrong
        XCTAssertNil(Core.request(bad), "\(key) = \(wrong)")
      }
    }
    var furlong = good
    furlong["unit"] = "furlong"
    XCTAssertNil(Core.request(furlong))
    var longest = good
    longest["from"] = String(repeating: "x", count: 300)
    XCTAssertNotNil(Core.request(longest))
  }

  func testMetresInEachUnitToATenth() {
    XCTAssertEqual(Core.distance(metres: 68_073, unit: .mi), 42.3)
    XCTAssertEqual(Core.distance(metres: 68_073, unit: .km), 68.1)
    XCTAssertEqual(Core.distance(metres: 1609.344, unit: .mi), 1.0)
    XCTAssertEqual(Core.distance(metres: 150, unit: .km), 0.2, "half rounds away from zero")
    XCTAssertEqual(Core.distance(metres: 60, unit: .km), 0.1)
  }

  func testNoRouteLengthIsNoDistance() {
    for metres in [0, -5, 40, .nan, .infinity, -.infinity] as [Double] {
      XCTAssertNil(Core.distance(metres: metres, unit: .km), "\(metres)")
      XCTAssertNil(Core.response(metres: metres, unit: .km), "\(metres)")
    }
    XCTAssertNotNil(Core.distance(metres: .greatestFiniteMagnitude, unit: .km))
  }

  func testTheAnswerCarriesTheDistanceAsText() {
    let answer = Core.response(metres: 68_073, unit: .mi)
    XCTAssertEqual(answer?["metres"] as? Double, 68_073)
    XCTAssertEqual(answer?["distance"] as? String, "42.3")
    XCTAssertEqual(Core.response(metres: 1000, unit: .km)?["distance"] as? String, "1.0")
  }

  func testTheConstantsAreApples() {
    XCTAssertEqual(Core.coreLocationDomain, kCLErrorDomain)
    XCTAssertEqual(Core.mapKitDomain, MKErrorDomain)
    XCTAssertEqual(Core.clNetwork, CLError.Code.network.rawValue)
    XCTAssertEqual(Core.clGeocodeFoundNoResult, CLError.Code.geocodeFoundNoResult.rawValue)
    XCTAssertEqual(
      Core.clGeocodeFoundPartialResult, CLError.Code.geocodeFoundPartialResult.rawValue)
    XCTAssertEqual(Core.clGeocodeCanceled, CLError.Code.geocodeCanceled.rawValue)
    XCTAssertEqual(Core.mkLoadingThrottled, Int(MKError.Code.loadingThrottled.rawValue))
    XCTAssertEqual(Core.mkPlacemarkNotFound, Int(MKError.Code.placemarkNotFound.rawValue))
    XCTAssertEqual(Core.mkDirectionsNotFound, Int(MKError.Code.directionsNotFound.rawValue))
  }

  func testEachErrorMeansSomethingToTheUser() {
    func e(_ domain: String, _ code: Int, under: NSError? = nil) -> NSError {
      NSError(
        domain: domain, code: code,
        userInfo: under.map { [NSUnderlyingErrorKey: $0] } ?? [:])
    }
    XCTAssertEqual(Core.failure(e(kCLErrorDomain, CLError.Code.network.rawValue)), .offline)
    XCTAssertEqual(
      Core.failure(e(kCLErrorDomain, CLError.Code.geocodeFoundNoResult.rawValue)), .notFound)
    XCTAssertEqual(
      Core.failure(e(kCLErrorDomain, CLError.Code.geocodeFoundPartialResult.rawValue)), .notFound)
    XCTAssertEqual(
      Core.failure(e(kCLErrorDomain, CLError.Code.geocodeCanceled.rawValue)), .cancelled)
    XCTAssertEqual(
      Core.failure(e(MKErrorDomain, Int(MKError.Code.directionsNotFound.rawValue))), .notFound)
    XCTAssertEqual(
      Core.failure(e(MKErrorDomain, Int(MKError.Code.placemarkNotFound.rawValue))), .notFound)
    XCTAssertEqual(
      Core.failure(e(MKErrorDomain, Int(MKError.Code.loadingThrottled.rawValue))), .failed)
    XCTAssertEqual(Core.failure(e(MKErrorDomain, Int(MKError.Code.unknown.rawValue))), .failed)
    XCTAssertEqual(Core.failure(e(NSURLErrorDomain, NSURLErrorNotConnectedToInternet)), .offline)
    XCTAssertEqual(Core.failure(e(NSURLErrorDomain, NSURLErrorBadURL)), .failed)
    XCTAssertEqual(Core.failure(e(NSCocoaErrorDomain, NSUserCancelledError)), .cancelled)
    XCTAssertEqual(Core.failure(e("Elsewhere", 1)), .failed)
  }

  func testAServerFailureOverNoConnectionIsOffline() {
    let offline = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
    let server = NSError(
      domain: MKErrorDomain, code: Int(MKError.Code.serverFailure.rawValue),
      userInfo: [NSUnderlyingErrorKey: offline])
    XCTAssertEqual(Core.failure(server), .offline)
    let deeper = NSError(domain: "Wrapper", code: 1, userInfo: [NSUnderlyingErrorKey: server])
    XCTAssertEqual(Core.failure(deeper), .offline)
  }

  func testTheCodesAreDartsNames() {
    XCTAssertEqual(Core.Failure.offline.rawValue, "offline")
    XCTAssertEqual(Core.Failure.notFound.rawValue, "not_found")
    XCTAssertEqual(Core.Failure.cancelled.rawValue, "cancelled")
    XCTAssertEqual(Core.Failure.failed.rawValue, "failed")
    XCTAssertEqual(Core.Unit.mi.rawValue, "mi")
    XCTAssertEqual(Core.Unit.km.rawValue, "km")
  }
}
