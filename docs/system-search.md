# Records in the device's search (Spotlight)

Companion to CLAUDE.md § Architecture — at a glance. What the iPhone, iPad and Mac search
(Core Spotlight) is given, when it is emptied, how a result opens, and what still needs a real
device. The approved design (5.1.49) is `~/Desktop/tasks-5.1.49-extras/system-search/DESIGN.md`;
this doc is what was built.

| Piece | Where |
|---|---|
| The switch (`DevicePrefKeys.systemSearch`, account scope) | `lib/data/prefs/device_pref_keys.dart`, `Services.systemSearchEnabled` |
| The rows read (seven tables, a page at a time) | `lib/data/db/system_search_reads.dart` |
| Items from rows, and the diff against the ledger (pure) | `lib/domain/system_search/` |
| When to index and when to empty | `lib/app/system_search/system_search_indexer.dart` |
| The app's words and lifecycle | `lib/app/system_search/system_search_host.dart` |
| The channel `invoice_ninja/system_search` | `lib/data/services/system_search_bridge.dart` |
| Core Spotlight, the ledger file, opening a result (iOS and macOS) | `ios/Runner/SystemSearch.swift`, `SystemSearchCore.swift` |
| The Device Settings card | `lib/ui/features/settings/widgets/system_search_section.dart` |

## Device search (Spotlight) indexes only with the user's opt-in and never under App Lock; every session end and wipe empties it, and a result opens through DeepLinkRouter

**Opt-in.** Device Settings → Data → Spotlight → "Show records in Spotlight" is off until the
user turns it on. The key is account-scoped, so a sign-out that wipes forgets it, and it is
left out of `keptForReturningUser`, as contacts sync is: the sign-out emptied the index, and
switching it back on unasked would put the user's client names back in the device's search.
`device_pref_keys_test` › Spotlight is forgotten at a sign-out and never handed back.

**Never under App Lock.** Biometric Authentication (`AuthSession.biometricEnabled`) or Lock
after inactivity (`lockAfterInactivity > 0`) empties the index, and the switch shows off and
disabled with the reason and a Security settings button. The purge is the indexer's (it
listens to the session and the lock preference); the two Security tiles only show "Records
removed from Spotlight" when it held records. Turning both locks off brings the index back
only if the user had it on.

**Every purge is a delete-all** (`deleteAllSearchableItems`), never a delete of what the
ledger lists, so a ledger that lost track still leaves nothing behind:

- turning it off, and App Lock turning on;
- every session end: `SystemSearchIndexer.endSession` is chained into
  `AuthRepository.onBeforeLogout`, which every end passes through (a deliberate sign-out, a 401
  or dead-token 403 that keeps the data, an idle re-lock, an identity change). The 401 path is
  on purpose: while the app waits for the user to sign back in, their records must not stay
  searchable. Nothing is indexed again until a session starts (after a null one, or for
  another user), because `onBeforeLogout` runs before the session clears;
- every whole wipe (`LocalDataDisposer.onWipeAll`), and a company purge (`onWipeCompany` →
  `forgetCompany`, which deletes that company's domain);
- a different user on the device (`_onSession`);
- **every launch** that is signed out, switched off or locked, unconditionally (`start`), so a
  crash or a kill between a session end and its purge can't leave names behind.

A purge is always sent, even when Dart believes nothing is indexed: that belief can be wrong
(a batch Spotlight wrote whose reply was lost), and a delete-all is cheap. A purge that failed
(the native side did not answer, or a locked device refused the write) is owed: it is sent
again every 30 s (`kPurgeRetryEvery`), on every resume and before the next pass, whether or
not the app may index.

**A pass in flight can't write anything back.** A purge bumps a generation that the pass checks
before every batch. Dart is single-threaded, so once the bump has happened no further batch is
sent; a batch already sent reaches Swift before the delete (a channel keeps its order) and is
journaled first (one serial queue there). The purge gives the pass two seconds
(`kPurgeWaitForPass`) and then sends the delete anyway: a sign-out waits on it.
`system_search_indexer_test` › a purge stops the pass in flight; `system_search_wiring_test`
covers sign-out, a 401, an identity wipe and a company purge through `Services`.

**A result opens through `DeepLinkRouter`.** An item's `uniqueIdentifier` is the record's own
custom-scheme link (`buildEntityDeepLink`, `invoiceninja://app/<route>?company=<id>`), so a tap
goes through the one link path: validation, the auth and lock gate, the guarded company
switch, `hydrate`. On iOS, `SystemSearch.SceneHandler` is a plugin scene delegate
(`registrar.addSceneDelegate`, after app_links, which takes only web activities): a result
tapped while running (`scene(_:continue:)`) and one that launched the app
(`connectionOptions.userActivities`). On macOS, `AppDelegate.application(_:continue:)` asks
`SystemSearch.open` before its universal-link branch. Only
`SystemSearchCore.openableLink` passes an identifier on: `invoiceninja` scheme, `app` host, a
route, no user, port or fragment, no query but `company`. The custom scheme carries no
instance, so the cross-instance check is skipped, which is the honest reading: the index was
written by this app for this session and is emptied at its end. `system_search_wiring_test` ›
every indexed type links to its record, and the app opens it.

## Only names, numbers and dates go in

| Type | Title | Line under it | Keywords |
|---|---|---|---|
| Client, Vendor | display name, else name, else number; never an email | `Client` (· company) | number |
| Invoice, Quote, Credit | `Invoice <number>` | client (· company) · date | number, its digits, (invoice) PO number |
| Purchase order | `Purchase Order <number>` | vendor (· company) · date | number, its digits |
| Project | name | `Project` · client (· company) | number |

- The company is named only with two or more companies in the session, before the date (a
  narrow row truncates the end).
- A name that is or holds an email address (`jane@x.com`, `Jane <jane@x.com>`) is replaced by
  the name, else the number, else the item is skipped; a project's name the same way; on a
  billing line the client part is left out instead. The server falls back from a client's
  name to its contact's email.
- A draft with no number reads "Draft invoice for <client>", and is skipped with no client.
- Archived records carry "(Archived)" in the title; deleted and `tmp_` records never go in.
- Only what the side menu offers the user goes in (`moduleEnabled` and `mayBrowse`, per company): a permission taken away or a module turned off takes its records out at the next pass.
- `SystemSearchReads` selects only those columns: no amount, note, email, phone or address is
  even read. Tasks, expenses, payments, products, recurring invoices, documents and contacts
  are never indexed.
- Caps: per company the newest 5,000 clients and vendors, 2,000 of each billing type, 1,000
  projects (by `updated_at`); 20,000 on the device, oldest dropped first.
- The words are the bundled ones in the app's language (`lookupBundled`, as the widgets use);
  a language change rewrites every item, since the hash covers the words.
- Every item expires 30 days after it was written, and anything unchanged is rewritten after 7
  (`kSystemSearchRefreshAfter`), so an install that is never opened again stops showing names
  within a month.
- No `NSUserActivity` is made eligible for search or prediction and nothing is donated: no
  record is offered before the user types. The diagnostics log gets counts only.

## The ledger lives beside the index, not in Drift

A pass diffs the items against what the index holds and sends only the difference, so a Sync
of 20,000 rows does not rewrite 20,000 items. What the index holds is a ledger of identifier →
hash, written time and domain, which `SystemSearch.swift` keeps in
`Application Support/system_search/ledger.json`, written on the same serial queue right after
each batch is journaled. It is not a Drift table: that would have been a schema bump for a
cache, and beside the index it starts over with the index.

- **Excluded from backups and (iOS) complete-protected.** It holds identifiers and hashes,
  never a title (`SystemSearchCoreTests` › the ledger never holds a title), and every hash is
  an HMAC keyed with the ledger's random salt (`SystemSearchItem.hashWith`), so the file can't
  confirm a guessed client name. A delete-all starts a fresh ledger with a new salt.
- **A client state ties it to the index, new for every batch.** Each batch ends with
  `endBatch(withClientState:)` carrying a fresh random state, and the ledger moves to it
  only once the batch is journaled; the reply hands Dart the new state. `state` compares the
  ledger's with `fetchLastClientState`. A ledger restored without its index (a backup onto
  another iPhone), an index the OS rebuilt, a batch journaled without its ledger write (a
  crash between the two), or no ledger at all reads as unknown, and Dart empties the index and
  writes it again. A batch that failed may still have been written, so it drops the ledger
  too. A fresh ledger agrees only with an index carrying no client state (a delete-all resets
  it).
- **The OS asking for everything again** (`reindexAllSearchableItems`, or some identifiers)
  drops the ledger (or those entries) and tells a running app, whose next pass re-reads it. No
  Dart runs for it otherwise.
- Dart keeps a copy for the process and re-reads it whenever `state` changes.

## When a pass runs

A pass runs 10 s after a change to any of the seven tables or to the session, on every resume
(which also removes an item whose record has gone from the device, such as one a result just
opened onto "not found"), and when a Sync pass ends; it is held while a Sync pass runs. It runs
only in the foreground, once the app's words have loaded, never from a background launch
(`start` is behind `ForegroundGate.whenOpen`). Turning the switch on runs the first pass at
once. Batches are 500 items. A launch that starts hidden (the Mac's menu bar timer) runs no
pass until the window shows (`SystemSearchHost` seeds the lifecycle). Building and hashing run
on the UI isolate; the 20,000-item device check measures what that costs. `Services.build(systemSearch:)` is off by default, so no test
harness writes the machine's index; only `main.dart` turns it on.

## Platforms

iPhone, iPad and Mac only (`systemSearchSupported`: iOS or macOS, not web). The card renders
nothing elsewhere, and settings search offers its key only where it renders. Nothing ships on
Android in 5.1.49: no public API puts an app's records into the Pixel or Samsung launcher
search (AppSearch documents are read only by privileged or home-role apps, and no launcher is
known to show them); the launcher-shortcut idea waits on the device check in the design.
Windows, Linux and the web are out of scope. Core Spotlight needs no entitlement, Info.plist
key or privacy-manifest entry, and the App Privacy label is unchanged: the index stays on the
device.

## What needs a real device

Simulator and unit tests cannot show these; the FEATURES row stays 🟡 until they pass.

- **I2 (ship gate):** with the iPhone locked, a search from the Lock Screen or the Today view
  shows nothing from the app; after unlock it does. The card's "Anyone who can unlock this
  iPhone" depends on it.
- Results appear for title, line and keyword matches, light and dark; a result opens the
  record warm and cold, including one in another company (the guarded switch prompt).
- A first index of 20,000 items: time, memory, battery.
- Sign out, App Lock on, the switch off, and a kill mid sign-out followed by a launch: nothing.
- A restore or Quick Start onto another iPhone rebuilds the index; iPad with two windows opens
  a result once.
- A client whose display name is an email shows its name or number.
- Mac: results and the preview pane on macOS 12 to 26, Return and double-click, a cold launch;
  whether other processes can read the app's items; whether deleting the app removes them.
