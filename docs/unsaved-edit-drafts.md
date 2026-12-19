# Unsaved edits: what survives a crash

Companion to CLAUDE.md § Forms. The rule lives there; this doc carries how an
editor's unsaved changes are kept on the device, how they are offered back,
and the traps each piece is built around.

A Windows beta user lost "scopes of work drafted" in an invoice when the app
froze and they had to kill it before pressing Save. Whatever the freeze was,
an unsaved form is the one place the app held work in memory only: the outbox
and Drift cover everything from Save on. This closes that gap on every
platform — a crash, a freeze the user force-quits, an OS kill, a power cut.

## Editors keep unsaved changes in the encrypted store; a restore only fills the form

**Every editor on `EntityEditScreenScaffold` keeps its unsaved changes in the
`edit_drafts` table while it holds them — encrypted with the store, scoped by
company and user — and offers back the ones nobody closed; a restore only
fills the form, laying the user's changes over the record as stored now, and
nothing is ever sent until the user saves.**

The pieces:

| Piece | File | Job |
|---|---|---|
| `EditDrafts` / `EditDraftsDao` | `lib/data/db/tables/edit_drafts_table.dart`, `lib/data/db/dao/edit_drafts_dao.dart` | One row per open editor: company, user, entity, record (`''` for a new one), route, owner token, the draft's wire JSON and the record's (the base), a label, timestamps. |
| `EditDraftRepository` (`Services.editDrafts`) | `lib/data/repositories/edit_draft_repository.dart` | Owner tokens of this launch, the live set, durable writes, the orphan reads. |
| `EditDraftCodec` | `lib/ui/core/edit/edit_draft_codec.dart`, codecs in `carry_edit_entities.dart` | The record as its save sends it: `toApiJson(preserveTempId: true)` and `fromApi`. |
| `EditDraftKeeper` | `lib/ui/core/edit/edit_draft_keeper.dart` | Writes the draft a moment after the last change and on lifecycle / quit; deletes it when the form is clean. |
| `RecoveredDraftBanner` | `lib/ui/core/edit/recovered_draft_banner.dart` | The editor's offer: Restore / Discard. |
| `UnsavedDraftsNotice` | `lib/ui/features/boot/unsaved_drafts_notice.dart` | The shell's once-per-launch toast, with Restore. |

The sixteen editors that pass a `draftCodec` (every one that passes a
`carryEdit`): invoice, quote, credit, recurring invoice, purchase order,
client, vendor, product, project, task, expense, recurring expense, payment,
transaction, expense category, payment link. Settings forms, gateways and the
other `SettingsEntityEditScaffold` editors keep nothing yet.

## A draft is the record as the save would send it, never the view model

The payload is the entity's wire JSON — exactly what `carryEdit` already
compares and what the outbox already stores — so everything the form can save
survives (line items, notes, invitations, contacts, custom fields) and a
restore can compare it field by field. Pinned by
`test/ui/core/edit/edit_draft_codec_test.dart` (an invoice's line items and
HTML notes, a new client's contacts).

What it does not carry: files picked on a create form (they are copies in
`shared_intake/` the form owns; the boot sweep collects them), the selected
tab, scroll offsets. Restoring a create form brings the fields back, not the
attachments.

## An existing record's draft keeps the record it was made on, and a restore is a three-way merge

The row holds the record as the form opened on it (`base_json`) beside the
draft. A restore runs the screen's `carryEdit(base, draft, current)` —
`carryChangedFields` — over what the form holds now: only the wire keys the
user changed are taken from the draft; every other field, the invitation keys,
the contact ids, what the server set since (a number, a PO number another
device typed), stays as stored. So a record changed on the server since the
crash is never silently overwritten — and nothing is saved anyway: the user
sees the merged form, dirty, and presses Save or Discard.

When the stored record differs from the base on the wire, the banner says so
("This record has changed since…"). A contact list whose length changed since
can't be matched by place (`CarriedList.byPosition`): it stays as stored, and
a warning toast says the contact changes were not restored.

A new record's draft has no base and is put in the form whole.

## A new record whose create was queued files its draft under the temp id

A create form whose Save queued the create (the outbox holds it under a
`tmp_` id, `recoveryTempId`) and then failed is still dirty. Its draft is filed
under that temp id, not `''`: restored into a blank `/new` form it would make
the record a second time. The record's own editor (`/x/tmp_…/edit`, or the
real id once the create landed — `_offerDrafts` resolves `id_remap`) offers it
instead, with no base: what it holds beyond the stored record is the user's.

Temp ids inside a draft (a client created offline, since landed) are resolved
through `id_remap` before the restore, so a restored invoice never sends a
`tmp_` client id the server has never heard of.

## Ownership decides what is offered: a row nobody holds was never closed

Each editor takes an owner token (`<launch uuid>:<n>`) when it starts keeping
drafts and gives it back when it goes. A row whose owner is not in the live set
is a draft nobody closed — the process died with the editor open, or the
editor was torn down holding changes. That makes the rule independent of how
the app went away: no "clean shutdown" flag to forget, nothing to sweep.

- **Clean close deletes.** Save (`_savedClean`), Discard (`reset`), an edit
  typed back to the record, or leaving an untouched form — the keeper deletes
  the row the moment `isDirty` goes false.
- **Dirty close keeps.** An editor disposed while dirty (an involuntary 401's
  `LocalDataPolicy.keep` sign-out tearing the router down, say) writes its
  last change and leaves the row as an orphan, offered back after the next
  sign-in. The owner is released only after the last write or delete is in,
  so a row about to be deleted never reads as nobody's.
- **A new row per editor, never a shared key.** Keyed by record, a new
  invoice started after a crash would overwrite the unrestored draft of the
  invoice the crash took.

## Writes are debounced, durable, and dropped after a wipe

- A write runs `EditDraftKeeper.kDebounce` (1.5 s) after the last change —
  longer than the line-item cell's 250 ms debounce, so the cell has committed
  by then — and at once on any lifecycle state but `resumed` (a desktop window
  losing focus is `inactive`) and on `didRequestAppExit` (bounded at 1 s; the
  drawn window buttons post `WM_CLOSE` / `gtk_window_close`, the ordinary
  quit path). Those two first run `flushPendingEdits`, so a keystroke inside a
  field's own debounce is in the draft.
- Every write goes through `AppDatabase.durably`: the point of the row is to
  outlive the process, power cuts included (docs/migrations.md § The native
  store runs in WAL). One write per pause in typing, on the writer isolate.
- A keeper captures `AppDatabase.dataGeneration` when it starts; a write after
  a wipe moved it on is dropped (`EditDraftRepository.write` returns null). A
  sign-out that destroys data runs the unsaved-changes guard first, whose
  Discard resets every dirty form (deleting its row); this guards the editor
  torn down after the wipe from writing its draft back into the empty store.

## The editor offers; the shell only points

When an editor starts keeping drafts it reads the orphans for its entity,
company and user and keeps those of its record. They show as
`RecoveredDraftBanner` in the editor's `topBanner` slot, under
`SyncFirstBanner`: non-blocking, the form works as usual underneath. Restore
adopts the newest row (its owner becomes this editor, which goes on writing
it) and deletes the older ones; the form is rebuilt on the restored view
model (`_generation++`, as a reload does), so no field keeps a value seeded
before — `MarkdownTextField`'s one-way flow included. Discard deletes them,
asking first while Confirm actions is on: they are the only copy.

A restored draft latches `GenericEditViewModel._restoredDraft`: a create
default that arrives later (`seedCreateDefault`, the billing inclusive-tax and
tax-tier seeds through `onUnsavedDraftRestored`) no longer lands, since the
draft already holds what the form held.

The app reopens on the route it was on (CLAUDE.md § What this app is), so after
a crash the user usually lands in the very editor, and its banner is the
offer. `UnsavedDraftsNotice` covers the rest: once per company per launch
(`announceOnce`, kept on the repository so a remount can't repeat it), two
seconds after the app settles and outside the lock (`LocalDataNoticeHold`),
it names the newest draft no open editor offers itself in a toast that stays
until dismissed **or until the user moves to another screen** (a path change;
a query change on the same screen keeps it). It belongs to the screen the app
settled on: left up for good it rode over every screen the user went on to,
and on a phone the user guide's shots showed a new client's draft named over
another client's editor, Email Settings and Group Localization, none of which
holds it. Its Restore stages a one-shot request
(`EntityEditScreenScaffold.requestDraftRestore`, stale after a minute like
`_carriedEdits`) and goes to the editor, which restores that draft as it opens
instead of offering it. Ignoring the toast loses nothing.

## A destructive sign-out counts the drafts nobody closed

They are unsynced work in the sense of docs/sync.md § A failed change
is still unsynced work: the only copy, and `AppDatabase.wipe` takes them. The
sign-out review (`_confirmFailedRows` in `confirm_pending_outbox.dart`) adds
their count (`unsavedDraftCountEverywhere`, every company's, as the wipe is)
to the dialog, and shows View only when there are Outbox rows to view. A
company wipe (`wipeForCompany`, discovered by the `company_id` column) takes
that company's; an identity change wipes all, as it does the outbox. An
involuntary sign-out keeps them.

## Storage: a new table beside the one v1 never used

v1 declared a `drafts` table (entity type + id, payload) for exactly this, and
no build ever wrote it — its DAO had no caller. Its shape could not hold the
feature (no company, no user, one row per record), so v22 adds `edit_drafts`
and leaves `drafts` declared and unused: a schema version only ever adds
(`test/data/db/schema_additive_test.dart`), so a build rolled back past v22
still opens the store. The unused DAO went. Both are `durable` in
`kTableRetention`, so repair never drops them and a salvage carries
`edit_drafts` across.

On web the store is unencrypted drift WASM by a locked decision (CLAUDE.md
§ Web); drafts live there like everything else.

## Tests

- `test/data/repositories/edit_draft_repository_test.dart` — orphans vs live
  owners, company / user scoping, adopt, the wipe guard, company wipe.
- `test/ui/core/edit/edit_draft_keeper_test.dart` — written after the pause,
  cleared on save / discard / typed back, dirty close leaves an orphan,
  backgrounding writes at once, temp-id filing.
- `test/ui/core/edit/entity_edit_screen_scaffold_drafts_test.dart` — banner,
  Restore fills the form unsaved, Discard, the three-way merge and
  record-changed text, scoping, typing then Save, the notice's restore request.
- `test/ui/core/edit/edit_draft_codec_test.dart` — invoice and client round
  trips; the merge keeps invitation keys and a field the server changed.
- `test/ui/features/boot/unsaved_drafts_notice_test.dart` — once per launch,
  held by the lock, quiet for a draft an open editor offers, gone once the
  user moves to another screen.
- `test/ui/features/shell/confirm_pending_outbox_test.dart` — the sign-out
  review counts them.
- `test/data/db/migration_test.dart` — v21 → v22, re-run safe.
