// swift-tools-version:5.9
// Native unit tests for the Apple code (docs/native-tests.md).
//
// The sources are symlinks to the real files in ios/HomeWidgets and
// macos/Runner, compiled here as they are there, so a test runs the shipping
// code without building the Flutter app or opening a window:
//
//   tools/native_tests_apple.sh macos   # swift test: the widgets, the menu bar timer, mileage distance, folder access, the activity recorder, system search, the Focus filter
//   tools/native_tests_apple.sh ios     # the same widget tests and the Live Activity, on a Simulator
import PackageDescription

let package = Package(
  name: "NativeTests",
  platforms: [.macOS(.v14), .iOS(.v17)],
  // A scheme each: `HomeWidgets` runs on an iOS Simulator too, where the
  // menu bar (AppKit) can't build.
  products: [
    .library(name: "HomeWidgets", targets: ["HomeWidgets"]),
    .library(name: "MenuBar", targets: ["MenuBar"]),
    .library(name: "MileageDistance", targets: ["MileageDistance"]),
    .library(name: "DeviceCalendar", targets: ["DeviceCalendar"]),
    .library(name: "FolderAccess", targets: ["FolderAccess"]),
    .library(name: "Activity", targets: ["Activity"]),
    .library(name: "SystemSearch", targets: ["SystemSearch"]),
    .library(name: "FocusFilter", targets: ["FocusFilter"]),
  ],
  targets: [
    // ios/HomeWidgets, every file. NATIVE_TESTS drops HomeWidgetsBundle's
    // @main; the iPhone-only files are `#if os(iOS)`, so on a Mac they
    // compile to nothing.
    .target(
      name: "HomeWidgets", path: "Sources/HomeWidgets",
      swiftSettings: [.define("NATIVE_TESTS")]),
    // The menu bar timer's own files from macos/Runner (AppKit, no Flutter).
    .target(name: "MenuBar", path: "Sources/MenuBar"),
    // The Foundation-only half of Get distance (ios/Runner/MileageDistanceCore.swift,
    // which both Runners compile); the half that calls Apple Maps can't run here.
    .target(name: "MileageDistance", path: "Sources/MileageDistance"),
    // The Foundation-only half of the device calendar reader
    // (ios/Runner/DeviceCalendarCore.swift, which both Runners compile); the
    // EventKit half needs a granted calendar and can't run here.
    .target(name: "DeviceCalendar", path: "Sources/DeviceCalendar"),
    // The folder bookmark behind After Emailing an Invoice's save
    // (macos/Runner/NinjaFolderAccess.swift, Foundation only).
    .target(name: "FolderAccess", path: "Sources/FolderAccess"),
    // Automatic timesheets' recorder (macos/Runner/NinjaActivityCore.swift,
    // Foundation only: spans, idle, away, browsers; and
    // NinjaActivityRecorder.swift, its AppKit half, for what runs headless).
    .target(name: "Activity", path: "Sources/Activity"),
    // The pure half of records in Spotlight (ios/Runner/SystemSearchCore.swift,
    // which both Runners compile): the links a result may open, items from
    // Dart, the Core Spotlight item and the ledger. The half that writes the
    // index needs Flutter and the app's own index, so it can't run here.
    .target(name: "SystemSearch", path: "Sources/SystemSearch"),
    // The Foundation-only half of the Focus filter (ios/Runner/FocusFilterCore.swift,
    // which both Runners compile): its file and the companies it offers. The
    // intent itself needs the system's Focus settings and can't run here.
    .target(name: "FocusFilter", path: "Sources/FocusFilter"),
    .testTarget(name: "HomeWidgetsTests", dependencies: ["HomeWidgets"]),
    .testTarget(name: "MenuBarTests", dependencies: ["MenuBar"]),
    .testTarget(name: "MileageDistanceTests", dependencies: ["MileageDistance"]),
    .testTarget(name: "DeviceCalendarTests", dependencies: ["DeviceCalendar"]),
    .testTarget(name: "FolderAccessTests", dependencies: ["FolderAccess"]),
    .testTarget(name: "ActivityTests", dependencies: ["Activity"]),
    .testTarget(name: "SystemSearchTests", dependencies: ["SystemSearch"]),
    .testTarget(name: "FocusFilterTests", dependencies: ["FocusFilter"]),
  ]
)
