# The running timer outside the app

Companion to CLAUDE.md § Architecture — at a glance. The task timer on the iPhone's Lock Screen and Dynamic Island (a Live Activity), in Android's status bar (a Live Update notification), on the wrist (mirrored), and behind the Controls and Siri. This doc is the contract between the app and that native code: the snapshot's `timer` block it reads, the queued commands it writes, and the rules behind both. The design and its decisions (D1–D8) are in `~/.claude/plans/timer-everywhere-design/DESIGN.md`; the home-screen widgets it builds on are `docs/home-screen-widgets.md`.

```
App (Dart)                                          Native (Swift / Kotlin)
 ├─ HomeWidgetReader.readTimer   own tasks, every company
 ├─ buildTimerSurface           pure  ──► snapshot.json  "timer": {…}   (bridge.write(timer: true))
 ├─ HomeWidgetPublisher         one rebuild for widgets and timer
 └─ HomeWidgetCommands          applies  ◄── commands/<uuid>.json  stop · stopAll · quickStart
                                through          · undoStop · keepGoing  (+ the widgets' start)
                                the outbox  ◄── drainCommands (Android short service, D3)
```

Code: `lib/domain/home_widgets/timer_surface.dart` (the block, `StillOnItAfter`, Keep going storage), `timer_surface_builder.dart` (`buildTimerSurface`, `quickStartUntil`), `widget_command.dart` (the command kinds), `lib/app/home_widgets/timer_surface_settings.dart` (the preferences, `timerSurfaceShipped`), `home_widget_commands.dart` (applying them, `drainCommandsOnly`), `lib/ui/features/settings/widgets/running_timer_section.dart` (Device Settings). Golden fixture: `test/fixtures/home_widgets/v1_timer.json`.

## The timer outside the app reads only the snapshot's `timer` block, which names only the user's own timers

**The Live Activity, the Live Update, the Controls and Siri read only the `timer` block of the widget snapshot, and it lists only the signed-in user's own timers (`isOwnTimer`), in every company the session lists.**

Everything `docs/home-screen-widgets.md` § A home-screen widget reads only the app-written snapshot says holds here: no token, no network, no Dart for a render, the file in the App Group (iOS) or `noBackupFilesDir/home_widgets/` (Android).

- **Own, as the menu bar counts it**, not as the widgets do: assigned to the user, or unassigned and created by them. A Lock Screen is as public as a menu bar, and an owner who hands out tasks would otherwise carry the team's timers there, each under a Stop.
- **Every company**, not just the active one: two timers in two companies is a designed state (board 10). Each timer carries its `companyId`; the base snapshot's `companies` names them.
- **The block has its own version (`timer.v`, `kTimerContractVersion`)**, so the widgets' `v` and every widget already on a home screen are untouched by it. Bump it only for a change an older native reader would misread; adding a field is not one.
- **It is written whether or not a widget is installed**, on iOS and Android only (`timerSurfacePlatform`), whenever the feature is on.
- **A change to it is said on the write**: `bridge.write(..., timer: true)` (the channel's `write` gets `timer: true`). It reloads no widget; the native side updates the activity or the notification from it. A change of the widgets' own parts reloads them as before.
- **Re-confirmed hourly while a timer runs**, with no reload, as the widgets' heartbeat already does.

The block (every field optional on the native side; `enabled: false` carries nothing else):

| Field | What |
|---|---|
| `v` | `1` |
| `enabled` | Device Settings → Running timer → Live Activity / Timer notification. False: end the activity, cancel the notification. |
| `names` | False while App Lock is on; every `title` / `client` / `project` is then `""`. |
| `lockScreenNames` | iPhone only: Show names on the Lock Screen, and so in the start alert, the Smart Stack and CarPlay (D2). Never true without `names`. |
| `animate` | Animate the Icon. The native side also stills everything under the system's Reduce Motion. |
| `stillOnItAfter` | Seconds; absent for Never. |
| `day` | `yyyy-MM-dd`, the device's local day `todayDone` / `todayStart` are for. |
| `todayDone` | Finished, worked (not booked) seconds today across the user's own tasks the app holds. |
| `todayStart` | Epoch ms, only with exactly one timer running: Today = now − this. |
| `lastStartDay` | `yyyy-MM-dd` of the latest start the app knows, or absent. |
| `timers[]` | Newest first, at most 3: `companyId`, `taskId`, `title`, `client`, `project`, `runningSince` (ms), `workedSoFar` (s), `estimate` (s, absent for none), `canStop`, `inForm`, `stillOnItAt` (ms, absent for Never). |
| `runningCount` | Every running timer, of which `timers` is the newest few. |
| `recent[]` | The active company's recently worked tasks that aren't running, newest work first, at most 5: `companyId`, `taskId`, `title`, `client`, `project`, `quickStart`, `validUntil` (ms, only when `quickStart`). |

The words the native side draws come in the snapshot's `strings`, in the app's language: `timer_running`, `timer_running_count`, `timer_since`, `timer_since_yesterday`, `timer_task_of_estimate`, `timer_started`, `timer_stopped_at`, `timer_tap_to_undo`, `timer_syncs_when_online`, `timer_stopped_elsewhere`, `timer_still_on_it`, `timer_keep_going`, `timer_stop_now`, `timer_stopped_earlier`, `timer_open_task`, `timer_choose_task`, `timer_switch`, plus `task`, `today`, `stop`, `resume`, `undo`, `syncing`. Text the OS shows before any snapshot exists (gallery names, the Control's title) stays in the native string catalogs.

## The big number is this session, and Task and Today are bases the native side ticks by the minute

**The clock that ticks seconds is this session, from `runningSince`; Task and Today are worked out by the native side from `workedSoFar` and `todayDone` / `todayStart` and shown to the minute (decision D4).**

- **Task** = `workedSoFar` + (now − `runningSince`): count up from `runningSince − workedSoFar`. "Task 2h 31m of 3h est." — the estimate in hours, since "3:00" reads as three o'clock.
- **Today** = `todayDone` + each listed timer's share of the day (now − max(`runningSince`, local midnight)). With one timer running, `todayStart` is that sum's start, so one minute-precision countup shows it with no update (iOS 18 `Text(.currentDate, format: .timer(countingUpIn:…, maxPrecision: .seconds(60)))`; Android 17 `MetricStyle`'s adaptive format). With several, it can't be one countup: show it as of each update. Hide it once the local day is not `day`.
- **`workedSoFar` leaves bookings out**, as every duration in the app does (`Task.workedTime` at the session's start).
- **Today is what this device holds**: the cache has the tasks the user has browsed or the delta brought, read up to 50 recent per company, as the menu bar's Today is.
- **The home-screen Timer widget follows**: its big number is now the session, with "Task · …" under it (by the minute on iOS 18 / macOS 15; Android's `Chronometer` and iOS 17 can only tick seconds). Say so in What's New when it ships.

## Names leave the app only when allowed: never under App Lock, and on the iPhone's Lock Screen only with Show names

**With App Lock on (`biometricEnabled`) no task, client or project name is written to the block; otherwise names are written, and the iPhone shows them on the Lock Screen only when `lockScreenNames` is true (decision D2).**

- The iPhone default is hidden: "Timer running · Since 9:42 AM". Show names is one tap away in Device Settings (`DevicePrefKeys.timerLockScreenNames`, account scope, so the next person to sign in starts hidden). The start alert, the Smart Stack and CarPlay follow the same flag; the Island compact and the Android chip never name anything.
- Android ignores `lockScreenNames`: its notification is `VISIBILITY_PRIVATE` with a public version naming nothing, so the system's own sensitive-content setting decides (Device Settings says so in one line).
- The names are needed even when hidden on the Lock Screen: the unlocked Island, the expanded notification and Start Task Timer… show them.

## A start from outside the app runs only as a quick start the app worked out in advance

**A start from the Control, the Action button, Siri or the widget's ▶ starts in place only for a `recent[]` task with `quickStart: true` and a tap before its `validUntil`; anything else opens the app on the task, where the booking question and Undo live.**

- **`quickStartUntil`** is set only when starting now is `planTaskStart`'s `append` — no booking to claim or ask about, nothing in the way — on a task the user may edit that the server knows (not `tmp_`, not invoiced or deleted). It ends at the first moment the answer could change: one of its entries beginning or ending, local midnight (a booking's day decides whether it is claimed), or `kQuickStartMaxValidity` (12 h, down to the hour, so the block does not change as the clock moves).
- **Only the active company's tasks are quick**: a start is written through the active company's outbox, and one for another company would wait, unsent, for a company switch while the Lock Screen said it was running.
- **The Control reads Resume when `recent[0]` is quick, else Choose task** (and its press continues in the app).
- **The app plans again when it applies it**, as of the tap (`TaskRepository.startTimer(startAt:)`, through `TaskActions.startInBackground(at:)`), against the task as it is then. Anything but a plain start writes nothing (`TaskStartResult.blocked`) and the user is told (`timer_start_not_applied`); the next snapshot names no such timer, so the native side ends it.

## Every timer command is a queued file, applied through the outbox at the tap's time

**Every write the native side makes is a command file only the app's own code can create (`docs/home-screen-widgets.md` § The only write is a queued command), applied by `HomeWidgetCommands` through the outbox, oldest `at` first, each id once.**

Common fields: `v: 1`, `id` (unique per tap; the file is named after it), `kind`, `userId` (the snapshot's), `at` (epoch ms of the tap). The checks in that doc hold for every kind: this user's, for a company the session lists, no older than `kWidgetCommandMaxAge` (7 days), applied only while the session it was read under is still current.

| `kind` | Fields | Applied |
|---|---|---|
| `stop` | `companyId`, `taskId`, `runningSince` | Stops at `at`, only if the running entry still starts at `runningSince`. Waits for its company. |
| `stopAll` | `timers: [{companyId, taskId, runningSince}]` | The Control pressed while timers run (D8): each one as a `stop`, at the same `at`, except the task open in its edit form (`inForm`). Timers of another company keep the file until it is active. |
| `quickStart` | `companyId`, `taskId` | Starts at `at` if still a plain start (above). Waits for its company. Not dropped after 10 minutes like the widgets' `start`: its clock has run since the tap. |
| `undoStop` | `companyId`, `taskId`, `runningSince`, `stoppedAt` | Reopens that session (`TaskRepository.reopenStoppedTimer`) if it is still the task's last entry and nothing runs; refused more than `kTimerUndoWindow` (15 min) after `stoppedAt`. Waits for its company. |
| `keepGoing` | `companyId`, `taskId`, `runningSince` | Records the Keep going (`DevicePrefKeys.timerKeepGoing`); writes nothing to the server, so it never waits. |
| `start` | `companyId`, `taskId` | The widgets' open-the-app start, unchanged. |

- **Order matters**: a Stop and its Undo, or a quick start and its Stop, can both be waiting when the app next runs. Native code lists the files by their own `at` (never a file timestamp), and the app applies them in that order.
- **Outcomes the user hears about** (`Services` `onOutcome`): a stop or Stop all changed elsewhere, waiting for another company, or expired (as before); a quick start or an Undo Stop that couldn't be applied (`timer_start_not_applied`, `timer_undo_not_applied`). Everything else is quiet.

## An Android Stop drains through the app's one engine, commands only

**A Stop from the notification or the wrist is sent at once (decision D3): a `shortService` runs the app's one engine (cached or live, never a second) and calls `drainCommands` on `invoice_ninja/home_widgets`; the reply says whether it reached the server.**

- **The Dart half is built**: `HomeWidgetCommands.drainCommandsOnly()` applies every queued command, then sends the active company's outbox (`SyncRepository.flushNow`) only if a command wrote something, and replies `{signedIn, synced, waiting, unsent}`. `waiting` counts commands still queued (another company's, a failure); `unsent` the outbox rows of the tasks it touched that didn't go (offline, a server error). `main.dart` sets the handler right after the session restore (`listenForDrain`), before any frame, since a launch for it may never draw one.
- **No UI and no unrelated sync**: nothing in the drain refreshes, opens a socket or syncs another table. The outbox's strict order means rows queued earlier for the same company go first.
- **Left for the Android step**: the service itself (`onTimeout` handled, "Syncing" until `synced`, "Syncs when online" after), adopting the engine, and keeping a background launch from running the app's own boot work (the `/refresh`, the realtime socket, the statics warm-up) — the week-0 spike decides how.
- **A stop for a company that isn't active can't go at once**: the outbox is bound to the active company's token (`docs/sync.md` § A page or mutation is bound to the company whose token fetched it). It stays queued and the notification says it syncs when the app opens.

## "Still on it?" is each timer's `stillOnItAt`, moved on by a Keep going

**A timer's `stillOnItAt` is its start (or its last Keep going) plus the Device Settings threshold, and the Live Activity uses it as its `staleDate`; Never leaves it out.**

- The threshold is Device Settings → Running timer → "Ask if a timer is still running after" 2 h / 4 h / 6 h / Never (`StillOnItAfter`, `DevicePrefKeys.timerStillOnItAfter`, six hours unset).
- **Keep going is a `keepGoing` command**, recorded per session (`keepGoingKey`: company, task, `runningSince`), the newest 20 kept. A Keep going for an earlier session of the same task is ignored. The native side moves its own stale date at once; the record keeps the next snapshot from putting the old one back.
- Stop now is a `stop`. "Stopped earlier? Pick the time" opens the app (a deep link), where each offered time carries its reason.

## The first start of the day is the native side's to tell, from `lastStartDay`

**A start is the first of the day when the device's local day differs from `lastStartDay` (decision D6: only that one expands the Island); the native side updates its own copy when it starts one.** A boolean would go stale at midnight, so the block carries the day.

## Every session end ends the timer outside the app

**Every session end writes the signed-out stub with `timer: {v: 1, enabled: false}` and `timer: true` on the write, so the activity ends and the notification goes** (`HomeWidgetPublisher.signOut`, after cancelling any pending write — `docs/home-screen-widgets.md` § Every session end leaves the widget snapshot signed out). Queued commands are kept for the same user, as there.

## Device Settings offers the Running timer card only once its platform has shipped

**`timerSurfaceShipped()` is false on both platforms until the step that builds that platform's native half flips it; until then the card, its search keys and the iPhone's Animate the Icon row are hidden** — a switch for nothing would be worse than none.

- **iPhone**: Live Activity on / off; Task names on the Lock Screen, Hide (default) / Show, with "While App Lock is on, names are always hidden"; Ask if a timer is still running after. Appearance gains Animate the Icon (the Mac's switch, `DevicePrefKeys.menuBarAnimations`, in the iPhone's words). Below iOS 17 the card should hide (the native step reports it).
- **Android**: Timer notification on / off; one line that names follow the system's sensitive-content setting and a swiped-away notification stays hidden until the timer changes; the same threshold. No Animate the Icon: a notification never moves.

## Push is held, and nothing here needs the server

**Decision D1 (push-to-update on hosted) is held as BACKEND.md H21; this contract needs no server change.** Changes made on another device reach the phone when the app next runs (a refresh writes the snapshot, the native side updates). To add push later: the server sends a time-log event per task; on iOS an ActivityKit update carries the same `timers[]` entry shape as its content state, on Android an FCM message triggers the same drain-and-rewrite. Keep the `timers[]` entry self-contained (it is) so a push can carry one.

## What the native steps must do

- Decode `timer` leniently (every field optional), check `timer.v`, and treat a missing block or `enabled: false` as "end everything".
- Re-render from the file on `write` with `timer: true`; never diff on their own.
- Write commands only from their own code (an App Intent / `LiveActivityIntent`, a non-exported receiver or service), with the snapshot's `userId`, and the timer's `runningSince` as shown.
- Stop at the tap: freeze the clock at `at` on the first update, show "Syncing" (Android: until `drainCommands` says `synced`) or "Syncs when online".
- Offer Stop only where `canStop`, Open task where `inForm`; skip `inForm` timers in a Stop all.
- Start in place only from a `quickStart` entry before its `validUntil`; else continue in the app.
- Flip `timerSurfaceShipped()` for the platform, and decode `test/fixtures/home_widgets/v1_timer.json` in their contract test.
