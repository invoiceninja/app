import Foundation

/// The words the watch shows. The phone's own words come in the projection's
/// `strings`, in the app's language (`kWatchStringKeys`); the watch's own —
/// what it says before any projection, and its controls — are its catalog
/// here, looked up in the bundle's `Watch` table
/// (ios/InvoiceNinjaWatch/<lang>.lproj/Watch.strings, every key in every
/// language: WatchStringsTests), English otherwise.
struct WatchWords {
  var strings: [String: String] = [:]
  var bundle: Bundle = .main

  /// The phone's word for [key], else its English.
  func phone(_ key: String) -> String {
    if let s = strings[key], !s.trimmingCharacters(in: .whitespaces).isEmpty { return s }
    return Self.phoneEnglish[key] ?? key
  }

  /// The watch's own word for [key].
  func own(_ key: String) -> String {
    let english = Self.ownEnglish[key] ?? key
    return bundle.localizedString(forKey: key, value: english, table: "Watch")
  }

  func phone(_ key: String, _ params: [String: String]) -> String {
    WatchFormat.fill(phone(key), params)
  }

  func own(_ key: String, _ params: [String: String]) -> String {
    WatchFormat.fill(own(key), params)
  }

  /// The English of the projection's keys (`kWatchStringKeys`), for a
  /// projection without them.
  static let phoneEnglish: [String: String] = [
    "task": "Task",
    "today": "Today",
    "stop": "Stop",
    "stop_all": "Stop all",
    "resume": "Resume",
    "undo": "Undo",
    "syncing": "Syncing…",
    "timer_running": "Timer running",
    "timer_running_count": ":count timers running",
    "timer_since": "Since :time",
    "timer_since_yesterday": "Since yesterday :time",
    "timer_task_of_estimate": "Task :worked of :estimate est.",
    "timer_started": "Timer started",
    "timer_stopped_at": "Stopped at :time",
    "timer_undo_stop": "Undo Stop",
    "timer_syncs_when_online": "Syncs when online",
    "timer_stop_not_applied": "Stop wasn't applied. Open Invoice Ninja to see the timer.",
    "timer_stopped_elsewhere": "Stopped on another device",
    "timer_still_on_it": "Still on it?",
    "timer_keep_going": "Keep going",
    "timer_stop_now": "Stop now",
    "timer_stopped_earlier": "Stopped earlier? Pick the time",
    "timer_switch": "Switch…",
    "booked_from_to": "Booked :start – :end",
    "start_from_booking": "From the booking",
    "start_from_now": "From now",
    "watch_not_recorded": "Not recorded · :span on :task: :reason",
    "watch_not_recorded_changed": "the task changed on another device",
    "watch_not_recorded_expired": "it reached your phone too late",
    "watch_not_recorded_not_allowed": "you can't change this task",
    "watch_not_recorded_booking": "the booking changed",
    "watch_not_recorded_missing": "the task isn't on your phone",
    "watch_not_recorded_unreadable": "your phone couldn't read it",
  ]

  /// The watch app's own words (English). A new key goes into every
  /// language's Watch.strings too (docs/watch-apps.md, Words).
  static let ownEnglish: [String: String] = [
    "app_name": "Invoice Ninja",
    "looking_title": "Looking for your iPhone…",
    "looking_body": "Open Invoice Ninja on your iPhone once, signed in.",
    "still_looking_title": "Still looking",
    "still_looking_body": "Is Invoice Ninja signed in on this iPhone? Open it once.",
    "found_title": "Your timers are here",
    "how_to_add_steps":
      "Touch and hold your watch face, then tap Edit. Swipe to the complications, tap one, and choose Invoice Ninja.",
    "done": "Done",
    "ok": "OK",
    "update_phone_title": "Update Invoice Ninja on your iPhone",
    "update_phone_body": "This watch app needs a newer Invoice Ninja on your iPhone.",
    "timer": "Timer",
    "nothing_running": "Nothing running",
    "as_of": "as of :time",
    "open_phone_to_start": "Open Invoice Ninja on your iPhone to start tasks here.",
    "starts_in": "Starts in :company",
    "resume_last_task": "Resume last task",
    "stopped_time": "stopped :time",
    "needs_phone": "Needs your iPhone",
    "needs_phone_body":
      "Your iPhone has to plan this start (two bookings, a task not yet synced, or an invoiced task). Open Invoice Ninja on your iPhone to start it there.",
    "switch": "Switch",
    "switch_to": "Switch to",
    "then_stops": "Then stops :task",
    "switched_at": "Switched at",
    "switch_at": "Switch at :time",
    "switch_summary": ":from stops at :time · :to starts then",
    "this_timer": "This timer",
    "the_new_task": "the new task",
    "wrong_task": "Wrong task?",
    "too_late_to_swap": "Too late to swap it. Stop this timer, then start the right task.",
    "cancel": "Cancel",
    "stopped_earlier": "Stopped earlier?",
    "stopped_at_title": "Stopped at",
    "stop_at": "Stop at :time",
    "bills": "Bills :duration",
    "stop_now_bills": "Stop now · bills :duration",
    "change_end_time": "Change end time",
    "undo_stop_both": "Undo Stop both",
    "stop_both": "Stop both",
    "undo_stop_all": "Undo Stop all",
    "both_stopped": "Both stopped",
    "count_stopped": ":count stopped",
    "stopped_row": "Stopped · :duration",
    "stopped_duration": "Stopped :duration",
    "status_saved": "Saved to Invoice Ninja",
    "status_waiting": "Waiting for iPhone",
    "status_on_phone": "On iPhone · syncs online",
    "status_opens": "Syncs when Invoice Ninja opens on iPhone",
    "status_not_recorded": "Not recorded",
    "changes_waiting": ":count changes waiting for iPhone",
    "change_waiting": "1 change waiting for iPhone",
    "timers_count": ":count timers",
    "one_timer": "1 timer",
    "more_timers": "+:count more · :duration",
    "start_now": "Start now",
    "starts_at": "Starts :time",
    "moves_booking": "Moves the :time booking to now",
    "booking_stays": "The booking's :duration stays as the plan.",
    "double_tap_hint": "Next time: Double Tap to stop.",
    "a_task": "a task",
    "task_over": "Task :worked · :over over",
    "stop_task": "Stop :task",
    "start_task": "Start :task",
    "start_task_from_booking": "Start :task from the booking",
    "switch_task": "Switch task",
    "cancel_start": "Cancel the start of :task",
    "not_recorded_title": "Not recorded",
    "check_phone": "Open Invoice Ninja on your iPhone to see it.",
    "stop_timer": "Stop timer",
    "stop_timer_description": "Stops your running timer.",
    "no_timer_running": "No timer is running.",
    "timer_stopped": "Timer stopped.",
    "stop_at_finished": "Stop at the time you finished.",
    "pick_a_time": "Pick a time",
    "ago": ":duration ago",
    "corner_saved": "Saved",
    "corner_waiting": "Waiting",
    "corner_on_iphone": "On iPhone",
    "corner_syncs_online": "Syncs online",
    "stopped_title": "Stopped",
    "pinned": "Pinned",
    "recent": "Recent",
    "sign_in_title": "Sign in on your iPhone",
    "sign_in_body": "Open Invoice Ninja on your iPhone and sign in. Your timers show up here.",
    "welcome_body": "Start, stop and switch tasks from your wrist, with or without your iPhone.",
    "put_on_face": "Put it on a face",
    "tap_to_start": "Tap to start",
    "not_recorded_on": ":duration on :task",
    "add_on_iphone": "Add the time on your iPhone.",
    "not_recorded_why_changed": "The task changed on another device.",
    "not_recorded_why_expired": "It reached your iPhone too late.",
    "not_recorded_why_not_allowed": "You can't change this task.",
    "not_recorded_why_booking": "The booking changed.",
    "not_recorded_why_missing": "The task isn't on your iPhone.",
    "not_recorded_why_unreadable": "Your iPhone couldn't read it.",
  ]
}
