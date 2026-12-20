import SwiftUI

/// The colours on the wrist (DESIGN.md D19): brand blue only for running
/// clocks and running cues, amber only for Still on it?, green only for the
/// stamped back, Stop the platform red with white ink, hand-off and
/// navigation buttons neutral grey.
enum WatchPalette {
  /// `runningOnInverse`, #7AB4E8 on black: every running clock.
  static let running = Color(red: 0.478, green: 0.706, blue: 0.910)
  static let amber = Color(red: 0.95, green: 0.66, blue: 0.19)
  static let green = Color(red: 0.13, green: 0.62, blue: 0.36)
  static let stop = Color(red: 0.86, green: 0.21, blue: 0.18)
  static let neutral = Color(white: 0.2)
  static let card = Color(white: 0.12)
  /// A start row's and a card's fill (the list rows of watchOS).
  static let row = Color(white: 0.17)
}

/// What NinjaView.swift (shared with the iPhone's widgets) calls the brand:
/// on the watch, always the dark ground's.
enum WidgetColor {
  static let brand = WatchPalette.running
}

extension EnvironmentValues {
  /// Always-On (`isLuminanceReduced`). Every watch view reads it here: a
  /// Debug build's `-INWatchDim` screenshot sets it everywhere, as the
  /// system does, where an environment value set at the root doesn't reach
  /// into a ScrollView's or a toolbar's hosted content.
  var wristDim: Bool { isLuminanceReduced || WristDebug.dim }
}

enum WristDebug {
  static let dim: Bool = {
    #if DEBUG
      ProcessInfo.processInfo.arguments.contains("-INWatchDim")
    #else
      false
    #endif
  }()
}
