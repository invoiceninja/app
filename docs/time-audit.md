# The time audit

Companion to CLAUDE.md § Tasks layout view. The rules for what the time audit flags and how each fix is worked out (Tasks Release 3a). The rules are in `lib/domain/tasks/time_audit.dart`, with tests in `test/domain/tasks/time_audit_test.dart`. The design is `~/.claude/plans/tasks-expenses/tasks-r3-design/` (area `audit`). The screens, called **Time check**, are in `lib/ui/features/tasks/time_check/`, shown since 5.1.49 behind the one switch `kTimeCheckShipped` (on).

## The audit judges only the user's own finished entries on this device

`auditTimeLogs` reads the tasks it is given, which are the active company's tasks as this device holds them, and keeps the user's own (`isOwnTimer`: assigned to them, or nobody's and created by them; the same rule as the menu bar). Running entries are left out, since "Still on it?" and idle detection cover those. So is any entry whose stop is still to come, because that is a booking (docs/task-scheduling.md). So is a booking whose window passed unworked (`taskScheduleState` reads it as `late`): it looks just like worked time, and judging it would trim real work to make room for a plan. Deleted tasks are left out too.

Three things are flagged:
- **An overlap across two different tasks.** Several timers at once are supported, so the user may dismiss it as meant. An overlap inside one task can't be stored, because the server refuses it (`timeLogProblem`, `Request::checkTimeLog`). Entries that only touch don't overlap, and a zero-length entry overlaps nothing. **Two entries that start at the same instant are not an overlap.** That is how typed durations are stored: the weekly sheet and Log time on another day put each task's hours at 09:00, as React's quick log does. No clock starts two timers on the same second. Judging them would flag every timesheet day, and the fix would cut 4h on one task down to the 1h past the other's 3h.
- **An entry longer than the setting**, which defaults to `kTimeAuditLongEntry` (10 h). Exactly the setting is not flagged.
- **A zero-length entry**, unless it has a description. The weekly sheet stores a note typed on a day without hours as a 09:00 to 09:00 entry (`weekly_merge.dart`), so deleting it as "empty" would delete the note.

Two more kinds of overlap are left out, because the fix would cut time that is right:
- **Hours typed for today in Log time** (`_typedForToday`). `appendQuickLogEntry` puts them so that they end at that moment, so two in a row overlap though the user said nothing about when. They are whole minutes long and start off the minute; a timer does that one time in sixty, and a time picked by hand starts on the minute. Where the server rounds, or may, every entry can be whole minutes long and this can't be told: the overlap shows, with no one-tap fix.
- **A stop the server rounded up into the next task** (`_onlyRoundedInto`): with 15-minute rounding, stopping one timer at 09:07 and starting the next stores the first until 09:15.

The device holds only what it has loaded. That is why `TimeAudit.checked` counts the entries it looked at, so the screen can say "Checked 214 entries on this device". A ranged load goes by `calculated_start_date` (BACKEND.md R14 / R17), so it can miss a task begun before the window.

`from` / `to` bound the audit to the days shown. An entry is checked when any part of it falls inside them. Each issue carries the day it shows on: where an overlap begins, otherwise where the entry begins, but never before `from`, so an overnight entry from the day before shows on the first day audited. `TimeAudit.days` drives the dots in Week and Month.

## A dismissal is keyed by the entries as they are, so an edit brings the issue back

`TimeAuditIssue.key` names the kind and each entry by its task id, start and stop. Entries have no ids. A dismissed key hides the issue until one of its entries changes. At that point it is a different entry, and it is judged again. A task created offline changes its id from `tmp_…` to the server's when it syncs, so a dismissal made before then comes back once. Dismissals are a device preference, which needs no schema change.

## Each fix is one whole new log, checked as the server will check it

**A task whose time the server rounds gets no one-tap fix; it offers Open entry instead** (`openInstead`). `TaskRepository::save` rounds each entry's end up or down to `task_round_to_nearest` *after* `checkTimeLog` has passed the log. A split at midnight of 20:07 to 07:52 is then stored as 20:07 to 00:07 and 00:00 to 08:00: the task overlaps itself, and every later save of it is refused with a 422. Rounding down stores a short piece as nothing. The rounding is the client's, else its group's, else the company's (`lookupTaskRounding`). It is read per client with something to flag, and while it can't be told (the client isn't on this device and can't be fetched, or the user may not view it) no fix is offered either. It is read again at the tap (`mayFix`), since the setting can change while the screen stays open.

**Each toast undoes its own fix**, whatever was fixed since on other tasks. A later change to the same task takes the earlier toast away, since its log can no longer be put back (`TimelineEdits._withdraw`).

A fix returns the task's whole log, sorted, together with the first reason the server would refuse it (`EntryEdit`). The caller saves it with `TaskRepository.replaceTimeLog`, passing the log it read as the expected one. A log that changed in the meantime is refused (`changedElsewhere`), never overwritten. Undo is the same call with the two logs swapped.

An overlap offers one fix per side, each named for the entry it changes and each only when that entry's task can be changed (`TimeAuditIssue.overlapFixes`, saved on `changes(fix)`'s task):
- **End the earlier** (`endEarlier`): the earlier entry now ends where the later one begins.
- **Start the later** (`startLater`): the later entry now begins where the earlier one ends. It is offered only when the later entry runs past the earlier one, since otherwise nothing of it would be left.
- **Cut out** (`cutOut`): when the later entry sits inside the earlier one with time left after it, the window is cut out of the earlier one, leaving two pieces. It is the only fix then.

The other two fixes:
- **Delete** (`deleteEmpty`) removes a zero-length entry, but not a task's only one: a task that logged nothing bills nothing, while an empty log bills the estimate, or an hour.
- **Split at midnight** applies only to a long entry that crosses one. It cuts at each local midnight, built from the local calendar (`DateTime(y, m, d + 1)`), never by adding 24 hours, so a three-day entry becomes three. It keeps all the time; a forgotten timer's real end is set by opening the entry.

No one-tap fix changes an invoiced task, whether or not the company locks them (the form does follow `invoice_task_lock`), so its side of an overlap offers nothing; the other side's fix still applies when there is one (a later entry inside an invoiced earlier one has none). When neither side can change, or the entry is a long one on an invoiced task, the issue offers only Open (`fixable` is false).

## The audit is an unindexed scan, measured

One pass collects the entries. A sweep by start then finds the overlaps, holding only the entries still open. On a large company's log, the benchmark `tasks.time_audit` (one user's 12,500 entries of 75,000, which overlap often) takes about 18 ms in a debug build on an M2 Pro. That is the stress case, so no index or cache table is needed. The screens run the audit when the task stream changes, never on every build.

## Where Time check shows

- **The Day view, in a pane at least `kTimeCheckPanelMinPane` (1080 px) wide:** a 360 px panel beside the lane or the list (`TimeCheckPanel`). The focused day's issues are cards. Every other day's issue is one row that opens its day. Below them the footer says what was checked. With nothing to check, the panel is one line.
- **Narrower panes and phones:** a banner above the Day view (`TimeCheckBanner`), "3 to check: 2 overlaps, 1 empty · 5 in the last 14 days". It opens `/tasks/time-check` (`kTimeCheckRoute`, `TimeCheckScreen`, registered only once `kTimeCheckShipped`), every issue of the range as a card, newest day first. The banner pushes it rather than going to it, on purpose: the Day view's focused day lives in its view model, not the URL, so Back pops to the same day instead of reopening today.
- **Week and Month (the calendar screen):** an amber mark with a count beside each day number (`TimeCheckDayMark`), and on a wide header a "5 to check" chip over the days shown, which opens the first such day in Day (`TimeCheckChip`).

On the Day lane (`LaneMarks`, built by `timeCheckLaneMarks` from every issue touching the day): each overlap is striped inside both blocks and read after the block's label ("Overlap, 12:30 PM to 1:30 PM"); the card under the pointer outlines its blocks and dims the rest; the fix under the pointer dashes the part it takes off ("Takes off …"). All of it is painted, never a different widget tree, so a hover only repaints. Any change to the tasks or the day clears the outline and the preview, since a card a fix removed never reports the pointer leaving it.

Each fix is one `TimelineEdits.saveLog`: a whole-log `replaceTimeLog` over the log the fix was worked out from, with Undo in its toast, and ⌘Z / Ctrl+Z in the Day view, whose lane shares the edits. A fix whose log the server would refuse (`EntryEdit.problem`) is not saved; its reason is shown instead. Amber text on the amber fill uses `InTheme.warningInk`, because `warning` reads under 4.5:1 there.

## The Time check settings are device preferences

`DevicePrefKeys.timeCheck` (`TimeCheckPrefs`: on, how long counts as long, the panel's range) is device-scoped, since it names nobody's data. `DevicePrefKeys.timeCheckDismissed` (`TimeCheckDismissals`) is account-scoped, because each mark names a task. It keeps "Looks right" marks by company, at most `kTimeCheckDismissedMax` (500) each, the oldest dropped first. Show again clears the active company's. Neither needs a schema change. Device Settings → Time Tracking → Time check (`TimeCheckSection`) holds them.

## Time check reads the task stream once per change

`TimeCheckModel` watches the company's active and archived tasks, the settings and the marks. It runs the audit only when one of them changes, memoised per range, so the panel, the banner, the marks and the chip share one result and no build runs it. Each screen that shows Time check owns one model and rebuilds it on a company switch.

The ranged load ("Load Mar 4 – 17 and check again") pages `/tasks` for the range, up to `kTimeCheckLoadMaxPages` pages of 50. It uses `activity_dates` where the server has it (`ServerFeatures.taskActivityDates`), else `date_range` on `calculated_start_date`. It says "The range is loaded" only when it reached the last page. Past the page cap or after a failure, the footer keeps its "may not be on this device yet" line and offers the load again.
