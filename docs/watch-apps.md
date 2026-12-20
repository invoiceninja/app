# The watch apps' contract with the phone

Companion to CLAUDE.md § Architecture — at a glance. What the Apple Watch app and the Wear OS app are built against: the projection the phone sends them, the commands they send back, how each is checked and applied, how a refusal comes back, and the native relays that carry both. The approved design (v4, D1–D19, Hillel's answers) is `~/.claude/plans/watch-app-design/DESIGN.md`; this doc is the frozen phone side of its build step 1. The timer outside the app it extends is `docs/timer-everywhere.md`; the queued commands it reuses are `docs/home-screen-widgets.md` § The only write is a queued command.

```
Dart (the only place any task rule runs)                 native relay (no Dart)                     watch
 buildTimerSurface(watch: true)  ─► timer block
 buildWatchState(snapshot, results) ─► bridge.write(watch:) ─► watch.json ─► iOS: WatchRelay  ── applicationContext "watchState" ─► last state
                                                                          └► Android: WatchRelay ─► store_services WearRelay ── DataItem /timer/state ─► last state
 HomeWidgetCommands (outbox)  ◄── commands/<id>.json ◄── WatchRelayCore / WatchRelayCheck (envelope) ◄── message / user info / DataItem "command"
   checkWatchStart (offers)                               reply {v, id, status, reason} ──────────────► the tap's verdict
   results ─► timer_watch_results ─► the next projection's "results" ─────────────────────────────────► where the time is
 drainCommandsOnly (Android, WatchDrainJob) ─► {.., results} ─► DataItem /timer/drain ────────────────► at once
```

Code: `lib/domain/home_widgets/watch_state.dart` (the projection, results, offers, `checkWatchStart`), `timer_surface.dart` / `timer_surface_builder.dart` (`watch`, `wristUntil`, `answers`, `lastWorked`), `widget_command.dart` (the command kinds), `lib/app/home_widgets/home_widget_commands.dart` (applying them), `home_widget_publisher.dart` (`WatchStateSources`, `watchLook`), `lib/domain/tasks/task_schedule.dart` (`TaskClaimFrom`, `bookedStartChoice`). iOS: `ios/Runner/WatchRelay.swift`, `ios/Runner/WatchRelayCore.swift`. Android: `homewidgets/WatchRelay.kt`, `WatchRelayCheck.kt`, `WatchCommandReceiver.kt`, `WatchDrainJob.kt`; the store build's `packages/store_services/android/.../WearRelay.kt`. Fixtures: `test/fixtures/home_widgets/v1_watch.json`, `v1_watch_locked.json`, `v1_watch_signed_out.json`, `watch_relay_cases.json`.

## A watch app reads only the projection Dart builds, relayed verbatim, and holds no token

**The watch reads only the projection Dart builds (`buildWatchState`), which the phone app's native relay sends unchanged: the snapshot's `timer` block plus the user, the companies' names, the words and the results of the watch's own commands — no token, no money, no figures.**

The watch never calls the API and never runs a task rule: `planTaskStart`, the outbox, idempotency and company binding stay in Dart (D1). It is as fresh as the phone's last write; a look (below) asks for a fresh one.

| Field | What |
|---|---|
| `v` | `kWatchContractVersion`, `1`. A newer one: the watch says "Update Invoice Ninja on your phone" and sends nothing. |
| `writtenAt` | Epoch ms of the write. Re-confirmed hourly while a timer runs. |
| `signedIn` | False: forget names, recents, the start list and queued commands for anyone else. Only `v`, `writtenAt`, `signedIn` (and `userId` when signed in with no watch content) are sent then. |
| `userId` | Every command carries it back. A different one: wipe as for signed out. |
| `activeCompanyId` | Starts are offered only here (D16, v1). |
| `rtl` | The app's language reads right to left. |
| `names` | The app and the Wear tile name tasks (false under App Lock, D7). |
| `faceNames` | Complications, the Smart Stack and any notification the watch posts name tasks (Show names, never under App Lock, never in Always-On). Default false. |
| `companies[]` | `{id, name}` only, to tell timers apart and say "Starts in Dev's Electric". |
| `strings` | The words in the app's language, `kWatchStringKeys`: the Lock Screen's timer words plus `booked_from_to`, `start_from_booking`, `start_from_now`, `watch_not_recorded` (`:span on :task: :reason`) and its reasons `watch_not_recorded_<reason>` (`unreadable` included). Words a watch shows before any projection (its first run, "Install on your phone") live in the watch app's own catalog. |
| `timer` | The `timer` block, `docs/timer-everywhere.md` § The timer outside the app reads only the snapshot's `timer` block, with the watch fields below. |
| `results[]` | The last day's results of this watch's commands, newest first (below). |

The `timer` block for a watch adds (all additive; `timer.v` stays `1`):

| Field | What |
|---|---|
| `watch` | `true`: a watch app is installed. The block is filled when `enabled` **or** `watch`, so the watch works with the Live Activity or the notification off; `enabled` still says whether those show it. |
| `timers[]` | As for the Lock Screen: each running timer with `companyId`, `taskId`, names, `client`, `runningSince` (the guard every command about it carries back), `workedSoFar`, `estimate`, `canStop`, `inForm`, `stillOnItAt`. |
| `todayDone`, `todayStart`, `day` | Today, as the Lock Screen ticks it. |
| `recent[].wristUntil` | A plain one-tap start, valid for a tap before this (D15): until the task's next entry begins or ends, or 36 hours (`kWristQuickStartMaxValidity`) on the hour. |
| `recent[].lastWorked` | The end of its last worked entry: "Resume last task · stopped 5:40 PM". |
| `recent[].booking` | `{start, end}` of the booking a start today would claim. |
| `pins[]` | The active company's pinned timers (docs/pinned-timers.md), in the user's order, `{companyId, taskId, pin, title}`, and `wristUntil` for one a wrist tap may start (not running, a plain start, as `recent[].wristUntil`). None under App Lock. |
| `recent[].answers[]` | The booked starts worked out in advance (D4): `{answer: "booking", startAt, wristUntil}` (the booked entry keeps its start) and `{answer: "now", wristUntil}` (it runs from the tap). Both while the booking is under way; only `now` for a booking later today ("Start now · moves the booking"); none for another day, a late booking, two bookings, an invoiced or `tmp_` task — those show **Send to iPhone** / **Open on phone**. |

- **Under App Lock** `names` and `faceNames` are false, every name is `""`, and `recent` holds one entry: the watch shows **Resume last task** with its company and `lastWorked`.
- **Booked jobs** come from the active company's bookings that haven't ended (`TaskRepository.watchBookedTasks`) as well as the recent list, so a job booked weeks ago is offered on its day.
- **Size**: under `kWatchStateMaxBytes` (48 KB; the fixture is about 4 KB). A relay drops a larger one rather than truncate it, and the watch would stay on its last, so `buildWatchState` itself keeps it under, measured as sent (a 13-digit `writtenAt` and 64 bytes of room): the companies nothing names go first (the active one, and any a timer, recent task, pin or result names, stay; a list of several never goes below two, since both watches read "several companies" from its length), then the pins, then the recent tasks from the end, then the oldest results; the running timers, the user and the words stay, and a WARNING is logged if it is still over. Every name in the `timer` block is cut with "…" (`surfaceTitle`) to `kTimerSurfaceTitleMax` (120) characters as a reader counts them (a flag or a family emoji is never split) and to as many code points, so a name of combining marks can't grow the projection: a task's description has no cap of its own.

## A watch lists the pins and starts one with the existing quickStart

**The projection carries the active company's pins (`timer.pins`), each with the wrist's own `wristUntil` while a tap may start it; the watch starts one with a plain `quickStart` naming its `pin`, which the phone checks against that offer like a recent task's and starts with the pin's description and Billable.**

- **Names**: a pin is known by its title, so there are none under App Lock (`_pinsOf` writes none without `names`, `buildWatchState` drops any that got into a locked block, and the Apple Watch decoder reads none without `names`). Shown in the app only, never on a complication.
- **The offer**: `watchOffersIn` counts each pin's `wristUntil` as a plain offer for its task, so `checkWatchStart` takes a pin's start exactly as a recent task's. A pin with no `wristUntil` (running, a booking a start would claim, invoiced) can't start on the wrist: the row says to open Invoice Ninja on the iPhone.
- **Wrong task?** may pick a pin: its `quickStart` names the pin and keeps the original tap.
- **Never in Switch to** (follow-up): a `switch`'s `to` has no `pin`, and making one out of a `stop` and a `quickStart` would lose "a refused switch writes nothing". Offering pins there needs an additive `to.pin` the phone reads; until then `WatchEngine.switchTo` refuses a pin row.
- **The phone applies the pin as it does Siri's** (`PinnedTimers.named`, docs/pinned-timers.md): a pin since deleted or moved starts the task plainly.
- **Wear OS** doesn't show pins yet: its decode ignores the key, and its seven-day forget drops them from storage with the names (`ProjectionCodec.forgetNames`).
- Tests: `watch_state_test` (the golden fixture's two pins, App Lock, the offer), `timer_surface_builder_test` (`wristUntil` only for a watch), `watch_commands_test` (a pin's start and a Wrong task? to a pin pass the pin, though the task isn't recent), `PinTests` (WatchCore), `ProjectionCodecTest` (Wear), and `tools/widget_snapshot_contract.swift` (a pin's start passes the iPhone relay).

## Every watch command is a queued command, stamped at the tap

**A watch sends the same queued commands the Lock Screen writes (`WidgetCommand`, `v: 1`), stamped at the tap, with `source: "watch"` set by the relay; the phone applies them through the outbox, oldest `at` first, each id once.**

Common fields: `v: 1`, `id` (`^[A-Za-z0-9-]{1,64}$`, unique per tap, a UUID), `kind`, `userId` (the projection's), `at` (epoch ms of the tap). A time is epoch ms; the phone compares a session to the whole second, as the server stores it, so the watch's milliseconds never matter.

| `kind` | Fields | Applied |
|---|---|---|
| `stop` | `companyId`, `taskId`, `runningSince`, `stopAt`? | Stops at `stopAt` ("Stopped at…"; one past `at` is taken as `at`) or `at`, only if the running entry still starts at `runningSince`. |
| `stopAll` | `timers: [{companyId, taskId, runningSince}]`, `stopAt`? | Each as a `stop`; a timer of another company keeps the command for it. |
| `quickStart` | `companyId`, `taskId`, `answer`?, `bookedStart`?, `pin`? | Plain: starts at `at` if it was offered (`wristUntil`) and is still a plain start; a pinned timer's names its `pin`, whose description and Billable the new session takes. With `answer` (`booking` / `now`) and the offered booking's `bookedStart`: claims that booking as of the tap, from its start or from the tap, or writes nothing. |
| `switch` | `from: {companyId, taskId, runningSince}`, `to: {companyId, taskId, answer?, bookedStart?}`, `switchAt`? | Starts `to` (as a `quickStart`) at `switchAt` ("Switched at…", ≤ `at`) or `at`, then stops `from` at the same moment only if the start ran. A refused switch writes nothing: `from` is shown running again. A `from` in another company is stopped once that company is active, the start not made twice. |
| `cancelStart` | `companyId`, `taskId`, `runningSince`, `bookedStart`?, `bookedEnd`? | Cancel within the first 10 s (30 s with a screen reader): only from the watch, only for a start this watch made (its applied result, matched by `runningSince` = that start's `from`), and only when tapped within 35 s of that start's tap (`kWatchCancelWindow`), else refused (`expired`, or `changed` for a start it never made; `skipped` when the start was itself refused). Removes the entry that start made, only while it is the task's last entry and running; a claimed booking is put back as `bookedStart`–`bookedEnd`; a start that resumed a rounded entry puts that entry back with the stop it had (the start's `priorStop`), never removing the work before it. |
| `undoStop` | `companyId`, `taskId`, `runningSince`, `stoppedAt` | Reopens the session (`stoppedAt` is the Stop's **tap**, not its `stopAt`); refused when tapped, or applied, more than 15 min after it, so one waiting days for its company never reopens a session days back. |
| `keepGoing` | `companyId`, `taskId`, `runningSince` | Moves Still on it? on; writes nothing to the server. |
| `batch` | `commands: [...]` (1–6, no batch inside) | Each in order, on its own guards, as one tap: **Wrong task?** = `cancelStart` + `quickStart` of the right task at the original `at`; **Change end time** = `undoStop` + `stop` with `stopAt`; **Undo Stop both** = `undoStop`s. A member carries `id`, `kind`, `at` and its own fields; it takes the batch's `userId` and source. |

- **Not `start`**: the widgets' open-the-app start needs the phone's screen; a watch's `start` is refused.
- **How long a start keeps**: a watch's `quickStart` or `switch` is applied up to 36 hours after its tap (the phone may be in the van all day); the Lock Screen's 12. Every other command 7 days.
- **Order**: the watch keeps its queue in tap order and sends it oldest first; the phone applies by `at`. A batch is one command so its order is exact.
- **The `runningSince` a wrist start writes**: the tap, or `bookedStart` for From the booking. When the phone resumed a rounded entry instead (`docs/task-scheduling.md` § A Start inside the rounding tail), its result's `runningSince` says the real start; the phone also maps the tap to it for later commands, so a queued stop still lands.

## The relay checks the envelope; the app checks the meaning

**The native relay refuses, before anything is written, a message that is too large, not a JSON object, a different `v`, a bad `id`, a kind off the allow-list, a bad `at`, another user's (or any while signed out), older than 7 days, or an id it already took; Dart then refuses a start the phone never offered for that tap (`checkWatchStart`) and re-plans everything else as of the tap.**

The design put every check in the relay; they are split so that each rule has one implementation. The envelope is mirrored in Swift (`WatchRelayCore`) and Kotlin (`WatchRelayCheck`) and pinned by one fixture both run, `watch_relay_cases.json`; the meaning needs the task rules, which live only in Dart.

| Reason | When |
|---|---|
| `tooLarge` | Over 16 KB. |
| `malformed` | Not a JSON object, a bad `id`, a missing or non-numeric `at`, a batch that is empty, over 6, or holds a non-object. |
| `version` | `v` isn't `1`. |
| `unknownKind` | Not `stop`, `stopAll`, `undoStop`, `keepGoing`, `quickStart`, `switch`, `cancelStart`, `batch` (a batch member: not a batch). |
| `wrongUser` | Signed out, no projection yet, or `userId` isn't the projection's. |
| `expired` | `at` more than 7 days ago. |
| `duplicate` | The id was taken before (the last 500 are kept). Replied as `queued`: the first copy was. |
| `notWritten` | The file couldn't be written. Try again. |

- **A watch clock ahead of the phone** is clamped: `at` past the phone's now becomes now.
- **What Dart checks** (`HomeWidgetCommands`, for `source: "watch"`): a `quickStart` or `switch` must match an offer the phone sent — every offer of the last 36 hours past its `wristUntil` is kept (`timer_watch_offers_json`), so a tap on an older projection still counts — tapped before its `wristUntil`; then `planTaskStart` as of the tap, the session guards, the edit rule and the company binding, exactly as for the Lock Screen's commands.
- **The reply** to every message: `{v: 1, id, status: "queued" | "refused", reason?}`. Queued means on the phone, not on the server.

## A refused command comes back to the watch that made it, with its span

**Every watch command gets a result (`WatchCommandResult`) in the next projection's `results` (and, on Android, in the drain's reply): `applied`, `waiting` (for another company), `skipped` (nothing to do), or `refused` with a `reason` and the span it leaves unrecorded; the watch, not the phone, posts "Not recorded" (D5, D11).**

| Field | What |
|---|---|
| `id` | The command's (a batch member's own id). |
| `kind`, `at`, `companyId`, `taskId` | As sent. |
| `outcome` | `applied`, `refused`, `waiting`, `skipped`. |
| `reason` | With `refused`: `changed` (the task changed on another device), `expired`, `not_allowed`, `booking` (the booking or the plan changed), `missing` (no such task, or the start wasn't offered), `unreadable` (the relay took it but the app couldn't read it — a field missing or mistyped; keyed by the command's own id, a batch's id for a batch, `kind` as sent). |
| `from`, `to` | A refused start: `from` its start (the tap, `switchAt`, or `bookedStart`), no `to` — the watch ends the span at its own stop of that timer, or now. A refused stop: `from` the session's start, `to` its stop. A refused Undo: `from` the stop. An applied start: `from` as sent. |
| `runningSince` | An applied start: where the phone started it. |
| `saved` | An applied result: `true` once its task has nothing left in the outbox — only then "Saved to Invoice Ninja". |
| `handledAt` | Results go a day after. |
| `priorStop` | An applied start that resumed a rounded entry: that entry's stop before, which a Cancel puts back. The phone's own; a watch may ignore it. |

- **The phone says nothing of its own** for a watch's command: `onOutcome` returns for `source: "watch"` (one owner per notification).
- **The notice**: `watch_not_recorded` filled with `span` ("9:14 – 11:06 AM (1h 52m)", formatted by the watch), `task` and `reason` (`watch_not_recorded_<reason>`), with Send to iPhone / Open on phone and the failure haptic.

## The iPhone relays through WatchConnectivity and drains when Dart next runs

**`WatchRelay` (Runner, activated in `didFinishLaunching`) sends the projection as the application context and takes the watch's commands as messages or user info, each checked and queued as `commands/<id>.json` with the Darwin notification a Live Activity button posts; Dart applies them when it next runs — at once if it is running.**

| Direction | Call | Keys |
|---|---|---|
| phone → watch | `updateApplicationContext` (and `sendMessage` while reachable) | `["watchState": <projection JSON string>]` |
| watch → phone | `sendMessage(_:replyHandler:)` when reachable, else `transferUserInfo` | `["command": <command JSON string>]` |
| phone → watch | the reply handler, or `transferUserInfo` for a command that came as user info or a message without one | `["reply": <reply JSON string>]` |
| watch → phone | `sendMessage(_:replyHandler:)` | `["look": true]`, answered `["watchState": json]` |

- **`installed()` says `watch: true`** once the session is active with a paired watch and the watch app installed (`isWatchAppInstalled`); a change pings `widgetsChanged`, so the block is rebuilt with `timer.watch`.
- **One owner per notification (D11)**: the iPhone leaves its 8-hour "Still on it?" reminder to the watch only when `timer.watch` is true, "Still on it?" isn't Never, and the watch app has proven alive — it sent a look or a command in the last 7 days (`WatchReminderPolicy`, the relay's `heardAt`). A watch app that installed itself and never ran costs nobody the reminder. One left to the watch is kept, and scheduled for its moment if the watch app goes. The Live Activity still asks silently at its `staleDate`, and the watch posts its own from `stillOnItAt`.
- **The app hears of the watch app only when it came or went** (`WatchRelayCore.installedChanged`), never on a plain launch's activation.
- **Not built (spike-gated, D2 / spike 1)**: running the app's engine with `--timer-drain` from a WatchConnectivity wake. Until that spike passes, a wrist command reaches the server when the app next runs, and the watch says "Syncs when Invoice Ninja opens on iPhone" for a command whose result hasn't come back.

## The Wear OS relay lives in the store build, and the app module only hands over

**Everything that touches Play services' Wearable API is in `packages/store_services` (`WearListener`, `WearRelayReceiver`), which reaches the app module's `WatchCommandReceiver` and is reached from `WatchRelay` by explicit broadcasts to a named component; the F-Droid build has neither the plugin nor the Wearable library, so its broadcasts go nowhere.** → `docs/fdroid.md`

| Path | Kind | What |
|---|---|---|
| `/timer/state` | DataItem, phone → watch, urgent | The projection (bytes, UTF-8 JSON). |
| `/timer/cmd` | Message, watch → phone | A command, when connected. |
| `/timer/cmd/<id>` | DataItem, watch → phone | A command queued while away; the phone deletes it once handed over (a copy delivered again is a `duplicate`). |
| `/timer/look` | Message, watch → phone | A fresh look (D3). |
| `/timer/reply` | Message, phone → the sending node | The verdict. |
| `/timer/drain` | DataItem, phone → watch, urgent | The last drain's reply: `{v, kind: "drain", signedIn, synced, waiting, unsent, notApplied, results}`, or `{v, kind: "drain", unknown: true}` when Dart never answered. |

- **Capabilities**: the phone app declares `invoice_ninja_phone` (`store_services` `res/values/wear.xml`), the watch app must declare `invoice_ninja_watch`; the phone reads it (`FILTER_ALL`) at every engine start and on `CAPABILITY_CHANGED` for `installed().watch`.
- **The drain (D2)**: a queued command schedules `WatchDrainJob`, an expedited job (Android 12+; an ordinary job due at once below, or out of quota), because a Data Layer listener may not start a foreground service. It borrows the app's one engine (`AppEngine.beginDrain`, `--timer-drain`), asks `drainCommands` once Dart answers (40 s boot budget), and sends the reply as `/timer/drain`. A command arriving while it runs never schedules it again — JobScheduler would stop it, engine and all, mid-drain — it drains once more instead (`WatchDrainGate`).
- **The Wear app must** use the same package name and signing key (the Data Layer connects only those), turn off bridging of the phone's timer notification (`BridgingManager`, D9), and ship as a Wear module in the same Play listing (`standalone=false`).

## The Wear OS app is its own Gradle build in wear/, store only, with the phone app's id and key

**`wear/` is a separate Gradle build (Compose for Wear OS, Wear OS 4 / API 33+, `standalone=false`) that `android/settings.gradle.kts` never includes, so the phone APK, its AAB and the F-Droid build are untouched; it has the phone app's application id (`com.invoiceninja.admin`) and signs with the phone's key (`android/key.properties`, debug key without it), because the Data Layer connects only those; `prepare_foss.sh` deletes it, since the Data Layer is Play services.** → `docs/fdroid.md`

```
wear/src/main/kotlin/com/invoiceninja/admin/wear/
  contract/   Projection (lenient decode, TooNew, Junk), Commands (CommandBuilder), Durations ("1h 24m")
  model/      WristModel.reduce (projection + taps not yet caught up -> WristState), WristTaps (every tap
              as its command and what it shows), WristAction (persisted, with its delivery and results),
              FaceModel (complications), NextChange (the one alarm), Words (the phone's words + English)
  Wrist.kt    the coordinator: projection / drain / reply in, taps out in tap order, surfaces refreshed
  link/       PhoneLink (Data Layer), WatchListenerService (/timer/state, /timer/drain, /timer/reply,
              the phone's capability), RemotePhone (Open on phone, Play's listing)
  ui/         the screens (one scrolling root per state), the ninja (NinjaPainter: the status icon's
              geometry from tools/android_status_icon/), haptics, the pickers
  tile/       TimerTile (protolayout-material3), TileClicks (load actions -> the same taps)
  complication/ SHORT_TEXT, RANGED_VALUE, LONG_TEXT, SMALL_IMAGE
  notify/     the Ongoing Activity, Still on it?, Not recorded, WristSurfaces (tile, faces, alarm)
```

- **A tap goes out twice and is taken once.** Every command is kept first (`WristStore`, tap order), then handed to the Data Layer as an urgent DataItem `/timer/cmd/<id>`, which survives this app dying and is delivered whenever the phone is next connected, and, when a phone with the app is reachable, also sent as a `/timer/cmd` message for the verdict at once. The relay remembers ids, so the second copy is answered `queued` as a `duplicate`. Nothing is sent while the projection says signed out, another user, or a newer contract; `wrongUser` and `notWritten` put the tap back to unsent, to go again with the next projection, the phone's return or the app opening (never straight from the reply, which would loop), and any other refusal is final and becomes a Not recorded notice.
- **What shows until the phone answers** is the projection overlaid with every tap it hasn't caught up with (`WristModel`): a start runs from its tap (or the booking's start), a stop shows stopped with its stamped card, a refused one comes off at once. A tap is caught up when a projection lists every one of its results and none is `waiting` (another company's, which the projection doesn't show yet); the drain's reply answers sooner but carries no projection, so it never takes a timer off the screen. "N changes waiting for phone" counts only taps with no verdict, no result and no projection showing them. A result is matched by the command's id, a batch member's id, or the batch's own id (`unreadable`).
- **Where the time is**: not yet on the phone → "Waiting for phone" (and "N changes waiting for phone" on the root); queued → the phone's "Syncing…"; applied but not `saved` → "On phone · syncs online"; `saved` → "Saved to Invoice Ninja".
- **Cancel and Wrong task?** exist only for a start this watch made, in its first 10 s (30 s with TalkBack; the tile, which can't know, 10 s), well inside the phone's 35 s, and stay for that window after the phone answers, so the edge never turns into Stop under the finger; a cancelStart names the start as the watch sent it. Undo only within its 15 minutes and from 800 ms after the Stop (the app's edge button and the tile alike), in batches of at most six. A tile click id carries the render it was drawn in, and one already handled is never sent again (the host reports the last click on later requests too).
- **The watch posts its own notifications** (D9, D11): the running timer as an Ongoing Activity, Still on it? at `stillOnItAt` (Stop now · bills…, Keep going), and a refused command's Not recorded with Open on phone and the failure haptic. They name a task only with `faceNames`. With notifications off, a Not recorded notice is shown in the app instead, until it is read; a refused switch is one notice. The app turns bridging of the phone app's notifications off (`BridgingManager`), since the phone's are all its timer's.
- **Stored on the watch**: the last projection, the taps and a few flags, in credential-encrypted storage. Names and recents are dropped after 7 days without word from the phone, from storage too; another user's taps are dropped and their DataItems taken back; a signed-out phone keeps the same user's unsent taps.
- **Opening the app sends a look every time** (the phone counts a watch that looks as alive) and reads the newest `/timer/state` the Data Layer holds, in case an event was missed.
- **The tile** follows the app's names rule (names unless App Lock): the running session is a dynamic expression the renderer counts itself; its buttons are load actions turned into the same taps (`TileClicks`), each checked against the state at the tap. **Complications** hide names unless `faceNames`; Wear has no Always-On variant of complication text, so a face with Show names keeps the name in Always-On (images do have one). **Ambient**: minutes only, outlined numerals, no names, a still ninja, shifted for burn-in.
- **Not on Wear in v1**: the tap cast's salute (Apple only), Double Tap, the Stop timer App Intent, voice. The phone's own Device Settings rows and one-time tip for a Wear watch are phone work, not in this build.

Local runs (outputs in `build/wear`, never in the tree):

```
gradle -p wear testDebugUnitTest            # JVM + Robolectric; screens rendered to build/wear/renders/*.png
gradle -p wear assembleRelease bundleRelease # R8, debug-signed without android/key.properties
tools/check_wear_launch.sh build/wear/outputs/apk/release/invoice-ninja-wear-release.apk  # a Wear emulator attached
```

With no phone paired (any emulator), the debug build's `DebugBridgeReceiver` (`wear/src/debug`, never in a release) stands in for the phone: `adb shell am broadcast -n com.invoiceninja.admin/com.invoiceninja.admin.wear.DebugBridgeReceiver --es state64 "$(base64 < projection.json)"` delivers a projection (`reply64`, `drain64` a verdict or a drain's reply; `--ez dump true` logs the taps under `WristDebug`). Fixture times are October 2026: shift them to now first.

- **The app reads the frame through a State, never a value captured in the nav graph**: the graph keeps the lambdas it was first built with, and a captured state left the app on its first screen on a device (Robolectric didn't show it).
- **The manifest declares `uses-library com.google.android.wearable` (not required)**: ambient mode reads the watch's shared library and threw at the activity's start without it.

`wear/` commits no wrapper jar (as `android/`): use Gradle 9.5.0, or run `gradle wrapper --gradle-version 9.5.0` in `wear/` once (the wrapper files are ignored).

## Publishing the Wear OS app waits for its switch

**The Wear bundle goes to the same Play listing's Wear OS form factor from `playstore.yml`'s `deploy-wear` job, after the phone's bundle, only when the repo variable `WEAR_PLAY_ENABLED` is `'true'`; off, the job is skipped and Deploy to all is unaffected.**

- Its versionCode is `1000000 +` the pubspec build number (5.1.44+47 → 1000047), so it never collides with the phone bundle's; its versionName is the phone's.
- It goes to the dispatch's track with Play's form-factor prefix: `wear:production`, `wear:beta` or `wear:internal`, with the same rollout and What's new. **Play has no `wear:alpha`** (closed testing has no Wear twin; the first upload to it failed on 2026-12-14 with "Track(s) wear:alpha could not be found"), so a release to alpha fails the Wear job with that message instead of an opaque Play error.
- **For Hillel, once**: in the Play Console, Invoice Ninja → Test and release → Advanced settings → Form factors → **Add form factor → Wear OS** (done 2026-12-14), then upload the Wear OS screenshots for every store listing (round 384×384 or larger, from a Wear emulator: `.github/workflows/wear-shots.yml`). The first Wear release must be on a **testing track**: dispatch Deploy to Google Play with **`wear_only`** on and track `internal` (done 2026-12-14; internal testing, not reviewed and not public), which uploads only the Wear bundle (its versionCode is `kWearVersionOffset` + the build, so it never collides with the phone's). Then opt in to Wear OS and agree to the review policy (unlocked by the screenshots and that release), and set the repository variable **`WEAR_PLAY_ENABLED` = `true`** so every Deploy to all carries it. Play reviews Wear OS apps separately; the first review can take longer than the phone's.

## What each watch must do

- Decode the projection leniently (every field optional), check `v`, and treat a missing projection, `signedIn: false` or a different `userId` as signed out.
- Show names in the app and the Wear tile only with `names`; on complications, the Smart Stack and its notifications only with `faceNames`, never in Always-On.
- Start in place only from a `recent[]` entry with `wristUntil` (plain) or one of its `answers`, tapped before that `wristUntil`; send `answer` with the entry's `booking.start` as `bookedStart`. Anything else: Send to iPhone / Open on phone.
- Stamp every command at the tap (`at`), keep a queue in tap order, send it oldest first, retry until a reply says `queued` (or `duplicate`), and keep it across restarts for the same user only.
- Show a start running at once, from the tap (or `startAt` for From the booking); show a stop stopped at once. Then follow `results`: `refused` → the "Not recorded" notice with its span and the failure haptic; `applied` without `saved` → "Waiting for iPhone" / "On iPhone · syncs online"; `saved` → "Saved to Invoice Ninja".
- Carry `runningSince` exactly as the projection (or the result) gave it in every command about a timer; for a timer it started itself, its own `at` (or `bookedStart`).
- Wrong task? = one `batch` (`cancelStart` + `quickStart` at the original `at`); Change end time = one `batch` (`undoStop` with the Stop's tap as `stoppedAt` + `stop` with `stopAt`); Undo Stop both = one `batch` of `undoStop`s.
- Post Still on it? itself at `stillOnItAt` (moved on by Keep going). Send a `look` every time the app opens: it is also how the iPhone knows the watch app is alive and leaves its own 8-hour reminder to it.
- Send a Cancel (or Wrong task?) only for a start this watch made, within its first seconds, with that start's own `runningSince`; the phone refuses any other.
- Never send `start`, never hold a token, never call the server.

## The Apple Watch app is a companion target whose logic is Foundation-only and tested on the Mac and the watchOS Simulator

**The Apple Watch app is `InvoiceNinjaWatch` (watchOS 11, SwiftUI) embedded in the Runner's `Watch/`, with its complications in `WatchWidgets`; every rule it runs lives in `ios/WatchCore` (Foundation only, `swift test`), and a release never signs it without its own App Store profiles.**

| Target | Bundle id | What |
|---|---|---|
| `InvoiceNinjaWatch` | `com.invoiceninja.admin.watchkitapp` | The app: `ios/InvoiceNinjaWatch/` (store, link, notifier, views), `ios/WatchShared/`, `ios/WatchCore/Sources/WatchCore/`, the ninja (`HomeWidgets/NinjaView.swift`, `NinjaCast.swift`), the iPhone's `AppIcon.icon` (it has a watchOS circle). |
| `WatchWidgets` | `com.invoiceninja.admin.watchkitapp.WatchWidgets` | The complications (circular, corner, rectangular, inline), the Smart Stack card (the rectangular one with relevance), and on watchOS 26 the Stop timer Control. Reads only `face.json`. |
| `InvoiceNinjaWatchTests` | — | Hosted by the app: the core's tests plus `ios/WatchTests/` (the store, every screen, state and family rendered). Scheme `InvoiceNinjaWatch`. |

All three are added by `tools/add_watch_app_target.rb` (idempotent; rerun it after adding a file). Each sets `SUPPORTED_PLATFORMS = "watchos watchsimulator"`: the project's own settings (Flutter's template) say `iphoneos`, and a watch target that inherits it is compiled for iOS by the Runner's build (`'accessoryCorner' is unavailable in iOS`), while its own scheme still builds. `flutter build ios` finds the companion through `ios/InvoiceNinjaWatch/Info.plist`'s `WKCompanionAppBundleIdentifier` and leaves `-sdk` off; one side effect is that a `flutter run` / `flutter build ios --simulator` without a device id now refuses ("A device ID is required").

**How it is built:**

- **One reducer.** `WatchEngine` folds in the projection (`receive`), the relay's replies and the results, and every tap is a method returning the queued command: `start` (plain or a booked answer), `stop` (with `stopAt`), `stopAll`, `switchTo` (with `switchAt`), `cancelStart`, `wrongTask`, `undoStop`, `changeEndTime`, `keepGoing`. It keeps what the projection doesn't show yet (`LocalStart`, `LocalStop`, `KeepGoing`), so a start runs from the tap and a stop is stopped at once; `screen(now:)` and `face(now:)` are derived, never stored. A start or Undo still unsent is deleted instead of sent with its cancel.
- **A command handed to WatchConnectivity is answered, never deleted.** `QueuedCommand.State`: `unsent` (never left the watch), `handedOff` (given to `sendMessage` / `transferUserInfo`, no verdict yet), `onPhone`, `refused`. Only an `unsent` start or stop is deleted when it is cancelled, undone or swapped; a handed-off one may still land on the iPhone, so it gets its `cancelStart` / `undoStop` / batch. A transfer that fails comes back as `unsent`; a handed-off one with no verdict after a minute that WatchConnectivity no longer holds (a message lost with the app) is sent again on the next open (the relay answers a second copy `duplicate`).
- **Another process may write the files.** The Stop timer Control runs in the widget extension and queues its stop in `local.json`; the app's store adopts a `local.json` it didn't write before it changes or saves anything, so a background delivery never saves a stale engine over it.
- **What the watch keeps decodes across updates**: every record's decoding takes a missing key's default, skips an element it can't read and keeps the rest, and sends a queue state it doesn't know again — an update never drops unsent commands.
- **Where your time is**: `status(commandId:envelopeId:)` — unsent or handed off → Waiting for iPhone; taken by the relay, no result → Syncs when Invoice Ninja opens on iPhone (the iPhone drain from a watch wake is spike 1); applied → On iPhone · syncs online, or Saved to Invoice Ninja once `saved`; refused → Not recorded, posted once by the watch with its span (`Notice`).
- **The transport** (`WatchLink`): `sendMessage` with a reply while reachable, else `transferUserInfo` (skipped when the same command is already outstanding); a `look` on every open and every reachability change; background deliveries finish in `WKWatchConnectivityRefreshBackgroundTask`.
- **Files** (`WatchFiles`, App Group `group.com.invoiceninja.admin` on the watch): `projection.json`, `local.json` (the queue and wrist state), `face.json` (the complications' timeline: entries only at state changes). Complete until first unlock, never backed up.
- **Words**: the projection's `strings` first, the watch's own catalog (`WatchWords.ownEnglish`, looked up in the bundle's `Watch` strings table) for everything else, by the watch's language. The translations are `ios/InvoiceNinjaWatch/<lang>.lproj/Watch.strings`, one per language of the iPhone app (the regions of `ios/Runner/*.lproj/AppShortcuts.strings`, `en` included), in both the app and `WatchWidgets` (the Stop timer Control's reply runs there); `tools/add_watch_localizations.rb` (idempotent) adds a new language's file to both targets and `knownRegions`. **A new key goes into `ownEnglish` and every `Watch.strings` in the same change**, with the English's `:placeholders` and no em dash: `WatchStringsTests` (`swift test` and the Simulator) and `BundleStringsTests` (the built app and extension) fail otherwise. The Wear OS app's are `wear/src/main/res/values-<qualifier>/strings.xml`, the qualifiers of the phone's `android/app/src/main/res/values-*/widget_strings.xml` (`iw`, `in`, `b+sr+Latn` included); `WearStringsTest` holds them to every translatable string of `values/strings.xml` with its `%1$s` placeholders and plural items.
- **The Stop timer App Intent** (`WatchStopTimerIntent`, Siri phrases in `WatchShortcuts`): in the app's process it stops through the store and sends at once; in the widget extension (the Control) it queues in the files and the app sends on its next run.
- **Double Tap** is `.handGestureShortcut(.primaryAction)` on Stop once the session has run 5 s and on Still on it?'s Stop; never on the stopped screen or with several timers.
- **`canStop` is honoured everywhere**: the Stop buttons, Stop both, the Stop timer intent (Siri, the Action button, the Control) and Still on it?'s Stop now action never stop a timer the phone says the user may not.
- **Wrong task? has a deadline**: the phone takes the swap only within 35 s of the start's tap; past it the picker says so instead of doing nothing.
- **Always-On hides every name**, in the app (`wristName()`) as on the faces.
- **The Smart Stack boost** is a relevance per timeline entry lasting until the next entry, and the timeline has entries where it turns on: the projection going stale (90 min) and the Live Activity's end (8 h).
- **The complications reload only when what they draw changes** (`[FaceEntry].drawn`: the moment of the write left out, every figure on them ticking as system text).
- **Debug only**: `-INWatchFixture <path>` loads a projection as if the phone sent it, for Simulator screenshots without a paired iPhone (`watch_app_wiring_test` keeps it inside `#if DEBUG`); `-INWatchShot` and `-INWatchFaces` draw any state (below).

**Notification permission** is asked from the foreground (`wake`), once, while undetermined. **Follow-up (contract):** if the user declines, the watch can't post its own Still on it?, yet the iPhone still leaves its 8-hour reminder to it once the watch has sent a look or a command (`WatchReminderPolicy`). The look (`["look": true]`) carries no word on that; a `notifications: false` on the look, read by the relay into `heardAt`'s record, would let the iPhone keep its own reminder. Until then a watch with notifications off loses the 8-hour reminder (the Still on it? screen still shows when the app is opened).

**Not built, and why** (each a design spike or a missing contract message): Send to iPhone (the contract has no message for it: the row and the notice say to open the app on the iPhone instead); Add face / `CLKWatchFaceLibrary` (spike 12) and the Smart Stack's Auto-Launch line (spike 11); Smart Stack buttons (spike 14); a 15-minute fast-spin step in the time picker (5-minute detents; the presets are Stopped earlier?'s crown page); the tap cast beyond the salute; the daily target ring; Resume or Stop on the Smart Stack card; pins in Switch to (a `switch` has no `pin`); Change end time after Stop both.

**Signing**: two App IDs with App Groups (`group.com.invoiceninja.admin`), two App Store profiles named in `ios/ExportOptions.plist` and pinned by `tools/ci_ios_target_profiles.rb` (`Invoice Ninja Watch App Store`, `Invoice Ninja Watch Widgets App Store`), installed from `IOS_WATCH_APPSTORE_PROVISIONING_PROFILE_BASE64` and `IOS_WATCH_WIDGETS_APPSTORE_PROVISIONING_PROFILE_BASE64`. While either secret is unset `appstore-ios.yml` archives without the watch app (`--without-watch`) and says so as a warning.

## The Apple Watch screens follow Option 1: leading-aligned, full width, corner buttons only where nothing scrolls under them

**Every screen is Option 1 "Workout" (Hillel's pick, 2026-12-20; the open questions settled, binding, in `~/.claude/plans/tasks-expenses/watch-redesign/DECISIONS.md`, D1 to D87): leading-aligned and full width; the ninja and a short word in the top corner; corner buttons in the bottom bar only on Running, the first 10 s, Still on it?, Just stopped and the picker, and every other screen's action at the end of its scroll; our own words never cut off, only a task's, client's or pin's name after two lines.**

- **Running** (`RunningPages`): page 0 of a vertical TabView, with **Stopped earlier?** (15 and 30 minutes ago, the top of the hour, an hour ago; one tap stops there; then Pick a time) and **Switch to** under the crown, only past the first 10 s; Still on it? has the same pages. The clock is SF Rounded semibold at round(width × 0.30) pt (0.26 for Still on it?), `.fixedSize(horizontal: false, vertical: true)`, scaling down to half and never truncated, "1h 24m" in Always-On. The corner says Still on it?, else Waiting, else Today, each falling back to a shorter word, then nothing. The centre slot is the estimate bar with "2h 24m / 3h" under it while that fits.
- **The first 10 s** of a start made here: Wrong task? and a grey Cancel whose white ring drains (static in Always-On); Cancel buzzes `.directionDown` and goes back to Nothing running with no seal.
- **Just stopped** (`IdlePages`): the seal in the corner with where the time is (Saved, Waiting, On iPhone, Syncs online, Not recorded), the frozen clock in white at the running clock's size and place, the task and its span; Change end time and Undo in the corners, Undo shown when the seal lands (300 ms) and taking taps from 800 ms. It is page 0 above Nothing running for the 15-minute Undo window; the app opens on it within a minute of the stop, later on Nothing running.
- **Nothing running**: a booking under way first (no header), then **Pinned** (the pins, five at most), then **Recent** (headed only with pins); under App Lock the one Resume last task. Wrong task? lists the same, pins included; Switch to never does.
- **Several timers**: a card each (an amber clock and "Still on it?" past its time), a 40 pt Stop in a 44 pt target, a stopped card sealed with its own Undo, then Stop both / Stop all and Today.
- **The picker**: the later time above, the chosen one with what it bills, the earlier one below; the crown up goes earlier; it opens one step below now (Stopped at), on now (Switched at) or on the stop (Change end time). Steps compare by the minute, so 9:25:30 is followed by 9:20, never a second 9:25; when the title wraps (German), the hints go before anything slides under the bar (`ViewThatFits(in: .vertical)`).
- **Stopped earlier?'s choices are worked out every minute while the page shows, and again at the tap** (`WatchFormat.current`): "15m ago" is from the tap, however long the page was open; the top of the hour stays the time its chip names. Chips in a row share one height, an odd last one spans both columns, and what it bills stays on one line (then scaled, then two lines).
- **Rows and cards reach to 3 pt from the screen's edge** (`CardButtonStyle`, `cardFill`: 10 pt by 8 pt inside a 12 pt rounded fill, past the page margin `WristMetrics.margin`), so a name has the screen's width; the bordered row style's own inset inside the margin cut names short. **Switch to and Wrong task? are in-content headlines**, never a title bar, which cut "Wechseln zu" at 41 mm.
- **The screen's key** (`WatchScreen.key`, the cross-fade and the pages' reset) names a timer by its company, task and session token (`SessionToken`, in `WatchLocal.sessions`, brought up to date after every change by `trackSessions`), never by a start record's life: the token stays while the task runs from no later than a second after the latest start seen (the phone rounding a start, resuming an earlier entry, confirming one made here, a start record dropped after 36 hours), is new for a later start (the phone stopped the task and started it again, even unseen between two writes), and is forgotten whenever the task isn't running here. So the phone's rounding never rebuilds the screen under the user, and a picker open on the old session never acts on the new. **Several is one key whatever its cards**: a stop there never rebuilds the screen and resets its scroll under the next finger.
- **Change end time opens on the stop itself**: its list holds the stop's own time in place of the step in its minute (`pickerChoices(including:)`).
- **The task's time** ("2h 24m / 3h", "3h 12m / 3h" over the estimate, "Task 2h 24m") goes under the bar while the widest it can be this hour fits ("2h 88m / 3h", `EstimateCentre.wordsFit`), else under the client in the body: it never comes and goes with the minutes.
- **Several keeps every card where it was** (`SeveralModel.items`, newest start first, running or stopped here), so a stop never slides the next card's Stop under the finger (D60).
- **VoiceOver hears durations in words, in the watch's language** (`WatchFormat.spoken`: "1 hour, 27 minutes"), and the hero reads the task's time when it is drawn under the client.
- **Durations read "1h 27m" in every language**, as the phone app's timer panel writes them (`WatchFormat.durationStyle`); a ticking one goes through `PinnedDuration`, since a Text hands its format the environment's locale. The clocks, ticking or frozen, are in the locale's digits.
- **A clock sits at the leading edge in a right-to-left language**: a ticking Text fills its frame and draws from the left whatever its alignment, so there it takes its own width (`fixedSize`), the largest of a few sizes that fits (`ViewThatFits`), framed to the right (`SessionClock`).
- **On Several, a stopped card keeps "Stopped · 24m" and Undo side by side only while both fit whole**, else Undo goes under it; the card takes the full width.
- **At 41 mm the Running page is one screen** (its page dots, not a scroll bar): the clock's line box is trimmed by 12% of its size below, as the rounded digits draw far less than it holds.
- **"Since yesterday 10:33 PM" is never cut**: it falls back to "Since 10:33 PM", then the time alone (`ViewThatFits`).
- **A Stopped earlier? chip's "Bills 1h 14m" is drawn whole, at 0.8, then scaled to fit, never predicted.**
- **Undo keeps 6 pt clear of Change end time's circle**, else it is its icon (German at 41 mm).
- **A client gets two lines before "…"**, but one in the 41 mm Always-On hero.
- **The corner's word is measured as drawn** (medium, monospaced digits) against the screen less the system time at its widest ("88:88" in the system's size for the width) and a 6 pt gap; "Still on it?" goes in amber under the task, in place of the start time, when the corner can't hold it. The words under the bar keep 6 pt clear of each corner circle.
- **The picker's hints fit above the bottom bar's button**, which draws over the page: the later hint goes first, then the earlier.
- **A startable pin counts as a start**: Nothing running says neither "as of …" nor "Open Invoice Ninja on your iPhone" above one.
- **Messages** (Signed out, Looking, Update phone, Welcome, Needs your iPhone, Not recorded): the ninja, a title, a body, the action last in the scroll.
- **The accessibility sizes** (from xxLarge): the corner buttons move into the content, stacked full width, primary first, and the corner keeps only the ninja.
- **Motion** (`MovingNinja`): the stop's wink at 80 ms, the flap shut by 220, the seal landing at 300 and settled by 520; the start's doze, eyes at 120 ms, brow at 300; with Reduce Motion a 150 to 200 ms cross-fade, in Always-On nothing. A screen change cross-fades in 200 ms. **Haptics at commit**: `.start` for a start, switch, Undo or Wrong task?, `.success` for every stop and Change end time, `.directionDown` for Cancel, `.click` for Keep going, `.failure` when a Not recorded is posted.
- **The words** that are new (`stop_at_finished`, `corner_*`, `pinned`, `recent`, `sign_in_*`, `welcome_body`, `put_on_face`, `tap_to_start`, `not_recorded_on`, `add_on_iphone`, `not_recorded_why_*`, …) are in all 45 `Watch.strings`; `signed_out_*`, `found_body`, `how_to_add`, `stopped_at_button`, `switch_now` and `pick_time` are gone.

## A corner button's toolbar lives on the TabView, never inside one of its pages

**On a screen with crown pages, the bottom bar's buttons are the TabView's toolbar (`RunningCorner`, `StoppedCorner`), shown only on page 0: a `.toolbar` inside a page of a vertical-page TabView draws every bottom-bar button as a circle, so a word is cut ("K…" for Keep going, "↶ …" for Undo; watchOS 26.4 Simulator, 2026-12-20).** The same buttons outside a TabView (the first 10 s, a test's single page) are the page's own toolbar.

- **A label is measured, not left to the toolbar** (`CornerFit`): which word fits is decided against the room the screen leaves (the bar's width less the other corner), in the label's own font at the app's Dynamic Type size. Stop keeps its word only while Keep going fits on one line beside it, else it is the icon alone (D84); a label without an icon goes one line, then one line scaled to 0.85, then two lines; one with an icon falls back to the icon.
- **A labelled corner button is `CornerPillStyle`**: a rounded rectangle that grows with its label (two lines of "Falsche Aufgabe?" included), at least as tall as the round buttons; the system's bordered capsule keeps a fixed height and the label spilled out of it. **A round one is the system's** (no `.borderedProminent`, which draws a tall rectangle there).
- Logged in `docs/upstream-workarounds.md` (KEEP until a watchOS release sizes a page's toolbar like the TabView's).

## The watch's ninja is outlined in full colour and one colour cut out elsewhere

**`WatchNinja` draws the iPhone's `NinjaView` on the logo's own black, one line's weight all round, wherever colour shows (the app and a full-colour face, on black, light or photo grounds); on a tinted face (`widgetRenderingMode` accented or vibrant) and in Always-On it draws `NinjaMono`, the paper in one colour with the ink, the brow's line and the eyes cut out (white at 0.55 in Always-On, amber at 0.6 when wary); stopped is the envelope shut under a green `checkmark.seal.fill`, and the seal alone where colour can't show.**

- doze when nothing runs or the watch can't work, awake running, amber wary with "?" for Still on it?, sealed stopped (D70). Not recorded has no ninja.
- The logo's traced points are `NinjaLogo` (`HomeWidgets/NinjaView.swift`), shared with the iPhone; the marks are `ios/WatchShared/NinjaMarks.swift`.
- **The complications' minutes are fixed text, an entry each minute of the session** while a timer runs (`[FaceEntry].minuteByMinute`: at since + k minutes, so a face turns with the app's clock, an hour ahead, then the timeline asks again): ticking system text can be neither scaled nor measured, so the circular face's "1h 30m" ran into its ring and the inline one dropped "· Today". **An entry is fixed text only when a later one before the hour takes over**: the last minute before the hour, the last entry and anything past it tick (`FaceMoment.fixed` false), so a face whose reload WidgetKit defers never freezes. The circular minutes are 9.5 pt within 0.74 of the face's diameter, where they sit below the middle of the ring, else the hours.
- **Complications** (`FaceView`): circular with the estimate ring and the minutes (a full amber ring for Still on it?, the seal and the frozen time when stopped, a blue ▶ when idle), corner with a gauge, rectangular (also the Smart Stack card) with a 44 pt ring, the clock and two lines ("Tap to start" when idle), inline with a symbol and minutes; names only on the rectangular card with Show names, never in Always-On; over the estimate the ring is full, nothing turns amber.

## Every screen is rendered from the real views

**Debug builds take `-INWatchShot <state> [-INWatchAOD 1] -INWatchShotFixtures <test/fixtures/home_widgets>` to show any state from the golden projection, its times moved to now, and `-INWatchFaces <dir>` to write every complication and the logo board as PNGs; both are `WatchShots.swift`, all of it inside `#if DEBUG`.**

```
xcodebuild build -project ios/Runner.xcodeproj -scheme InvoiceNinjaWatch -destination id=<watch> -derivedDataPath <dd> CODE_SIGNING_ALLOWED=NO
xcrun simctl install <watch> <dd>/Build/Products/Debug-watchsimulator/InvoiceNinjaWatch.app
xcrun simctl launch --terminate-running-process <watch> com.invoiceninja.admin.watchkitapp -INWatchShot running -INWatchShotFixtures $PWD/test/fixtures/home_widgets
xcrun simctl io <watch> screenshot running.png
```

States: `running crown1 crown2 first10 offline still several stopped stoppedboth idle locked switch picker booked wrongtask notice signedout looking welcome running-under running-noest running-10h locked-running several-mixed update needsphone putonface idle-pins`. `-INWatchStrings <json>` sets the phone's words (another language: with `-AppleLanguages (de)`); a system text size is `-UIPreferredContentSizeCategoryName UICTContentSizeCategoryXXL`. The render tests (`ios/WatchTests/RenderTests.swift`) draw every state, page and face with ImageRenderer to prove nothing crashes, but ImageRenderer draws neither a toolbar, a ScrollView's content nor a TabView, so only the Simulator shows the screens as they are. An Always-On shot sets `isLuminanceReduced` itself, which a TabView's pages don't inherit there, so it draws page 0 alone.

## What CI tests, and what needs a device

**Every rule above that can run without a watch is tested in CI: the Dart contract in the unit tests, the envelope check in Swift and Kotlin against one fixture, the Data Layer decoding in the store build's JVM tests, and the Android receiver and listener in the launch smoke.**

| What | Where | CI job |
|---|---|---|
| The projection, golden fixtures, names, App Lock, results, offers, `checkWatchStart` | `test/domain/home_widgets/watch_state_test.dart` | unit-tests |
| Command parsing (every kind, junk, nested, the relay cases) | `test/domain/home_widgets/widget_command_test.dart` | unit-tests |
| Applying watch commands (offers, 36 h, answers, switch, batches, aliases, results, drain) | `test/app/home_widgets/watch_commands_test.dart` | unit-tests |
| `wristUntil`, answers, booked jobs, `timer.watch` | `test/domain/home_widgets/timer_surface_builder_test.dart` | unit-tests |
| From the booking / From now | `task_schedule_test.dart`, `task_repository_test.dart`, `booked_start_dialog_test.dart` | unit-tests |
| The iPhone envelope check (the shared cases, junk, size, the seen cap) and the projection's decode | `tools/widget_snapshot_contract.swift` | apple-ios |
| The iPhone Runner with `WatchRelay` and the embedded watch app compiles | `flutter build ios --no-codesign` | apple-ios |
| The watch's core: projection decode (fixtures, junk, random damage, the pins), every command and batch, the queue and replies, the reducer through a morning, the face and its timeline, "1h 24m", every language's `Watch.strings` (every key, its placeholders), Option 1's rules (Stopped earlier?'s choices, the picker's steps, Nothing running's sections, the notice's lines; `RedesignTests`, `PinTests`) | `ios/WatchCore/Tests` (`swift test`, then again on the Simulator) | apple-ios (`tools/watch_app_test.sh`) |
| Every command the watch builds passes the iPhone relay's check | `tools/widget_snapshot_contract.swift` | apple-ios |
| The watch store (haptic at commit, sends, junk in, a pin's start, Cancel's and Keep going's haptics), every screen, page, state, ninja and complication family rendered without a crash, at three sizes, two accessibility sizes, Always-On and a tinted face; every language's table in the built app and its extension (each screen as `ScreenContent`, without its NavigationStack, which ImageRenderer cannot draw); then the app itself, launched, alive 20 s later with no crash report | `ios/WatchTests/` on a watchOS Simulator, then `simctl launch` | apple-ios (`tools/watch_app_test.sh`) |
| The watch embedded before Thin Binary, its companion id, its profiles, one App Group, no token or network, WatchConnectivity only in the app, the fixture loader Debug-only, its English the app's | `test/lint/watch_app_wiring_test.dart`, `ios_privacy_manifest_test.dart` | unit-tests |
| The Android envelope check (the shared cases, junk and random bytes), the drain reply, the action names both sides use; the drain job never scheduled over itself | `android/app/src/test/.../WatchRelayTest.kt`, `WatchDrainGateTest.kt` | build-android (store), build-android-foss |
| The iPhone's reminder policy and the watch app's presence changes | `tools/widget_snapshot_contract.swift` | apple-ios |
| The Data Layer paths and payload decoding | `packages/store_services/android/src/test/.../WearPathsTest.kt` | build-android (store) |
| The receiver in a cold process (junk and signed-out commands, each proven by the relay's own `Watch command <reason>` line; fails on CI without root), the listener after R8 | `tools/check_android_launch.sh` step 3b | android-smoke |
| No Wearable library in the F-Droid build | the FOSS classpath grep (`com.google.android.gms`), the deleted plugin folder and `wear/` | build-android-foss |
| The Wear app: the projection decode (the golden fixtures, junk, random bytes), every command it builds queued by the phone's own `WatchRelayCheck` (compiled into its tests), the reducer (starts, stops, refusals and their span, batches, Undo, Change end time, Wrong task?, Keep going, midnight, other users, pruning, 7 days of silence), the offline queue and its sending, durations, presets, the tile's layout and taps (Undo's 800 ms), the complications, the ninja, every language's `strings.xml` (`WearStringsTest`) | `wear/src/test/...` (`gradle -p wear testDebugUnitTest`) | build-wear |
| Every Wear screen and state rendered on a round watch (what it says, TalkBack's labels, its taps) | `wear/src/test/.../ui/WearScreensTest.kt` → `build/wear/renders` (artifact `wear-renders`) | build-wear |
| Nothing in the list behind the edge button with the list at its top (the room under the hero reaches the screen's bottom), on the large round watch and the small one (four heroes there wait on a design call) | `wear/src/test/.../ui/EdgeClearanceTest.kt` | build-wear |
| The Wear release build (R8) starting cold and drawing its first screen, home and back, its tile added by the debug surface and built by `TimerTileService`, cold again: no crash, ANR or R8 symptom | `tools/check_wear_launch.sh` | wear-smoke (API 33 Wear emulator) |
| The Wear app stays out of the phone and F-Droid builds | `test/lint/store_sdk_boundary_test.dart` | unit-tests |

Needs a device (the design's spikes): WatchConnectivity delivery and order on reconnect, the iPhone drain from a watch wake (spike 1), the expedited job's latency and quota and Data Layer delivery after reconnect (spike 7), `BridgingManager`, and everything on the watches themselves. For Apple Watch: Double Tap, the haptics, Always-On (and the TabView's pages under it), the corner buttons' widths in every language at 41 mm, the stop and start moves' timing, complications on a real face (spike 17), the Smart Stack relevance against the mirrored Live Activity (spike 16), Siri and the Action button, and the watchOS 26 Control. For Wear: a watch paired with a phone (the Data Layer between the two apps, a command's round trip and its verdict, the look, the capability), the tile's dynamic clock and 800 ms debounce on Wear OS 4 (spike 8), the Ongoing Activity on Pixel and Galaxy faces, the haptic primitives, the rotary bezel, and ambient on a real screen.

## The contract changes since the first freeze are additive

**Every change since the contract was first frozen (2026-12-13) adds or narrows; no field was renamed or retyped, and `v` stays 1.** After the independent review (2026-12-14):

- **New refusal reason `unreadable`** (and its string `watch_not_recorded_unreadable`): a command the relay took but the app couldn't read now gets a `refused` result keyed by its own id (a batch's id for a batch), with `kind` as sent. Before, it was dropped with no result.
- **New result field `priorStop`** (phone-internal): the stop a resumed entry had, for a Cancel to put back.
- **`stopAt` / `switchAt` past `at`** are taken as `at` instead of making the command unreadable (a relay clamps a tap from a watch clock ahead of the phone's).
- **`cancelStart` is narrower**: only for a start this watch made, within 35 s of its tap; anything else is refused.
- **`undoStop` is narrower**: a watch's is refused when applied more than 15 min after `stoppedAt`, as well as when tapped then. A Lock Screen or widget Undo keeps the tap-time rule only, since iOS applies it when the app next runs.
- **Pinned timers** (2026-12-20, 5.1.48): the projection's `timer.pins` (`wristUntil` for a watch), started by a `quickStart`'s existing `pin`. An older watch ignores the key; an older phone sends no pins, so a watch shows none.
- **The iPhone's 8-hour reminder** is left to the watch only once the watch has sent a look or a command in the last 7 days, and never with Still on it? set to Never. A watch should send `look` whenever it opens.
