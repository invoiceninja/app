# The running-timer panel

Companion to CLAUDE.md § Tasks layout view. The phone's docked timer bar, the panel it opens, and the wide shell's floating pill that opens the same panel as a popover. Code: `lib/ui/features/tasks/timer_panel/` (`TimerPanelController`, `TimerPanelContent`, `showTimerPanel`, `TimersButton`), `lib/ui/features/tasks/widgets/running_timer_pill.dart` (`RunningTimerDock`, `RunningTimerPill`), `lib/domain/tasks/timer_panel_rules.dart` (the pure rules). The approved design is `~/.claude/plans/mobile-timer-panel/` (v3; `DESIGN.md`, `REVIEW.md`).

## The bar's tap opens the timer panel, never a task

**A tap on the docked bar, a flick up on it, a tap on the floating pill, the Tasks app bar's Timers button and the dashboard `+` sheet's Start a timer all open one panel (`showTimerPanel`); editing a task is the panel card's tap, marked with a ›.** The owner's report: with several timers running, a tap on the bar edited one of them. A tap that edits with one timer and opens a list with several means different things by a count nobody can see. A screen reader keeps a direct way: the bar's custom action "Open task".

- **Hosts:** a phone, either way up (`Breakpoints.isPhone`), gets a modal bottom sheet (`isScrollControlled`, `useSafeArea`, at most 560 wide, sized to its content and no closer than 12 to the top). A tablet or desktop gets a popover (`_TimerPopoverRoute`, 392 wide) above the pill or below the Timers button. Both are modal routes, so Android back, Esc, a tap outside and the screen reader's Dismiss close them for free. The pill steps aside under a landscape phone's sheet (`TimerPanelController.shown`).
- **The flick is a flick, not a 1:1 drag.** The design allowed it for v1; a drag that begins on Stop never stops the timer, since the button loses the gesture arena.

## The bar names the newest timer, and with several it has no Stop

**With one timer the bar shows its clock, name and client and a Stop; with several it shows the newest one's clock and name and "N timers ⌃" — no Stop, because a Stop there would have to say which timer it stops. Stop all lives only in the panel.** Newest is by the session's start, as the Live Activity orders them. The pill follows the same rule (its Minimize keeps the count).

- **Still on it?** past the Device Settings threshold (`timerStillOnItAfter`, moved on by a Keep going) turns the bar's label and clock amber, as the Lock Screen asks; the controller schedules a redraw for the moment it comes due.
- **Due now** is unchanged: nothing running and a booked block's window open shows the amber still dot and a Start.
- **The last button sits at the bar's end, and the name has all the room before it.** The clock is not a flexible child: beside the name's `Expanded` it took half the bar and left its spare part after Stop, so Stop floated in the middle while the client was cut. It takes its own width, up to a share of the room (`_DockBar`), then scales down. The Stopped bar's time and the panel header's Today total follow the same rule.
- **The bar is 56 tall (a grabber over a 48 row) plus the safe inset it owns**, a floor, never a fixed height (`kRunningTimerDockHeight`). The rest of its geometry is `docs/sidebar-and-shell.md` § One surface, one safe-area owner.

## The clock is the fixed brand blue, never the accent

**A running timer's clock, its dot and its estimate bar are `InTheme.runningOnInverse` — `#7AB4E8` on the light presets' near-black fill, `#2F7DC3` on the dark presets' near-white one, as the widgets and the Lock Screen draw it — never the user's accent; amber (`warningOnInverse`) replaces it while Still on it? is asked.** A user's accent can be green or red, which on the one live thing on screen would read as paid or overdue. Dark mode keeps the inverted look: the cards are light slabs on the dark sheet (owner's call). The tonal fill and line on the inverted fill are `onInverseTonal` and `onInverseLine`; no colour constant lives outside `InTheme`. `running_timer_dock_test.dart` pins the bar's clock and dot colour.

## Only your own timers, plus any started on this device until it stops

**The bar, the pill and the panel show the user's own running timers (`isOwnTimer`: assigned to them, or unassigned and created by them) in every company the session lists, and any timer started on this device (`isPanelTimer`, the `timerStartedHere` record) until it stops.** A teammate's timer is not yours to stop from your pocket; it stays on the Tasks list. Before this, the bar showed the company's newest running timer, a teammate's included, and its Stop all stopped every timer an admin could edit.

- **"Started here" is recorded by the repository**: every save that leaves a task running from a start it wasn't running from before (`TaskRepository.onTimerStartedHere`, set by `Services`) adds `company|task|start-seconds` to `DevicePrefKeys.timerStartedHere` (account scope, the newest 20). It is told before the write, so whatever the write wakes already knows. A task made with its timer running is recorded under its `tmp_` id, so the controller looks the real one up (`_startedHere`), or the session would stop being "started here" as soon as it synced. Without it, a timer started on a teammate's task ran on and showed nowhere.
- **The Lock Screen agrees**: `HomeWidgetReader.readTimer` filters through the same `isPanelTimer`.

## Another company's Stop is queued at the tap's time, and its Undo takes it back

**A Stop for a company that isn't the active one writes a `QueuedTimerStop` (`DevicePrefKeys.timerQueuedStops`) instead of an outbox row, and the panel shows it stopped, with "Sends when you next open …"; when that company becomes active the controller applies it with `stopRunningTimer(stopAt: the tap, runningSince: the session)`.** The outbox is bound to the active company's token (`docs/sync.md` § A page or a mutation is bound to the company whose token fetched it), so the Lock Screen's Stop works the same way. A queued stop is refreshed from the server first (bounded), dropped when its session was restarted elsewhere, and dropped after `kQueuedTimerStopMaxAge` (7 days). It is account-scoped but kept for the same user's return, since it is unsynced work. Its Undo Stop just removes it. Starting a task of another company is never offered: switch first.

## Every Stop has an Undo Stop, on the bar for 8 seconds and in the panel for 15 minutes

**A Stop is never confirmed; it is undone. When the bar's own Stop ends the last timer the bar becomes "✓ Stopped 1:23:45 · Undo Stop" for `kTimerBarUndoTime` (8 s) of time the user could see — paused while a finger is on the bar, with no limit while a screen reader is on (WCAG 2.2.1) — and every Stop made in the panel, on the bar or outside the app stays in the panel (after the running cards, or under Just stopped when nothing runs) for `kTimerUndoWindow` (15 minutes).** Undo Stop is `reopenStoppedTimer`: the same session reopened from its own start, so the time since the stop is billed — never a new start, which would leave a gap and split the entry. One that the timer changed since (restarted, edited) writes nothing and says `timer_undo_not_applied`.

- **The countdown is `BarUndoClock`**, pure and tested: `resume` / `pause` at a moment, `expired(now, unlimited:)`.
- **The stopped bar announces itself once, politely** ("Stopped …. Undo Stop available."), since the row it replaced is gone.
- **Just stopped lives in memory for this run of the app.** A restart loses the panel's list (the Lock Screen's own Undo Stop is its own record).

## A just-stopped task is resumed from its card, as a start

**A Just stopped card offers Resume beside Undo Stop whenever the panel would offer its task a start (the active company's own, timeable, editable task: in `due` or `recent`); with exactly one timer running it reads Switch.** Resume goes through the start rows' own path (`TaskActions.startFromPanel`: the booking question, In progress, the outbox), so it is a new entry from now and the break is not billed; Undo Stop stays the only way to reopen the old session. The one exception is the start's own: with `task_round_up` on, a Resume inside the stopped entry's rounding tail continues that entry, as any start there does (`docs/task-scheduling.md` § A Start inside the rounding tail of the entry just stopped continues that entry). The card goes once the start ran (`TimerPanelController.forget`), and any card whose task a later read finds running again (resumed from Siri, undone on the Lock Screen, the Live Activity or the watch, restarted on another device) is dropped — a read only judges cards made before it began, so one that started before a Stop saved can't drop that Stop's card. The card's tap opens the task, as a start row's does. The visible word is the app-local `timer_resume`, never the server's `resume`, which several bundles translate as a CV; the screen reader hears `timer_resume_named`. Another company's card, and a queued one, get no Resume: a start there needs a switch first.

## A Stop made outside the app shows under Just stopped too

**When `HomeWidgetCommands` applies a `stop` or `stopAll` (Siri, the Task Timer Control, the Live Activity, a widget, the watch, the notification) it calls `onStopped`, and the panel lists the stop with Undo Stop and Resume (`TimerPanelController.noteStopped`), the window running from the stop time (the command's `stopAt`, else its tap), as the panel's own `stop(at:)` counts it.** The card says what the task says when the note lands, so notes for one session agree in any order: it is listed only while the task's last entry is still that session (its start equal to the second, as the time log stores it), stopped, with nothing running, and it shows the earlier of the stop the note reports and the stop that entry holds, for the rest of `kTimerUndoWindow` from it — the server's echo may have rounded the entry's stop up (`task_round_up`, `task_round_to_nearest`), and a card from an hour's rounding would last into the next hour and its Undo bill the break. So a watch's Change end time (an Undo Stop, then a Stop at an earlier end) never leaves the old card's Undo to reopen the session and bill the time since, and a session undone, resumed or followed by a new one (a Siri start) is never listed. A stop applied before the panel exists (a cold start, Android's `--timer-drain`) waits in `Services` (`PendingTimerStops`, with the user it was applied for), is forgotten at a sign-out, and is listed, oldest first and one at a time, when the panel is built for that user — the drain never builds it, since its session hook applies queued stops over the network. If the Live Activity's own Undo Stop already reopened it, the panel's Undo says `timer_undo_not_applied`. The Live Activity's stopped subtitle (`timer_tap_to_undo`, "Tap to open the task") says what its tap does: it opens the task.

## The panel's start buttons are 44 tall on touch

**Start, Switch, Resume and New task's Start are `InSizes.touchTarget` (44; 48 on Android) tall on a finger platform (`Env.isTouchPrimary`) and 40 under a pointer** — the row behind them opens the task, so a near miss on a 40 would open the edit screen (`docs/touch-targets.md`).

## An empty panel still says where a start comes from

**Once the first read and the pins have answered, with nothing running, nothing just stopped, no pin set up for the company (shown or not) and nothing recent, the panel shows the Start a timer heading with `timer_start_empty_hint` ("Type what you're working on below, or open All tasks") and its All tasks link, never just "No timer running" above the box.**

## Start reads Switch with exactly one timer running, and a switch stops only after the start worked

**Under the running timers the panel offers Due now first, then the user's recently worked tasks (`recentlyTimed`, 3 with one or none running, 2 with two or more, so the cards' Stop stays where a thumb reaches); with exactly one running each button reads Switch ("Starts it, then stops …"), otherwise Start ("Starts alongside your N timers").** A switch starts first through the list row's own path (`TaskActions.startFromPanel`: the booking question, In progress, the claim's Undo) and stops the old timer only if the start ran, as the menu bar's Switch To. Each row's ⋮ offers Start alongside (with one running) and Open task.

## The box finds before it makes

**Typing in "What are you working on?" turns the panel into the user's own matching tasks (`TaskRepository.watchPage(search:)`, every word, from the cache so offline too) with Start or Switch, and a last row New task "…" that creates a running task (`TaskActions.createInBackground`); Go starts the first match, or makes one.** Without the search, typing a task's name made a duplicate with no client or project, which nobody can invoice.

## The panel's door with nothing running is a button, not a ribbon

**With no timer running there is no bar; the Timers button on every Tasks view's app bar (`TimersButton`) and Start a timer in the narrow dashboard's `+` sheet (`QuickCreateAction.startTimer`) open the panel.** They cost no space on other screens, and they keep the panel's 15-minute Undo Stop and "start a recent one" reachable. The v1 design's minimized ribbon was cut in review: a docked bar covers nothing, its 44-pt target borrowed the home-gesture strip, and swiping a running timer away is a way to forget it. The wide pill keeps its Minimize (`timerPillMinimized`).

## Pinned by

`test/domain/tasks/timer_panel_rules_test.dart` (own-timer and started-here rule, the queued-stop and started-here records, the Undo clock), `test/ui/features/tasks/timer_panel/timer_panel_test.dart` (the panel's states), `test/ui/features/tasks/widgets/running_timer_dock_test.dart` (the bar's states, colours and geometry), `running_timer_pill_placement_test.dart` (the pill with several timers).
