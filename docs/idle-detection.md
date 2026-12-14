# Idle detection: "You were away"

Companion to CLAUDE.md § Tasks layout view. How the desktop notices time away while one of the user's own timers runs, how a sleep folds into the same question, what each answer does to the time log, and what each platform can and can't read. Code:

- `lib/domain/tasks/idle_time.dart`: the tracker, the choices and the log edits.
- `lib/data/services/activity_monitor.dart`: reading idle time.
- `lib/ui/features/tasks/widgets/idle_host.dart`: the host, the prompt and the away chip.
- The runners' `invoice_ninja/activity` channel: `macos/Runner/MainFlutterWindow.swift`, `windows/runner/flutter_window.cpp`.

Tasks Release 1. Mockups: `~/.claude/plans/tasks-expenses/tasks-r1-design/` (area `idle`), after a UX review.

## Only how long ago the last input was is read, never what it was

**The activity channel answers one question, `idleSeconds`.**

- **Mac:** `CGEventSource.secondsSinceLastEventType(.combinedSessionState, kCGAnyInputEventType)`. It is sandbox-safe and needs no Accessibility permission.
- **Windows:** `GetLastInputInfo` against `GetTickCount`. The 32-bit difference survives the 49.7-day wrap.
- **Linux:** GNOME's `org.gnome.Mutter.IdleMonitor` `GetIdletime` on the session bus, on X11 and Wayland. Anywhere it doesn't answer (another desktop, or a sandbox not allowed to talk to it), the monitor gives up for the run. The Idle time card then says "Not available on this desktop" instead of offering a choice that would do nothing.
  - XScreenSaver over FFI is not built.
  - A Flatpak needs `--talk-name=org.gnome.Mutter.IdleMonitor`. The manifest is Hillel's to change (CLAUDE.md § Strict rules).
- **Phones and web** read nothing (`NoActivityMonitor`).

Automatic timesheets will add to this channel: it is the app's one place for reading activity.

## Noticing it: idle past the threshold, or a sleep

**`IdleTracker` samples every 15 s while a timer of the user's runs. Input back after at least the threshold (Device Settings → Time Tracking → Idle time: Off / 5 / 10 / 15 / 30 min, five when unset) is one `AwayPeriod`, from the last input to the return. Samples that stopped for 30 minutes or more are a sleep, which always asks, even with idle time Off.**

- Sleep is noticed the way `TrayBridge` already does: by the timer standing still. The process sleeps with the computer, so every platform notices it alike.
- Only timers that ran through it count: a timer started during the time away (on another device, say) is left out.
- A second stretch before the first is answered is merged into one question (`AwayPeriod.merge`).

## The prompt: four answers in one order

**"You were away for 23 min" lists the timers, then the four answers in one fixed order, each saying what it will do. Only the highlight and the Enter chip move.** The answers are:

1. **Discard and continue:** stop at the last input, run again from the return, with the same note and billable flag.
2. **Stop at 2:41 PM:** stop at the last input. It was "Discard" in the mockups; the review found the two Discards read as one verb.
3. **Keep.**
4. **Start a new entry for that time:** a second step with the find-or-create task box, Description and Billable, then **Log 23 min**. The time goes on that task (or a new one named there, created only on Log), and the running timer continues as with Discard and continue.

How the prompt behaves:

- **The default is chosen by length, not reason:** over two hours away defaults to Stop at, anything shorter to Discard and continue (`defaultIdleChoice`). A night or a long lunch reads as the day having ended; a short lid-close in a meeting should continue.
- **Keys 1 to 4 pick a row; Enter picks the default.**
- **Keys are ignored for the first second.** The keystroke that ended the time away (often Enter, in a chat) must not answer it. The guard is in the prompt itself.
- **Esc decides later:** nothing changes, and the question waits as "Away 23 min ?" on the floating timer (`AwayChip`), and is asked again when the app comes back to the front. It never resolves to Keep on its own.
- **The app is behind:** a notification ("You were away for 23 min") whose tap brings it forward to ask.
- **Each answer re-reads the task and saves through the outbox** (`applyAwayToLog`, `addAwayEntry`). An edit the server would refuse (an overlap on the other task, or a running entry there) is not sent, and says so.
- **The choice applies to every listed timer.** "Choose for each" (a review NICE) is not built.

## One question for a sleep, not two

**Answering a sleep in the app withdraws the menu bar's (and the tray's) own "Stop at … (When Your Mac Slept)" / "Keep All Time" offer** (`clearMenuBarSleep` → `MenuBarBridge.clearSleep`, Swift `NinjaMenuBarTimer.clearSleep`, `TrayBridge.clearSleep`). The menu's own offer still works while the app hasn't asked, for example when it is locked. The menu's four-choice version in the mockups is not built: the menu keeps its two.

Tests: `test/domain/tasks/idle_time_test.dart` (the tracker and the log edits), `test/ui/features/tasks/idle_prompt_test.dart` (the order, the default, the key guard, the second step).
