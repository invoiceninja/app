import AppIntents
import UIKit
import app_links

// Siri, Shortcuts and Spotlight actions (docs/home-screen-widgets.md). New
// Invoice, New Task, New Expense and Unpaid Invoices open the app and hand it
// an `invoiceninja://app/…` link, so they take the same path as every other
// link: DeepLinkRouter validates it, holds it while the app is locked, and
// switches company. They write nothing.
//
// The timer's three (Start My Timer, Start a Pinned Timer, Stop My Timer) are
// in ios/HomeWidgets/TimerIntents.swift (docs/timer-everywhere.md § Siri and
// the Task Timer Control): none holds a token or touches the network; each
// queues a command that only the app's own code applies, through the outbox.

/// Hands the link to app_links, which holds it as the initial link until Dart
/// listens — the app may be cold-starting under the intent
/// (`openAppWhenRun`).
@available(iOS 17.0, *)
private func openAppLink(_ route: String) async {
  guard let url = URL(string: "invoiceninja://app\(route)") else { return }
  await MainActor.run { AppLinks.shared.handleLink(url: url) }
}

@available(iOS 17.0, *)
struct NewInvoiceIntent: AppIntent {
  static var title: LocalizedStringResource = "New Invoice"
  static var description = IntentDescription("Opens a new invoice in Invoice Ninja.")
  static var openAppWhenRun = true

  func perform() async throws -> some IntentResult {
    await openAppLink("/invoices/new")
    return .result()
  }
}

@available(iOS 17.0, *)
struct NewTaskIntent: AppIntent {
  static var title: LocalizedStringResource = "New Task"
  static var description = IntentDescription("Opens a new task in Invoice Ninja.")
  static var openAppWhenRun = true

  func perform() async throws -> some IntentResult {
    await openAppLink("/tasks/new")
    return .result()
  }
}

@available(iOS 17.0, *)
struct NewExpenseIntent: AppIntent {
  static var title: LocalizedStringResource = "New Expense"
  static var description = IntentDescription("Opens a new expense in Invoice Ninja.")
  static var openAppWhenRun = true

  func perform() async throws -> some IntentResult {
    await openAppLink("/expenses/new")
    return .result()
  }
}

@available(iOS 17.0, *)
struct ShowOutstandingIntent: AppIntent {
  static var title: LocalizedStringResource = "Show Unpaid Invoices"
  static var description = IntentDescription("Opens your unpaid invoices in Invoice Ninja.")
  static var openAppWhenRun = true

  func perform() async throws -> some IntentResult {
    await openAppLink("/invoices?filter=unpaid")
    return .result()
  }
}

/// Lets the timer's intents open a link once they have brought the app to
/// the front (TimerIntents.swift can't import app_links: the extension
/// compiles it too).
@available(iOS 17.0, *)
func installTimerIntentLinks() {
  TimerIntents.openLink = { url in
    await MainActor.run { AppLinks.shared.handleLink(url: url) }
  }
}

@available(iOS 17.0, *)
struct InvoiceNinjaShortcuts: AppShortcutsProvider {
  // 7 of Apple's 10. Every phrase keeps `${applicationName}`; each is in every
  // <lang>.lproj/AppShortcuts.strings.
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: StartMyTimerIntent(),
      phrases: ["Start my timer in \(.applicationName)", "Resume my \(.applicationName) timer"],
      shortTitle: "Start My Timer", systemImageName: "play.circle")
    AppShortcut(
      intent: StartPinnedTimerIntent(),
      phrases: [
        "Start \(\.$pin) in \(.applicationName)", "Start my \(\.$pin) timer in \(.applicationName)",
      ],
      shortTitle: "Start a Pinned Timer", systemImageName: "pin.circle")
    AppShortcut(
      intent: StopMyTimerIntent(),
      phrases: ["Stop my timer in \(.applicationName)", "Stop my \(.applicationName) timer"],
      shortTitle: "Stop My Timer", systemImageName: "stop.circle")
    AppShortcut(
      intent: NewInvoiceIntent(),
      phrases: ["New invoice in \(.applicationName)", "Create an invoice in \(.applicationName)"],
      shortTitle: "New Invoice", systemImageName: "doc.badge.plus")
    AppShortcut(
      intent: NewTaskIntent(),
      // Not "Start a task in": that would now mean the timer.
      phrases: ["New task in \(.applicationName)", "Add a task in \(.applicationName)"],
      shortTitle: "New Task", systemImageName: "timer")
    AppShortcut(
      intent: NewExpenseIntent(),
      phrases: ["New expense in \(.applicationName)", "Add an expense in \(.applicationName)"],
      shortTitle: "New Expense", systemImageName: "creditcard")
    AppShortcut(
      intent: ShowOutstandingIntent(),
      phrases: ["Show unpaid invoices in \(.applicationName)", "What's outstanding in \(.applicationName)"],
      shortTitle: "Unpaid Invoices", systemImageName: "doc.text.magnifyingglass")
  }
}
