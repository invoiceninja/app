import AppIntents
import SwiftUI
import WidgetKit

// Control Center / lock-screen / Action-button controls (iOS 18). New Invoice
// and New Task open a link in the app through the deep-link pipeline and
// write nothing. Task Timer (below) and Stop Timer (StopTimerIntent.swift)
// queue timer commands, as the Live Activity's buttons do.

#if os(iOS)
  @available(iOS 18.0, *)
  struct NewInvoiceControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
      StaticControlConfiguration(kind: "com.invoiceninja.admin.control.newInvoice") {
        ControlWidgetButton(action: OpenInAppIntent(TimerIntentsCore.link("/invoices/new"))) {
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
        ControlWidgetButton(action: OpenInAppIntent(TimerIntentsCore.link("/tasks/new"))) {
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
  /// play, and stop while running.
  /// What the Action button runs when the user assigns it there.
  @available(iOS 18.0, *)
  struct TaskTimerControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
      StaticControlConfiguration(kind: TimerIntents.controlKind, provider: TaskTimerValueProvider()) {
        value in
        ControlWidgetToggle(isOn: value.mode == .running, action: TaskTimerToggleIntent()) {
          // An SF Symbol, as the other controls: on iOS 26.6 Control Center
          // found no image for the custom ninja symbols (SpringBoard: "No
          // image named 'ninja.doze' found in asset catalog" for the
          // extension, though its Assets.car holds both), and drew nothing.
          Label("Task Timer", systemImage: value.mode == .running ? "stop.fill" : "play.fill")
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
