// swift-tools-version:6.0
// The Apple Watch app's core (docs/watch-apps.md § The Apple Watch app): the
// projection, the commands, the queue, the state reducer and the face, in
// Foundation only. The watch app, its complications and its test bundle
// compile these same files (tools/add_watch_app_target.rb); this package is
// how `swift test` runs the core's tests on any Mac (CI's apple-ios job).
import PackageDescription

let package = Package(
  name: "WatchCore",
  platforms: [.macOS(.v14), .watchOS(.v11), .iOS(.v17)],
  products: [.library(name: "WatchCore", targets: ["WatchCore"])],
  targets: [
    .target(name: "WatchCore"),
    .testTarget(name: "WatchCoreTests", dependencies: ["WatchCore"]),
  ],
  // The app targets compile these files in Swift 5 mode; so does the package.
  swiftLanguageModes: [.v5]
)
