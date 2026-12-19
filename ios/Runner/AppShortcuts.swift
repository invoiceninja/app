import AppIntents
import UIKit
import app_links

// Siri, Shortcuts and Spotlight actions (docs/home-screen-widgets.md). Create
// (and the older New Invoice, New Task, New Expense and Unpaid Invoices,
// kept as Shortcuts actions for shortcuts people built on them) open the app
// and hand it an `invoiceninja://app/…` link, so they take the same path as
// every other link: DeepLinkRouter validates it, holds it while the app is
// locked, and switches company. They write nothing.
//
// What's Outstanding and Spent This Month answer from the snapshot's
// figures (`SiriAnswers`, docs/timer-everywhere.md § Siri's answers): never
// the network, never under App Lock, and the amount for Shortcuts.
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

/// What Create makes. Each opens its new-record form (`<root>/new`); a
/// module the company has off is bounced by the router with its notice.
@available(iOS 17.0, *)
enum CreateKind: String, AppEnum {
  case invoice, quote, client, task, expense, payment

  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Record"
  static var caseDisplayRepresentations: [CreateKind: DisplayRepresentation] = [
    .invoice: "Invoice",
    .quote: "Quote",
    .client: "Client",
    .task: "Task",
    .expense: "Expense",
    .payment: "Payment",
  ]

  var route: String {
    switch self {
    case .invoice: "/invoices/new"
    case .quote: "/quotes/new"
    case .client: "/clients/new"
    case .task: "/tasks/new"
    case .expense: "/expenses/new"
    case .payment: "/payments/new"
    }
  }
}

/// "Create a new expense in Invoice Ninja", "Draft an invoice in Invoice
/// Ninja": one App Shortcut for every new record, where three used three of
/// Apple's ten. Verb first; for an invoice Siri may still ask which app,
/// Wallet's or ours (docs/timer-everywhere.md § Siri's phrases).
@available(iOS 17.0, *)
struct CreateIntent: AppIntent {
  static var title: LocalizedStringResource = "Create"
  static var description = IntentDescription(
    "Opens a new invoice, quote, client, task, expense or payment in Invoice Ninja.")
  static var openAppWhenRun = true

  @Parameter(title: "Record", default: .invoice) var kind: CreateKind

  static var parameterSummary: some ParameterSummary { Summary("Create a new \(\.$kind)") }

  init() {}
  init(kind: CreateKind) { self.kind = kind }

  func perform() async throws -> some IntentResult {
    await openAppLink(kind.route)
    return .result()
  }
}

/// "What's outstanding in Invoice Ninja": what the active company is owed,
/// and how much of it is past due when that is proven, as of the figures'
/// fetch; the amount for Shortcuts.
@available(iOS 17.0, *)
struct OutstandingIntent: AppIntent {
  static var title: LocalizedStringResource = "What's Outstanding"
  static var description = IntentDescription("Says how much you're owed in Invoice Ninja.")
  // Amounts: never spoken on a locked phone.
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  init() {}

  func perform() async throws
    -> some IntentResult & ReturnsValue<IntentCurrencyAmount?> & ProvidesDialog
  {
    let answer = SiriAnswers.outstanding(WidgetSnapshot.load(), now: Date())
    return .result(value: answer.currencyAmount, dialog: TimerIntents.dialog(answer.text))
  }
}

/// "What did I spend this month in Invoice Ninja": the active company's
/// expenses this month, the dashboard's figure; the amount for Shortcuts.
@available(iOS 17.0, *)
struct SpentThisMonthIntent: AppIntent {
  static var title: LocalizedStringResource = "Spent This Month"
  static var description = IntentDescription("Says what you've spent this month in Invoice Ninja.")
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  init() {}

  func perform() async throws
    -> some IntentResult & ReturnsValue<IntentCurrencyAmount?> & ProvidesDialog
  {
    let answer = SiriAnswers.spentThisMonth(WidgetSnapshot.load(), now: Date())
    return .result(value: answer.currencyAmount, dialog: TimerIntents.dialog(answer.text))
  }
}

@available(iOS 17.0, *)
extension SiriAnswers.Answer {
  var currencyAmount: IntentCurrencyAmount? {
    amount.map { IntentCurrencyAmount(amount: $0.value, currencyCode: $0.currency) }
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
  // <lang>.lproj/AppShortcuts.strings. "tracking" beside "timer": Clock owns
  // "start / stop the timer".
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: StartMyTimerIntent(),
      phrases: [
        "Start my timer in \(.applicationName)", "Resume my \(.applicationName) timer",
        "Start tracking in \(.applicationName)",
      ],
      shortTitle: "Start My Timer", systemImageName: "play.circle")
    AppShortcut(
      intent: StartPinnedTimerIntent(),
      phrases: [
        "Start \(\.$pin) in \(.applicationName)", "Start my \(\.$pin) timer in \(.applicationName)",
      ],
      shortTitle: "Start a Pinned Timer", systemImageName: "pin.circle")
    AppShortcut(
      intent: StopMyTimerIntent(),
      phrases: [
        "Stop my timer in \(.applicationName)", "Stop my \(.applicationName) timer",
        "Stop tracking in \(.applicationName)",
      ],
      shortTitle: "Stop My Timer", systemImageName: "stop.circle")
    AppShortcut(
      intent: CreateIntent(),
      // Siri may ask "Invoice Ninja or Wallet?" for an invoice (measured on
      // iOS 26.6, every wording tried): kept, since the choice beats no
      // phrase (docs/timer-everywhere.md § Siri's phrases).
      phrases: [
        "Create a new \(\.$kind) in \(.applicationName)", "Draft a new \(\.$kind) in \(.applicationName)",
        "Draft an invoice in \(.applicationName)",
      ],
      shortTitle: "Create", systemImageName: "plus.circle")
    AppShortcut(
      intent: OutstandingIntent(),
      phrases: [
        "What's outstanding in \(.applicationName)", "Who owes me in \(.applicationName)",
        "How much am I owed in \(.applicationName)",
      ],
      shortTitle: "What's Outstanding", systemImageName: "doc.text.magnifyingglass")
    AppShortcut(
      intent: TimeTodayIntent(),
      phrases: [
        "How long have I worked today in \(.applicationName)",
        "What's my time today in \(.applicationName)",
      ],
      shortTitle: "Time Today", systemImageName: "clock")
    AppShortcut(
      intent: SpentThisMonthIntent(),
      phrases: [
        "What did I spend this month in \(.applicationName)",
        "How much have I spent this month in \(.applicationName)",
      ],
      shortTitle: "Spent This Month", systemImageName: "creditcard")
  }

  static var shortcutTileColor: ShortcutTileColor = .blue
}
