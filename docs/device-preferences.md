# Device preferences

Companion to CLAUDE.md § Strict rules. The rule there: a device preference is a
`DevicePrefKeys` entry, never a `nav_state` column or a schema change. This doc
covers how to add one, what a sign-out does with it, how the store and its
controllers fit together, and how v12 moved the old columns across.

## A device preference is a DevicePrefKeys entry, never a nav_state column

A device preference is anything this install remembers for itself: the theme,
the language, text size, keyboard shortcuts, the sidebar counters, the main
menu, the Tasks layout, and so on. It lives in one `device_prefs` row, named by
its `PrefKey` in `lib/data/prefs/device_pref_keys.dart`. Adding one needs no
schema change and no migration:

1. **A key.** Append a `PrefKey<T>` to `DevicePrefKeys` and to
   `DevicePrefKeys.all`, giving it a `PrefCodec` (`string`, `boolean` or
   `decimal`; a structured value is a JSON string) and a `PrefScope` (see the
   next section). Add its name and scope to the `shipped` map in
   `test/data/prefs/device_pref_keys_test.dart`.
2. **An owner.** Each key has exactly one owning controller.
   - A plain scalar with a fixed default extends `DevicePref<T>` (the pattern
     `ConfirmActionsController` uses).
   - Anything else follows the store itself: read the key in the constructor,
     `prefs.addListener(_sync)` to re-read it, write with `prefs.write(key, v)`,
     and remove the listener in `dispose` (the patterns `TasksViewController`
     and `PhoneActionsController` use).
   - A default that depends on the device is the owner's business: keep "never
     set" as no row, and compute the default when reading. Tap-to-call follows
     `Env.isTouchPrimary`; "Hide empty panels" follows `Breakpoints.isPhone`.
3. **Wiring.** Build the owner in `Services.build` on the shared
   `devicePrefs`. Nothing is added to `main` — its single
   `devicePrefs.load()` serves every key.
4. **A probe** in `test/app/device_prefs_wipe_test.dart`. It moves the value
   off its default and reads it back in memory. That test fails for a key that
   has no probe, and it proves the key's sign-out behaviour.

Through schema v11 every preference was a `nav_state` column. That cost a lot:

- All ten schema bumps after release existed only to add one. Each ran
  `onUpgrade` on every installed database, and `onUpgrade` is the path whose
  failure resets the store — § A failed open destroys the store only when a
  fresh store fixes it. A defect on that path wiped the store for every
  returning web-demo visitor, pending edits included (`docs/migrations.md`
  § `user_version = 1` is not one schema).
- Each column added a 17-file skeleton and about 19,000 generated lines
  (9d1c3f78 was 49 files and +22,073). A missed wiring surfaced days later:
  v10's reset hook landed six days after its column (40516c42).
- The four oldest controllers wrote with read-modify-write. They read the
  whole row and wrote it all back, so a change to another field (the route,
  the filters) made in between was reverted.

`test/lint/nav_state_columns_frozen_test.dart` freezes `nav_state`'s column
list so none of this can come back.

## Device or account: what a sign-out keeps

A key's `PrefScope` decides what wiping local data does with it. Local data is
wiped by a deliberate sign-out, and by another identity signing in on this
device.

- **`device`** is kept: how the app looks and responds on this device. That
  covers theme mode, both palette variants and the custom colours, language,
  text size, keyboard shortcuts, sidebar collapsed, status tabs, phone
  actions, show seconds and trusted server certificates (made at the login screen, before
  any account exists — `docs/trusting-a-self-hosted-certificate.md` § Why
  device scope). Theme mode, the palettes and the custom colours also sync
  with the account (below); only whose choice they were — the
  `appearance_synced_at` stamp — is account-scoped.
- **`account`** is forgotten, because it describes the signed-in account and
  the next person to sign in must not inherit it. That covers sidebar counters
  (the account's modules), the main menu, the Tasks layout, "Hide unverified
  users" (the account's roster), "Hide empty panels" (its dashboard), contacts
  sync (its address-book groups, one per company), "Confirm actions", which
  goes back to on, and which teammates' comments the user has seen (that
  blob also names its user, so it is never read for someone else), and
  which custom-field columns the line-item table hides (the account's
  companies and fields, `docs/line-item-columns.md`), and "Show records in
  Spotlight" (`systemSearch`, `docs/system-search.md`).

`AppDatabase.wipe` deletes every `device_prefs` row outside
`DevicePrefKeys.keptOnWipe`. That set is the device keys plus the carry
marker. Anything else goes, including a key this build does not know, since
its scope is unknown. `LocalDataDisposer.wipeAll` then calls
`DevicePrefsStore.forgetWiped`, which does the same to the in-memory mirror
and notifies. Every owner follows the store back to its default. No hook is
involved.

Before v12 this took a `resetInMemory()` per controller, called from
`AuthRepository.onBeforeDataWipe`. Only four controllers had one. The sidebar
counters, "Confirm actions" and contacts sync's toggle all outlived a sign-out
in memory, so the next user inherited them until the app was relaunched. The
counters' next change saved the inherited choices as that user's own, and an
inherited contacts-sync toggle ran the next Sync pass into the device address
book for an account that never switched it on. And because the wipe deleted
the whole `nav_state` row, the theme and language went back to their defaults
on the next launch. An end that keeps local data wipes nothing, so every
preference stays: a 401 (`LocalDataPolicy.keep`), and an idle timeout while any
company has unsynced work. An idle timeout with nothing unsynced is a sign-out
(`LocalDataPolicy.destroy`, `IdleTimeoutController._expire`), and the account
preferences go with it — until the same user signs back in (next section). The
idle timeout runs on the web only (`IdleTimeoutController.enforced`).

A key's scope is pinned in `device_pref_keys_test.dart`, because changing it
changes what a sign-out does.

Copy about these settings has to stay true of both scopes. Device Settings'
page subtitle (`device_settings_subtitle_synced_look`, and `_web`) says they
are stored on this device (this browser) and that the theme, palette and
custom colours also sync with the account, and promises nothing about how
long they last: the account keys on its own Appearance tab go at a sign-out
(`docs/settings-screens.md` § Device Settings is tabbed, and every tab opens
with a card that always renders). Each synced row also says "Synced with your
account" (`SyncedWithAccountNote`). Until invoiceninja/app#199 the subtitle
said "never synced"; the old keys were retired rather than reworded, so no
translation of the old promise survives.

## A returning user gets their account preferences back

**A sign-out puts the user's account preferences aside under their identity, and the same identity signing in gets them back; anyone else starts clean.** Reported as [invoiceninja/app#209](https://github.com/invoiceninja/app/issues/209): the sidebar counters set in Device Settings were gone at the next sign-in. The account scope exists so the next *person* does not inherit them, but it also took them from the same person, at every sign-out — on the web, every idle timeout with nothing unsynced.

- **Kept aside, not kept.** `LocalDataDisposer.wipeAll(keepPrefsFor:)` calls `DevicePrefsStore.keepForReturningUser` before the wipe, so the account rows still go and every owner is back on its default for whoever signs in next. The copy lives in `DevicePrefKeys.accountPrefsKept` (device scope, or the sign-out that fills it would empty it), at most five identities, oldest out first.
- **Which keys:** `DevicePrefKeys.keptForReturningUser` — the sidebar counters, the main menu, the Tasks layout and board, "Hide unverified users", "Hide empty panels", the default items tab, hours format, "Hide PEPPOL status", "Confirm actions", the two Tap to Pay "already told" flags which teammates' comments the user has seen (`commentReads`, `docs/comments-and-activity.md`) and the line-item table's hidden custom-field columns (`lineItemHiddenColumns`). **Not** contacts sync (the sign-out took its contacts out of the address book; switching it back on unasked would put them back), nor "Show records in Spotlight" (the same reason: the sign-out emptied the index), the pending card payments, the card-reader flag, or the appearance sync stamp.
- **The identity** is `AuthRepository._identityOf`: a SHA-256 of the user id and the canonical server, so the same user id on another self-hosted server is someone else (as in `_wipeIfIdentityChanged`). It keeps the raw id and URL out of a plain-text row, and is no secret: hashids are small sequential ids, so it can be enumerated. Both wipe sites pass the identity still on disk — the destructive `logout()`, and `_wipeForIncomingIdentity` when someone else signs in — read by `_storedIdentity`, which never throws: a failing keychain costs the kept copy, never the wipe.
- **Restore** happens only into a database that was wiped — just now, or by the sign-out that ended the last session (no stored user id) — which `_wipeIfIdentityChanged` reports by returning the identity. It runs **after `_persistAndActivate` commits** (`_restoreReturningUser`, at all five sign-in paths): restored first, a failed activation left them on the device for whoever signed in next, with the kept copy already gone. It fills **only keys that are unset**, drops the entry, and notifies the owners. A same-user sign-in that kept its data (a 401, an idle re-lock) restores nothing and drops any stale copy (`forgetKeptFor`), which handed back later would undo a preference reset since.
- **Only from a loaded store.** Keep, restore and forget do nothing when `load()` failed: the mirror is empty then, and writing "nothing kept" from it would delete every other user's copy.

Pinned by `auth_repository_test` › a returning user gets their account preferences back (the same user, someone else, and the same id on another server) and `device_prefs_store_test` › a returning user.

## A device preference that follows the account is still a device preference

**A preference that syncs keeps its `DevicePrefKeys` entry and its owner; a
separate controller reconciles it with a `flutter_` key in
`company_user.settings`, and adopts through the owner.** The appearance is the
one such case (`AppearanceSyncController`,
`docs/user-settings-storage.md` § Theme, palettes and custom colours sync as
one flutter_appearance record: written to the active company, adopted
newest-first from all). The device row is what the app renders from before
any account exists and offline, and what re-seeds the account copy when
another client drops it. The owner is the only writer of its rows, because
`DevicePrefsStore` does not tell owners about writes they did not make.

## The store is the one writer, and the controllers follow it

`DevicePrefsStore` (`lib/data/prefs/device_prefs_store.dart`) mirrors the table
in memory, so every read is synchronous. The rules:

- **Load once, at boot.** `main` awaits `devicePrefs.load()` inside the
  bounded boot `Future.wait`. If the load fails, every preference stays on its
  default for that launch and the rows are left for the next one.
- **A write goes to memory first, then to its own row.** No write can disturb
  another preference. A failed write is logged and keeps the new value in
  memory, as every controller did before.
- **Listeners hear only about changes an owner did not make.** That means the
  load, `forgetWiped` and `restoreForReturningUser` (§ A returning user gets
  their account preferences back), never a `write`. Each key has one owner, which
  already holds what it wrote. An owner that writes several keys in a row (the
  theme) must not be re-synced from a half-written set.
- **Nothing else touches the rows.** `test/lint/device_prefs_wiring_test.dart`
  fails on any use of `devicePrefsDao` outside the store in `lib/`, and on a
  `main` that no longer loads the store.

## v12 carried the nav_state columns across once

The v11 → v12 step creates `device_prefs` and runs `carryNavStatePrefs`
(`lib/data/db/nav_state_prefs_carry.dart`). The carry copies each of the
seventeen preference columns into the row of the same name:
`INSERT OR IGNORE … SELECT`. SQLite converts on the way in: the `value` column
is TEXT, so a BOOLEAN arrives as `'1'` / `'0'` and `text_scale` as `'1.2'`.
Those are the forms the codecs read.

- **Once per store.** A marker row (`kPrefsCarriedFromNavState`) records that
  the carry ran. The step can run again: after the app is killed between
  drift's commit and its `user_version` write, or after a build rolled back
  past v12 is replaced by a newer one. Without the marker, a re-run would bring
  back a stale column value over a preference the user has since reset (no row
  to ignore).
- **After a repair, and after a salvage.** `repairSchema` restores shape, not
  data: after a failed upgrade it creates `device_prefs` empty. So the repair
  branch of `onUpgrade` runs the carry too. `importSalvaged` also runs it, for
  a quarantined store older than v12, whose preferences come across in
  `nav_state`. A v12 store's marker comes across with its rows, so its carry is
  a no-op. Both calls are best-effort, since preferences are not worth failing
  an open or an outbox import over.
- **A lost `device_prefs` loses the marker too.** When a v12 store's
  `device_prefs` can't be read, `importSalvaged` marks the carry done
  (`markNavStatePrefsCarried`) instead of running it. Run, it copied the
  columns as they stood at the upgrade over whatever the user chose since —
  and without the marker, every later salvage of this store would do the same.
- **The old columns stay declared.** A build rolled back past v12 still opens
  the store (drift runs no downgrade step, and `isSchemaIntact` only checks
  that the declared columns exist). It sees the preferences as they were at
  the upgrade. `test/data/db/schema_additive_test.dart` pins the general rule:
  every schema version keeps every table and column of the one before.

Pinned by `test/data/db/migration_test.dart`: every column round-trips from a
seeded v11 store, and a re-run never overwrites a changed or reset
preference. `test/data/db/salvage_test.dart` covers the pre-v12 and v12
salvage cases.
