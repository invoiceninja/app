# Where a synced preference lives

Companion to CLAUDE.md § Strict rules. The rule is one line there; this file carries what the server does with each object, why this app stays out of React's, and how a change travels.

## A synced preference lives only in company_user.settings, under a flutter_ key, never in react_settings

**A synced preference is a `flutter_`-prefixed key, written through `UserSettingsRepository.patchSettings` — never in `react_settings`, which is React's.** Where it is kept is the repository's business: `company_user.flutter_settings` on a server that has it, `company_user.settings` on one that hasn't (§ Where the server has flutter_settings, they are kept there). The rest of this file before that section is about the second, which older self-hosted servers still are.

The server keeps these per-(user, company) objects, and each has an owner:

| Object | Owner | Route | What this app does |
|---|---|---|---|
| `company_user.flutter_settings` (v5.14.1) | this app | `PUT /company_users/{id}/flutter_settings`, a patch by dotted path | reads and writes everything of its own |
| `company_user.settings` | the Flutter apps (admin-portal's `UserSettingsEntity`) | `PUT /company_users/{id}` | reads and writes: `table_columns` in the old app's own format, plus its `flutter_` keys |
| `company_user.react_settings` | the React web client | `PUT /company_users/{id}/preferences` | **never writes, never stores.** Reads two keys at sign-in (below) |

Hillel's ruling, November 2026: this app must not be able to cause the React team a problem, so it keeps nothing in their blob — not under its own key, and not in theirs. Until then the dashboard wrote React's `dashboard_fields` and `preferences.dashboard_charts.default_view` and kept `flutter_dashboard` / `flutter_welcome` beside them; all of it moved.

**The keys today:**

- `table_columns` — shared with the old app, byte-compatible (`'EntityType.client'` keys). The one key without the prefix, because it is the old app's.
- `flutter_dashboard` — `{cards, grouping, panels, chart_series}` (`docs/dashboard-panels.md`).
- `flutter_welcome` — `{v, at}`, written when the first-run Welcome closes (`docs/first-run-welcome.md`).
- `flutter_saved_views` — `{<view id>: {entity_type, name, icon, payload, created_at, updated_at}}`, or `{deleted: true, updated_at}` for a deleted one: every saved list and report view, and Send Email's saved messages (below).
- `flutter_assistant` — `{dismissed: {<suggestion id>: true}}`: what the user told the AI assistant is not for them (`docs/ai-assistant.md` § The account review). Safe to lose: it is suggested once more.
- `flutter_appearance` — `{theme_mode, light_variant, dark_variant, custom: {light, dark}, updated_at}`: the theme, both palettes and the custom colours (below).
- `flutter_expense_billing` — `{markup}`: the user's default expense markup for the company, a percent as a string (`"10"`, `"12.5"`); no key is none. Set in Expense Settings, saved with the page; read by every way the user bills an expense in the app, though not by the AI assistant (`ExpenseMarkupDefault`, `docs/invoice-task-lines.md`). There is no device copy to re-seed it from: if the old app drops it, expenses bill without a markup until it is set again, and the one-tap Invoice expense's toast (which names the markup) is missing, which is the tell.
- `flutter_mileage` — `{rate, unit, currency_id, default_vehicle_id, start_address, vehicles: {<vehicle id>: {name, unit, preset_id, rate, currency_id, start_address}}}`: the rate and unit last used, the user's vehicles (at most 50, each with its own rate or a published one and, if it has one, its own start address), the default vehicle and where trips start for every vehicle without its own. Written a path at a time (a vehicle is `flutter_mileage.vehicles.<id>`, removed by writing null), so a change on one device takes nothing another made (`MileageDefaults`, `MileageVehiclesController`, `docs/mileage-distance.md`).

A new synced preference takes a new `flutter_<name>` key. `patchSettings` asserts the prefix: the object is shared with the old app, and the prefix is what keeps a key of ours from meeting a field of theirs (`dashboard_fields` is the old app's, in another format).

**What is still read from `react_settings`.** `SignInFacts.serverSaysWelcomed` looks for `flutter_welcome` / `flutter_dashboard` in the sign-in response's `react_settings` as well as its `settings`, so a user an earlier build welcomed is not greeted again on a new device. That is a read of this app's own old keys out of a response already in hand. Those keys are left where they are: removing them would mean writing the blob.

## Where the server has flutter_settings, they are kept there

`company_user.settings` is replaced whole by whoever saves it, and React's User Details sends back the copy it loaded with the page, so saving a profile on the web put a user's saved views, dashboard and columns back to where they stood then. Server v5.14.1 added `company_user.flutter_settings` (invoiceninja/invoiceninja#13472): nothing but its own route writes it, and that route takes a patch, so no client can put back what it didn't change.

- **Above the repository nothing changed.** The local row still holds `flutter_` keys in one map and the columns beside them; on the way out the prefix comes off (`flutter_dashboard.panels` → `dashboard.panels`), and the columns go under `table_columns.client`, since the old app's `EntityType.client` holds a dot.
- **Whether the server has it is whether the sign-in carried it** (`UserCompanyApi.flutterSettings`, null or not), remembered in the row as `kOwnSettingsMarker`, which is never sent.
- **What was in `settings` moves with the first change.** Until `flutter_settings.moved` is set, `settings`' own keys are read too, under anything already moved; after it they are ignored. The move is made by whichever change is sent first, from the server's copy read at that moment (an empty patch, which answers with the user). It is never queued: a queued move goes out whenever that device next wakes, over whatever was changed on another one since. Nothing is lost by waiting, because a stale save by React can only put back what hasn't changed. A device still on an older build goes on writing to `settings`, and what it writes is not seen until it is updated; its saved views then merge in.
- **A change that waited through the app's update** goes out before the first refresh can say the server has `flutter_settings`, so it goes to `settings`, whose answer does say; it is then sent to the right place too.
- **Paths are applied in order**, here and on the server, so `UserSettingsChange.merge` moves a path set again to the end and drops what was set beneath it. In its old place, before a whole object set since, a change would be undone by it.

Tests: `test/data/repositories/flutter_settings_test.dart`.

## The server replaces the object, so an outbox row carries only its change

`CompanyUserController::update` sets `settings` to whatever the request holds (an admin through `fill`, a non-admin by assignment). A body built when the change was made is stale by the time it is sent if anything else changed meanwhile, and would put the old value back. So:

- **A `user_settings` outbox row holds a `UserSettingsChange`** — `{patch: {<dotted path>: value}, columns: {<table_columns key>: [...] | null}}`. Column keys contain dots (`EntityType.client`), so they cannot be paths. Rapid changes merge into the one pending row.
- **The dispatcher builds the body when it sends** (`putBodyFor`): the freshest local settings with the change laid over them.
- **A login or `/refresh` lays every waiting change over the server's copy** (`applyServerSettings`), so a queued change does not visually revert and a key another client changed still lands. Before this the capture was skipped outright while a row waited, and the queued body overwrote whatever had changed on the server since.
- **The local copy is written at once**, so the UI reacts before the row drains. `patchSettings` is a no-op until a login has stored the settings row.

**A row an earlier build queued** holds the whole body (`company_user` in its payload). It is sent as it is, a capture leaves the local copy alone while one waits (the contract it was queued under), and a new change queues behind it rather than merging into it. A `user_preferences` row — an earlier build's `react_settings` patch — is never sent: its `flutter_` keys are moved to `settings` and React's keys in it are dropped (the dashboard re-seeds its own copy from `nav_state`).

## A profile save replaces the same object, so the two saves hand each other what they changed

`PUT /users/{id}` (User Details: the accent colour, notifications) also sets `company_user.settings` whole (`UserRepository::save`, both the admin and the non-admin branch), from a body built when the profile was edited out of the `users` row's copy. Two copies of one server object, each sent whole, overwrite each other:

- **The profile save takes this app's keys from the freshest settings.** `UserSyncDispatcher` passes its body through `withFreshAppKeys` before sending: every `flutter_` key and `table_columns` come from the `user_settings` row, everything else stays as the profile edit had it. Without it a profile save put the dashboard and the list columns back to where they stood at the last `/refresh`, and the dashboard then adopted that as another device's change.
- **Its reply is stored as the settings** (`applyProfileSaveSettings`), so the next settings PUT does not send the accent colour as it stood before the save.

Both are for this company's signed-in user only. An admin editing **another** user in User Management still sends that user's settings as the roster last had them (at most one `/refresh` old), which can put back a change that user made in the meantime; nothing on this device knows their fresher copy.

## A non-admin's body has to carry notifications

The non-admin branch of `CompanyUserController::update` reads `$request->input('company_user')['notifications']` unguarded, so a body without that key is a PHP warning, which Laravel raises as a 500. `putBodyFor` therefore adds `notifications` for a company where the user is not an admin, from the copy the login captured into the auth user's `users.payload` (`company_user.notifications`). Admins are sent no `notifications`, so a copy that is minutes old is never laid over a change made elsewhere. If the copy is not there yet (a store written by an earlier build, before its first `/refresh`), the body goes without it and the server's answer stands. This is read from the server source, not measured against a live server.

## The old Flutter app erases keys it does not model

admin-portal serializes its typed `UserSettingsEntity` and the server stores exactly that, so a settings save made in the old app (a column change, the accent colour) drops every `flutter_` key. Nothing can prevent that from this side. What recovers it: the dashboard re-seeds `flutter_dashboard` from the device's `nav_state` the next time it opens (`docs/dashboard-panels.md` § Adopting is not writing), and a lost `flutter_welcome` costs at most one more Welcome on a new device. A new `flutter_` key needs the same answer — a device-local copy to re-seed from — or to be safe to lose. Saved views re-seed from the `saved_views` table (below), the appearance from `device_prefs` (below).

Tests: `test/data/repositories/user_settings_patch_test.dart`, `test/data/repositories/user_settings_repository_test.dart`, `test/ui/features/dashboard/dashboard_synced_prefs_test.dart`.

## Saved views are merged by id, never adopted whole

**`flutter_saved_views` and the `saved_views` table are merged by view id — newest `updated_at` wins, a tie goes to the server, a delete is a tombstone — and whatever this device has newer, or the server lacks, is queued back up (`reconcileSavedViews`, `lib/data/repositories/saved_views_sync.dart`).**

Saved views used to be local-only, so a deliberate sign-out (`LocalDataPolicy.destroy` → `AppDatabase.wipe`) took every one with it, and the next login had nothing to restore (invoiceninja/app#198). Now every create, rename, re-snapshot, icon change and delete patches its own path (`flutter_saved_views.<id>`) through `patchSettings`, and `applyServerSettings` reconciles on every login, `/refresh` and PUT reply.

Why a merge and not "the server's copy is the list": **other clients write this object back from stale copies.**

- **React.** User Details sends `userState.changes`, which is the whole user (`changes = state.user`), `company_user.settings` included, as it was when the page loaded (`useAuthenticated` → `authenticate`); React's later `/refresh` calls do not update that copy. An admin's Users → Edit sends the user as fetched when the screen opened. Either save puts `flutter_saved_views` back as it stood then. React cannot stop sending `settings` either: it owns `accent_color` in it, and for a non-admin a `company_user` without `settings` blanks the object (BACKEND.md § H5).
- **The old Flutter app** drops every key it does not model (below).

Adopted whole, either write would delete on this device every view made since and resurrect every one deleted since. Merged, a view the server lacks is sent back, and a delete survives as `{deleted: true, updated_at}` until a newer edit beats it. Tombstones older than 90 days (`kSavedViewTombstoneTtl`) are pruned with the next delete.

What it still cannot catch: a stale write that drops a **tombstone** lets a device that still holds the view send it back, so a deletion can be undone by a React save made in that window. Device clocks decide "newest".

A missing key is the same case at its widest: a device that ran an earlier build seeds every view it has, which is also the migration. A push queued during a periodic `/refresh` waits for the next drain trigger (any enqueue, resume, reconnect, login); a sign-out with it still waiting prompts like any other unsynced change.

Tests: `test/data/repositories/saved_views_sync_test.dart`.

## Theme, palettes and custom colours sync as one flutter_appearance record: written to the active company, adopted newest-first from all

**The theme mode, both palettes and the custom colours follow the user to their other devices as one `flutter_appearance` record. A change is written to the active company only; the newest copy across every company is adopted; an active company whose copy is older or missing is sent the device's; and only `ThemeController.adoptSynced` writes an adopted one.** Text size, density and the rest of Device Settings stay on the device. The accent colour is not in it: it stays `company_user.settings.accent_color`, per company, shared with React and v1 (`docs/accent-colour.md`).

They were device-local until invoiceninja/app#199: a user changed their colours, signed in on their other computer the next day, and found the old ones. Device Settings said so in its subtitle ("never synced to your other devices"), which nobody reads before changing a colour.

**Where it lives, and why per company is not the question.** `company_user` is per company, the appearance is not. Writing every company on each change would queue a row per company, and the outbox drains only the active company's rows (`applyServerSettings`' `pushLocal`), so the rest would sit as unsynced changes and hold up a sign-out. So:

- **A change is written to the active company** through `patchSettings`: one dotted path per field plus `updated_at`, so a field a newer build adds survives an older build's write. Offline it lands locally at once and queues like any other settings change.
- **The newest copy anywhere is adopted.** A login and a full `/refresh` store every company's settings, so a new device finds the change whichever company it was made in. A delta `/refresh` updates only the active company, so a device sitting on company B sees a change made under company A at its next login, full Sync, or switch to A.
- **The active company is sent the device's copy when its own is older or missing** — on each change, on each company switch, after each capture. Every company converges as it is used, and a copy another client wrote back stale is put right, as saved views are: React's whole-object profile save brings an older `updated_at` back, and the old app drops the key.

**Order is a stamp.** `DevicePrefKeys.appearanceSyncedAt` holds when this account last changed or adopted the appearance on this device; every `ThemeController` setter stamps it (never below the stamp it replaces), and an adoption stores the adopted record's. A copy wins when it is newer than the stamp, or when there is no stamp. On a tie with a different look the server's copy wins. Device clocks decide "newest".

**The stamp is account-scoped, the look device-scoped, the seed marker device-scoped.** The four theme keys stay `PrefScope.device`, so the sign-in screen keeps the last look. A sign-out forgets the stamp, so whoever signs in next adopts their own record. With no stamp and no copy anywhere, a device that has never met an account's synced appearance uploads its non-default look once, stamped now (`DevicePrefKeys.appearanceSeeded` then set). That is the migration for a device that ran an earlier build. The marker keeps a shared device from uploading the last user's look as the next user's, and two upgraded devices settle on whichever seeded last.

**Where the code is.** `reconcileAppearance` (`lib/domain/appearance_sync.dart`) is the pure decision; `AppearanceSyncController` (`lib/app/appearance_sync_controller.dart`) watches every company's settings for the signed-in user (`UserSettingsRepository.watchAllSettings`), the session and the theme, and applies it. Adoption goes through `ThemeController.adoptSynced` because `DevicePrefsStore` notifies only on a load or a wipe, never on a write: a reconcile in `applyServerSettings` writing the rows would leave the theme on screen unchanged. `adoptSynced` takes a palette with its overrides; the setters clear a palette's overrides when the palette changes, which an adoption must not.

**A queued push of the appearance alone is no unsynced work.** Its row carries `"device_derived":true`, so the company-switch and sign-out prompts and the wipe guards leave it out; merged with any other setting it counts again (`docs/sync.md` § A settings row that only re-sends the appearance is no unsynced work).

Tests: `test/domain/appearance_sync_test.dart`, `test/app/appearance_sync_controller_test.dart`, `test/app/theme_controller_test.dart`.

## The default expense markup is a flutter_expense_billing key, saved with Expense Settings

**The default expense markup is `flutter_expense_billing.markup` in the user's own settings for the company, written through `patchSettings` only when Expense Settings is saved with it changed, and removed (a null at its path) when the field is emptied; with no settings row on the device yet (a login stores it) the save fails and says so, since `patchSettings` would write nothing.** It is per user and per company because a markup is a pricing choice in the company's currency, and per user because a company-wide default would need a server field (`company.settings` is the company's, and the server does not know this key). `ExpenseMarkupDefault.fromSettings` reads it forgivingly: a missing, blank, zero, negative, over-1000 or non-numeric value is no markup, never an error, so a hand edit or another client's write can't stop billing. The page holds Save back while the typed value is invalid. The markup is dirty beside the company draft, never part of it: a company row that arrives while only the markup is typed replaces the company draft (`DraftStreamHost` keeps a draft over a refresh on the entity's own dirtiness, not on the page's `isDirty`), so Save never sends a stale company back.

Tests: `test/domain/expenses/expense_markup_default_test.dart`, `test/ui/features/settings/views/basic/expense_settings_markup_test.dart`.

