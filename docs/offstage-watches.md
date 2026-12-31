# How a screen nobody can see stops querying

Companion to CLAUDE.md § Sync — non-obvious rules. Why a list in a hidden shell branch, under a
full-page record or in an inactive detail tab used to re-run its Drift queries on every write, the
one switch that now pauses them (`TickerMode`), the three ways a watch is wired to it, what
breaks the pause, how a list body skips rebuilding rows that did not change, and the measured
cost before and after.

## A screen nobody can see pauses its Drift watches

**A Drift watch behind a list row, a list's chrome, a dashboard panel or a list view model goes
through the on-stage gate, so it runs no query while its screen is hidden and runs once, only if
something changed, when it is shown.**

The report that started this: a Windows laptop (Ryzen 3 3250U, 8 GB) on an account with 5,000+
clients and 10,000+ invoices, where opening a list, switching screens and searching were much
slower than v1. Two facts about the stack make query *volume* the cost, not any single query:

- Drift invalidates per **table**. A save to one invoice re-runs every watch that reads
  `invoices` — the list's page, its four custom-value lists, each status-tab count, the dashboard's
  invoice panel, a client record's Invoices tab — whether or not the row is in its result.
- The app's store is one connection on one background isolate
  (`NativeDatabase.createInBackground`, `lib/data/db/database_opener_io.dart`), so those queries
  run one after another, and the query the user is waiting for queues behind all of them.

`StatefulShellRoute.indexedStack` (`lib/app/router.dart`) keeps every visited branch mounted, so
every list the user has opened since launch stayed subscribed. `TickerMode` was used only to gate
focus and shortcuts.

The mechanism is Drift's own: `QueryStream` (`drift/src/runtime/executor/stream_queries.dart`)
tracks paused listeners. A table update with only paused listeners drops the cached result and
runs nothing; a resume re-runs the query only if the cache was dropped, and otherwise re-sends
the cached result — which `_QueryStreamListener.add` skips because it is the object that listener
already has. So pausing a subscription at its root costs nothing while hidden and one query per
watch that a write touched on return.

## The on-stage signal is TickerMode

**"Can be seen" is `TickerMode.valuesOf(context).enabled`, and every hiding surface already sets
it or now does.**

| Surface | Who mutes it |
|---|---|
| A hidden shell branch | go_router (`_IndexedStackedRouteBranchContainer`: `Offstage` + `TickerMode(enabled: isActive)`) |
| A route under an opaque route | `Overlay`, once the covering route's transition completes |
| A list covered by its full-page record (narrow, or a wide pane settled full screen) | `MasterDetailLayout._keyedList` — the `TickerMode` there is new, always present so the list's `GlobalKey` parent chain does not change |
| An inactive detail tab | `EntityDetailTabs` |

A list **beside** an open record (a wide slide-over pane, a foldable's book posture) is not
muted, so it stays live. Muting the covered list also gives up its `/` search slot and shortcut
hints while covered, which is what a hidden branch's list already did (`TokenSearchField`,
`ShortcutHintScope`).

**The phone's search page (`FilterEntrySheet`) is an opaque route that shows the covered list's own
rows, so it keeps that list on stage: `showElsewhere()` on open, `stopShowingElsewhere()` on
close.** Without it the list paused as the page finished opening, and the results stayed the
unfiltered list until the user went back (5.1.37 to 5.1.51). A new full-screen page over a list
that draws that list's `items` needs the same pair. Pinned by `filter_entry_sheet_results_test`
("the results narrow as you type, though the list under the sheet is covered").

## The three ways a watch is wired

**`OnStageStreamBuilder` for a widget, `whileOnStage` inside a list view model, `OnStageGate` for
any other view model — and a new Drift watch on one of those surfaces uses one of them.**

- `OnStageStreamBuilder<T>` (`lib/ui/core/widgets/on_stage_stream_builder.dart`) is a drop-in for
  `StreamBuilder<T>`: same parameters, same snapshots. It reads the `TickerMode` notifier without
  a dependency (re-read in `activate`, for a `GlobalKey` reparent), so a branch flip does not
  rebuild every label in a list. `WatchBuilder` uses it, as do the id → name labels
  (`ClientNameLabel`, `VendorNameLabel`, `InvoiceNameLabel`, …), `PartyCurrencyBuilder`,
  `UserAvatar`, `EntityTagsView`, the status-tab counts, the list totals line and the dashboard's
  attention slot and recent-payments rows.
- `GenericListViewModel.setOnStage` — the scaffold sets it from a listener on the `TickerMode`
  notifier (subscribed in `didChangeDependencies` and again in `activate`), so every list,
  embedded ones included, is covered with no per-entity code. A listener, not a dependency: a
  sidebar branch switch flips `TickerMode` on the list leaving and the list arriving, and a
  dependency rebuilt both whole, rows and all — the only thing the list draws from it is its
  focus keeper, which has a `ValueListenableBuilder` of its own (docs/performance-tracking.md
  § A branch switch rebuilt both lists). It pauses the page, the
  column layout, the custom-value lists, nav_state and the company. `whileOnStage(stream)` gates a
  subclass's own watch.
- `OnStageGate` (`lib/utils/pause_while_offstage.dart`) for a view model the widget owns:
  `BillingPipelineViewModel` (the dashboard's Invoices / Quotes panel) takes the card's gate.

Under all three is `pauseWhileOffstage(stream, onStage)`. A stream listened to while offstage is
not subscribed at all until it is first shown, so a list re-armed in a hidden branch (a page
landing, a Sync re-arm) runs nothing there.

## A pause reaches Drift only through operators that forward it

**`map`, `where`, `distinct` (so `distinctRows`) and `combineLatest2` forward a pause to the Drift
watch; `asyncMap` / `asyncExpand` over a Drift stream do not, and a watch built with one keeps
querying while hidden.**

Drift watches are broadcast streams. `Stream.asyncMap` on a broadcast stream wires no
`onPause`, so a pause stops at its controller: the events buffer and the query keeps running.
`combineLatest2` (`lib/utils/combine_latest.dart`) had the same gap and now forwards `onPause` /
`onResume` to both sources — it is inside the Products and Gateways `transformPage`. Pinned by
`test/utils/pause_while_offstage_test.dart`.

## A list shown again catches up once, and keeps everything

**Nothing is reset when a list goes offstage — rows, loaded pages, scroll offset, selection and
filters stay — so there is no flash; the first emission after it is shown is an ordinary one.**

The one consequence that needed code: the nav_state watch skipped its first emission as "the row
`_hydrate` just read". A watch subscribed while offstage first hears from Drift when it is shown,
and that row may hold a saved view applied meanwhile, so the skip now applies only when the
emission's `filters_json` *is* the hydrated text (`_hydratedFiltersJson`); anything else goes
through the slot dedupe like any later emission.

Pinned by `test/ui/core/list/offstage_list_watches_test.dart`: an offstage list runs no invoice
query and does not notify across two writes, runs each of its watches exactly once when shown,
and keeps its rows, `loadedPages` and selection; a list shown with nothing written runs nothing.

## A row is rebuilt only when what it draws changed

**The list body reuses a row's widget while its item is the same object, its options are equal
and `GenericListViewModel.rowRevision` has not moved — and only across the VM's own notifies.**

The body is one `ListenableBuilder` on the VM, so every notify — a loading flag flipping twice per
search keystroke and per page, a Drift emission after a write to one invoice — re-ran every
visible row's tile builder. Unchanged rows already keep their decoded object
(`BaseEntityRepository.decodeRow`), so identity is a free, exact test.

- `rowRevision` bumps on every notify except `_notifyRowsUnchanged` — loading flips, a page of
  items (each row checks its own item), and a search keystroke's reset with nothing selected.
  Any other notify, a subclass's included, bumps it, so state a subclass adds is never stale.
- The cache clears on anything else that rebuilds the body: the State's `build`,
  `didChangeDependencies`, `didUpdateWidget`, and a builder pass with no VM notify since the last
  (a theme or locale change reaching the builder). A tile builder that reads an inherited value
  through the item builder's context is therefore never served a row built under the old one.
- **Except a pass that only moved the selection** (no notify, same `rowRevision`, a different
  selected id): the key carries `id == selectedId` — whether *this* row is the open record — and
  the divider flag above it, so opening the next record redraws the two rows it moved between and
  their dividers, not the list. A tile reads `EntityListTileOptions.selectedId` only to compare it
  with its own id; one that reads it any other way must join the key. Known residue: an inherited
  change landing in the very frame the selection moves is served cached rows until the next
  notify.
- The route's `ListFilterIntent` is read in a `Builder` of its own around the scaffold's tree, so
  go_router's page state — which changes with every navigation inside the route block — rebuilds
  that `Builder`, never the State (docs/performance-tracking.md § Opening a record rebuilt the
  whole list).
- A row under a group header is never reused: the header reads its neighbours.

## Search keystrokes

**A search typed past never shows its rows, and a word that occurs nowhere in an ASCII payload
skips that row's JSON parsing.**

- A new term re-subscribes the page watch, which cancels the old subscription before its result
  arrives; on the background connection Drift also cancels the old query if it has not started
  (`drift/src/remote/client_impl.dart`). A query already running cannot be interrupted. Pinned by
  `offstage_list_watches_test.dart` (a superseded `alpha` never emits its three rows).
- `payloadTextMayMatch` (docs/local-search-matching.md § A word missing from the payload text
  skips the JSON walk) puts an ASCII `LIKE` over an ASCII payload's whole text in front of every
  `json_extract` and `json_tree` search. Results are unchanged; the existing search tests pass
  unchanged.
- **A save of the filters records what it wrote, not the state after the write.** `_persist` set
  `_lastSeenSlot = currentSnapshot()` *after* awaiting the write, so a keystroke landing during
  that write made the write's own nav_state echo look like an external change, and the list was
  reset to the term typed before it. The large-account typing benchmark hit it every few runs on
  the background connection. Pinned by `offstage_list_watches_test.dart` (a keystroke landing
  while the filters are saved).

## Measured

`benchmark/perf/large_account_perf_test.dart`, 10,000 invoices and 5,000 clients in a SQLite file
on a background isolate, M2 Pro, debug JIT, raw milliseconds (calibration ~11 ms both runs), the
two passes' medians. "Before" is the parent commit with the same benchmark file (its on-stage
calls removed) and the `_persist` fix below applied, without which its typing benchmark failed.

| Benchmark | Before | After |
|---|--:|--:|
| `invoices.write_fanout` — one offline save on the invoice list, with the client list, a client's Invoices tab and the dashboard's invoice panel mounted offstage | 86–89 | 58–62 |
| …queries per save (the save's own 4 reads, 6 status counts, the list page; before, also the tab and the panel) | 13 | 11 |
| `invoices.list_search_no_match_ascii` — a word no invoice holds, every payload ASCII | 226–231 | 68–72 |
| `invoices.list_search_no_match` — the same, every payload carrying an em dash | 267–281 | 295–299 |
| `invoices.list_search_typing` — three keystrokes landing back to back, em-dash payloads | 543–557 | 606–621 |

The offstage saving grows with every branch the user has visited: each mounted list, tab and
panel that reads the table written is one query fewer per write. The non-ASCII search rows are
the pre-check's cost where it cannot help — one `length()` scan of each payload the cheap columns
did not match (docs/local-search-matching.md § A word missing from the payload text skips the
JSON walk). Of three back-to-back keystrokes about two scans run: Drift cancels the queued one.

## What is not paused yet

- The dashboard view model's own watches read its cache table, which only its refresh writes,
  so they are left live; its outbox listener still refetches the figures while it is hidden.
- `TaskCalendarViewModel` (the dashboard's task calendar, the Tasks calendar) watches `tasks`
  unpaused.
- Any `StreamBuilder` / `.listen` outside the surfaces listed above. Swap in the gate where a
  profile shows one re-running.
