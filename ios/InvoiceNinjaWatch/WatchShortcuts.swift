import AppIntents

/// Siri's "Stop my Invoice Ninja timer" and the Ultra's Action button
/// (DESIGN.md D18): the one App Intent, offered without setup.
struct WatchShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: WatchStopTimerIntent(),
      phrases: [
        "Stop my \(.applicationName) timer",
        "Stop the \(.applicationName) timer",
      ],
      shortTitle: "Stop timer",
      systemImageName: "stop.circle")
  }
}
