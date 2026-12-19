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

Code: `lib/domain/home_widgets/timer_surface.dart` (the block, `StillOnItAfter`, Keep going storage), `timer_surface_builder.dart` (`buildTimerSurface`, `quickStartUntil`), `widget_command.dart` (the command kinds), `lib/app/home_widgets/timer_surface_settings.dart` (the preferences, `timerSurfaceShipped`), `home_widget_commands.dart` (applying them, `drainCommandsOnly`), `lib/app/background_launch.dart` (a launch for the drain), `lib/ui/features/settings/widgets/running_timer_section.dart` (Device Settings). Android: `android/app/src/main/kotlin/com/invoiceninja/admin/AppEngine.kt` and `homewidgets/Timer*.kt` (`TimerNotificationModelTest`). Golden fixture: `test/fixtures/home_widgets/v1_timer.json`.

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
| `recent[]` | The active company's recently worked tasks that aren't running, newest work first, at most 5: `companyId`, `taskId`, `title`, `client`, `project`, `quickStart`, `validUntil` (ms, only when `quickStart`), and on iOS for Siri and the Control `siriUntil` (ms: the watch's rule, with no midnight cap). |
| `watch` | A watch app is installed (docs/watch-apps.md): the block is filled with `enabled` false too, and carries the wrist's `recent[].wristUntil`, `lastWorked`, `booking` and `answers`. |
| `siri` | iPhone, iOS 17 on (`timerIntentsSupported`): Siri, the App Shortcuts and the Task Timer Control read the block, so it is filled with `enabled` false too, and `recent[]` and `pins[]` carry `worked` (s), `estimate` (s), a `booking` a start would claim and `siriUntil` (ms), Siri's own quick-start validity: the watch's rule (D15, `wristQuickStartUntil`), past midnight, so the first start of the morning works from last night's snapshot (§ Siri and the Task Timer Control). |
| `pins[]` | The active company's pinned timers (docs/pinned-timers.md), none under App Lock. |

The words the native side draws come in the snapshot's `strings`, in the app's language: `timer_running`, `timer_running_count`, `timer_since`, `timer_since_yesterday`, `timer_task_of_estimate`, `timer_started`, `timer_stopped_at`, `timer_tap_to_undo`, `timer_syncs_when_online`, `timer_stopped_elsewhere`, `timer_still_on_it`, `timer_keep_going`, `timer_stop_now`, `timer_stopped_earlier`, `timer_open_task`, `timer_choose_task`, `timer_switch`, `timer_this_session`, `timer_task_estimate_label`, plus `task`, `today`, `stop`, `stop_all`, `resume`, `undo`, `syncing`, `widget_stopped_syncs`. Android's notification channel is named by the widgets' `widget_timer_name` ("Running timer", in the device's language). Text the OS shows before any snapshot exists (gallery names, the Control's title) stays in the native string catalogs.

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
- The names are needed even when hidden on the Lock Screen: the unlocked Island and the expanded notification show them. Siri says a task's name only with Show names (§ Siri and the Task Timer Control).

## A start from outside the app runs only as a quick start the app worked out in advance

**A start from the Control, the Action button, Siri or the widget's ▶ starts in place only for a `recent[]` task with `quickStart: true` and a tap before its `validUntil` (Siri and the Control: its `siriUntil`, else `validUntil`); anything else opens the app on the task, where the booking question and Undo live.**

- **`quickStartUntil`** is set only when starting now is `planTaskStart`'s `append` — no booking to claim or ask about, nothing in the way — on a task the user may edit that the server knows (not `tmp_`, not invoiced or deleted). It ends at the first moment the answer could change: one of its entries beginning or ending, local midnight (a booking's day decides whether it is claimed), or `kQuickStartMaxValidity` (12 h, down to the hour, so the block does not change as the clock moves).
- **Only the active company's tasks are quick**: a start is written through the active company's outbox, and one for another company would wait, unsent, for a company switch while the Lock Screen said it was running.
- **The Control reads Resume when `recent[0]` is quick, else Choose task.** A Choose task press opens the app from iOS 18.2 and does nothing on 18.0 and 18.1 (§ Siri and the Task Timer Control).
- **The app plans again when it applies it**, as of the tap (`TaskRepository.startTimer(startAt:)`, through `TaskActions.startInBackground(at:)`), against the task as it is then. Anything but a plain start writes nothing (`TaskStartResult.blocked`) and the user is told (`timer_start_not_applied`); the next snapshot names no such timer, so the native side ends it.

## Siri and the Task Timer Control queue commands from the snapshot alone, and name a task only with Show names

**Start My Timer, Start a Pinned Timer, Stop My Timer and the Task Timer Control (`ios/HomeWidgets/TimerIntents.swift`) decide from the `timer` block alone (`TimerIntentsCore.swift`, Foundation only, `TimerIntentsTests`) and write only a queued `quickStart`, `start` or `stopAll`; none holds a token or touches the network, and Siri names a task only when `lockScreenNames` is true.**

- **Where they run:** `TimerIntents.swift` and `TimerIntentsCore.swift` are compiled into the Runner and the widget extension (`tools/add_home_widgets_target.rb`); the extension gets only the Control's intent and value (the Siri intents are behind `#if !HOME_WIDGETS_EXTENSION`, set by `HomeWidgets.xcconfig`, since `ForegroundContinuableIntent` is unavailable to an extension). The intents are `LiveActivityIntent`s, so iOS runs them in the app's process: launched in the background with no scene, so no Flutter engine. There a start may begin the Live Activity. The starts and the Control are `.requiresAuthentication`: a locked phone asks to unlock first (the system's prompt). Stop My Timer is `.alwaysAllowed`, like the Live Activity's Stop, so a locked phone and an automation ("when I leave work") can stop the timer (Hillel's call): a stop only ends the clock, and its reply names a task only with the Live Activity on and Show names (`speaksNamesLocked`), since filled for Siri alone the Show names row is hidden. A locked phone does still say whether a timer ran and how many. The Timer widget's Stop and the Control's Running press keep asking for an unlock: they are a tap anyone can make on the Lock Screen or in StandBy without a word, where Siri's Stop is a spoken or automated request, as the Live Activity's button is the user's own card. The App Shortcuts are in `ios/Runner/AppShortcuts.swift` (7 of Apple's 10), each phrase in every `<lang>.lproj/AppShortcuts.strings` (`app_shortcuts_phrases_test`); the Mac has none.
- **The block is filled for them** (`siri`): on the iPhone from iOS 17 the publisher fills it whatever the Live Activity setting, as a watch does. Filled for them alone (the Live Activity off, no watch), it writes a task's, client's or project's name only with Show names, the one time Siri says it; the pins keep their names, which the Shortcuts app lists. With App Lock on it names nothing and lists no pins.
- **The Task Timer Control** (iOS 18, `TaskTimerControl` in Controls.swift) is a `ControlWidgetToggle`: **Running** while any own timer runs in any company, else **Resume** when `recent[0]` is a quick start before its `siriUntil` (else its `validUntil`), else **Choose task**. A press it can't do in place (Choose task, a booking, a task that can't start here, no snapshot yet) opens the app from iOS 18.2 with `.result(opensIntent: OpenInAppIntent(...))` (the same result type as `.result()`; `perform` is declared `some IntentResult & OpensIntent`, since iOS drops an `opensIntent` the declared type leaves out, "perform() returned types not declared"; `OpenInAppIntent` is `openAppWhenRun`, since an `OpenURLIntent` of our link launched the app suspended): the task's own record, or the Tasks list (`TimerIntentsCore.controlLink`); it never queues a start for that. On iOS 18.0 and 18.1 such a press does nothing and writes nothing. A press that no longer matches what is running does nothing. Its words come from the snapshot (`running`, `resume`, `timer_choose_task`); its glyph is an SF Symbol, play, and stop while running: Control Center on iOS 26.6 found no image for the ninja custom symbols still in `ios/HomeWidgets/Symbols.xcassets` (`ninja.doze`, `ninja.awake`; SpringBoard logs "No image named … found in asset catalog" for the extension, though its `Assets.car` holds both) and drew none, so the ninja waits on finding why. It never names a task. The Action button runs it when the user assigns it there (system UI, no app setting). The bridge reloads it on every write that says `timer: true`, with `updateAppShortcutParameters()` for the pins.
- **A start** is `TimerIntentsCore.resume` (`recent[0]`, and never while a timer already runs: "Your timer is already running") or `.pin`: a quick start before its `siriUntil` (else its `validUntil`) is queued as `quickStart` (with `pin`, and `source` `siri` or `control`) and shown at once. **The app keeps such a start as long as a stop** (`kWidgetCommandMaxAge`, `WidgetCommand.fromIntent`), never dropping it after `kQuickStartMaxValidity`: nothing applies it until the app next runs, and the iPhone showed it running from the tap; it starts at the tap; one past it says "Open Invoice Ninja to start …", and it, one with a `booking` or one that is not quick continue in the app (iOS 26 `continueInForeground`, before it `ForegroundContinuableIntent`), which queues the widgets' `start` only once the app is coming forward, so the app opens the task and asks its booking question; no recent task opens the Tasks list. The app plans every start again when it applies it.
- **A stop** is one `stopAll` (`source` too) of every own timer the block lists that `canStop` and isn't `inForm` (D8). Siri says what is left running (in a form, not the user's, or past the block's 3), "Your timer is open in Invoice Ninja" when each is open in its form, "That timer can't be stopped from Siri" when none is the user's to stop, "Open Invoice Ninja, then try again" when there is no snapshot filled for it (signed out, just after an update), and never "Stopped" when the command could not be written. A stop of a start that resumed a rounded entry still finds it: the app records where such a start really began (`HomeWidgetCommands._intentStarts`) and every stop goes through `_session`.
- **What is queued shows at once:** `WidgetFiles.pendingStarts` (Siri's and the Control's only, for exactly as long as the app keeps them; a watch's start is the watch's to show) and `pendingStops` (a `stopAll` counts for each timer it names; a start stopped before the app ran shows nothing) are laid over the block (`TimerIntentsCore.withPendingStarts`), so the Control flips and the Live Activity shows a start from Siri from its tap, before Dart has run; the start's row takes `worked` and `estimate` from the `recent` or pin entry. The next snapshot is the truth: a start the app refused leaves the block and the activity ends.
- **Siri's replies** are the snapshot's `siri_*` strings, translated in every app language (`_app_pending_<locale>.json`), English when there is no snapshot: "Resumed Homepage redesign" / "Started Morning standup" with Show names, else "Started your timer"; "Stopped Homepage redesign at 11:06 AM", "Stopped 2 timers at 11:06 AM"; "No timer is running"; a booking or a task that can't start says why it continues in the app. A pin's description never leaves the app.
- **On a device only** (`~/.claude/plans/tasks-expenses/r3-device-spikes.md` check 2): that a start from Siri or the Action button with the app closed shows the Live Activity, and whether the Control's Choose task flashes Running before the app opens.

## Every timer command is a queued file, applied through the outbox at the tap's time

**Every write the native side makes is a command file only the app's own code can create (`docs/home-screen-widgets.md` § The only write is a queued command), applied by `HomeWidgetCommands` through the outbox, oldest `at` first, each id once.**

Common fields: `v: 1`, `id` (unique per tap; the file is named after it), `kind`, `userId` (the snapshot's), `at` (epoch ms of the tap). The checks in that doc hold for every kind: this user's, for a company the session lists, no older than `kWidgetCommandMaxAge` (7 days), applied only while the session it was read under is still current.

| `kind` | Fields | Applied |
|---|---|---|
| `stop` | `companyId`, `taskId`, `runningSince` | Stops at `at`, only if the running entry still starts at `runningSince`. Waits for its company. |
| `stopAll` | `timers: [{companyId, taskId, runningSince}]` | The Control pressed while timers run (D8): each one as a `stop`, at the same `at`, except the task open in its edit form (`inForm`). Timers of another company keep the file until it is active. |
| `quickStart` | `companyId`, `taskId`, `pin` (a pinned timer's id, optional), `source` (`siri` / `control`, optional) | Starts at `at` if still a plain start (above), with the pin's description and Billable. Waits for its company. Not dropped after 10 minutes like the widgets' `start`: its clock has run since the tap. Dropped after `kQuickStartMaxValidity`, or for Siri's and the Control's after `kWidgetCommandMaxAge`, as a stop. |
| `undoStop` | `companyId`, `taskId`, `runningSince`, `stoppedAt` | Reopens that session (`TaskRepository.reopenStoppedTimer`) if it is still the task's last entry and nothing runs; refused more than `kTimerUndoWindow` (15 min) after `stoppedAt`. Waits for its company. |
| `keepGoing` | `companyId`, `taskId`, `runningSince` | Records the Keep going (`DevicePrefKeys.timerKeepGoing`); writes nothing to the server, so it never waits. |
| `start` | `companyId`, `taskId` | The widgets' open-the-app start, unchanged. |

A watch adds `switch`, `cancelStart` and `batch`, `stopAt` on a stop, `answer` / `bookedStart` on a quick start, and `source: "watch"`: docs/watch-apps.md § Every watch command is a queued command, stamped at the tap.

- **Order matters**: a Stop and its Undo, or a quick start and its Stop, can both be waiting when the app next runs. Native code lists the files by their own `at` (never a file timestamp), and the app applies them in that order.
- **Outcomes the user hears about** (`Services` `onOutcome`): a stop or Stop all changed elsewhere, waiting for another company, or expired (as before); a quick start or an Undo Stop that couldn't be applied (`timer_start_not_applied`, `timer_undo_not_applied`). Everything else is quiet.

## An Android Stop drains through the app's one engine, commands only

**A Stop from the notification or the wrist is sent at once (decision D3): `TimerDrainService`, a `shortService`, borrows the app's one engine (`AppEngine` — the live app's, or one started for it, never a second) and calls `drainCommands` on `invoice_ninja/home_widgets` until the reply says `synced`.**

- **Dart**: `HomeWidgetCommands.drainCommandsOnly()` applies every queued command, then sends the active company's outbox (`SyncRepository.flushNow`) only if a command wrote something, and replies `{signedIn, synced, waiting, unsent}`. `waiting` counts commands still queued (another company's, a failure); `unsent` the outbox rows of the tasks it touched that didn't go (offline, a server error). `main.dart` sets the handler right after the session restore (`listenForDrain`), before any frame, since a launch for it never draws one.
- **One engine** (`android/.../AppEngine.kt`): `MainActivity.provideFlutterEngine` adopts it, so an app opened while a drain runs shows the engine the drain started, and a drain while the app runs uses the app's. It lives while an activity holds it or a drain runs; the last one out destroys it, as the activity used to destroy its own, except across a configuration change. The `invoice_ninja/home_widgets` channel is the engine's, not the activity's (a drain has none). An activity that adopts a running engine pings `linksAvailable` / `sharesAvailable`, since Dart pulled before it existed.
- **A launch for the drain does nothing else** (`kTimerDrainLaunchArg`, `--timer-drain`, the Dart entrypoint's argument): `ForegroundGate` (`lib/app/background_launch.dart`) holds back the restore's full `/refresh`, the realtime socket, each company activation's work (`activationAfter`: the refresh pump, prefetches, the full download, tags, …; only `sync.resume()` runs), the widgets' publisher and fetches, the statics warm-up and the app's UI (`runApp` gets an empty box). All of it runs at the first `resumed` — the activity attached — and then `runApp` gets the app.
- **No UI and no unrelated sync**: nothing in the drain refreshes, opens a socket or syncs another table. The outbox's strict order means rows queued earlier for the same company go first.
- **The service**: it shows the stopped card as its foreground notification ("Syncing…"), asks again every 500 ms while Dart boots (the call waits in the channel buffer, or is answered null before `listenForDrain`), up to 40 s; when not synced it asks again after 10, 25 and 45 s, inside 160 s; `onTimeout` (Android 14 and 15 forms) ends it the same way. It counts `synced` when `unsent` is 0 and `waiting` is no more than the queued commands for other companies. Then the card says "Syncs when online" or nothing, and the outbox sends it later. Below Android 14 it is a plain foreground service with the same budget.
- **A stop for a company that isn't active can't go at once**: the outbox is bound to the active company's token (`docs/sync.md` § A page or mutation is bound to the company whose token fetched it). It stays queued, no service starts, and the card says it syncs when the app opens (`widget_stopped_syncs`). So does a Stop whose service Android refused to start (the live app, if any, is pinged instead).

## Android's timer notification renders only from the files, and is a Live Update only where Android promotes it

**`TimerNotifications.update` redraws both notifications — the running timer(s) and the stopped card — from the snapshot, the queued commands and the notification's own state (`timer_notification.json`), on every `write` with `timer: true`, every tap, its own re-render alarm and a clock change; `TimerNotificationModel` decides the words and buttons and is tested on the JVM.**

- **Styles**: Android 17 `MetricStyle` with three stopwatches — This session (chronometer format), Task · 3h est., Today (adaptive format, a paused value when several timers or a stop of ours make it unable to tick) — built by reflection, since the app compiles against API 36, and falling back to 16's on any missing piece. Android 16 `ProgressStyle`: the task's worked minutes against its estimate, the ninja as the tracker, "Task 2h 31m of 3h est. · Today 5h 42m" as the text. Older: the same text with a plain bar. Several timers: `BigTextStyle`, a line each. All four are allowed for promotion; promotion is requested with the `android.requestPromotedOngoing` extra and `POST_PROMOTED_NOTIFICATIONS`.
- **The chip and the header tick this session** (`setWhen` + `setUsesChronometer`), so nothing re-posts to keep it current; the words (Task, Today) are re-posted every ten minutes, at "Still on it?" and at midnight by an inexact alarm.
- **Brand blue, fixed** (`#2F7DC3`, never the user's accent), amber for "Still on it?", green for the stopped card; a promoted notification may not be colourised, so it tints the icon only. The small icon is the ninja (`ic_stat_ninja`, drawn by `tools/android_status_icon/` from the tray's geometry): the envelope's paper with the eyes and folds cut out.
- **Names follow the system (D2)**: `VISIBILITY_PRIVATE` with a public version that says "Timer running · Since 9:42 AM"; under App Lock the block has no names at all.
- **Buttons**: one timer — Stop and Switch… (the task list), Open task instead of Stop for a task in its form, no Stop without `canStop`; "Still on it?" (one timer past `stillOnItAt`, or the last Keep going plus the setting) — Stop now and Keep going, the tap opening the task to pick an earlier time; two timers — a Stop each, named, and Stop all; more — Stop all and Switch…. Three at most, Android's limit. A bridged Wear OS notification fires the same intents.
- **Every button is `TimerActionReceiver`, not exported**, as the widget's Stop: it queues the command, redraws, and only then starts the service.
- **Swiped away (Android 14+)**: the delete intent records the running set's signature, and the notification stays hidden until that set changes (a start, a stop, "Still on it?"); it is never re-posted on a timer. Device Settings says so.
- **Signed out, disabled or a block too new**: both notifications go, and so does the state (the queued commands stay for the same user).

## A rejected notification style falls back

`MetricStyle` is reflection against an API the app doesn't compile with, so Android may refuse it while the notification is built or posted (an `IllegalArgumentException` from `notify`). Then the running notification would be missing altogether: `update()` catches the throw and nothing is posted. `TimerNotifications.postRunning` tries the tiers `TimerNotificationStyle.tiersFor(SDK_INT)` gives, richest first (17: MetricStyle, ProgressStyle, plain; 16: ProgressStyle, plain; older: plain), and posts the first one accepted, logging each refusal. Plain is the pre-16 shape: the text with a classic progress bar (several timers and "Still on it?" are `BigTextStyle` in every tier). A `SecurityException` (notifications refused) is not retried. `TimerNotificationStyleTest` pins the order and the fallback.

## A Stop tapped in the notification hides its session until the app writes a snapshot after it

**A Stop writes a `stop` command per timer (a Stop all is a batch at one `at`) and a stop record with the timer as shown; the session stays hidden while its command is queued or the snapshot predates the tap, because a drain on a background launch writes no snapshot.**

- **The stopped card** is the latest batch: "Stopped at 11:06 AM", the session's length, and "Syncing…" (while the service runs), "Syncs when online" or nothing; for another company "Stopped 11:06 AM · syncs when you open Invoice Ninja". It offers Undo for 15 minutes (`kTimerUndoWindow`) and times out with it.
- **Undo writes an `undoStop` per record** and shows the timer running again, as it was shown, until a snapshot written after the Undo says otherwise.
- **Keep going writes a `keepGoing`** and moves "Still on it?" on at once; the app records it when it next runs.
- **Records go** once past the Undo window and settled by a later snapshot, or after a day.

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

**`timerSurfaceShipped()` is false on a platform until the step that builds its native half flips it; until then the card, its search keys and the iPhone's Animate the Icon row are hidden** — a switch for nothing would be worse than none.

- **Shipped: the iPhone on iOS 17 and later** (`liveActivitiesSupported`, from `Platform.operatingSystemVersion`; an unreadable string counts as yes), **and Android** (the timer notification, a Live Update where Android promotes it, with its Stop that syncs at once; 5.1.44, `453896cb2`). Every other platform is false.

- **iPhone**: Live Activity on / off; Task names on the Lock Screen, Hide (default) / Show, with "While App Lock is on, names are always hidden"; Ask if a timer is still running after. Appearance gains Animate the Icon (the Mac's switch, `DevicePrefKeys.menuBarAnimations`, in the iPhone's words). Below iOS 17 the card hides.
- **Android**: Timer notification on / off (switching it on raises the system's notification prompt on Android 13+); one line that names follow the system's sensitive-content setting and a swiped-away notification stays hidden until the timer changes; the same threshold. Above that line, read from `invoice_ninja/timer_notification` (`TimerNotificationBridge`) whenever the app comes to the front: notifications not allowed (Allow, or the system's page once refused for good), not a Live Update on Android 16+ (Open settings, the promotion switch), or swiped away. No Animate the Icon: a notification never moves.

## The first timer on Android asks for notifications once, after saying what will show

**The first timer started in the app (`TaskActions._beginTimer`) on an Android phone that hasn't allowed notifications shows "Keep your timer in sight", and Continue raises the system's prompt; asked once per device (`DevicePrefKeys.timerNotificationOffered`), Not now leaves it to Device Settings** (board 09). Allowed already, it is marked offered and never shown.

## Push is held, and nothing here needs the server

**Decision D1 (push-to-update on hosted) is held as BACKEND.md H21; this contract needs no server change.** Changes made on another device reach the phone when the app next runs (a refresh writes the snapshot, the native side updates). To add push later: the server sends a time-log event per task; on iOS an ActivityKit update carries the same `timers[]` entry shape as its content state, on Android an FCM message triggers the same drain-and-rewrite. Keep the `timers[]` entry self-contained (it is) so a push can carry one.

## What the native steps must do

- Decode `timer` leniently (every field optional), check `timer.v`, and treat a missing block or `enabled: false` as "end everything".
- Re-render from the file on `write` with `timer: true`; never diff on their own.
- Write commands only from their own code (an App Intent / `LiveActivityIntent`, a non-exported receiver or service), with the snapshot's `userId`, and the timer's `runningSince` as shown.
- Stop at the tap: freeze the clock at `at` on the first update, show "Syncing" (Android: until `drainCommands` says `synced`) or "Syncs when online".
- Offer Stop only where `canStop`, Open task where `inForm`; skip `inForm` timers in a Stop all.
- Start in place only from a `quickStart` entry before its `validUntil` (Siri and the Control: `siriUntil`, else `validUntil`); else continue in the app.
- Flip `timerSurfaceShipped()` for the platform, and decode `test/fixtures/home_widgets/v1_timer.json` in their contract test.

## The iPhone's Live Activity is one activity for all of the user's timers, run by the app's process from the snapshot

**`TimerActivityController` (`ios/HomeWidgets/TimerActivity.swift`, compiled into the Runner and the widget extension) starts, updates and ends one `Activity<TimerActivityAttributes>` from the snapshot file, after every write that says `timer: true` and whenever the app comes to the front; its content state (`TimerActivityState`, `TimerSurface.swift`) is built from the `timer` block alone.**

```
Dart write(timer: true) ─► HomeWidgetsBridge.timerChanged ─► TimerActivityController.reconcile()
app becomes active ──────► TimerActivityHost (AppDelegate) ─┘      │ reads snapshot.json
                                                                    ▼
                         Activity.request / update(staleDate: first stillOnItAt) / end
Lock Screen · Island · StandBy · Smart Stack ◄── TimerActivityWidget.swift (extension) draws the state
Stop / Keep going / Undo ─► LiveActivityIntent.perform() in the APP's process ─► commands/<uuid>.json
                                                         └─► Darwin notification ─► Dart applies now (if running)
```

- **Started only in front.** ActivityKit refuses `Activity.request` from a backgrounded app (but not from a `LiveActivityIntent`), so a timer started on another device appears when the app next comes to the front — the reconcile on `didBecomeActive` — and a failed request is simply retried then. Push is decision D1 (held).
- **Ended by**: a missing block, `enabled: false`, signed out, a newer `timer.v`, Live Activities off; another user's activity on any sign-in (`attributes.userId`). The signed-out stub every session end writes carries `timer: true`, so the activity goes with the session.
- **A timer that vanishes from a snapshot**: written with the app in front, the user stopped it here — the activity just ends. Written in the background (a refresh), it was stopped elsewhere: the card cuts to the stamped back, "Stopped on another device", and stays 15 min.
- **The content is self-contained**: the names, Task's and Today's bases, the estimate, `stillOnItAt`, and the words in the app's language (the snapshot's `strings`, English fallback in `TimerActivityState.englishLabels`). The contract test checks it encodes under ActivityKit's 4 KB.
- **The extension stays at iOS 17, the Runner at 15**: every ActivityKit use is `@available(iOS 17.0, *)`; `NSSupportsLiveActivities` is in the Runner's Info.plist. No entitlement is needed until push.

## Live Activity buttons are LiveActivityIntents that run in the app's process, write the command at the tap, and return after the first update

**Stop, Keep going and Undo (`TimerActivity*Intent`) are in both targets, so iOS runs `perform()` in the app's process — launching it in the background if it was killed, with no scene and so no Flutter engine; perform() writes the command file with `at` = now, updates the activity once, posts the commands-queued Darwin notification, and finishes the rest detached under a background task (`TimerActivityHost`).**

- **Why detached** (spike 1k): updates sent inside `perform()` drew normally at normal load, but under heavy load none drew until it returned; returning after the meaning update and finishing detached drew every beat in every run.
- **Why the app's process**: a `LiveActivityIntent` must update the activity, and only the app (or an intent the app owns) can. It never needs Dart: the command is applied through the outbox when Dart next runs — at once if the app is alive, since `HomeWidgetsBridge` forwards the Darwin notification as `commandsQueued`.
- **Stop**: freezes that row's clock, shows the summary with "Syncing…" (or "Syncs when online" when `NWPathMonitor` sees no network within 0.3 s) and the ninja's wink, then its stamped back 1.2 s later (1.25 s after a breath out) (§ A move plays inside one update), holds the stamp **2.6 s** from when it is sent, then ends on the summary, kept on the Lock Screen 15 min (`dismissalPolicy: .after(stop + 15 min)`, the Undo window). With other timers running it removes the row instead. Spike 4: with a 0.8 s hold the Island collapsed ~0.2 s after the stamp drew; hold ≥ 1.5–2 s after it is drawn (~0.6 s after it is sent).
- **The frozen clock shows the second the screen will show when the update lands** (`TimerActivityState.frozen`: tap + 0.6 s, rounded up). Frozen at the tap it stepped back one second in every spike run (4b). The command keeps the true tap time.
- **"Syncing…" lasts until the app has taken the Stop** — its command file is gone, which the next reconcile sees (`mergingSync`). A row stopped here is carried over a newer snapshot (`merging(stoppedFrom:)`) rather than vanishing mid-beat.
- **Keep going** writes `keepGoing`, moves that row's `stillOnItAt` on by the threshold, and replaces the activity with a fresh one (new first, then the old ended `.immediate`) — which also restarts iOS's 8-hour limit.
- **Undo Stop** (on the summary, within 15 min of the stop; the button reads "Undo Stop", `timer_undo_stop`, never Resume) writes `undoStop` and brings the session back running in a fresh activity. Whether a button on an **ended** activity's Lock Screen card runs its intent is a device test; the card's tap opens the task either way (Resume lives there).
- **Open task** replaces Stop for a timer open in its form (`inForm`) or one the user can't stop (`canStop` false); **Switch…** and "Stopped earlier? Pick the time ›" are links into the app.

## "Still on it?" is the activity's staleDate, drawn as a cut with no code running

**The activity's `staleDate` is its earliest running row's `stillOnItAt`; past it the system re-renders with `context.isStale` and the views draw the wary amber ninja with "?", "Still on it?", the session in amber, Stop now / Keep going and "Stopped earlier? Pick the time ›".** A state updated after that moment draws the question too (`askingRow` against `asOf`), which is why an activity requested after the moment (the app coming to the front hours in) is requested with no `staleDate`: in the Simulator a request carrying one already past put nothing on screen.

- **The 8-hour limit**: iOS ends an activity 8 hours after it starts. Keep going starts a fresh one. Where the user already lets the app notify (authorized or provisional — the app never asks for this), a local notification at the 8-hour mark says "Still on it?" with "Since 9:42 AM"; a tap opens the app, whose return starts a fresh activity. With a watch app installed (`timer.watch`) it isn't scheduled: the watch asks (one owner per notification, docs/watch-apps.md).

## Names on the Lock Screen follow Show names, in the Island they follow App Lock only

**The Lock Screen card, StandBy and the `.small` view (watch Smart Stack, CarPlay) name a task only with `lockScreenNames`; else "Timer running · Since 9:42 AM". The expanded Island names it unless App Lock is on; the compact and minimal Island never name anything.**

- With Show names on, the names carry `.privacySensitive()`, so a system that redacts on a locked phone does. Whether redaction works under default settings is a device test; Hide is therefore a plain "no names", never "hidden until unlocked".
- Several timers with names hidden: each row reads its company's name (only when the timers are in more than one company) and "Since …", the one way to tell them apart.
- "Since yesterday 11:40 PM" for a session that began before today (`TimerActivityText.since`).

## The session is the only clock that ticks seconds; Task and Today tick by the minute on iOS 18

**The big clock is `Text(timerInterval: since...)`, in the fixed brand blue (`WidgetColor.brand`, never the user's accent); Task and Today are `Text(.durationOffset(to:), format: .units(allowed: [.hours, .minutes], width: .narrow, fractionalPart: .hide(rounded: .down)))`, which ticks in the same frame as the seconds clock with no updates (spike 5).**

- **A ticking `Text` is laid out as wide as anything it could ever show**, so left to itself it pushes the rest of its line, or the whole Lock Screen card, off screen (in the Simulator the card drew empty and the Island cut the task's first letter off). The session clock's range therefore ends at `since + 99:59:59` (`TimerClock.longest`), never `Date.distantFuture`, and a minute value is sized by a hidden copy of the widest value its hour can reach ("2h 59m") with the ticking text drawn over it (`TimerFace.ticking`). Never `.fixedSize()` one.
- **`.hide(rounded: .down)` matters**: without it the units style rounds to the nearest minute (2h 32m at 2:31:33). `SystemFormatStyle.Timer` with `maxPrecision: .seconds(60)` also ticks but only in words ("2 hours, 31 minutes").
- **iOS 17 has no minute ticking**: the Task line shows only the estimate's bar (`ProgressView(timerInterval:)`, which moves by itself) and Today appears only on the stopped summary, frozen.
- **Today with several timers** is as of the last update (`todayValue`); with one it is a countup from `todayStart`. Both hide once the local day is not `day`.

## Every Live Activity view takes the still path, or the system animates it anyway

**Every view carries `.ninjaStill(value)` — `.transition(.identity)`, `.contentTransition(.identity)` and `.animation(nil, value:)` — so a state change is a clean cut; a view without them animates with the system's ~0.35 s default and its text blurs (spike 2).** `Transaction` is unavailable in Live Activities. The ninja's moving parts take `.ninjaMove(moving, animation, value:)` instead, which is the same path whenever `moving` is false; `test/lint/ninja_motion_still_path_test.dart` fails on any other `.animation`, `.transition`, `withAnimation` or `.symbolEffect` in the two view files.

- **The ninja** (`NinjaView.swift`) is the Mac's traced logo built from built-in transforms only — the flap a positive `scaleEffect(y:)` at its hinge, the eyes capsules, the stamped back a second face behind a `rotation3DEffect` — because a custom `Shape`'s interpolation isn't promised in a Live Activity, and a scale through zero cuts (spike 1e), so the flap only ever scales between flat and shut. One scale (`u`, points per logo unit) for every part, so it is the logo's own proportions at every size. **Nothing is stroked**: the traced pieces are the logo's paper exactly, so the dark lines are the black (`Color.black`) between them at the logo's own ~19-unit weight; a stroke on every piece drew them twice as heavy. The brow is the Mac trace's `brow` over its `underBrow` line, each scaled at the hinge so the line keeps its 19.1 units in every pose; the eyes are fitted to the app icon (r 32.4 at 244.0 / 418.8, y 288); the eyes' mask is the face grown half a line, and the under-brow line's ends reach 6 units into the lines beside them, so no two layers share an edge (each such edge left a pale hairline). On a light ground (the light Lock Screen card, StandBy's light mode) the envelope sits on the logo's black, one line's weight all round, so its edge doesn't vanish into the card. The measurements are `~/.claude/plans/timer-everywhere-design/logo-match/COMPARISON.md`. One picture per state (`TimerFace.picture`): running = the logo's brow, Still on it? = wary in amber with "?", stopped = the green stamped back. A bare envelope is only ever a move's first frame.

## A move plays inside one update; the resting pose comes from the timer's state, never the last beat

**Each move is ONE content-state update from one whole pose to the next, every part on its own spring and delay, and the only excursion is a spring's own bounce past where the part is going; so what the view draws once the springs have played is the pose the timer's state gives (running brow, stopped stamp, Still on it?'s wary look), and a dropped, merged or late update can't leave it tilted. A move that needs two poses (a stop's wink, then its stamped back; the first-of-day alert, then the move) sends at most two updates ≥ 1.2 s apart (`NinjaMove.gap`), each a whole, upright pose on its own.**

- **The device finding** (the owner's iPhone 16 Pro, the spike app, 2026-12-11): a single content-state update animated smoothly (the compact wake as the Island first showed, "Turn and back"); a run of updates ~450 ms apart ("Lab", "Stop sequence") dropped or merged its middle ones and **left the icon stuck at an angle**: the update that should have brought it back level was dropped or drew no change. The app's moves as of 2a1184324 were runs of whole-pose updates ~1 s apart and looked choppy on the phone.
- **Layers that add up to nothing draw nothing.** A Live Activity draws the transforms on one view as one transform on one spring. In the Simulator (iPhone 17 Pro, iOS 26.4; the spike's lab, `~/.claude/plans/timer-everywhere-design/one-update/`), two offsets or two rotations on one view, out on one delayed spring and home on another, never moved, and neither did they with a scale, an offset, a frame, a padding or a `ZStack` between them, nor as a `phaseAnimator`. That is why 2a1184324's crack neck (three delayed turns summing to zero) never showed.
- **A `geometryGroup()` between them makes such a pair move, and costs everything inside it.** With one, the pair went out and came home on time for offsets, turns and stretches. But every animation inside the group was cut: the wake's flap and eyes jumped to the running pose in one frame while the stage hopped. Two pairs in one chain (four groups) drew ghosts. So there are no pairs and no geometry groups: excursions are bounces.
- **A part keeps its own timing only on a view of its own, or as layout.** The stage (height, lean), the brow and its line, each eye's lids, the eyes' place (`.position`, layout) and the sun's place and fade each have their own spring and delay (`NinjaBase`, per move). Three effects stacked on one eye, each with its own delay, moved as one.
- **Nothing leans.** A ninja requested leaning 8° and turning upright in its move drew the whole move as a cut in the Simulator, flap and eyes too, in three runs out of three (a lone turning bar in the lab animated), so no pose leans, the old wink's 6° included, until a device shows otherwise.
- **An opening pose is set where the move's springs want to start**: asleep crouched with the eyes half shut down in the pocket; nodded off (`nod`), sunk deeper with the eyes nearly shut, so crack neck's bouncy stretch cracks past its height and back; Keep going's crouch with the brow half down. A stop's first update holds a whole upright pose (`wink`: an eye shut, a look at the time, the brow up; `exhale`: eyes shut, the brow up, sunk a little) and the stamped back turns from it; `end()` is always the stamped back.
- **What fires it**: `state.move` (whose springs the parts take) and `state.cue`, which the controller changes with every move's update; every other update is a cut, and a reconcile keeps both. A start ends with a **settle** `settleAfter` (≥ 1.2 s, and 0.8 s after the move has played out) after its move: an update that plays nothing and changes nothing drawn but has the system draw the resting pose again. The passing frames an older build held (`pop`, `crack`, `sunUp`, `salute`) still decode and are drawn as the state's picture.
- **Within 1 s**: every part arrives within 1 s of its update. In the Simulator a crack neck whose eyes opened at 1.0 s (ending 1.3 s) drew as a cut, every part at once, and so did 2a1184324's (its crack ended at 1.06 s); delays also ran long there (a 0.35 s delay started ~0.9 s in). `tools/widget_snapshot_contract.swift` checks each move: one update, the settle after it, updates ≥ 1.2 s apart, its length ≤ 1 s, and the stamped back after it.
- **The per-move updates** (after the request, or the tap): wake, the move at 0.7 s (it plays 0.6 s), the settle 1.4 s later; neck, the move at 0.7 s (0.95 s), the settle 1.75 s later; the first start of the day, the alert at 0.45 s (the pose unchanged), the move 1.2 s later, the settle after it (sunrise plays 1.0 s, its settle 1.8 s later); Keep going's salute 3.2 s after its fresh activity, the settle 1.25 s later; a stop's wink at the tap, the stamped back 1.2 s later (1.25 s after a breath out), `end()` 2.6 s after that. Motion off: one update to the end pose, a cut.
- **Checking a drop**: in the Simulator `timerActivity.sim.drop` leaves every move's own update out (a stop's wink goes into its stamped back, as a merge would): a start cuts from its opening pose to the running one at the settle, and a stop goes from the wink pose, cut in, to the stamped back. The recordings and contact sheets are in `~/.claude/plans/timer-everywhere-design/one-update/`.


## The ninja moves only on an event: one update per move, picked by the Mac's cast, and a cut with Animate the Icon off or Reduce Motion

**A move is one content-state update carrying the move (`state.move`), a new `state.cue` and `moving: true` (§ A move plays inside one update); the system animates it with the springs and delays `NinjaView` gives each part. Nothing loops, and the clocks are the system's.** The design is `~/.claude/plans/timer-everywhere-design/MOTION.md` (rules and the v1 cast), `animator-final/FINAL-ANIMATION-REVIEW.md` and `spike/SPIKE-RESULTS.md`; the code is `ios/HomeWidgets/NinjaCast.swift` (poses, moves, their springs, the cast), `NinjaView.swift` (the drawing) and `TimerActivityController` (sending them).

```
start (wake ★)              request asleep ─0.7s─► the wake (one update, 0.6 s) ─1.4s─► settle
start (neck ★)              request nodded off ─0.7s─► the crack (one update, 0.95 s) ─1.75s─► settle
first start of the day      request asleep ─0.45s─► alert (pose unchanged) ─1.2s─► the move ─► settle
  (sunrise, 5–12 h, 50 %)   request dawn ─0.45s─► alert ─1.2s─► sunrise (1.0 s) ─1.8s─► settle
stop (wink ★)               wink pose + clock frozen ─1.2s─► stamped ─2.6s─► end (summary, 15 min)
  (≥ 4 h: exhale, 75 %; Stop now from "Still on it?": always exhale; stamped 1.25 s after)
Keep going                  fresh activity crouched ─3.2s─► salute ─1.25s─► settle
"Still on it?"              a cut to wary at staleDate: no code runs
```

- **The cast is the Mac's** (`NinjaMenuBarCast`): the same odds (`favourite` 180, `common` 60, …), specials with their chance in a hundred, "once is charming" for a special (none of the last three), "not one of the last few" for the usual ones, anything goes on 5 December. The phone's v1 is wake and neck for a start, sunrise for the first start of the day between 5 and 12 (the Mac's moonlight takes the small hours), wink for a stop and exhale after 4 h. The history (`timerActivity.cast.played`) is in the app's defaults. In the Simulator only, `timerActivity.sim.start` / `.sim.stop` force a move and `.sim.first` makes every start the day's first, to record them.
- **One switch stills everything, and so does Reduce Motion, checked twice**: the controller sends no move unless the snapshot's `animate` (Animate the Icon) is on and `UIAccessibility.isReduceMotionEnabled` is off (it folds both into `state.animate`, read again at a button's tap); the view then animates only when `moving` and not `accessibilityReduceMotion` or `isLuminanceReduced`. Off, a start is one update to the end pose and a stop one cut to the stamped back.
- **The first start of the day** is the device's day differing from the last start the controller knows of (`timerActivity.lastStartDay`: its own starts, and any later `lastStartDay` a snapshot carries while no start is being made). Only it carries an `AlertConfiguration` ("Timer started", "Since 9:42 AM", the near-silent `ios/Runner/timer_silence.caf`), and it still comes with motion off, on the end pose (MOTION.md rule 2's exception).
- **A start made in the app waits for the app to leave the front** (`leftFront`, on `didEnterBackground`): the activity is hidden while the app is in front, so a move sent then is never seen. It is requested on its first pose and plays as the Island appears, its move 1 s later than the script says (`islandAppears`: in the Simulator the Island's first frame came 0.6–1.4 s after the app left, and a wake sent sooner had finished before it showed); one that waited over 10 minutes cuts to the running picture instead. A start from a `LiveActivityIntent` (Keep going) plays at once, its salute 2.5 s later than the script (`freshAppears`): in the Simulator the Island emptied for ~3 s while the fresh activity replaced the old one (device test 8 decides it).
- **A newer move takes the activity's turn** (`moves`): a Stop during a start's wake ends the wake where it is. While a move plays, a reconcile (the app writing the snapshot after taking the Stop) keeps the pose the move holds, its `moving`, and always its move and cue, so it never sets a move off.
- **Nothing awaits between reading `Activity.activities` and requesting a new one in `reconcile`.** The controller is an actor, reentrant at every `await`; with one there, the app coming to the front and Dart writing the snapshot each found no activity and each requested one, and the move played on the one the Island wasn't showing.
- **Only one-timer cards move.** Several timers, the minimal Island, the watch's Smart Stack and CarPlay draw the state's picture (`face.picture`) and never move. The Lock Screen card draws one ninja over a slot each card leaves (`NinjaSlot`), so the wink and the turn play across the change from the running card to the summary instead of cutting; the cards themselves carry `.transition(.identity)`, so the words cut (left alone, the system cross-faded one card into the next for ~0.5 s).
- **The ContentState's `beat`, `moving`, `move` and `cue` are optional**, so an activity started by an older build still decodes (the contract test checks it).

## What needs an iPhone, not the Simulator

The Simulator has no Always-On, StandBy, Face ID redaction, watch, CarPlay, Action button or real latency. On a device: that each move plays smoothly in its one update and ends level, and that a stop's two updates 1.2 s apart both draw; when the first-of-day alert expands the Island (in the loaded Simulator it came ~2–3 s after it was sent, so the move would have played compact had it gone sooner, against the spike's 0.55–0.65 s) and whether `timer_silence.caf` is silent and still buzzes the watch; whether the system redraws "Still on it?" at `staleDate` (the Simulator never did in 35 s; a state updated after it draws the question); the light Lock Screen card and its black keyline round the envelope (the Simulator's Lock Screen drew the card dark in light appearance too); `privacySensitive` redaction; whether an ended activity's Undo runs; Always-On (`isLuminanceReduced` hides the buttons and the bar, greys the clock); StandBy (the Lock Screen card at 2×); the Smart Stack's `.small` view; tap → first update, warm and cold; Keep going's fresh activity (does the Island hold?); the 8-hour reminder.
