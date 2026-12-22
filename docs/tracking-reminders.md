# Time-tracking reminders and local notifications

Companion to CLAUDE.md § Tasks layout view. The two reminders (when each goes off, and what the device can and can't know at that moment), how they're scheduled on each platform, the permission ask, and what a tap or a button does. Code:

- `lib/domain/tasks/tracking_reminders.dart`: the rules, the settings and the day's log.
- `lib/data/services/local_notifications.dart`: the notifications, over `flutter_local_notifications`.
- `lib/ui/features/tasks/widgets/reminder_host.dart`: scheduling and responses.
- `lib/ui/features/settings/widgets/time_tracking_section.dart`: the Reminders card.

Tasks Release 1. Mockups: `~/.claude/plans/tasks-expenses/tasks-r1-design/` (area `reminders`).

## Held back from 5.1.46 behind `kRemindersShipped`

**`kRemindersShipped` (`lib/data/services/local_notifications.dart`) is false until a reminder's buttons are checked on an Android device:**

- the Reminders card hides and its settings-search keys go;
- `ReminderHost` is not mounted;
- a budget alert and the away prompt never start notifications. They stay in-app: the alert as a toast, the prompt asked on return, with the away chip.

The receivers, the plugin and the code all ship, so lifting it is the one constant. Before lifting:

- an emulator step in `tools/check_android_launch.sh` that delivers each button the way the plugin does, cold and warm (step 3d, docs/android-launch-smoke.md: it proves the activity keeps the plugin's fields; Dart's handling is `reminder_host_test`'s; still to see once: a real notification's button on a device with a reminder on);
- ~~the MSIX toast activator for Windows~~ (done, 5.1.47: `msix_config.toast_activator`, its CLSID the plugin's `guid`, held equal by `test/lint/msix_toast_activator_test.dart`; still to see once on a Store build);
- ~~Open settings in the refused-permission state~~ (done, 5.1.47).

## Two reminders, both off by default

**"Start tracking?" goes off once per gap inside work hours with no timer running, at most three a day. "Log today's time" goes off at the chosen hour on a work day when today has less than the chosen time logged.** Both are device preferences (`DevicePrefKeys.trackingReminders`), off until switched on, on Device Settings → Time Tracking → Reminders.

- **Start tracking?:**
  - Work days (Monday to Friday by default), work hours (9:00 to 5:00), and after no timer for 15 / 30 / 60 min.
  - The gap runs from the later of the work day's start and the last stop today. A gap that ran out while the app was closed goes off a minute later, never in the past.
  - Buttons: **Start timer** (the timer panel), **Later** (30 min), **Not today** (silenced until tomorrow).
  - The day's count, the silence and the snooze are `DevicePrefKeys.trackingReminderLog`. A scheduled time that has passed counts as fired the next time the app looks, and its gap is remembered (`remindedGap`): that gap is not reminded again unless Later asked for it. That is what "once per gap" means.
- **Log today's time:**
  - At 5:30 PM by default, when today has less than 6 h (the review's default: 8 h would nag most freelancers daily).
  - Buttons: **Log time** (Daily, today) and **Later** (one hour, `logSnoozedUntil`, honoured even after it went off).
  - A timer running now counts the time it will have run by the reminder's hour.
  - Today's notification names today's total. A later day's can't, so it says "Check today's time before you finish".
- **What the device knows:** the user's own tasks (`isOwnTimer`) among the open company's recently worked ones, and the timer panel's running list. Time logged elsewhere since this device last saw it is not known, so a reminder can still go off then. That is the price of reminding with no server.

## Scheduled ahead, rescheduled on every change

**Each reminder is one scheduled notification (`kStartReminderId`, `kLogReminderId`), replaced whenever something it depends on changes, and cancelled when it no longer applies.**

- **What reschedules:**
  - A change to the settings.
  - A change to the timer panel (a timer starts or stops).
  - The open company's recently worked tasks emitting (a save).
  - The app coming to the front.
  - One minute past midnight.
- **Android, iOS, macOS and Windows** schedule at an absolute instant (`TZDateTime` in UTC), so a time worked out in local wall-clock terms survives a DST change. Android schedules inexactly (`inexactAllowWhileIdle`), so no exact-alarm permission is asked for. `RECEIVE_BOOT_COMPLETED` and the plugin's boot receiver put the schedule back after a restart. Core library desugaring is on for the plugin.
- **Linux** has no scheduler, so the reminder is held in a timer while the app runs, and the card says so ("On this device, reminders show only while the app is open").
- **The web is not offered reminders:** a browser shows a notification only after a gesture asked for it, and throws otherwise.
- **One reschedule at a time:** a stop moves both the tasks and the timer panel, and a second request runs once after the first pass. A plugin that refuses (a past date, a bus not allowed) is caught.
- **The host starts after the first frame:** starting reads localized strings, which initState may not.
- **Flatpak:** notifications go over `org.freedesktop.Notifications`, which the Flatpak needs to be allowed to talk to. The manifest is Hillel's to change (CLAUDE.md § Strict rules).
- **Every button opens the app**, which applies it. On Android that opening goes through `MainActivity`, which strips every intent extra before Flutter sees the intent (a share-target safeguard); a reminder's tap keeps exactly the plugin's payload, button id, notification id and cancel flag, from fixed lists (`ReminderIntentExtras`, pinned by `share_target_wiring_test`). Without that every button arrived empty and opened the timer panel.
- **The settings and the host share one owner per preference** (`Services.trackingRemindersPref` and its siblings): the store doesn't notify on a write, so a second reader built on the store alone never heard a switch turned on, and nothing was scheduled until the next launch. A background isolate would have no store to write Later or Not today to.

## On iOS one router is the notification center's delegate

`NotificationRouter` (`ios/Runner/AppDelegate.swift`) hands flutter_local_notifications' own notifications to the Flutter app delegate, which forwards them to the plugin, and answers every other one itself (TimerActivity's timer reminder): not shown in the foreground, a tap only opens the app. The plugin returns without calling the completion handler for a notification it didn't post, and `FlutterAppDelegate` doesn't declare these methods to Swift, so `AppDelegate` can't override them. A plugin notification is one carrying all five of the plugin's keys (`NotificationId`, `presentAlert`, `presentSound`, `presentBadge`, `payload`).

## Permission is asked when a reminder is turned on, never at launch

**Turning a reminder on starts the notifications (`startTrackingNotifications`), and if they aren't allowed yet, a dialog first says what will show; Continue raises the system's prompt.** Continue is its only button: App Review refuses an explainer with a way round the prompt. Refused, the card shows "Notifications are off for Invoice Ninja" with **Open settings**: it raises the system's prompt while the system still asks (Android's back in the explainer never asked it, and iOS and macOS show no switch until it has), and once refused for good goes where it is undone (Android: the app's notification page, else its app page; iOS `app-settings:`; macOS System Settings → Notifications; Windows `ms-settings:notifications`), and the card asks again when the app comes back to the front (`AppLifecycleListener.onResume`). Nothing touches notifications for a user who never turns a reminder on. That is also what keeps App Review's "ask when needed, with a reason" rule.

## Budget alerts in the background

**A running timer that crosses a budget threshold while the app isn't in front also goes out as a notification** (`kBudgetAlertNotificationId`, from `BudgetAlertHost`), where notifications are allowed. The plugin asks nothing then. A tap opens the timer panel (docs/budget-alerts.md).

Tests: `test/domain/tasks/tracking_reminders_test.dart` (the rules), `test/ui/features/settings/time_tracking_reminders_test.dart` (the card and the ask). The plugin itself is not under test: a widget test has no notification platform, so `LocalNotifications` starts unready and everything it does is a no-op there.

## On iOS and macOS `initialize` answers false, and that is not a refusal

The plugin's `initialize` returns whether the permission asked for with it was given. We ask for none then, so its Darwin code answers `false` at once (`requestPermissionsImpl`, 22.3.3). Taken for a refusal, `LocalNotifications` was never ready there: no prompt, no notification, no click read. Only Windows' `false` means it can't. Pinned by `test/data/services/local_notifications_test.dart`.
