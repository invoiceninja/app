import AppIntents
import SwiftUI
import WidgetKit

// Control Center / lock-screen / Action-button controls (iOS 18). New Invoice
// and New Task open a link in the app through the deep-link pipeline and
// write nothing. Task Timer (below) and Stop Timer (StopTimerIntent.swift)
// queue timer commands, as the Live Activity's buttons do.

#if os(iOS)
  @available(iOS 18.0, *)
  struct OpenAppLinkIntent: AppIntent {
    static var title: LocalizedStringResource = "Open in Invoice Ninja"
    static var isDiscoverable = false

    @Parameter(title: "Route") var route: String

    init() {}
    init(route: String) { self.route = route }

    func perform() async throws -> some IntentResult & OpensIntent {
      let url = URL(string: "invoiceninja://app\(route)") ?? URL(string: "invoiceninja://app/dashboard")!
      return .result(opensIntent: OpenURLIntent(url))
    }
  }

  @available(iOS 18.0, *)
  struct NewInvoiceControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
      StaticControlConfiguration(kind: "com.invoiceninja.admin.control.newInvoice") {
        ControlWidgetButton(action: OpenAppLinkIntent(route: "/invoices/new")) {
          Label("New Invoice", systemImage: "doc.badge.plus")
        }
      }
      .displayName("New Invoice")
      .description("Opens a new invoice.")
    }
  }

  @available(iOS 18.0, *)
  struct NewTaskControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
      StaticControlConfiguration(kind: "com.invoiceninja.admin.control.newTask") {
        ControlWidgetButton(action: OpenAppLinkIntent(route: "/tasks/new")) {
          Label("New Task", systemImage: "timer")
        }
      }
      .displayName("New Task")
      .description("Opens a new task, ready to start its timer.")
    }
  }

  /// Task Timer (board 12, D8; docs/timer-everywhere.md § Siri and the Task
  /// Timer Control): Resume, else Choose task, and while any own timer runs,
  /// Running, whose press stops them all. It never names a task — Control
  /// Center and the Lock Screen are reachable on a locked phone. The glyph is
  /// the ninja as a one-colour symbol: eyes shut, and open while running.
  /// What the Action button runs when the user assigns it there.
  @available(iOS 18.0, *)
  struct TaskTimerControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
      StaticControlConfiguration(kind: TimerIntents.controlKind, provider: TaskTimerValueProvider()) {
        value in
        ControlWidgetToggle(isOn: value.mode == .running, action: TaskTimerToggleIntent()) {
          Label {
            Text("Task Timer")
          } icon: {
            Image(value.mode == .running ? "ninja.awake" : "ninja.doze")
          }
        } valueLabel: { _ in
          Text(verbatim: value.text)
        }
        .tint(Color(red: 0.184, green: 0.490, blue: 0.765))
      }
      .displayName("Task Timer")
      .description("Resumes your last task, or stops your running timers.")
    }
  }
#endif
