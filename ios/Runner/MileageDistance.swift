#if os(iOS)
  import Flutter
#else
  import FlutterMacOS
#endif
import CoreLocation
import Foundation
import MapKit

/// The Apple half of `invoice_ninja/mileage_distance` (`ChannelRoadDistance`
/// in Dart), one file for iOS and macOS (the macOS Runner compiles it from
/// here): the driving distance between two addresses, for a mileage trip
/// (docs/mileage-distance.md).
///
/// `CLGeocoder` turns each address string into a place and `MKDirections`
/// measures the automobile route between them. Neither reads where the device
/// is, so there is no location permission and no usage string; neither needs
/// an entitlement or a key. Only the two addresses go to Apple, and only when
/// the user taps Get distance. The pure parts (arguments, the answer, what an
/// error means) are `MileageDistanceCore`, tested in native_tests/apple.
enum MileageDistance {
  /// Same name as `ChannelRoadDistance.kChannel`.
  static let channelName = "invoice_ninja/mileage_distance"

  /// Held so the handler outlives `register`.
  private static var channel: FlutterMethodChannel?

  /// The request in flight: one at a time, as Apple asks of geocoding.
  private static var job: Job?

  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "distance":
        guard let request = MileageDistanceCore.request(call.arguments) else {
          result(error(.invalid))
          return
        }
        // A new request replaces the one before (the user tapped again).
        job?.finish(.failure(.cancelled))
        let next = Job(request: request, result: result)
        job = next
        next.start()
      case "cancel":
        job?.finish(.failure(.cancelled))
        job = nil
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }

  fileprivate static func error(_ failure: MileageDistanceCore.Failure) -> FlutterError {
    FlutterError(code: failure.rawValue, message: nil, details: nil)
  }

  fileprivate static func done(_ finished: Job) {
    if job === finished { job = nil }
  }

  /// One Get distance: geocode From, then To (one geocoding request at a
  /// time, per Apple's guidance), then the route. Answers Dart exactly once;
  /// everything runs on the main thread, where the completion handlers are
  /// called.
  fileprivate final class Job {
    private let request: MileageDistanceCore.Request
    private var result: FlutterResult?
    private let geocoder = CLGeocoder()
    private var directions: MKDirections?

    init(request: MileageDistanceCore.Request, result: @escaping FlutterResult) {
      self.request = request
      self.result = result
    }

    func start() {
      place(request.from) { [weak self] from in
        self?.place(self?.request.to ?? "") { to in
          self?.route(from: from, to: to)
        }
      }
    }

    private func place(_ address: String, then: @escaping (MKMapItem) -> Void) {
      guard result != nil else { return }
      geocoder.geocodeAddressString(address) { [weak self] placemarks, error in
        guard let self, self.result != nil else { return }
        if let error {
          self.finish(.failure(MileageDistanceCore.failure(error)))
          return
        }
        guard let placemark = placemarks?.first, placemark.location != nil else {
          self.finish(.failure(.notFound))
          return
        }
        then(MKMapItem(placemark: MKPlacemark(placemark: placemark)))
      }
    }

    private func route(from: MKMapItem, to: MKMapItem) {
      guard result != nil else { return }
      let ask = MKDirections.Request()
      ask.source = from
      ask.destination = to
      ask.transportType = .automobile
      ask.requestsAlternateRoutes = false
      let directions = MKDirections(request: ask)
      self.directions = directions
      directions.calculate { [weak self] response, error in
        guard let self, self.result != nil else { return }
        if let error {
          self.finish(.failure(MileageDistanceCore.failure(error)))
          return
        }
        guard let metres = response?.routes.first?.distance,
          let answer = MileageDistanceCore.response(metres: metres, unit: self.request.unit)
        else {
          self.finish(.failure(.notFound))
          return
        }
        self.finish(.success(answer))
      }
    }

    enum Outcome {
      case success([String: Any])
      case failure(MileageDistanceCore.Failure)
    }

    func finish(_ outcome: Outcome) {
      guard let result else { return }
      self.result = nil
      geocoder.cancelGeocode()
      directions?.cancel()
      MileageDistance.done(self)
      switch outcome {
      case .success(let answer): result(answer)
      case .failure(let failure): result(MileageDistance.error(failure))
      }
    }
  }
}
