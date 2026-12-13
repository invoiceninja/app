# Android launch smoke

Companion to CLAUDE.md § Integration tests. What CI's `android-smoke` job (`.github/workflows/ci.yaml`) does to the Android release build on an emulator, what each step proves, and how to read a red run. The script is `tools/check_android_launch.sh`.

## CI launches the store release APK on emulators and fails on any crash, ANR, R8 symptom or blank screen

`android-smoke-build` builds the store graph's release APK for x86_64 (`flutter build apk --release --target-platform android-x64`), so R8 runs with the same keep rules as the Play build; it is debug-signed, as `build-android` is, because `key.properties` is absent. `android-smoke` then installs it on a `google_apis` x86_64 emulator at API 34 and API 36 (reactivecircus/android-emulator-runner, KVM) and runs the script. No secrets.

It is the one place CI starts the Android app. Before it, a crash at launch was first seen by users: the compile gates prove only that the APK builds. It exists for changes to how the app starts — the shared engine (`AppEngine.kt`), the timer notification's drain launch, R8 keep rules, `enableEdgeToEdge()` — none of which a unit test can run.

Every step fails on:

- a dead or restarted process (`pidof` against the pid the step started with);
- the system's record of a crash for the package: `AndroidRuntime: Process: com.invoiceninja.admin`, `ANR in com.invoiceninja.admin`, a native tombstone (`>>> com.invoiceninja.admin <<<`), an `am_crash` / `am_anr` event, and at the end `dumpsys activity exit-info` reasons `CRASH`, `CRASH_NATIVE`, `ANR`, `INITIALIZATION_FAILURE`;
- in the app's own log lines (every pid it had, from `Start proc`), `FATAL EXCEPTION` and what R8 leaves when it strips or renames something reached by name: `ClassNotFoundException`, `NoClassDefFoundError`, `NoSuchMethodError`, `NoSuchFieldError`, `AbstractMethodError`, `IncompatibleClassChangeError`, `Didn't find class`. Dart's lines (tag `flutter`) are left out of this check — Dart has a `NoSuchMethodError` of its own — and its errors are printed as a warning at the end instead;
- a screen that is one colour between the system bars (a raw `screencap`, sampled): the app never drew, or an adopted engine drew to no surface.

## What each step proves

1. **Cold launch** — after a force-stop, alive 25 s later and drawn. The R8 build loads every plugin, boots Dart and opens the store.
2. **Configuration changes and the background** — a rotation, which `MainActivity` handles itself (`configChanges`), so the process and activity stay; then bold text (`font_weight_adjustment`), which is not in `configChanges`, so the activity is recreated: the new one must adopt the engine, never destroy it (`AppEngine.activityGone(changingConfigurations = true)`). The step compares `dumpsys activity top`'s `Local Activity` hash to show the recreation happened, and fails if AppEngine logged its destroy line meanwhile. Then Home and back, same process.
3. **The timer notification's Stop, into a cold process** — after a force-stop, the Stop button's own broadcast (`TimerActionReceiver`, action `com.invoiceninja.admin.timer.STOP`, `timers` = `[]`) with nothing queued, so no drain; then the drain itself, `TimerDrainService` started as the receiver starts it when a Stop is queued. That boots Dart with `--timer-drain` and no UI (`lib/app/background_launch.dart`); signed out, Dart answers `drainCommands` at once and the service gives the engine back. Fails if the system refused the foreground service, if the service runs past 60 s or reaches its 40 s boot budget (Dart never answered), or if the app's activity was started.
3b. **The reminders' boot receiver, into a cold process** — `flutter_local_notifications`' `ScheduledNotificationBootReceiver` runs after every reboot and every update (`BOOT_COMPLETED`, `MY_PACKAGE_REPLACED`), reads the scheduled reminders back from its SharedPreferences with GSON and sets their alarms again (docs/tracking-reminders.md). The step sends `MY_PACKAGE_REPLACED` to a stopped app twice: with nothing scheduled, then with one "Start tracking?" planted in `shared_prefs/scheduled_notifications.xml` as the plugin saves it (zoned UTC, inexact, three buttons, in 2099). Each must run with no crash, no UI and no Flutter engine (no `flutter` or `AppEngine` lines). With the reminder, the app must hold an alarm again afterwards (the force-stop cleared every alarm, so it is the receiver's): proof that GSON still reads the schedule after R8. Root sends the protected broadcast and plants the file.
3c. **The Wear OS relay** (docs/watch-apps.md) — after a force-stop, `WatchCommandReceiver` (root, not exported) given a junk command and a well-formed one for a signed-out phone, `com.invoiceninja.admin.watch.COMMAND`, each in a cold process: both refused, each proven by the relay's own `WatchRelay: Watch command malformed` / `wrongUser` line (and failing on CI when root is missing, since the receiver can't be reached without it), each reply broadcast to the store plugin's `WearRelayReceiver` (a send to a node that isn't there), no UI. Then the store build's Data Layer listener (`store_services.WearListener`) started with the app in front (Android refuses a background start from the shell; Play services, which binds it for real, is exempt), which loads the Wearable classes after R8. The expedited `WatchDrainJob` a queued command schedules needs a signed-in projection and is not reached; its JVM tests and step 3's drain cover the engine it borrows.
4. **Relaunch** — a normal launch into the process the drain left, whose engine it destroyed, so the activity makes a new one. Then a drain started and the app opened 2 s into it: the activity adopts the drain's running engine, the drain ends without destroying it, and the app draws.
4b. **The widgets and the timer notification, from the files** — each widget provider's `APPWIDGET_UPDATE`, the rollover and the widget's Stop with nothing to name, each into a cold process; then a signed-in snapshot made from `test/fixtures/home_widgets/v1_timer.json`, written into the app's `no_backup/home_widgets` as its own, a `TICK`, and `dumpsys notification` must list the running notification (7301); then its Stop for that timer, and the stopped card (7302) must follow. That Stop is a bare broadcast, which Android 12+ won't let start the drain's foreground service (a tap's PendingIntent would), so it must stay queued with no crash; then, with the app exempt from battery optimization, the same Stop must start the drain and see it end. The files go again after. Robolectric draws and posts the same on the JVM; this is the R8 build on a real Android, the Live Update included on API 36 (`docs/native-tests.md`).
5. **Exit records** — `dumpsys activity exit-info` for the package lists no crash.

Each step prints an `ok:` line, as the Windows tray smoke does; `summary.txt` collects them.

## A new way the Android app starts gets a step in the script

A new service, receiver, launch argument or `Application` hook is a start the activity's launch never exercises — the drain launch was one. Give it a step in `tools/check_android_launch.sh` that starts it the way the system will (an `am` command against the component, with root if it is not exported), guarded by `has <Component>` so older builds still pass, with its own `ok:` line.

## A step whose components a build lacks is skipped, not failed

The script reads the APK's manifest with `aapt2`. A build with no `TimerActionReceiver` (main before the Android Live Update) skips steps 3 and 4's drain parts with a `note:` and runs the rest, so the job is green on any branch.

## The drain is started through adb root, because nothing outside the app may start it

`TimerActionReceiver` and `TimerDrainService` are not exported, so only the app's own PendingIntents reach them. `adb shell` runs as the shell user, which the system refuses; root may start a non-exported component, and is exempt from the background foreground-service limits. Hence `google_apis` images (where `adb root` works), never `google_apis_playstore`. Without root the drain steps are skipped with a warning.

## Reading a red run

Each API level uploads `android-smoke-api<level>`: `logcat.txt` (main, system, crash and events buffers, threadtime), a screenshot per step (`01-cold-launch.png` … `06-adopted.png`, plus `failure.png`), `exit-info.txt` and `summary.txt`. The failing step's `::error::` names what it saw, and the log prints the app's last 150 lines.

A library that logs a matching line harmlessly (a `ClassNotFoundException` it catches while probing for an optional class) is allowed by setting `ANDROID_SMOKE_ALLOW` — an extended regex of lines to ignore — on the job's step in `ci.yaml`, with a comment saying why. Never widen it to a whole exception name. `ANDROID_SMOKE_SETTLE_SECONDS` (25) and `ANDROID_SMOKE_DRAIN_LIMIT_SECONDS` (60) set the waits.
