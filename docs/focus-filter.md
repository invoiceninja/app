# The Focus filter

Companion to CLAUDE.md § Sync — non-obvious rules. How a Focus such as Work picks the company the app shows on iPhone, iPad and Mac: the intent that only writes a file, the activation the app applies once, when it switches on its own and when it only offers, the switcher's row, Device Settings, and what needs a real device. The approved design is `~/Desktop/tasks-5.1.49-extras/qs-tile-focus/DESIGN.md` (Part B).

```
Settings → Focus → Work → Add Filter → Invoice Ninja → Acme LLC
   │ (Focus starts / ends)
   ▼
InvoiceNinjaFocusFilter.perform()   app's process, no Flutter engine
   └─ focus.json {v, companyId, name, seq, at}  ──► Darwin "focusChanged" ──► Dart refresh
                                                          ▼
FocusFilterController (filter, handled record)  ◄── focusFilter (reconciled with .current)
   ▼
FocusFilterBanner (in the shell, in front, unlocked) ── switchCompanyGuarded
```

Code: `ios/Runner/FocusFilter.swift` (the intent, `FocusCompanyEntity`, `FocusCompanyQuery`, `FocusFilterHost`), `ios/Runner/FocusFilterCore.swift` (the file, Foundation only, `FocusFilterCoreTests`), `ios/Runner/HomeWidgetsBridge.swift` (`focusFilter`, `focusChanged`), `lib/domain/focus_filter.dart` (`FocusFilter`, `FocusFilterHandled`, `focusFilterStep`), `lib/app/focus_filter_controller.dart`, `lib/ui/features/shell/widgets/focus_filter_banner.dart`, `company_picker.dart` (the row), `lib/ui/features/settings/widgets/focus_filter_section.dart`.

## A Focus filter switches company only through switchCompanyGuarded, silently only when nothing would ask, else by a banner; never a dialog of its own

**The intent never switches anything; the app does, when it is next in front, through the same guarded switch the company picker uses.** CLAUDE.md § Sync makes the pending-outbox prompt non-negotiable, and a Focus starts on a schedule, with the user mid-edit or offline. So:

- **Silently** only when the activation arrived while the app was away (killed, suspended, on the Mac not the frontmost app: `arrivedWhileAway`, the first read of a launch or a change read while not in front; on iPhone and iPad `inactive` counts as in front, since a Focus is often turned on from Control Center pulled over the app) and was never offered **and nothing would ask a question**: no form with unsaved changes (`UnsavedChangesGuard.hasUnsaved`), the AI assistant not making a change, and the outgoing company's outbox empty after one silent `drainOnce` (the drain `confirmPendingOutboxIfAny` itself runs first, only when online). The switch still goes through `switchCompanyGuarded`, which asks nothing then, and a toast says "Switched to Acme LLC for your Focus" with Undo. Undo pauses the filter and switches back, guarded, through the root navigator's context, since the toast outlives the banner (a resize swaps the wide and narrow shells).
- **Otherwise the banner** (`FocusFilterBanner`, a full-width strip with the shell's other strips): "Your Focus is set to Acme LLC", the reason ("Changes in Ninja Personal haven't synced yet.", "You have unsaved changes. Switch asks what to do with them.", "Switch when you're ready." for a change that arrived in front), then Not now and Switch side by side under the text. Switch is `switchCompanyGuarded`, with its usual prompts; a cancelled prompt leaves the banner. Not now pauses the filter.
- **Never a dialog out of nowhere.** The banner's own words are the only thing a Focus change shows by itself; every dialog after that is one the user's Switch asked for.
- **Only in the signed-in, unlocked app.** The banner is mounted in the shell and checks `AuthRepository.appLocked` (the cold-launch lock and the soft lock), the gate deep links wait on, and the app's lifecycle (`resumed`).
- **Asked twice**: the unsaved form and the outbox count are read again after the drain, so a form opened or a change queued meanwhile turns the silent switch into an offer instead of a prompt with nothing in front of it. A change that arrives while a check runs is checked again when it ends.
- The decision is `focusFilterStep` (pure, `focus_filter_test`); the widget paths are `test/ui/features/shell/focus_filter_test.dart` (silent with Undo, unsynced shows the banner and the guarded prompt, in front is offered, already there does nothing).

## The intent only writes a file: no token, no store, no network

`InvoiceNinjaFocusFilter` (`SetFocusFilterIntent`, `@available(iOS 17, macOS 14)`) is compiled into both Runners and never the widget extension. iOS runs `perform()` in the app's process, launching it in the background with no scene when it isn't running, so no Flutter engine starts (the timer intents' rule, docs/timer-everywhere.md). It writes `focus.json` in the App Group (`WidgetFiles.root`, beside the snapshot; iOS file protection until first unlock) and posts the Darwin notification `com.invoiceninja.admin.focusChanged`, which `HomeWidgetsBridge` forwards to a running Dart as `focusChanged`. The system calls `perform()` with the chosen company when the Focus starts and with none (the parameter's default) when it ends.

- **`FocusCompanyQuery`** offers every company the snapshot lists, once each, and never "Current company" (`CompanyEntity` offers that to the widgets; a Focus that follows the active company would do nothing). A company no longer listed keeps its id and the name last written for it.
- **Words**: the title "Switch Company", the summary "Switch to Acme LLC while this Focus is on" (not "Show only": other companies' timers stay on the Live Activity, menu bar and widgets), and the description "Invoice Ninja switches to this company and lists only it in the company switcher. If anything is unsynced or unsaved, it asks first." The tile reads "Invoice Ninja · Acme LLC". Apple tells the app which filter is on, never which Focus, so the app says "your Focus", never "Work Focus".
- **Translations**: the iOS Runner's `Localizable.xcstrings`, every language. The Mac Runner bundles no localizations (one `.lproj` would switch AppKit's own menu items to the user's language beside the English `MainMenu.xib`), so on the Mac these five strings read in English until the Mac Runner is localized as a whole.

## An activation is applied once: seq moves only when the company changes

`focus.json` is `{v: 1, companyId, name, seq, at}` (`FocusFilterCore`). `seq` moves on only when the filter's company changes: a Focus starting, ending, or set to another company. The system calling `perform()` again with the same company, a rename, or the app's reconcile writes no new activation. A company id that isn't a hashid (`^[A-Za-z0-9_-]{1,64}$`), a newer `v`, or an unreadable file is no filter; numbers are bounded (docs/native-tests.md § Anything read from the snapshot or from Dart's state is bounded before it is used).

**What the app did with an activation** is the device preference `DevicePrefKeys.focusFilterHandled` (`FocusFilterHandled`: `{seq, companyId, paused, offered}`, account scope, kept for a returning user): applied (the switch done, or already there), paused, or offered (the banner showed it: it still waits, and is never switched silently, even after a restart). Applied is written only after a switch succeeds (`markApplied` after `switchCompanyGuarded` returns ok, and the controller's session listener when the company becomes the filter's), so:

- **A restart under the same Focus never switches again**: the record covers that activation, and the app restores exactly where the user left off.
- **A crash mid-switch** re-applies once on the next launch, through the same guarded path.
- **A store that didn't load** (`DevicePrefsStore.loadSucceeded` false) can't say an activation was applied, so nothing is switched or offered that launch.
- **Reconcile**: when Dart reads the filter at a launch or a return to the front, the bridge first reads `InvoiceNinjaFocusFilter.current` and rewrites the file if it differs, so a `perform()` the app never got (force-quit, a restart) heals. A real change found that way is a new activation, like any other. The read the intent's own `focusChanged` asks for never reconciles (`reconcile: false`), and neither does any read within 10 s of the intent's write (`FocusFilterCore.isFresh`): the system's record may not have moved yet, and rewriting from it would mint an activation that never happened (the review of 2026-12-21). `record` is one read-modify-write at a time (a lock), since the intent and the reconcile run on different threads.

## Anything the user does on purpose wins until the Focus next changes

A company switch the app didn't make for the filter (the switcher under Show all, a deep link, the command palette, New company, Undo) pauses the filter for this activation instead of being undone: `FocusFilterController._onSession` sees the active company change, same user, to anything but the filter's company, and records `paused`. A switch into the filter's company records `applied`. A session that ends or belongs to someone else records nothing.

- **Paused**: the switcher lists every company and its row reads "Focus filter paused · Turn back on"; nothing is offered until the Focus changes (a new `seq`).
- **Turn back on** clears the record: the switcher narrows again and, if the app is in another company, the banner offers the switch ("Switch when you're ready.", never silent).
- **The Focus ends**: the switcher lists everything again and the app stays in the company it is in (Hillel's call, Q3: it never switches back on its own).
- **A company not in the session** (signed in as someone else, a company since left): the filter does nothing and nothing says so but Device Settings. **One company**: nothing to do; the Device Settings card hides.

## The switcher's row

While the filter applies (its company is in the session and there are two or more), the company switcher (phone sheet and desktop popup, `CompanyPicker`) shows a row on top: "Focus filter on · Showing only Acme LLC · Show all", and lists only the filter's company, plus the active one while a switch to it waits, the target then captioned "Set by your Focus". Show all pauses the filter. Pinned by `focus_filter_test` (the switcher group).

## Device Settings → Focus filter

On the Phone tab beside Siri and Shortcuts (`FocusFilterSection`, search key `focus_filter`), on iPhone and iPad from iOS 17 and the Mac from macOS 14, for two or more companies. It says how to add a filter (Settings, or System Settings on the Mac; there is no public link into Focus settings, so no button and no `App-Prefs:` URL), that the app stays where it is when the Focus ends, and the status: "On now: Acme LLC", "Paused until your Focus changes: Acme LLC", "No Focus filter is on.", or, for a company the user has left, "Your Focus filter names a company you are no longer in. Pick another in your Focus settings."

## Platforms, review and what waits

- **iPhone and iPad** from iOS / iPadOS 17 (the Runner stays at 15; the filter is `@available`), the **Mac** from macOS 14 (`focusFilterSupported` reads `Platform.operatingSystemVersion`; the bridge answers `supported: false` below). Not Android (no per-app Focus API), Windows, Linux or web.
- **Apple review**: public `AppIntents` API, no entitlement, no private URL, no background mode; the App Group and file protection are the widgets' own. Nothing leaves the device.
- **Notification filtering** (`SetFocusFilterIntent.appContext` with `filterCriteria` on the local notifications) is later (Hillel's call, Q5).
- **Running timers** in the outgoing company keep running and stay on the Live Activity, notification and menu bar. **Widgets** pinned to a company keep it; one on Current company follows the switch.

## What needs a real device

1. `perform()` with the app killed (no Flutter engine started, the file written) and suspended (the Darwin notification, applied on resume as "arrived while away").
2. On the Mac: whether the system launches the app (and so its window) to run `perform()` when it isn't running, and the app active versus in the background when a Focus starts.
3. The `current` reconcile after a missed `perform()` (the Focus toggled while the app was force-quit and the phone restarted), and what `current` returns with no filter on.
4. A scheduled Focus starting while the app is in front shows the banner, not a switch.
5. The Settings sheet: whether the system shows the intent's description under the option, and how a company name longer than 25 characters truncates.
