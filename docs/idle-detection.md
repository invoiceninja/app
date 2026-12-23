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
- **Linux:** GNOME's `org.gnome.Mutter.IdleMonitor` `GetIdletime` on the session bus, on X11 and Wayland. Anywhere it doesn't answer within two seconds (another desktop, or a sandbox not allowed to talk to it), the monitor closes its connection and gives up for the run. One monitor is shared (`ActivityMonitor.shared`), and one read runs at a time. The Idle time card then says "Not available on this desktop" instead of offering a choice that would do nothing.
  - XScreenSaver over FFI is not built.
  - A Flatpak needs `--talk-name=org.gnome.Mutter.IdleMonitor`. The manifest is Hillel's to change (CLAUDE.md § Strict rules).
- **Phones and web** read nothing (`NoActivityMonitor`).

Automatic timesheets will add to this channel: it is the app's one place for reading activity.

## Noticing it: idle past the threshold, or a sleep

**`IdleTracker` samples every 15 s while a timer started on this computer runs. Input back after at least the threshold (Device Settings → Time Tracking → Idle time: Off / 5 / 10 / 15 / 30 min, five when unset) is one `AwayPeriod`, from the last input to the return. Samples that stopped for 30 minutes or more are a sleep, which always asks, even with idle time Off.**

- Sleep is noticed the way `TrayBridge` already does: by the timer standing still. The process sleeps with the computer, so every platform notices it alike.
- **Only timers started on this computer are asked about** (`PanelTimer.startedHere`, the `timerStartedHere` record of docs/mobile-timer-panel.md). The computer standing idle says nothing about work timed on a phone: someone out with the phone's timer running came back to "You were away", and its default cut the hours they had worked out of the entry (invoiceninja/app#268). Discard and continue starts a new session here, so it is asked about again; a session stopped here and resumed on the phone is not. The cost: a timer started on the phone and left running at the desk is never asked about.
- Only timers that ran through it count: a timer started during the time away is left out.
- **Stretches merge only when they touch** (`AwayPeriod.touches`: back for two minutes at most in between). One after work in between waits its turn in `AwayQueue` and is asked about next. Merging across the work would let one answer (Stop at, the default past two hours) delete it. After an answer only the part that came later stays.
- **Only timers the panel's own Stop could change are asked about:** started here, in the open company, `canStop`, and not open in their edit form, whose draft would undo the answer at Save.
- **A stretch no timer can take yet waits, it is never dropped (`awayStepFor`):** when the only timer that ran through it is open in its form or in another company, the chip keeps it, and the prompt opens once the form closes or the company opens. It used to be dropped, which left a lunch hour billed with the form left open. It goes only when no timer it could apply to is left.
- **A stopped ticker forgets its last sample** (`IdleTracker.stop`), so a timer started hours later isn't greeted with a sleep. A sample gap past the threshold (and at least a minute) is a sleep, whether or not input had stopped first.

## The prompt: four answers in one order

**"You were away for 23 min" lists the timers, then the four answers in one fixed order, each saying what it will do. Only the highlight and the Enter chip move.** The answers are:

1. **Discard and continue:** stop at the last input, run again from the return, with the same note and billable flag.
2. **Stop at 2:41 PM:** stop at the last input. It was "Discard" in the mockups; the review found the two Discards read as one verb.
3. **Keep.**
4. **Start a new entry for that time:** a second step with the find-or-create task box, Description and Billable, then **Log 23 min**. The time goes on that task (or a new one named there, created only on Log), and the running timer continues as with Discard and continue.

How the prompt behaves:

- **The default is chosen by length, not reason:** over two hours away defaults to Stop at, anything shorter to Discard and continue (`defaultIdleChoice`). A night or a long lunch reads as the day having ended; a short lid-close in a meeting should continue.
- **Keys 1 to 4 pick a row; Enter picks the default.**
- **Keys are ignored for the first second after the prompt opens** (the time is taken when it is built; taking it at the first key swallowed that key however late it came). The keystroke that ended the time away (often Enter, in a chat) must not answer it. The guard is in the prompt itself.
- **Enter picks the default only while the prompt itself has focus:** on a row or button tabbed to, it is that control's.
- **Esc, or the Later button, decides later:** in the second step Esc goes back a step. nothing changes, and the question waits as "Away 23 min ?" on the floating timer (`AwayChip`), and is asked again when the app comes back to the front. It never resolves to Keep on its own.
- **The app is behind:** a notification ("You were away for 23 min") whose tap brings it forward to ask.
- **Each answer re-reads the task and saves through the outbox** (`applyAwayToLog`, `addAwayEntry`). An edit the server would refuse (an overlap on the other task, or a running entry there) is not sent, and says so.
- **The choice applies to every listed timer.** "Choose for each" (a review NICE) is not built.

## One question for a sleep, not two

**Answering a sleep in the app withdraws the menu bar's (and the tray's) own "Stop at … (When Your Mac Slept)" / "Keep All Time" offer** (`clearMenuBarSleep` → `MenuBarBridge.clearSleep`, Swift `NinjaMenuBarTimer.clearSleep`, `TrayBridge.clearSleep`). The menu's own offer still works while the app hasn't asked, for example when it is locked. The menu's four-choice version in the mockups is not built: the menu keeps its two.

Tests: `test/domain/tasks/idle_time_test.dart` (the tracker and the log edits), `test/ui/features/tasks/idle_prompt_test.dart` (the order, the default, the key guard, the second step).
