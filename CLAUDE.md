# Invoice Ninja — Flutter App (rebuild)

This is a clean-room rebuild of `/Users/hillel/Code/admin-portal`. Read this file before changing anything substantial.

**This file is an index of rules, not a record of investigations.** It loads into every session, so `test/lint/claude_md_size_test.dart` caps it. When you learn something worth keeping:

- **The rule goes here** — one bolded sentence, enforceable on its own, as a bullet under the matching `##` / `###`, ending `→ docs/<file>.md`. No `§` after the path: the doc carries a `##` heading worded like the bullet, so grep for it there.
- **The evidence goes in that doc**, under that heading — the mechanism, the SDK/server source that explains it, the measured numbers, the failure it shipped as, the test that pins it.
- **Nothing here runs past ~4 lines** (the lint caps a line at 800 characters). A paragraph that is neither a rule nor a recipe carrying a value you need while typing belongs in a doc, leaving its rule behind as one sentence.
- **If no doc fits, create one named for the question it answers** (`docs/touch-targets.md` — never a grab-bag name, never just the section's name). Open it with `Companion to CLAUDE.md § <Section>. <what lives where>` and add its line to `docs/README.md`.
- **A topic line here ("Picker behaviour (...) → `docs/pickers.md`") stands for several rules: that doc's `##` headings are the rules, one each. Read the doc before working in that area.**
- **The Quick Index is short on purpose.** Add a row only for a symptom no row covers; the full table is `docs/README.md` § Symptom index.

Citations elsewhere in this repo read `CLAUDE.md § <Section>` or a bare `§ <Section>`. **Never rename a heading** — the lint resolves every citation against the headings in CLAUDE.md, `docs/` and the root `*.md` files. Every `##` section here still exists, even where its body is one line and a pointer.

## What this app is

A multi-platform Invoice Ninja admin client. Replaces the Redux-based admin-portal with three goals:
1. **Page-by-page data loading** — never `per_page=999999`.
2. **True offline editing** — every change lands in a local mutation outbox and syncs when online.
3. **No Redux** — plain Flutter state management.

Plus two non-negotiables carried from admin-portal:
- App restart restores exactly where the user left off (route, company, filters).
- Multi-company support.

## Quick Index

| When you're doing… | Look at |
|---|---|
| Adding an entity, or the Documents list (no create screen) | § Adding a new entity · `docs/adding-an-entity.md` · `docs/documents-list.md` |
| A settings screen, or anything in the visual invoice designer | § Settings screens · `docs/settings-screens.md` · § Visual invoice designer · `docs/invoice-designer.md` |
| A form field: Enter-to-save, keyboard, autofill, a negative amount on touch | § Forms · `docs/form-fields.md` · `test/lint/field_input_types_test.dart` |
| A picker: won't close on touch / back, a dead empty box, a locked Client / Vendor, assignees | `docs/pickers.md` · `docs/popup-dismissal.md` · `lib/ui/core/widgets/entity_picker_field.dart` |
| An overflow / `MenuAnchor` menu: which icon, or Android back not closing it | § Design system (v2) · `docs/popup-dismissal.md` |
| Money, dates, parsing, or invoice / quote / credit totals math | § Strict rules · § Forms · `docs/sync.md` (rounding scale) · `tool/totals_oracle.php` |
| Buttons that stack or stretch, spacing tokens, a blank or tall toast | § Design system (v2) · `docs/buttons-and-spacing.md` · `docs/toast-messages.md` |
| A risky action's confirmation, or a sign-out / session-ending surface | § Action confirmations · `docs/adding-an-entity.md` |
| A shortcut that needs a click first, a macOS beep, a `G`-leader jump | `docs/keyboard.md` · `lib/domain/leader_shortcuts.dart` |
| Sync / outbox / 400–422 behavior, or a hosted real-time push | § Sync — non-obvious rules · `docs/sync.md` · `docs/realtime-updates.md` |
| Bundled vs per-entity data loading | § Data loading — bundled vs per-entity |
| Architecture, write pipeline, project layout | § Architecture — at a glance · `docs/architecture.md` |
| A Drift schema change, or a device preference (which needs none) | `docs/migrations.md` · `docs/device-preferences.md` |
| The sidebar: count badges, menu order, the pinned Settings / Outbox rows | § Sidebar counters · `docs/sidebar-and-shell.md` · `lib/domain/sidebar_menu.dart` |
| An entity list's columns, status tabs or State filter | § List columns · § List status tabs · § List state filter · `docs/entity-lists.md` |
| A report, its date field, grouping, or chart | § Reports · `docs/reports.md` |
| A dashboard panel, hiding empty ones, the `+` create sheet | § Dashboard panels · `docs/dashboard-panels.md` · `lib/domain/quick_create.dart` |
| Tasks: a layout view, the kanban board, a booked-but-not-started task | § Tasks layout view · `docs/tasks-views.md` · `docs/task-scheduling.md` |
| The Apple Watch or Wear OS app: what it is sent, its commands, the relays | `docs/watch-apps.md` · `lib/domain/home_widgets/watch_state.dart` |
| Content too wide for its pane: filter bar, tab strip, Tasks header, FAB over a list | `docs/pane-width-and-overflow.md` · `lib/ui/core/utils/fab_clearance.dart` |
| A foldable / iPhone Duo: fold, unfold, book posture, a dialog's side of the fold | `docs/foldables.md` · `lib/ui/core/fold_geometry.dart` |
| A billing-doc edit screen, or its History tab | `lib/ui/features/billing_shared/edit/billing_doc_edit_layout.dart` · `BillingDocType` · § Document version history |
| A list row: one tap target, zero vs dash, screen-reader action, pull-to-refresh | `docs/row-actions-and-values.md` · `docs/pull-to-refresh.md` · `lib/ui/core/list/cell_slot.dart` |
| A record screen's layout, comments, activity rows, a `Viewed` pill | § Detail screens · `docs/detail-screen-layout.md` · `docs/comments-and-activity.md` |
| A contact reading `(no name)`, invitations, Email History | `docs/contacts-and-invitations.md` |
| Localization / Transifex, a string showing `&#39;` or a raw `:placeholder` | § Localization · `docs/translated-string-rendering.md` |
| Email-template `$variables` as chips | `docs/template-variables.md` |
| A markdown / notes / terms field, edited or read-only | § Rich text editing · `docs/rich-text-editing.md` |
| The help panel, a `?` or F1, a link into the user guide, a help topic id | § In-app help · `docs/in-app-help.md` · `lib/domain/help/help_topics.dart` |
| Cross-checking admin-portal / React / the server, probing the demo API | § Reference points · `docs/probing-the-demo-api.md` |
| A self-hosted server's TLS certificate the device refuses | `docs/trusting-a-self-hosted-certificate.md` |
| Setup: entitlements, dev login, Google Sign-In IDs, app icons | `docs/setup.md` |
| Release builds, Sentry DSN, iOS archive, F-Droid, stores | `docs/setup.md` § Release builds with Sentry · `docs/fdroid.md` · `docs/store-deployment-setup.md` |
| Release notes, What's New, the first-run Welcome / setup | § Release Notes · `docs/release-notes.md` · `docs/whats-new-dialog.md` · `docs/first-run-welcome.md` |
| CI workflows, perf benchmarks, integration tests, native (Swift / Kotlin / C++) tests | `.github/workflows/_test.yaml` · `docs/performance-tracking.md` · `docs/integration-tests.md` · `docs/native-tests.md` |
| Server-side filter gaps / required API changes | `BACKEND.md` |
| A runtime error or a stale outbox row | § Diagnostics log · `docs/diagnostics.md` |
| Desktop window state, the title bar, its drawn buttons | `docs/desktop-window-state.md` |
| Deep links, App Links, a file shared into the app | § Deep links · `docs/deep-links.md` · `APP_LINKS.md` · `docs/sharing-files-into-the-app.md` |
| Running on the web | § Web · `docs/web-platform-differences.md` |
| Tap-to-call / SMS on a phone number | `docs/tap-to-call.md` |
| Tap targets, row heights, list density, a keyboard over a field | `docs/touch-targets.md` · `docs/list-density.md` · `docs/sidebar-and-shell.md` |
| An open upstream (Flutter / pub) bug workaround | `docs/upstream-workarounds.md` |
| What's built vs what's left | `FEATURES.md` |
| Anything not listed here | `docs/README.md` § Symptom index, the full table |

## Strict rules

Rules that turn into bugs or CI failures if forgotten. Read this block first.

- **No Redux. No bloc. No Riverpod.** `ChangeNotifier` only. Tempted to add one? Talk to the team first.
- **No `per_page=999999`.** Lists fetch one page at a time (50 rows default): the ViewModel calls `repo.ensurePageLoaded(N)` near the scroll edge, the repo writes the page to Drift, the UI reacts via the watch stream. A CI lint grep-fails the build if the literal appears in `lib/`.
- **Money is `Decimal`, never `double`.** Enforced by a CI test (greps entity models).
- **Date-only is the custom `Date` type; `DateTime` is for timestamps only.** Mixing them silently breaks invoice math.
- **Drift is the only thing the UI reads from.** The network writes to Drift; the UI watches Drift. Never read API responses straight into UI state. (Online-only: DocuNinja → `docs/docuninja.md`; in-person card payments → `docs/in-person-payments.md`; template gallery → `docs/template-gallery.md`; the help panel, online-first → `docs/in-app-help.md`; meetings from the device's calendar, in memory → `docs/device-meetings.md`.)
- **Schema changes need a forward Drift migration.** Bump `AppDatabase.schemaVersion`, add an `onUpgrade` step, re-dump and re-generate the schema, extend the matrix test — and **never re-squash or overwrite a shipped `drift_schemas/drift_schema_v*.json`**. → `docs/migrations.md`
- **A device preference is a `DevicePrefKeys` entry, never a `nav_state` column or a schema change — its `PrefScope` decides whether a sign-out forgets it, and its controller follows `DevicePrefsStore`, so there is no reset hook to wire.** → `docs/device-preferences.md`
- **Every `onUpgrade` step runs inside its one `transaction()` and must be safe to run twice — `_addColumnIfMissing`, never a bare `m.addColumn`.** → `docs/migrations.md`
- **Opening, resetting and recovering the store** (a failed open destroys it only when a fresh store fixes it; a reset quarantines and salvages once; one process per store via `holdStoreLock`; WAL and `AppDatabase.durably`; a cipher bump must open an old store; a new key goes somewhere new only before a store exists) → `docs/migrations.md`
- **On Linux every secure-storage call goes through `LinuxSecretStorage`, which leaves the plugin for the host keyring only in a sandbox that may reach it, only where no store's key can be stranded, and only after a marker records the switch; the keyring screen is never a dead end.** → `docs/flatpak.md`
- **Every new table is classified durable / anchor / cache in `kTableRetention`** — repair may drop only cache tables. → `docs/migrations.md`
- **Auth user data flows in through `/refresh`, not `GET /users/{id}`** (412-gated). `_persistAndActivate` upserts each `data[N].user` into `users` on every login/refresh; `auth.refresh()` is a full session snapshot, not for incidental work — never call `UsersApi.get` from incidental paths.
- **A synced preference is a `flutter_` key written through `patchSettings`, which keeps it in `company_user.flutter_settings` (or `settings`, on a server before 5.14.1) — never in React's `react_settings`.** → `docs/user-settings-storage.md`
- **Every write goes through the outbox; the few synchronous UI flows that can't queue are listed, each with its reason.** Repositories never call mutation endpoints directly. → `docs/architecture.md`
- **An invoice line never stands for two tasks or two expenses — the server links each to its invoice only through a line's own `task_id` / `expense_id`, re-linked on every save — so a grouping splits lines or heads them, never merges them.** → `docs/invoice-task-lines.md`
- **Every list query is scoped by `company_id`.** Use `CompanyScopedDao`; bypassing it fails a lint check.
- **Idempotency keys are stable across retries** — generated with the outbox row, reused on every retry.
- **Format money / dates / addresses through `Formatter`** (`lib/utils/formatting.dart`). `Formatter.money(amount, clientCurrencyId: ...)` runs the per-client → company currency cascade + Euro override; `Formatter.date(date.toIso())` honors company `date_format_id`. Never render `Date.toIso()`, `DateFormat`, or `MaterialLocalizations.formatMediumDate` directly — `toIso()` is for storage/API/Drift keys only. Build the `Formatter` once per screen via `services.formatterFor(companyId)` and pass it down. Parse user input via `parseDecimal(input, useCommaAsDecimalPlace: ...)`.
- **No `vm.<entityName>` / `vm.<entityName>s` aliases on list/detail VMs.** Use `vm.item` (detail) / `vm.items` (list), on the generic bases.
- **Imports are `package:admin/...` inside `lib/`, never relative** — `export`s and both branches of an `if (dart.library.io)` seam included; `test/lint/package_imports_test.dart` is the gate. **A test importing a test helper stays relative by design — don't "fix" it**; only a relative path into `lib/` is banned there. → `docs/architecture.md`
- **`lib/data/**` must not reach `lib/ui/**`, not even transitively.** → `docs/architecture.md`
- **CI runs in UTC; the dev machines here don't.** A fixture whose expectation depends on a calendar day or wall-clock time sits in the ~11:00–13:00 UTC band (the same local day from UTC−11 to UTC+10); `DateTime.toLocal()` is the trap (grep `_isoDay` for the live case). Check with `TZ=UTC flutter test <file>` before pushing.
- **Don't run integration tests locally unless the user explicitly asks** — they take over the foreground app and interrupt the session. Never run them on your own initiative; CI runs them. On-request procedure: `docs/integration-tests.md`.
- **`FEATURES.md` is the parity tracker — keep it current, by hand.** It compares React (`/Users/hillel/Code/react`), Flutter v1 (`/Users/hillel/Code/admin-portal`) and this rebuild; a PR that finishes a feature flips its Flutter v2 cell in the same PR (no precedent: `—` / `—` / `✅`; scaffolded: 🟡). Legend: ✅ done, 🟡 partial, ❌ not implemented, — N/A.
- **Store SDKs (Google Sign-In, in-app purchase, in-app review, Sentry, Stripe Terminal, ML Kit, Credential Manager, the Wear OS Data Layer) are imported only from `packages/store_services`, never from `lib/` or the root pubspec — the F-Droid build swaps that package for its FOSS twin.** → `docs/fdroid.md`
- **DocuNinja talks only through `DocuNinjaClient` (`api.docuninja.co`, its own token); its IN-side handshake passes `unauthorizedIsAnswer`, so no DocuNinja 401 ever ends the IN session.** → `docs/docuninja.md`
- **A passkey is offered only where `PasskeyReadiness` has proven it works on this device against this server, and no OS sheet opens on options `allowsCeremony` refuses — a failed ceremony costs a lockout strike or orphans the credential, and the app ships before the server and hosting changes it needs.** → `docs/passkeys.md`
- **A file part is made only by `UploadSource.toMultipartFile`, which sends a photo without its GPS location (`photoBytesToSend`); metadata it can't make sense of is sent exactly as it is, and the user's own file is never changed.** → `docs/photo-location.md`
- **ML Kit lives only in `packages/store_services/android`, which `prepare_foss.sh` removes before F-Droid's scan.** → `docs/receipt-ocr.md`
- **The Wear OS app is its own Gradle build in `wear/`, store only, with the phone app's id and key — never included by `android/settings.gradle.kts`, deleted by `prepare_foss.sh`, every command it builds checked in its tests by the phone's own `WatchRelayCheck`.** → `docs/watch-apps.md`
- **Stripe Terminal's consumer keep rules reach R8 only through the filtered copy built in `android/app/build.gradle.kts`** — they keep Kotlin, Play Services and more whole, which held Play's DEX optimization at 13%; a Stripe bump re-checks the filter. → `docs/android-code-shrinking.md`
- **The F-Droid APK is built only by `fdroid build` running `tools/foss/com.invoiceninja.admin.yml` in F-Droid's digest-pinned image, signed only by the dedicated F-Droid key, and published only after a varied rebuild matches it.** → `docs/fdroid.md`
- **Flatpak: built by Flathub from the release tag on the FOSS graph; the Linux app ID is `com.invoiceninja.InvoiceNinja` but the keyring ID stays `com.invoiceninja.admin`.** → `docs/flatpak.md`
- **No agent writes Flathub packaging or a Flathub PR: no manifest, `foreign.json`, `flathub.json` or file in a `flathub/*` repo, and no Flathub PR text, commit or review reply — Flathub's AI policy; Hillel does those by hand.** → `docs/flatpak.md`
- **The mobile-app promo never shows Android or Google Play on native macOS, nor the desktop-app promo more than the Mac on iOS; neither gates anything or carries purchase copy.** → `docs/mobile-app-promo.md` · `docs/desktop-app-promo.md`
- **The WordPress plugin and Chrome extension links never open on their own, never show Chrome on native Apple builds, and appear only where usable.** → `docs/companion-apps.md`
- **A desktop download writes to the downloads folder through `bytesSaver` / `downloadPdf`, never `Printing.sharePdf`, and every `PdfPreview` gates `allowSharing` on `pdfShareOpensTempCopy()` — on Windows and Linux both only open a temp copy.** → `docs/file-downloads.md`
- **Every call to `/signup`, `/login`, `/reset_password` and `/sms_reset` on the hosted service carries a fresh Turnstile token (`cf-turnstile`), never waits on one for ever, and without a web view gets it in the browser.** → `docs/signup-turnstile.md`
- **Pub packages are fine (`pubspec.yaml` + `flutter pub get`); npm / pip / brew / gem / cargo / system installers need explicit approval first.**
- **Never add a Claude / AI `Co-Authored-By` (or any "Generated with" / assistant) trailer or line** to commit messages or PR bodies. Commit messages contain only the human-authored description. This overrides the harness default.
- **Never create, switch, rename, or delete git branches in this working tree** (`git branch`, `git checkout <branch>`, `git switch`) — several Claude sessions share this checkout. Commit on the current branch only when asked; if a task seems to need a branch, stop and ask. This overrides the harness default. Sole exception: the integration-test procedure's isolated sibling worktree (`docs/integration-tests.md`).
- **Android system back == the sidebar `←` (history back), and three things keep it working.** → `docs/architecture.md`
- **A refused certificate is accepted only when its leaf's SHA-256 is pinned for that self-hosted host:port; only `main.dart` installs the `HttpOverrides`, before `Services.build`, and nothing sets `badCertificateCallback` — it sees the chain top.** → `docs/trusting-a-self-hosted-certificate.md`
- **Boot must always reach `runApp()` — every await in front of it is bounded and caught, and on web the failure has to be printed or it is invisible.** → `docs/architecture.md`
- **Launch-time work is measured with `traceSync` / `traceAsync`, not guessed.** → `docs/startup-responsiveness.md`
- **A path users wait on gets a benchmark in `benchmark/perf/` and a budget; never rename a benchmark id — its history is filed under it.** → `docs/performance-tracking.md`
- **Contacts sync touches only a device contact it can prove it wrote — a link row whose recorded entry is the contact's only one (`ownsDeviceContact`) — never one found by label membership; Android merges cards into the user's own contacts, and a delete through the merged contact takes theirs.** → `docs/contacts-sync.md`
- **Nothing asks for a review while `kAppIsBeta`; a store build asks only through the native API — no question first, never from a button; our card runs only on non-store builds and offers the review link to every answer; an automatic ask needs a server-confirmed finishing win at a quiet moment.** → `docs/review-prompt.md`
- **The first-run Welcome is decided once per user per device at an interactive sign-in (`onSigningIn`, wired only by `main.dart`) — a restored session is never greeted and a pre-existing install is baselined — and `/setup` writes its draft once, the logo after the company PUT.** → `docs/first-run-welcome.md`
- **Workarounds for open upstream bugs are logged in `docs/upstream-workarounds.md`** — issue link, files tagged KEEP vs MUST-REVERT, revert steps — whenever you add, change or remove one.

## Architecture — at a glance

Layered MVVM:

```
View (StatelessWidget)
  └─ ViewModel (ChangeNotifier)
       └─ Repository (single source of truth for an entity)
            ├─ Drift database (local state, watched by streams)
            ├─ Outbox (mutation queue)
            └─ Service (HTTP client → /api/v1/...)
```

- **DI**: `Services` (`lib/app/services.dart`) — singleton bag built once in `main.dart`, exposed via `Provider<Services>.value`. Screens read via `context.read<Services>()`; ViewModels take repos by constructor injection.
- **State**: `ChangeNotifier` + `ListenableBuilder`. No Redux/bloc/Riverpod.
- **Models**: `freezed` + `json_serializable`. API DTOs in `lib/data/models/api/`, domain models in `lib/data/models/domain/`.
- **Persistence**: Drift — SQLCipher on native (per-install key `invoiceninja.db.key.v1` in `flutter_secure_storage`), unencrypted drift WASM on web; split behind `lib/data/db/database_opener.dart`. Tests: `NativeDatabase.memory()`. See `docs/architecture.md`, § Web.

See `docs/architecture.md` for the offline-first write pipeline (Drift→outbox→drain→apply, with `tmp_<uuid>` + `id_remap` for offline creates), the on-disk project layout, and the full coding-conventions checklist.

- **A phone's list ⇄ record move is `MasterDetailLayout`'s one controller; on touch a pane's root page moves itself only in a pane already open.** → `docs/page-transitions.md`
- **The five billing documents share one edit layout (`BillingDocEditLayout`) and one view-model base (`BillingDocEditViewModel`); a difference between them is a `BillingDocType` value or a `BillingDocEditSlots` entry, never a copy.** → `docs/architecture.md`
- **A home-screen widget reads only the app-written snapshot (no token, no network, no Dart), and its taps are deep links through the trampoline.** → `docs/home-screen-widgets.md`
- **An Android widget draws one layout per size the launcher lists, never cuts an amount, and on the lock screen shows no money or names.** → `docs/home-screen-widgets.md`
- **The only write a widget makes is a queued command that only the app's own code can create (never a URL), applied by the app through the outbox — a Stop at the time of the tap, a Start through the task's own start once the app has opened on it.** → `docs/home-screen-widgets.md`
- **Every session end leaves the widget snapshot signed out, after cancelling any pending write.** → `docs/home-screen-widgets.md`
- **The timer outside the app reads only the snapshot's `timer` block, which names only the user's own timers; a start from outside the app runs only as a quick start the app worked out in advance.** → `docs/timer-everywhere.md`
- **Siri and the Task Timer Control queue commands from the snapshot alone, and name a task only with Show names.** → `docs/timer-everywhere.md`
- **The Quick Settings tile decides from the snapshot alone, queues only the notification's Stop or a tile quickStart, and names a task only while the phone is unlocked.** → `docs/timer-everywhere.md`
- **Android has one Flutter engine (`AppEngine`): `MainActivity` adopts it and the timer notification's drain borrows it, and a launch for the drain (`--timer-drain`) holds every foreground request and the UI behind `ForegroundGate` until the app is opened.** → `docs/timer-everywhere.md`
- **A watch app reads only the projection Dart builds, relayed verbatim, and holds no token; it writes only queued commands, which the relay checks for shape and Dart for meaning, and a refused one comes back to the watch with its span.** → `docs/watch-apps.md`
- **The Apple Watch app is a companion target whose logic is Foundation-only (`ios/WatchCore`, `swift test` and the watchOS Simulator); its targets come from `tools/add_watch_app_target.rb`, each pinned to `SUPPORTED_PLATFORMS = watchos watchsimulator` or the Runner's build compiles it for iOS.** → `docs/watch-apps.md`
- **The menu bar timer (Windows: the taskbar's; Linux: the system tray's) draws what Dart sends and shows only the user's own timers; a choice carries the entry it was made about, a locked app names nothing, and closing the window hides the app only while the icon shows (Windows, Linux: while a timer runs).** → `docs/menu-bar-timer.md`
- **The tray ninja is the Mac's drawing at the logo's proportions, drawn in Dart and handed over as pixels; it moves only when something happens, as the animator's triage has each move at each size.** → `docs/menu-bar-timer.md`
- **Device search (Spotlight) indexes only with the user's opt-in and never under App Lock; every session end and wipe empties it, and a result opens through `DeepLinkRouter`.** → `docs/system-search.md`
- **A web view on Windows is WebView2 through the pinned `webview_flutter_windows` (`webview_flutter` has none), and every web view surface keeps the same rules on both packages — `HtmlWebView` for a document, `DnEmbedSurface` for the builder.** → `docs/windows-web-view.md`
- **A check that skips work must cost less than the work it skips, and a scan of every row or character runs only when the input can need it — measure both sides with the benchmark that covers the path.** → `docs/performance-tracking.md`

## Design system (v2)

Token-based visual language.

- `lib/app/design_tokens.dart` — **the source of truth** for colors, radii, shadows, type. Read tokens via `context.inTheme.<name>`. **No new color constants** outside `InTheme`. `InRadii` / `InSpacing` are brightness-independent.
- `lib/app/theme.dart` — wires `InTheme.light` / `InTheme.dark` into `ThemeData` (incl. per-component button/shape themes).

- **The accent is user-chosen and may be white: on an accent fill use `onAccent`, never `Colors.white`; accent text uses `accentInk`.** → `docs/accent-colour.md`
- **Muted text (`ink3`) clears 4.5:1 on every ground it is drawn on, in every preset; `ink4` is never for words to read.** → `docs/muted-text-contrast.md`
- **Theme, palettes and custom colours sync as one `flutter_appearance` record: written to the active company, adopted newest-first from all.** → `docs/user-settings-storage.md`

- **The drawn window buttons are the one exception to every shape rule below.** → `docs/desktop-window-state.md`
- **Every decorative animation runs through `InMotion.of(context)`, so reduced motion is zero, and the device buzzes only through `InHaptics`.** → `docs/motion-and-haptics.md`
- **An animation that repeats forever runs only while the app is `resumed` and motion is not reduced — a Wayland window is never told it is hidden, so nothing else stops its frames.** → `docs/motion-and-haptics.md`

- **Always rounded rectangles (`InRadii.r1`–`r3`), never pills; new component themes go in `theme.dart`.** → `docs/buttons-and-spacing.md`
- **A fold resizes the app in place: what moves between breakpoint branches keeps one key, a fold is read only through `fold_geometry.dart`, and every `showDialog` passes `anchorPoint`.** → `docs/foldables.md`

- **Always the vertical `⋮`, never the horizontal `⋯`.** → `docs/popup-dismissal.md`
- **Tooltip delays are `InTooltip` tiers, never a literal.** → `docs/tooltip-delays.md`
- **Touch targets are gated on the platform, not the viewport** — and five traps each silently produce the wrong size (full text of each: `docs/touch-targets.md`):

1. A row floor is `ConstrainedBox(minHeight:)`, never `SizedBox(height:)` — a fixed height slices descenders at large text scale.
2. `VisualDensity.compact` subtracts 8 from an `IconButton`'s explicit constraints (`tightFor(44, 44)` renders 36) — drop the density on touch.
3. `padded` `materialTapTargetSize` (iOS/Android) inflates an `IconButton`'s *layout* to 48 — pass `tapTargetSize: shrinkWrap` (sidebar rows: `SidebarRowIconButton`; hover-revealed buttons too).
4. A `SidebarNavItem`'s `trailing` drives the row's cross axis — cap it to the row's content box, not the target.
5. **A fixed-width slot holding `IconButton`s is sized from the touch branch, and the buttons pinned.**

- **A `MenuAnchor` is not a route, so Android's back has to be wired by hand — use `BackDismissibleMenuAnchor`** → `docs/popup-dismissal.md`
- **Shell and sidebar** (the company switcher is always a control, one safe-area owner and it is the last, the strips pay the top inset and not the screen below, short viewports, the main-menu preference, Settings and Outbox as pinned chrome) → `docs/sidebar-and-shell.md`
- **On touch a create button over a list hides while it scrolls down (`ScrollAwareFab`), never for a screen reader, and is back at the top, the end and over a list too short to scroll.** → `docs/pane-width-and-overflow.md`
- **Content too wide for its pane** (a filter surface that becomes an icon, tab-strip budgets, the Tasks headers, a FAB's `Stack` and bottom inset) → `docs/pane-width-and-overflow.md`
- **A landscape phone is not a small desktop.** → `docs/touch-targets.md`
- **`Ink` is banned (`test/lint/no_ink_widget_test.dart`) — paint a tappable surface on a *local* `Material`.** → `docs/sidebar-and-shell.md`

- **On a narrow viewport nothing above a screen owns a `Scaffold`, so every full-page host must bring its own — and a missing one costs keyboard avoidance, silently.** → `docs/sidebar-and-shell.md`
- **A scroll-controlled bottom sheet passes `useSafeArea: true`.** → `docs/bottom-sheet-safe-area.md`
- **Android is edge to edge on every version: `MainActivity` calls `enableEdgeToEdge()` and boot asks for `SystemUiMode.edgeToEdge`.** → `docs/android-edge-to-edge.md`
- **A scroll view under a `RefreshIndicator` that is handed a `controller:` must ask for `physics: const AlwaysScrollableScrollPhysics()`, or a list shorter than its viewport can never be pulled.** → `docs/pull-to-refresh.md`
- **Every lazy list sets `addAutomaticKeepAlives: false`, a fixed `itemExtent`, or `// lint: allow-keep-alives <reason>`.** → `docs/lazy-list-keep-alives.md`
- **A `ReorderableListView` inside an outer scroll view is wrapped in `ReorderEdgeAutoScroll`, its `onReorderStart` / `onReorderEnd` wired to the handle, or a drag to the edge scrolls nothing.** → `docs/reordering-long-lists.md`

**Buttons and spacing** (evidence: `docs/buttons-and-spacing.md`):

- **Pair related action buttons side-by-side** — Cancel next to the primary, never above it: a `Row` with `SizedBox(width: InSpacing.md(context))` between.
- **In a `Row` or `AlertDialog.actions`, a `FilledButton` / `.tonal` needs `minimumSize: const Size(64, 44)` (`OutlinedButton`: `Size(64, 40)`).** The theme's `Size.fromHeight(44)` is infinite width — it crashes a `Row` and silently stacks dialog actions. A centred single button (`EmptyState`) needs it too, or spans the width.
- **Dialog primaries use `PrimaryDialogAction`** (the override, `autofocus`, the dimmed `↵` Enter hint; `variant:` plain / `.tonal` / `.destructive`). Pass `showEnterHint: false` for a dropdown-only dialog and for a primary that starts disabled — Enter can't reach either.
- **`InSpacing.md` / `InSpacing.lg` are responsive and take a context** (`md` 8 / 12 px, `lg` 12 / 16 px, split at 600): `EdgeInsets.all(InSpacing.lg(context))`, so drop `const` from the wrapping `EdgeInsets` / `SizedBox` / `Padding`. `sm` (8), `xs`, `xl`, `xxl` stay const.
- **Bordered-card form sections pad with `InSpacing.lg(context)`** (`FormSection`, `DashboardCardShell`); column-aligned interiors use it horizontally so cells line up with the section title.

- **Keyboard shortcuts** (discoverability, the one focus node and its keepers, the `G`-leader table, one cap per glyph with the key's printed name) → `docs/keyboard.md`

- **Task status colours resolve through `taskStatusColors`, never an inline parse of `TaskStatus.color`** — `''`, `#fff` and `#ffffff` all mean unset. → `docs/tasks-views.md`
- **List rows and values: one destination per narrow row, a tab row's Number opens like the row, a selecting row toggles wherever it is clicked, a navigation action never reaches an edit screen, an em dash only in a labelled slot, KPI zeros and count-agnostic KPI layouts.** → `docs/row-actions-and-values.md`

- **Never ask `contacts.isNotEmpty` or `invitations.isNotEmpty`; ask `isBlank` / `hasSendHistory` per row** (invitation `key` + `can_sign`, server-typed emails, repeated names) → `docs/contacts-and-invitations.md`
- **Record comments and activity rows** (card gaps, the comments card, the history strip, notes vs comments, Viewed pills, linked rows, the shared activity fetch, tones) → `docs/comments-and-activity.md`

- **A money list's totals line reads `ListTotalsRepository` (server first, a Drift sum where the server lacks the route), never on an embedded or scoped list, never a zero.** → `docs/entity-lists.md`
- **The `/activity` timeline charts only the loaded window, and each count leaves out its own filter (the bars the date range, the chips the categories).** → `docs/activity-timeline.md`
- **The activity cache row is shared with the dashboard card, so a fetch merges into it (never a gap, the fetch owns its span) — never replace it; Load more pages back with the feed's `before` cursor where the server honours it, else grows the window to `kActivityWindowMax`.** → `docs/activity-timeline.md`

- **A screen-reader heading sets both `header: true` and `headingLevel:` (1 for a dialog or sheet title, 2 for a section) — since Flutter 3.47 iOS and Android read only the level, while desktop and web still read the flag.** → `docs/screen-reader-headings.md`

- **Toast strings are normalized centrally by `ToastController.show` — don't hand-guard them, never put a newline in a title (join with `' · '`), and give the context-free `Notify.capture` path a `tr()` string, never a raw server one.** → `docs/toast-messages.md`

## Forms

### Enter to save

Pressing **Enter** in a single-line text field submits the surrounding form. Multi-line fields keep Enter for newlines — never submit from `maxLines > 1`.

Every edit/settings screen wraps its form body in `FormSaveScope` (`lib/ui/core/widgets/form_save_scope.dart`):

```dart
FormSaveScope(
  onSubmit: _onSave,     // same callback the Save button calls
  enabled: canSave,      // same flag — gates Enter while busy/invalid
  child: <form body>,
)
```

Reusable fields (`OverridableTextField`, `ClientEditField`) read the scope themselves. A raw single-line `TextField` reads `FormSaveScope.maybeOf(context)`, sets `textInputAction: TextInputAction.done` and pipes `onSubmitted` to `scope.trySubmit()`; a dialog with one text input wraps its body in `FormSaveScope` too. → `docs/form-fields.md`

- **A labelled field is wrapped in `LabeledField` and keeps its `labelText`: above the box at Comfortable, inside under Compact.** → `docs/form-fields.md`
- **Save stays in the editor only where After Saving says so; an action's save goes to the record.** → `docs/after-saving.md`
- **Editors keep unsaved changes in the encrypted store; a restore only fills the form.** → `docs/unsaved-edit-drafts.md`
- **A focused field never changes its place in the tree on state — vary a wrapper's value, never add or drop it: a remounted `EditableText` opens no input connection, so later keys are lost.** → `docs/form-fields.md`
- **A line with no tax is offered the default line tax, never given it: a tap fills only lines with no tax and no reason for it, and on a saved document only lines the user added or changed.** → `docs/default-line-tax-offer.md`
- **A new record's form puts the caret in its first field to fill, on a pointer device only (`createAutofocus`), never on edit; a picker that takes it leaves its list closed, and a late request waits for the focus to rest above it.** → `docs/create-form-focus.md`

### Empty for blank numeric fields

Numeric fields seeded from a non-nullable `Decimal` render **empty for zero**, not `"0"`: `decimalInputText(value)` for an `EntityEditField`'s `initial:` (never `.toString()`), `Formatter.inputMoney(value, currencyId: ...)` for money (`''` for zero), `Formatter.inputAmount(value)` for a `num`.

### Searchable pickers

Any dropdown past ~20 options **must** support type-to-search.

- **Plain pickers**: `SearchableDropdownField<T>` (`lib/ui/core/widgets/searchable_dropdown_field.dart`).
- **Settings pickers with cascade-override**: `OverridableSearchableDropdownField<T>` — same shape as `OverridableDropdownField`.

A `DropdownButtonFormField` is only for a short fixed enum (~10 items).

- **Picker behaviour** (the whole list on reopen, no `Align` around the popover, the touch variant, the ▾ as a button, empty states, the assignee roster, the create-task sheet, re-picks, locked Client / Vendor rows) → `docs/pickers.md`
- **On native touch nothing closes the options popover but a pick — so every `RawAutocomplete` field sets `onTapOutside`.** → `docs/popup-dismissal.md`
- **Android's back is the other dismissal, and a picker popover is not a route either — wrap it in `BackDismissiblePickerOverlay`** → `docs/popup-dismissal.md`
- **A payment type's name goes through `paymentTypeLabel`.** → `docs/payment-types.md`
- **Inline create goes through `SearchableDropdownField.onCreateRequested` (via the shared `VendorPickerField` / `ExpenseCategoryPickerField` / `ClientPickerFieldWithCreate`), never `footerBuilder` — the footer is unreachable on an empty match.** → `docs/pickers.md`

### Input types

Every text input declares the keyboard, capitalization and autofill its data needs. A soft keyboard never renders under `flutter test`, so `test/lint/field_input_types_test.dart` pins it (`// lint: allow-input-type <reason>` opts out). → `docs/form-fields.md`

- **`signed:` is checked before `decimal:`, so `decimal: true` alone means no minus key.** → `docs/form-fields.md`
- **More input rules** (autofill only on the user's own identity or company, `multiline` is derived, credentials hardened, `autocorrect: false` on identifiers, the shared widgets' parameters) → `docs/form-fields.md`
- **Spell check goes through `LineItemSpellCheck` — a raw `SpellCheckConfiguration()` on a platform with no service throws in debug and draws nothing, and one held from the first build never checks the saved text.** → `docs/spell-check.md`

**Postal code is `text` + `TextCapitalization.characters`, never `number`** — UK / CA / NL / PL codes aren't numeric.


### Template variable fields

Email-template `$variables` render as chips wherever a template is edited, because users read raw tokens as code to replace (invoiceninja/app#139). → `docs/template-variables.md`

- **Template variable rules** (supported variables come from the server engine, chips only where the field can hold them, defaults shown never saved, values exactly from the server, dirty edges, labelled field actions, late defaults) → `docs/template-variables.md`

- **A phone number is reformatted for display only (`formatPhoneForDisplay`); dial, SMS and copy keep the stored text, and any doubt shows it verbatim.** → `docs/tap-to-call.md`
- **A bulk action queues one outbox row per selected record; a field it sets, and any status verb, is written locally first.** → `docs/bulk-actions.md`

### Two-choice fields → radio, not dropdown

A fixed field with two choices (occasionally up to ~4) is a **radio group, not a dropdown** — `OverridableRadioField<T>` on cascade settings, or `OverridableSegmentedField<T>`, which falls back to it when a label won't fit.

### Date and time fields

Single dates and times go through `InDateField` / `InTimeField` (`lib/ui/core/widgets/`): a typed field taking shortcuts (`today`, `+7`, `5/14`; `9p`, `930`) plus a picker icon, committing on blur or Enter and silently reverting on a parse failure. Typed input parses locale-independently; only display follows the company `Formatter`. Reuse `parseDateInput` / `parseTimeInput` (`lib/utils/formatting.dart`) for the shortcuts without the chrome. → `docs/form-fields.md`

- **The placeholder is an "e.g." worked example, never a format pattern.** → `docs/form-fields.md`

**Don't use `showDatePicker` / `showTimePicker` for form fields** — only one-tap *range* filters (`DateRangePickerButton`) still do.

### Receipt OCR

- **Receipt OCR fills only fields that are unedited and blank, never creates or guesses a vendor, and writes the receipt's number to private notes — never Number or transaction reference.** → `docs/receipt-ocr.md`
- **A receipt value that fails its arithmetic is flagged, and a tax that fails is offered with Use, never filled.** → `docs/receipt-ocr.md`

### Business card OCR

- **Business card OCR fills only blank fields unless the user ticks a row to replace a value, never guesses the company or the person, and shows every line it read; F-Droid, Linux, web and desktop show nothing.** → `docs/business-card-ocr.md`

### Splitting an expense

- **The parts of a split always add up to the receipt, to the last digit; the tax is shared by amount only where one rate or one amount covers it all, else asked for; and the parts, each with the receipt, are queued in one transaction but never chained.** → `docs/splitting-an-expense.md`
- **A translation of `expense_split_note` holds no digit of its own — the duplicate check knows two parts of one receipt by the numbers in that line.** → `docs/splitting-an-expense.md`

### Mileage

- **Distance by road asks Apple Maps only on Apple devices, only on a tap, with no location permission, entitlement or key: `CLGeocoder` + `MKDirections` behind `invoice_ninja/mileage_distance`, and only the two addresses go to Apple.** → `docs/mileage-distance.md`

## Settings screens

Most new settings panels look like **Company Details** or **Device Settings**, never User Details: `FormSection` cards inside `SettingsFormShell(sections: [...])`. Skeletons and conventions: `docs/settings-screens.md`.

### Decision tree (5-second routing)

Ask: **"Does this field write to the server (`/api/v1/companies/...` or similar)?"**

- Server `company.settings.*` → **Company Details style** + `CascadeSettingsScaffold` + `Overridable*` widgets.
- Server `company.*` (top-level) → **Company Details style** + `SettingsPageScaffold` + plain widgets.
- Local controller only (theme, locale, biometric, …) → **Device Settings style** + `SettingsScreenScaffold`, no VM.
- Never the user-details `ListTile` shape (anti-pattern below).

Building a *custom* shell (e.g. tabbed like Company Details)? Reach for `SettingsCompanyScopedHost` instead of re-rolling the company-switch listener inline.

### Three styles

- **Cascade-aware** (`company.settings.*`): `CascadeSettingsScaffold` + a one-line `SettingsDraftViewModel` subclass + `Overridable*` fields. Reference: `localization_screen.dart`.
- **Company-only** (`company.*`, or mixed): `SettingsCompanyScopedHost<V>` → `SettingsPageScaffold<V>` + plain fields calling `vm.updateCompany(...)`. **Never `CascadeSettingsScaffold` here** — at client scope it swaps to a VM whose `updateCompany` is a no-op, and edits are silently dropped. Reference: `product_settings_screen.dart`.
- **Device Settings** (no server, no VM): `SettingsScreenScaffold` + `SettingsFormShell` + typed tiles writing to local controllers. Reference: `device_settings_screen.dart`.

### Width cap: every body under `/settings/...` goes through `SettingsFormShell`

Start-aligned, 720 px max (1000 side by side) — including tab bodies inside an `EntityEditScreenScaffold` (gateway edit). Never a raw top-level `ListView`. → `docs/settings-screens.md`

### Anti-pattern: User Details ListView+ListTile shape

No raw `ListView` of bare `ListTile`s — even a single toggle or action sits in a `FormSection`; a `ListTile` wrapped in a typed control widget inside one is fine. → `docs/settings-screens.md`

## Adding a new entity

The generic stack does most of the work. Five framework layers do the heavy lifting — touch them only to extend the framework, never to bend it for one entity:

- `BaseEntityApi<TList, TItem>` (`lib/data/services/base_entity_api.dart`)
- `BaseEntityRepository<TDomain, TApi>` (`lib/data/repositories/base_entity_repository.dart`)
- `BaseEntitySyncDispatcher<TItem, TInner>` (`lib/domain/sync/base_entity_sync_dispatcher.dart`) — wired in the entity's `_wire<Entity>(reg)` function (`lib/app/services_entity_wiring.dart`), no per-entity subclass. Document-bearing entities spread `documentMutationHandlers<TInner>(...)` (`lib/app/services_document_handlers.dart`) into their `customActions` map.
- `GenericListViewModel<T>` (`lib/ui/core/list/generic_list_view_model.dart`)
- `EntityListScreenScaffold<T, VM>` / `EntityDetailScaffold<T>` / `EntityEditScreenScaffold<T, VM>`

`EntityRegistry` (`lib/domain/entity_registry.dart`) is the orchestrator: one entry per entity in `kWiredEntityModules` / `kDisabledEntityModules` (`lib/app/entity_modules.dart`) declares path, route, icon, parent/children, password-required mutations, sidebar metadata, and the four screen builders. Both files are entity-agnostic — adding an entity touches the module specs only.

Contract tests live in `test/data/repositories/_base_entity_repository_contract.dart` — register your entity's fixture in its repository test.

### The 13-step recipe (summary)

1. API DTO (`<entity>_api_model.dart`)
2. Domain model (`<entity>.dart`)
3. Drift table (`<entity>_table.dart`)
4. DAO + `CompanyScopedDao` mixin
5. Service (`<entity>s_api.dart` — plural)
6. Repository
7. List + Detail + Edit ViewModels
8. List + Detail + Edit screens (thin wrappers around the generic scaffolds)
9. Entity module spec in `kWiredEntityModules` (`lib/app/entity_modules.dart`)
10. DI: a `_wireFoo(reg)` in `lib/app/services_entity_wiring.dart` plus one call from `wireEntities()` (document-bearing → `documentMutationHandlers`; bundled → `bundleAppliers`)
11. Branch order in `kBranchOrder` (append-only)
12. Actions + 7 translation keys (entity translation completeness test enforces) — including the mandatory `copyLink` action (`entity_copy_link_coverage_test` enforces)
13. Tests: contract fixture + entity-specific mapper / filter / conflict tests

Step shapes, action helpers (non-standard ones like Invoice `markPaid` via `customActions:`) and the bundled-entity alternative: `docs/adding-an-entity.md`. Mirror Clients and Products.

### Action confirmations

A risky action sets `confirm: true` on its `EntityActionItem` (+ `confirmSubject:`, `isDestructive:` if it destroys data, `confirmMessageKey:` for sharper copy). The switch is Device Settings → Security → **Confirm actions** (`DevicePrefKeys.confirmActions`, on by default). Tag a verb only if it fires a mutation at once **and** is outward-facing, financial or hard to reverse — never one that opens its own dialog or screen (`markPaid`); bulk items stay untagged (`BulkAction.confirm` owns that).

Every surface calls `guardedOnTap(context, item)`, never `item.onTap`; surfaces outside the item model use `showConfirmActionDialog`, which autofocuses **Cancel**. → `docs/adding-an-entity.md`

- **Signing out is the one confirmation the preference cannot switch off, and it goes through `showConfirmSignOutDialog`** → `docs/adding-an-entity.md`

## Sync — non-obvious rules

- Outbox FIFO is **per company, strict global id order** (`OutboxDao.nextReady`). → `docs/sync.md`
- Every outbound request sends `Idempotency-Key: <uuid from the outbox row>`, generated once at row creation and never regenerated — **but the server ignores it, so it does not make a retry safe.** What a re-send may do is `MutationKind.deliverySafety`. → `docs/sync.md`
- Logout / company-switch with active (pending / in-flight) outbox rows **prompts** the user (sync now / discard / cancel) — never silently drops user data.
- **A Focus filter switches company only through `switchCompanyGuarded`, silently only when nothing would ask, else by a banner; never a dialog of its own — its intent only writes a file, and each activation is applied once.** → `docs/focus-filter.md`
- **A change that may already have reached the server goes `unconfirmed` and is never re-sent on its own** — it waits for Check / Resend / Discard and holds back later changes to its record; a write the server accepted is done, whatever fails after it. → `docs/sync.md`
- **A document upload or a comment holds nothing back — no later save of its record, no `/refresh` of the company — because it writes no field of the record (`writesNoRecordField`, and its SQL twin in `OutboxDao`).** → `docs/sync.md`
- **A change queued in a batch waits for the batch's earlier rows (`outbox.batch_id`): it goes once they land and dies if one fails or is discarded — how a duplicate expense's delete waits for its moved receipts.** → `docs/sync.md`
- **A failed (`dead`) change is still unsynced work — every destructive session end must count it.** → `docs/sync.md`
- **Local data is destroyed only by its owners** — wipes through `LocalDataDisposer`, outbox deletes through the sync engine (`test/lint/local_data_disposal_test.dart`) — and `logout` takes a required `LocalDataPolicy`. → `docs/sync.md`
- **A server copy of one record goes through `applyEchoTemplate` / `applyCreateResponseTemplate` — never a bare upsert — so it can't overwrite a newer queued edit.** → `docs/sync.md`
- **A discard abandons the *row*, not the *entity*.** → `docs/sync.md`
- Purge, merge, document deletes, user changes and API tokens need `X-API-PASSWORD-BASE64`, captured by `ConfirmPasswordSheet` into a 5-min cache; **an ordinary delete asks "Are you sure?", never the password**; **an OAuth user is never asked when the company leaves `oauth_password_required` off** (`PasswordCache.isExempt`). → `docs/sync.md`
- **412 Precondition Failed = password-required.** → `docs/sync.md`
- 401 forces `AuthRepository.logout()` and a redirect to `/login` — **unless it is a permission denial** (Laravel's message, or `/ping` still answers → `PermissionDeniedException`, which ends nothing). **Single-flight**: parallel 401s wait on the same logout future. **An involuntary 401's logout keeps local data (`LocalDataPolicy.keep`); only a deliberate sign-out wipes.** → `docs/sync.md`
- **A rejected *company* token fails the switch, not the session.** → `docs/sync.md`
- **A dead token is a 403 ("Invalid token", any case) and ends the session like a 401 — veto, single-flight, `LocalDataPolicy.keep`; every other 403 is a refusal.** → `docs/sync.md`
- **A forced logout logs a WARNING naming the request.** → `docs/sync.md`
- The `x-minimum-client-version` response header is checked on every request; below threshold throws `ClientTooOldException`.
- **A self-hosted server older than `AppVersion.kMinServerVersion` is told once per launch by a warning toast (`ServerVersionNoticeHost`); hosted and an unknown version never are.** → `docs/server-too-old.md`
- 422 validation errors carry `Map<String, List<String>> fieldErrors`. Edit forms surface these inline.
- **409 conflicts** are parked far in the future (1 year) instead of auto-retried. `ConflictResolutionSheet` either re-enqueues a fresh mutation or discards.
- **This server does not 404 for a missing entity — it 400s.** → `docs/sync.md`
- **A soft-deleted record can't be edited; an archived one can.** → `docs/sync.md`
- **A rejected save must never be a dead end.** → `docs/sync.md`
- **List paging and the cursor** (the server pages `id DESC` by offset; a narrowed fetch neither reads nor advances the cursor; a delta asks every state and pages to its end; a `/refresh` that did not land keeps its watermark; `hasMore` is not the widening gate; a re-download re-arms lists; newest-first defaults; any sort but a newest-first default goes on the wire, A to Z defaults included) → `docs/sync.md`
- **Every local search predicate goes through `searchLike` (a contact through `contactSearchMatches`) — SQLite folds case for ASCII only, so a raw `.like()` or `.lower()` hides every capital umlaut the server matched.** → `docs/local-search-matching.md`
- **Every list and picker search matches each word on its own, in any field (`everyWordMatches` in SQL, `containsEveryWord` in Dart), and a server whose filter matches a phrase — all but clients — is sent `serverSearchTerms(...).first`, never the whole text.** → `docs/local-search-matching.md`
- **A search-scoped fetch the cache can already answer makes no request — `SearchFetchMemo` skips a page of the same wire term and any search one of whose words holds a term paged to the end — so a new search filter must reach the wire through `ensurePageLoadedTemplate`'s `filters`, or two views share one answer.** → `docs/local-search-matching.md`
- **A `tmp_` id is a *display* problem too, not just a wire problem.** → `docs/sync.md`
- **Offline never dead-letters.** → `docs/sync.md`
- **A parked change goes again when its wait is up, on `SyncRepository`'s timer; a user's Sync goes through `flushNow`, since a plain drain skips a parked row.** → `docs/sync.md`
- **A page or a mutation is bound to the company whose token fetched it, and the binding is a `throw`.** → `docs/sync.md`
- **A different identity on the same device wipes the local database, and only the login entry points check.** → `docs/sync.md`
- **The server's rounding scale is a two-level map, not one precision.** → `docs/sync.md`
- **A Sync pass re-downloads the fifteen entity tables and nothing else — every cache that hangs off them is re-seeded by hand.** → `docs/sync.md`
- **A Documents-list row leaves only by a confirmed delete, a record whose complete `documents` no longer lists it, or a full Sync sweep that reached the end — never while dirty or named by an outbox row.** → `docs/documents-list.md`
- **A `/refresh` delta carries the fourteen browsable entity tables too, and they are applied as an upsert-only top-up (the Documents harvest also prunes, above) — never on a full sync, and never over a newer local row.** → `docs/sync.md`
- **Anything that must fetch once a Sync pass is over listens to `ResyncController.lastCompletion` — the idle falling edge also fires for a cancelled pass.** → `docs/sync.md`
- **A pushed server event never writes an entity — it only schedules the `/refresh` delta (`RefreshScheduler.requestSoon`), bar a download notice or assistant turn, which refresh nothing; and only `main.dart` opens the socket (`Services.build(realtimeUpdates:)` defaults off).** → `docs/realtime-updates.md`
- **A payment's receipt is sent by the bulk `email` action; `email_receipt` only rides a create.** → `docs/entering-a-payment.md`
- **A gateway `config` of `'{}'` and a setting of only asterisks are values the server kept back: the first is left out of an update, the second goes back untouched, and the real one is fetched on demand, never written to Drift.** → `docs/withheld-values.md`
- **An edit of a record whose create failed saves as a create — `performSave` branches on `savesAsCreate`, never `isCreate`.** → `docs/sync.md`
- **The local `is_dirty` flag is layered onto the domain model in `<Repository>._decode`, which reads its row and nothing else.** → `docs/sync.md`

## Document version history

The five billing documents list their saved versions on a **History** tab, each opening that
version's PDF (invoiceninja/app#168). Every rule below is invisible at the call site.

- **Backups, the activities include, the 50-row cap, `download_entity` 404s and the wide / narrow PDF swap** → `docs/document-version-history.md`
- **The `history` object is serialized even when there is no backup, so `history.id` non-empty is the gate — never `history != null`.** → `docs/document-version-history.md`
- **A version label is legal on screen and illegal in a file name, so every name handed to `printing` goes through `sanitizeFileName` (`lib/utils/file_names.dart`) — the native share swallows the write error, so an illegal one is a Share button that does nothing.** → `docs/upstream-workarounds.md`

## Data loading — bundled vs per-entity

Before adding a new module, decide how its data is fetched. Two buckets:

- **Bundled with the company on auth.** `/login` and `/refresh` accept `first_load=true`, which makes the server include company-scoped reference data alongside each company: tax rates, groups, designs, payment terms, expense categories, task statuses, subscriptions, schedulers, etc. The static catalog (currencies, countries, languages, industries, gateway types, date formats) is returned under `staticData` (`include_static=true`). `/refresh` already sends both — consume from that response, don't write a separate fetcher.
- **Loaded by their own routes.** High-volume, user-browsable entities: clients, invoices, products, payments, expenses, tasks, projects, quotes, credits, vendors, purchase orders, recurring invoices, etc. Full `BaseEntityApi` + page-by-page + Drift + outbox stack. **Never *load* these from `first_load`** — but the `/refresh` **delta** tops them up, and discarding it is what made a long session show days-old data. → `docs/sync.md`

Rule of thumb: small / mostly-read / company-shared (≲ a few hundred rows) → **bundled** (`docs/adding-an-entity.md` § Bundled entities); something a user scrolls / searches / filters → **own route**. Unsure? Probe `/api/v1/refresh?first_load=true&include_static=true` on the demo API.

**Bundled today**: the auth user (`data[N].user`), `task_statuses`, `company_gateways`. `applyBundle` is **upsert-only — never deletes**; it advances the cursor (`wasFullSync: true`): the first `ensurePageLoaded` short-circuits.

## Sidebar counters

`lib/domain/sidebar_badge_modes.dart` is the single source of truth for what a sidebar badge can count, and every mode is answerable from Drift — **the badge never issues a network call**. It drives the rail badge *and* the list status tabs, so a new or changed mode is four edits:

1. the entity's `SidebarBadgeMode` list (+ its `badgeModes:` in `kWiredEntityModules`),
2. a case in that DAO's `badgeModePredicate` (`sidebar_badge_count_test` fails on a missing one — a null predicate silently counts every row),
3. the mode's `labelKey` (+ `kSidebarBadgeModeSearchKeys` only for a specific word),
4. a `ListStatusTabSpec` in `lib/domain/list_status_tabs.dart` (`list_status_tabs_test` fails if the catalogs disagree).

- **Counts come from the local Drift cache, so on a large account a counter under-reports until the user browses or runs a Sync — making it exact needs a server-side count.** → `docs/entity-lists.md`
- **`Date.today()` is baked into a badge stream's SQL and the stream lives for the whole session, so leaving the app open past midnight keeps the date-sensitive counters on yesterday's date.** → `docs/entity-lists.md`
- `BaseEntityDao.watchBadgeCount` counts **active** rows; `watchCount` is archived-inclusive. → `docs/entity-lists.md`

## List columns

`lib/domain/columns/<entity>_columns.dart` is one registry per entity. The user's selection lives in `user_settings.table_columns` in admin-portal's format, so **renaming a column id silently drops a saved layout** — don't. → `docs/entity-lists.md`

- **Column coverage, saved widths, embedded lists and the Client / Vendor id lists** → `docs/entity-lists.md`
- **Real Drift column ⇒ `sortable: true` plus a `_sortExpression` case in the DAO. Derived or payload-only ⇒ `sortable: false` plus an entry in `sortable_columns_test`'s `displayOnly` map.** → `docs/entity-lists.md`
- **Custom-field slots go through `customFieldColumns` (`custom_field_columns.dart`), never a hand-written `custom1` column.** → `docs/entity-lists.md`
- **A record tab's scope is not the list's own filter: the list a row opens over shows it, never saves it, and the side menu puts back the user's own (`ListFilterIntent.handover`, `ListEntrySignal`).** → `docs/entity-lists.md`
- **A record's tab shares its list's sort, and nothing else — it opens on the list's saved sort and writes a picked sort back.** → `docs/entity-lists.md`
- **A document number sorts naturally, a blank one highest (`documentNumberSortKey`), never as plain text.** → `docs/entity-lists.md`

## List status tabs

A one-tap status strip above every entity list (invoiceninja/app#98) — a **view over the sidebar-counter catalog**, not a second one: `lib/domain/list_status_tabs.dart` adds only the tab order and the optional server translation. → `docs/entity-lists.md`

- **The count and the rows are one predicate** — `list_status_tab_filter_test` asserts `rows == count` for every entity × mode; that test is the feature.
- **The whole state is `extraFilters['badge_mode'] = {modeId}`, and it never reaches the wire.**
- **Server mappings (a superset, `widened: true`), cross-table tabs, edge fades, the wrapped dashboard strip, the Status chip and Quote `rejected`** → `docs/entity-lists.md`
- **Don't map a mode whose only superset is nearly the whole table.**
- **An embedded list gets count-free segments, not the strip; the strip shows while a tab is active, even with the setting off** (`DevicePrefKeys.statusTabs`, default on).
- **Counts are active-only, and a zero renders in the neutral palette.**
- **A searched or filtered list's tabs count through its own page query (`watchPageCount`), so every `watchPage` ends in `pageRows` and is built synchronously.** → `docs/entity-lists.md`
- **The strip has a second, wrapped layout, used only by the dashboard's Invoices and Quotes panels — and selection there is a fill, not the underline.** → `docs/dashboard-panels.md`

## List state filter

The lifecycle filter (`is:` / `state:` — active / archived / deleted) is a **`Set<EntityState>` that is never empty**: `normalizeListStates` (`lib/domain/entity_state.dart`) runs at all three writers (`setStates`, `_applyDecoded`, `_applyIntentState`) — keep them in step. → `docs/entity-lists.md`

- **Why the empty set is banned, where to normalize (the list VM only), the default-chip guard and healing stored snapshots** → `docs/entity-lists.md`

## Tasks layout view

Five layouts (list / daily / weekly / calendar / kanban). **`?view=` on the URL is the override, `DevicePrefKeys.tasksView` the fallback** — `tasksViewModeFromQuery` + `resolveTasksViewMode` in `lib/domain/tasks/tasks_view_mode.dart`, a leaf that imports nothing. → `docs/tasks-views.md`

- **On a client or a group a task rate of 0 means not charged and stops the rate cascade; only a missing or blank one inherits, and an emptied box never becomes 0 (a task's or a project's 0 is still "not set").** → `docs/tasks-views.md`
- **A task billed up to the month's end moves the billed time to a new task online, each step confirmed by the server, before the invoice opens — never queued.** → `docs/invoice-task-lines.md`
- **`Task.isInvoiced` means only "is on an invoice"; whether that task may be edited is the company's `invoice_task_lock`, and its updates leave out `invoice_id`, which the server takes only with the invoice's own client.** → `docs/tasks-views.md`
- **View-mode plumbing** (`'full'` parses to null, the suppressed fallback, no `?view=` from the toggle, `_RememberedTasksView`, `stripTransientQuery`, kanban without a FAB, seconds) → `docs/tasks-views.md`
- **Idle detection reads only how long ago the last input was (the runners' `invoice_ninja/activity` channel, GNOME's idle monitor on Linux), asks only about timers started on that computer, with four answers in one fixed order, ignores keys for its first second, and Esc only puts the question off.** → `docs/idle-detection.md`
- **Local notifications start only when the user turns a reminder on (permission asked then, after a line saying what will show), are scheduled at an absolute instant and replaced on every change, and every button opens the app, which applies it.** → `docs/tracking-reminders.md`
- **A budget alert fires only on a crossing a check saw — a budget first seen is recorded quietly — and each threshold once (`BudgetAlertLedger`); what is left shows from the lowest threshold in amber, and a booking never counts as used.** → `docs/budget-alerts.md`
- **A weekly-sheet copy never writes over a day with time, and a row with no time (added, copied without hours, from a template) is a device preference (`weeklyAddedRows`) that follows a created task's `tmp_` id.** → `docs/tasks-views.md`
- **A booked block and a finished session are the same four wire slots, so "start the timer" is a decision, not an append.** → `docs/task-scheduling.md`
- **A click on a timeline entry edits it beside its block (`showEditEntryForm`; a sheet on a phone), never leaves the day; Open task does, and Back from a task returns to that day (`TaskDayReturn`).** → `docs/timeline-lane.md` · `docs/tasks-views.md`
- **The timeline lane draws a day in wall-clock minutes, saves every change as one task save over the log it was worked out from (`replaceTimeLog`), and springs back from a drop the server would refuse.** → `docs/timeline-lane.md`
- **Moving time between tasks, and merging tasks, offline is one outbox batch: the task gaining the time first, the ones losing it waiting on it.** → `docs/entry-bulk-edit.md`
- **Quick entry is deterministic, and Enter logs only what the preview shows: time words log, anything else is a search.** → `docs/quick-entry.md`
- **A global shortcut is registered only through the system's documented API (Carbon `RegisterEventHotKey`, `RegisterHotKey`), and on Linux it is a command the user binds.** → `docs/global-hotkeys.md`
- **A new time entry keeps its end when its duration is set, until the user picks its start; any other entry keeps its start (`entrySpanFor`).** → `docs/tasks-views.md`
- **The task form's timer comes first on the narrow form and is pinned while its card is scrolled away — the bar renders the card's own button, never a second one.** → `docs/tasks-views.md`
- **Automatic timesheets' activity record never leaves the device, is deleted by its own retention or only through `LocalDataDisposer`, and its drafts never cover time a logged entry or running timer already holds.** → `docs/automatic-timesheets.md`
- **Automatic timesheets records only over the consent record, which only the consent screen's Turn on writes; that screen has no default button and focus starts on Cancel, so Enter never consents.** → `docs/automatic-timesheets.md`
- **Every activity recorder follows the same rules: a change to `NinjaActivityCore.swift` is made in `native/activity_core.h` too, with its test on both sides, and Windows and Linux (X11 only) record only behind switches of their own.** → `docs/automatic-timesheets.md`
- **The timer bar and pill open the timer panel, never a task; they and the panel show only your own timers plus any started on this device, and a running clock is the fixed brand blue (`runningOnInverse`), never the accent.** → `docs/mobile-timer-panel.md`

## Dashboard panels

Panels are ordered and hidden per user — `DashboardKind.panelKinds` is the registry, `DashboardPanelPref` the stored `"<kind>|<1|0>"` entry — and a kind missing from a saved arrangement goes at its canonical rank, visible (no migration). **The module gate lives only in `enabledPanelKinds`.** → `docs/dashboard-panels.md`

- **Panel internals** (synced arrangement, band placement, re-read before acting, Outstanding windows, refetch on outbox drain, `DashboardRecordRow`, no `LayoutBuilder` under `IntrinsicHeight`, the task-calendar panel, per-entry load, the Invoices / Quotes strips, Most recent ties, Hide empty panels) → `docs/dashboard-panels.md`
- **Unknown is not zero (`ValueSectionState`): placeholder, dash + Retry, or the value.** → `docs/dashboard-panels.md`
- **The narrow `+` is a FAB opening a create sheet on the root navigator; the wide bar draws the same creates as buttons; `quickCreateEntities` gates both — create route, module (payments ride the invoices bit), `create_<entity>` (transactions are `bank_transaction`).** → `docs/dashboard-panels.md`
- **The money brief (`/brief`) shows a figure only when the device can be sure of it, never adds two currencies, calls a client reminded only once the reminder has gone, and keeps its order while it is on screen; its message goes only for something new.** → `docs/money-brief.md`

## Detail screens

- **A record screen runs identity, quick actions, standing, comments and an always-shown profile above a pinned tab strip, in that order (a rail on wide hub records).** → `docs/detail-screen-layout.md`
- **On a phone the record layout is the same order, denser: the standing card's secondary figures on one line with its footnote, the updated date as one muted start-aligned line above the tabs that opens both dates in full (`RecordInfoSheet`), and no tab icons — all gated on `isPhoneRecordLayout`; the header avatar and the action tiles stay where they are.** → `docs/detail-screen-layout.md`
- **A quick-action tile is a second render of an existing `EntityActionItem`, never a second definition, one that does not apply yields its slot, and every tile is outlined (Edit is the filled one).** → `docs/detail-screen-layout.md`
- **A figure the server does not supply is shown only when proven — the past-due line needs a complete fetch *and* a sum equal to the client's balance.** → `docs/detail-screen-layout.md`
- **A new record's edit screen attaches documents itself and uploads them on Save, from one copy in `GenericEditViewModel` (override `documentUploadRepository`) and one card (`CreateFormDocumentsCard`, a tab on billing docs); the plan gate swaps it for the Enterprise banner, never hides it.** → `docs/attaching-documents.md`
- **A detail body is selectable on every platform — `AppSelectionArea`, never a bare `SelectionArea` — which on touch dismisses a showing selection on any tap it didn't handle and on Android back, reading the selection live; tap-to-copy yields to a showing selection, and touch entity-list rows stay unselectable.** → `docs/selecting-and-copying-text.md`
- **Tab counts are server totals (`BaseEntityApi.count`); an unknown count draws no badge, never a zero.** → `docs/detail-screen-layout.md`
- **A deleted record is read-only through one banner and `EmbeddedListParentScope`; one that could not be fetched offers Retry, not "not found".** → `docs/detail-screen-layout.md`
- **A billing-doc PDF preview refetches when its document changes (`contentRevision`) and keeps the last good render, marked stale, when that refresh fails; a version switch (`revision`) still clears it.** → `docs/pdf-preview-refresh.md`

## Tap to call

Tapping a phone number opens the dialer (invoiceninja/app#109), behind a device-local preference blob (`DevicePrefKeys.phoneActions`). → `docs/tap-to-call.md`

- **Phone actions** (`tapToCall` defaults, `tel:` / `sms:` bypass `isSafeWebUrl`, `cleanPhoneNumber`, `PhoneActionsScope`, call-button sizing, call notes, the post-call offer on `Env.isMobile`) → `docs/tap-to-call.md`

## Reports

`/reports` is a gallery; `/reports/:report` runs itself on opening. A report is one `const ReportDefinition` (`report_registry.dart`); rows come from `<endpoint>?output=json` — or, for Task Items, from the device — and the rest — filter, sort, group, total, chart — is local `ReportEngine` work.

- **Engine details** (date-range columns, missing periods, composite group keys, `ReportsHost` runs, row links and totals, file-only reports, comparisons, device-built reports, merged task rows, durations, related columns, a payment's invoices) → `docs/reports.md`
- **Every report request states `send_email`; the server takes a missing one for true and emails the report.** → `docs/reports.md`

## Visual invoice designer

The block designer (`invoice_design/wysiwyg/`) is a picture of what the server prints, so its rules are the server's.

- **`blocks` is sent only when there are blocks — the server takes the key's presence, `[]` included, as a block design and ignores the Twig.** → `docs/invoice-designer.md`
- **A row is the blocks sharing an integer `y`; `x` is never a position and `h` is never read — go through `rowsOf` / `blocksFromRows`, never grid arithmetic.** → `docs/invoice-designer.md`
- **Gap cells, verbatim labels, `extra` round-trips, `GuardedShortcutAction` keys, `DesignerPane` sizing, one document for page and preview, a left-to-right page** → `docs/invoice-designer.md`

## Localization

- Source of truth: **Transifex** (`explore.transifex.com/invoice-ninja/invoice-ninja`).
- Files in the zip are PHP arrays (`textsphp-<locale>.php`).
- `tools/transifex_importer` (`dart run bin/import.dart <zip>`) parses those PHP files for locales in `kSupportedLocales`, drops every value identical to the zip's English (Transifex's copy of an untranslated key) or carrying a `:placeholder` the English lacks (a translator's rename, which renders raw), and writes `assets/i18n/<locale>.json`.
- Workflow per release: download zip → run the importer → commit the changed JSONs.
- Runtime: `Localization` loads the active locale's JSON from `rootBundle`. English is always loaded as a fallback. There is **no** server fetch; the one override is the company's Custom Labels (`CompanyLabelsScope`) → `docs/translated-string-rendering.md`.
- Adding a locale = the four steps on `kSupportedLocales` (`lib/l10n/supported_locales.dart`); `supported_locales_test` checks them. The app ships every language the server's `LanguageSeeder` offers, plus en_AU and zh_CN.
- **Arabic, Persian and Hebrew lay out right-to-left, so new layout code says start / end (`EdgeInsetsDirectional`, `AlignmentDirectional`, `PositionedDirectional`), never left / right** (`no_physical_direction_test`; Debug Panel → Force right-to-left to look). → `docs/right-to-left-layout.md`
- **The window chrome, the invoice designer's page, a chart's time axis and a menu placed in global coordinates stay physical, marked `// rtl: physical <reason>`.** → `docs/right-to-left-layout.md`
- **The shell flips: the rail sits at the start edge and everything it pins follows, and Back is ⌘/Alt+→ in RTL.** → `docs/right-to-left-layout.md`
- **A value (amount, number, date, document number, email, phone, code) renders through `LtrText` and a value field is LTR; `tr()` and `Formatter` output stay plain text in every locale (they are also data) — isolate at render time, never in `Localization.lookup`.** → `docs/right-to-left-layout.md`
- **Arabic, Hebrew, Thai, Lao and Khmer render from the bundled Noto fonts (`kScriptFallbackFonts`), loaded by `ScriptFonts` (the UI language's before the first frame) — never declared under pubspec `fonts:`.** → `docs/right-to-left-layout.md`
- **The upstream PHP is HTML-escaped — the importer decodes entities (`decodeHtmlEntities`: a single pass, and the app's one entity decoder), don't bypass it.** → `docs/translated-string-rendering.md`
- **App-local strings are translated per locale in `_app_pending_<locale>.json`, laid over the locale's bundle wherever it has no real translation (blank, or Transifex's English copy) — so an entry outlives its `_app_pending.json` line and goes only when a real translation lands.** → `docs/translated-string-rendering.md`
- **`_app_pending.json` can only *add* a key, never override one — an entry whose key has a non-blank `en.json` value is dead, so a deliberate rewording takes a distinct name (`*_label` / `*_short` / `*_detailed`).** → `docs/translated-string-rendering.md`
- **A placeholder name that prefixes another needs no care — `Localization.lookup` substitutes longest-first.** → `docs/translated-string-rendering.md`
- **The `#` before a record's number is `numberLabel(number)`, never typed: German writes none.** → `docs/translated-string-rendering.md`
- **Never render a string carrying a `:placeholder` without filling it — pass the params; else point at a placeholder-free Transifex sibling; only last add a distinctly-named app-local key, and never blank the token and `.trim()`.** → `docs/translated-string-rendering.md`

## Rich text editing

`lib/ui/core/widgets/markdown_text_field.dart` (`super_editor`, pinned by SHA) is the shared WYSIWYG editor for every markdown-bearing field. → `docs/rich-text-editing.md`

- **One-way data flow:** the parent owns the stored string (`initialValue` + `externalValueKey`); the widget emits HTML via `onChanged`. → `docs/rich-text-editing.md`
- **Editor internals** (values shown as source, safe server content, report flattening, break handling, code blocks, the format menu and heading styles, toolbar menus and focus, read-only pointer blocking, scroll hosts, drag scrolling, caret reveal and colour, `height` as a floor) → `docs/rich-text-editing.md`
- **These fields are HTML on the wire, so the editor emits HTML — and that HTML must carry no newline characters.** → `docs/rich-text-editing.md`
- **A read-only render of a notes field goes through `plainTextFromHtml`, and so does every "is it empty" gate in front of one.** → `docs/rich-text-editing.md`
- **A field with no editor converts at its seams: seeded from a stored value ⇒ `htmlFromEditableValue`; always typed ⇒ `htmlFromPlainText`.** → `docs/rich-text-editing.md`
- **A stored table is never folded: `documentFromStoredValue` cuts each top-level table out whole into an `HtmlTableNode` and the writer emits it as stored; only a table it can't cut out cleanly goes to source.** → `docs/rich-text-editing.md`
- **Inbound HTML is folded to markdown by `markdownFromLegacyHtml` (`lib/utils/legacy_html_markdown.dart`) — never handed to the deserializer raw, and never with a hand-rolled `replaceAll`.** → `docs/rich-text-editing.md`
- **Template variables are inline placeholders the markdown never sees.** → `docs/template-variables.md`
- **Every markdown field guards `$variables` from linkify.** → `docs/template-variables.md`
- **No new editor instances** — reuse `MarkdownTextField`, never `TextField` + markdown post-processing. → `docs/rich-text-editing.md`

## AI assistant

- **The app runs each assistant tool call itself, through MCP with the user's token or on the device; no write runs before the user taps its card, and no page opens before they tap its link.** → `docs/ai-assistant.md`
- **Dictating to it fills the composer and never sends; it listens only from a tap, on the device wherever the language allows, and says beforehand when a speech service's servers may be used.** → `docs/ai-assistant.md`
- **On a self-hosted server the assistant answers questions only; one not set up for it shows its admins the page that says how (`AssistantEntry.setUp`), never the panel, and the MCP card keeps its warning.** → `docs/ai-assistant.md`

## Widget previews

`@Preview` goes on design-system widgets only, through `appPreviewTheme()` (`flutter widget-preview start`); feature screens need `Services`.

## Integration tests

- **CI runs only `app_smoke_test.dart`, on headless Chrome, and it blocks — never re-add `continue-on-error`; the macOS suite (incl. `demo/*`) is local-only, via `tools/run_integration_local.sh` (no Metal on hosted runners).** → `docs/integration-tests.md`
- **CI launches the store release APK on API 34 and 36 emulators (`android-smoke`) and fails on any crash, ANR, R8 symptom or blank screen; a new way the Android app starts (a service, a receiver, a launch argument) gets a step in `tools/check_android_launch.sh`.** → `docs/android-launch-smoke.md`
- **Native logic gets a native unit test that CI runs on its own platform — Swift in `native_tests/apple` (it compiles the shipping files through symlinks, one per `ios/HomeWidgets` file), Kotlin in `android/app/src/test` (Robolectric for anything drawn or posted), C++ runner logic in headers `native_tests/cpp` includes — and anything native code reads from the snapshot or Dart is bounded before it is used.** → `docs/native-tests.md`

## Diagnostics log

Debug-only (not web) capture of uncaught errors and `WARNING`+ `Logger` records to `claude-diagnostics.log` in the app-support dir; for *"read the diagnostics log"*, the path is in Settings → Advanced → System Logs. → `docs/diagnostics.md`

- **A widget that throws in a release build shows its error, not a grey box.** → `docs/diagnostics.md`
- **A Windows freeze or crash reports itself through the runner (a watchdog, an exception filter), only when `sentryShouldSend` allows it, and never in place of Windows' own report.** → `docs/windows-hang-reports.md`
- **An error report is sent only through `sentryShouldSend`: always while signed in to hosted, on self-hosted only with the account's `report_errors`, never signed out.** → `docs/diagnostics.md`

## Deep links

A record's actions menu offers **Share Internal Link** (touch) / **Copy Internal Link** (elsewhere): a link that opens the app on that record, switching company first (invoiceninja/app#96). The same `app_links` subscription carries the calendar OAuth return.

```
https://<instance>/app/<in-app route>?company=<companyId>   <- what ships
https://invoicing.co/app/clients/Wpmbk5ezJn?company=Xrtq1oa8Aq
invoiceninja://app/clients/Wpmbk5ezJn?company=Xrtq1oa8Aq     <- fallback, still parsed
```

- **The link is https because a custom scheme is not a link.** → `docs/deep-links.md`
- **Link plumbing** (Internal vs Portal link names, the one verifiable host, refusing other instances, the path-only route, the four files, `hydrate:` / `emptyAction:`, registry notes, web, the Android trampoline) → `docs/deep-links.md`
- **An admin opens a portal only through a signed `temporary_url` (`openPortalAsContact`), never with `client_hash`; `silent=true` is built only in `legacySilentLink`, reached only on a 404/405 from an older server.** → `docs/viewing-the-portal-as-a-contact.md`
- **Flutter's own deep linking must stay off, and on iOS the `app_links` plugin's own scene delegate (7.x) is what still delivers the cold start.** → `docs/deep-links.md`
- **Five things fail silently if you change this: double cold-start delivery, the dropped query string, the auth + biometric gate, the guarded company switch, and validating a path before `go()`.** → `docs/deep-links.md`
- **A shared file reaches Flutter only as a native copy in `shared_intake/`, and only `SharedIntakeFiles` deletes one.** → `docs/sharing-files-into-the-app.md`
- **A camera or gallery capture is adopted into `shared_intake/` before it reaches `onFiles` — a temp path dies before an offline upload is sent.** → `docs/sharing-files-into-the-app.md`

## Desktop window state

- **Window size, position and fullscreen persist through one short native function per runner, never a Dart package; none on web.** → `docs/desktop-window-state.md`

## Web

Web is a supported target; native behavior stays **byte-identical** — every difference is a `kIsWeb` branch or a conditional-import seam (default file = web, `if (dart.library.io)` = native). → `docs/web-platform-differences.md`

- **Web storage is unencrypted drift WASM over IndexedDB/OPFS, and the token lives in `localStorage` — a locked decision; don't add an encryption layer without re-deciding.**
- **A web database reset must be verified, and a store the browser won't delete is abandoned (generation-bumped), never reopened.** → `docs/architecture.md`
- **Deploy to Web stages the build in `public/flutter/` and, for now, never commits.** → `docs/web-deploy.md`
- **A self-hosted owner or admin can make the server open Invoice Ninja Web, only from Account Management's Web App card, which is also the only way back: both directions confirmed and sent at the tap.** → `docs/web-deploy.md`
- **Regenerate the vendored `web/sqlite3.wasm` and `web/drift_worker.js` on any `drift` / `sqlite3` bump** — version skew is the #1 web runtime failure.
- **Re-vendor `web/pdfjs/` on any `printing` bump — the web PDF preview loads pdf.js from our own origin, at exactly the version `printing` pins (`vendored_pdfjs_version_test`).** → `docs/web-platform-differences.md`
- **The URL strategy stays hash (`/#/clients`)** — locked, so any static host works; never `PathUrlStrategy`.
- **An uncaught error on the web is reported by our own `WebErrorReporter` (no Sentry SDK in the web's FOSS graph): route patterns only, no user, IP or URL query, ten a page load, never in front of `runApp`.** → `docs/web-platform-differences.md`
- **`dart:io` compiles on web; guard the call with `kIsWeb`**, and prefer `defaultTargetPlatform` + `kIsWeb` over `Platform.isX`.
- **Web does not send `Idempotency-Key`** (the CORS allow-list omits it): `ApiClient(sendIdempotencyKey:)` defaults to `!kIsWeb`.
- The GitHub Pages demo is `tools/build_demo_web.sh` (`--wasm`, a baked demo token); CI builds web with `--wasm`.

## Release Notes

When the user asks for "release notes" (or "releasenotes"), follow `docs/release-notes.md`: notes for the **next** (patch-bumped) version, printed in chat **and** written to `release-notes-vX.Y.Z.md` in the repo root. Never tag, release or bump version files unless asked separately.

- **The release notes the app shows are bundled in `kReleaseNotes`, a bullet naming another platform or store is hidden on the App Store builds, and the dialog never links out.** → `docs/whats-new-dialog.md`
- **A release note that applies to some platforms only sets `onlyOn` (and `inApp`, its text without the platform names), and the What's New dialog shows it on those alone.** → `docs/whats-new-dialog.md`
- **The bump script refuses a version with no kReleaseNotes entry, so the notes are written before the bump.** → `docs/whats-new-dialog.md`
- **Release notes never use an em dash (—) in any copy: GitHub, the root file, `kReleaseNotes`, the F-Droid changelog. A hyphen is fine.** → `docs/release-notes.md`

## In-app help

- **A help topic is derived from the route, and an id is never removed — a rename needs the guide's alias first; `help_topic_routes_test` exports the list and pins it.** → `docs/in-app-help.md`
- **A dialog's topic is an explicit name the guide has claimed (`HelpDialogs`); never invent one.** → `docs/in-app-help.md`
- **A link into the guide names a topic, behind the switch, and carries only the look — app, palette, accent, host, `src=app`; today's pages stay the default until Hillel switches.** → `docs/in-app-help.md`
- **The help panel shares the end-edge dock with the AI assistant, one panel at a time, and every entry point (the ?, F1, the palette, the sidebar, the Mac's Help menu) goes through `openHelp`.** → `docs/in-app-help.md`
- **The offline copy is a cache table, downloaded on first open and checked at most daily.** → `docs/in-app-help.md`
- **The screenshot hooks exist in the capture build only — each behind `GuideShotFlags.enabled`, the `GUIDE_SHOTS` define, constant-false in every store, release, demo and ordinary debug build; nothing in the app names the bridge.** → `docs/in-app-help.md`

## Reference points

Four read-only sources to mirror, never copy from:

- **`/Users/hillel/Code/admin-portal`** — the previous Flutter (Redux) app; file pointers in `docs/probing-the-demo-api.md`.
- **`/Users/hillel/Code/react`** — the React web client.
- **API reference** — <https://api-docs.invoicing.co/>.
- **`/Users/hillel/Code/invoiceninja`** — the live Laravel API server source (official `invoiceninja/invoiceninja`, `v5-develop`, kept current) and the authoritative answer to any API-contract question: params, `include=` sets, transformers (`app/Transformers/`), validation (`app/Http/Requests/`), filters (`app/Filters/`). Read the PHP; never copy it. (`…/invoiceninja-fork` is a PR fork that can lag — never read it for the current contract.)

Live-server probes go through `demo.invoiceninja.com`'s canned read credentials — see `docs/probing-the-demo-api.md` for the curl recipe and the 412 password-gate heads-up.

## Settings search catalog

`lib/ui/features/settings/settings_search_catalog.dart` holds the sidebar (`kSettingsSections`) and the search (`kSettingsSearchCatalog`: a `SettingsSearchTab` per tab, spreading that screen's `kFooSearchKeys`). Change a field under `views/**` → change its constant; `search_catalog_consistency_test` + `settings_search_route_test` hold both ends. Conventions: `docs/settings-screens.md`.

- **A search hit reveals its field by label, not by anchor, so a catalog key must be the label the page renders.** → `docs/settings-screens.md`
