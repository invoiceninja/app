# After saving: stay in the editor or go to the record

Companion to CLAUDE.md § Forms. The rule lives there; this doc carries what
Save does next on an entity edit screen, why, and the offline-first traps that
shaped it (invoiceninja/app#202).

## Save stays in the editor only where After Saving says so; an action's save goes to the record

"After Saving" is a device preference (`DevicePrefKeys.afterSaving`,
`AfterSavingController`, Device Settings → Forms): **Edit Record** keeps the
editor open after Save, **View Record** goes to the record. No stored value
means automatic: Edit Record on a tablet or a desktop, View Record on a phone
(`Breakpoints.isPhone`, read through `staysInEditorByDefault`, the pattern
"Hide empty panels" uses). Choosing the automatic answer stores nothing, so a
foldable keeps adapting until the user overrides it. Device scope: a sign-out
keeps it, like the theme.

The decision is `EntityEditScreenScaffold`'s, not each screen's. A screen
passes `basePath:` (the entity's route); the scaffold then:

| Save | After Saving = Edit Record | View Record |
|---|---|---|
| Plain Save (button, Enter, ⌘S) on an existing record | stays; the form reloads from the stored record | the record (`pop`, else `go('/x/:id')`) |
| Plain Save on a new record | `go('/x/<id>/edit')`, keeping `?view=full` | the record |
| Plain Save on a new client, vendor or project | the record (`viewsNewRecord`): its page is where the work on it starts, and v1 always opened it | the record |
| A SAVE-PARAM action (Mark Sent, Mark Paid, Cancel, …) | the record | the record |
| An AFTER-SAVE action (Email, Clone, …) | the action's own navigation, as before | same |
| One with no navigation of its own (Run Template, Print PDF) on a new record | `go('/x/<id>/edit')`, as a plain Save: it changed nothing, so it is no reason to close the editor (invoiceninja/app#237) | the record |

Why an action's save leaves: it finishes the job, as in v1, where a save
carrying an action went to the view; and a status change can lock the record
(`lock_invoices`), so reopening its editor would only show the lock dialog.
`EntityEditScaffold.onSavedByAction` carries that path; `onSaved` the plain
one.

What the references do:

- **admin-portal (v1)**: `prefState.editAfterSaving`, default true, shown on
  desktop only ("After Saving: Edit Record / View Record",
  `lib/ui/settings/device_settings.dart`). On desktop, for the full-width
  editors (invoice, quote, credit, recurring invoice, purchase order, task,
  expense, recurring expense) a save reopened the editor on the saved record
  (`invoice_edit_vm.dart` — `viewEntity` then `editEntity`); on mobile it
  always went to the view.
- **React**: an edit stays on the page and refetches the record
  (`useInvoiceSave.ts`); a create navigates to the new record's edit page
  (`useHandleCreate.ts`, tasks, products, expenses, projects, payments).

`onSaved:` still exists for an editor that is not on an entity route of its
own (the company gateway under Settings) and for tests; passing it opts the
screen out of all of this.

## An editor that stays open says when it was saved

`UnsavedLabel` at the title reads "Unsaved" while the form is dirty and "Saved · 18:56" once a plain Save has kept the editor open (invoiceninja/app#272): beside the title on a wide header, on a line under it in a side pane or on a phone. The time is `GenericEditViewModel.savedAt`, set by the scaffold when it stays, carried to a rebuilt view model, and to the editor a new record moves to (`_movingSavedAt`: the next editor only, and only for that record). It is not shown while saving or over a rejected save, and it is no live region, since the save's own toast says it.

## Save never waits for the server

A Windows user on a slow laptop with a large account found saving slower than
the old app, and the time went on the online wait: `save()` held the Save
spinner, the toast and the navigation until `SyncRepository.awaitRow` saw the
server accept the row, up to 30 s. But by then the local write (Drift and the
outbox row) had already committed. The record is safe on the device, and the
outbox delivers it whether or not anyone waits.

So an entity editor's save now completes on the local write. `EntityEditScaffold`
passes `background: true` to `GenericEditViewModel.save` (`savesInBackground`,
which only `EntityEditScreenScaffold` turns on). The toast says "Saved", After
Saving navigates or keeps the form unlocked, and the outbox sends the row. The
row's answer is still watched, in the background, while the form that made the
save is mounted (`_watchInBackground`, the same `awaitRow`):

- **A rejection while the form is still on screen** (the user stayed in the
  editor) lands on it as an awaited one did. A 422 fills `fieldErrors` and
  links the dead row for the banner's Retry / Discard. A 5xx fills
  `submitError` and adds a toast naming the record ("Could not save Invoice
  0042", docs/sync.md § A failure names its record, once) with no action:
  the form, its banner and its Save are right there. No late
  failure changes the form silently: each one is inline and announced. An `unconfirmed` row
  shows the banner's Check / Resend / Discard. A discard from the Outbox marks
  the form dirty again with `save_discarded_before_sent`. Every rejection also
  puts the form back to unsaved against the record it opened on (undoing the
  rebase below), so leaving it asks, and the guard's Discard drops the failed
  row, as after an awaited failure. The host hears it through
  `onBackgroundSaveSettled`. An answer that comes while the save is still
  settling is read by the after-save step itself (`lastBackgroundOutcome`).
  Every save clears it on entry: kept, a background rejection told a later
  waited or offline save's cleanup that it was rejected too, and the cleanup
  skipped dropping the failed row it had replaced.
- **Right after the save** an existing record's form is not reloaded: the
  stored copy is exactly the draft it sent, so it rebases on that draft
  (`adoptSavedRecord(lastSentDraft)`) and keeps the view model that is
  watching the row. Rebuilt on a new view model, the form would lose the
  watch, and with it the inline answer.
- **A success while the form is on screen** reloads it from the server's copy
  (`_reloadAfterSave`, focus kept where the user is now). Reloads run one at a
  time on whichever view model the form holds then (`_reloadInTurn`), so a
  slower read of the local copy can never swap in after the server's. A number, totals or
  ids the server set reach the form as they did after an awaited save. A form
  the user has typed into since keeps its edit, as before.
- **Once the user has left**, the form's `dispose` calls
  `SyncRepository.stopAwaiting`. The watch ends, the row is no longer the
  caller's to show, and a failure is the shell's. `SyncEventListener` toasts
  "Could not save Invoice 0042" (docs/sync.md § A failure names its record,
  once), a toast that stays until dismissed (`untilDismissed`), and View opens
  the editor, where `_hydrateFailedSync` replays the errors. A save's late
  death never opens the modal: it arrives unasked, over whatever the user
  moved on to. The pieces of § A rejected save must never be a dead end
  (docs/sync.md) are unchanged.
- **A new record** leaves `/x/new` for `/x/<tmp_id>/edit` (Edit Record) or
  the record (View Record), as an offline save always did. An editor opened on
  a `tmp_` id watches `id_remap` (`_followLandedCreate`). When the create
  lands and the form holds no edit, it moves to the real id's editor, where it
  reads the server's copy (the assigned number) and drops the "not synced
  yet" strip. Navigation history replaces the `tmp_` entry
  (`isLandedCreateSwap`), and the page comes in with no transition
  (`kLandedCreateSwap` as the `go`'s `extra`, read by `paneRoutePage`): it is
  the same form. It never moves under the user's hands: while anything in
  the form has focus (a field, or a picker whose popover is open, which keeps
  its field focused) it waits for focus to leave (`_awaitFormBlur`), and a
  dialog over the app (a date's calendar, Add Items) is not leaving: it takes
  the focus, and its answer goes to the form that opened it, so the move, and
  a landed save's reload, wait until it has closed and half a second more for
  the answer (`_whenFormIsFree`). Before 5.1.52 opening the calendar was what
  set the move off, and the date was lost (Sentry FLUTTER-ADMIN-2S). A form
  with an edit stays. Moving or not, the form stands on the server's copy
  from the landing on (§ An editor whose create landed stands on the
  server's copy, before it can move).

The wait is kept where moving on needs the server's answer. Each case is named
where it is decided:

| Kept wait | Why | Where |
|---|---|---|
| An AFTER-SAVE action (Email, Clone, Print PDF, a new record's action through `onAfterSaveActionOnCreate`) | the action acts on the server's copy: its PDF, its email, the real id | `_onAction` calls `_runSave` without `background` |
| A plain Save with Print After Saving on | the print downloads the server's PDF of what was just saved | `_onSave`'s `thenPrint` |
| A save that adds an invitation (no key yet) to an existing billing document, or a contact (no id yet) to an existing client / vendor | a second save before the keys and ids return sends them again; the server finds invitations by key and recreates id-less contacts (docs/contacts-and-invitations.md) | `needsServerReply()` |
| An existing record whose number was cleared | the server takes the next number from the counter, and a second save before it returns would take another | `needsServerReply()` |
| A record with an `unconfirmed` change | the save queues behind it and goes nowhere until the user decides, which only the immediate `unconfirmed` answer says | `save()`: `heldOnUnconfirmed` |
| Settings editors and dialogs (`SettingsEntityEditScaffold`, the inline client create, the designer) | small saves whose callers read the result | they call `save()` without `background` |

Two candidates are deliberately not on the list. A `confirmSave` check (a
payment applied to an invoice a card payment may already have paid, a new
client against the plan's cap) is answered before anything is queued; once it
says yes, the save is an ordinary one, and waiting would only slow every
client and payment save. A 412 is not on the list either: a password-gated change is captured by
`ConfirmPasswordSheet` before the save is queued, and a row the server parks
for its password raises the shell's sheet whether anyone waits or not.

Validation moved forward to make up for the wait. A save the server would
refuse is refused on the device first, and a number already taken is caught
before Save (docs/form-fields.md § A save the server would refuse is refused on
the device, § A number the server holds unique is checked before the save).

Tests: `test/ui/core/edit/generic_edit_view_model_background_save_test.dart`
(an immediate return with the server held, the background 422 / 5xx /
success / unconfirmed, stop on dispose, the kept waits), and the scaffold
cases in `entity_edit_screen_scaffold_after_saving_test.dart`.

## Staying on an existing record reloads the form from the stored copy, never keeps the draft it saved

`GenericEditViewModel._original` is final and never rebased, and a save only
latches the form clean (`_savedClean`). Kept open as it was, the form would
hold a draft that never saw the server's reply — totals, the assigned number,
invitation keys, line ids — and the next Save would send it back. A change
reverted after the save would also read as dirty, against the stale original.

So after a plain Save the scaffold re-runs `fetchExisting` and `reloadVm`
(`buildVm` where a screen has none) and swaps the new view model in
(`_reloadAfterSave`). A save that waited for the server finds the server's
copy stored by the time `save()` returns. A save that went to the background,
an offline save, or one whose wait timed out finds the local copy, which is
the draft. The background save reloads again once its row lands (§ Save never
waits for the server). The form below remounts on the new view
model (`_generation` keys it), so no field keeps a value seeded from the old
one; the old view model is disposed after that frame. What the form shows
about itself — the selected tab — rides across in
`GenericEditViewModel.formUiState`, which the scaffold copies into the new
view model.

**The common case keeps the form.** When the stored copy is the draft on the
wire — same id, nothing `toApiJson` carries differs, which is what a server
that kept the record as it was sent gives back — there is nothing stale for a
field to show, and rebuilding the whole form (a 50-line invoice's table, on a
slow laptop) bought nothing. So the scaffold asks the screen's `carryEdit`,
which compares exactly that and hands back the stored record itself when
nothing changed (`_sameOnTheWire`), and on a match rebases the view model in
place (`GenericEditViewModel.adoptSavedRecord`: original and draft become the
stored copy, so a later edit compares against it) and keeps the form, its
focus and its scroll. Anything the server set — a number, a total, a contact
id — differs on the wire and still takes the rebuild below; so does a screen
without `carryEdit`. What the wire leaves out (timestamps, invitation
history, documents) is read from the draft by whatever shows it, and changes
with it. Failure state is re-read for the kept view model as for a rebuilt
one (`_hydrateFailedSync`, `hydrateUnconfirmed`). Tests: the "a record the
server kept as sent" group in `entity_edit_screen_scaffold_after_saving_test.dart`.

`canKeepEditing` is asked first: an invoice that is now locked, or an invoiced
task while the company locks those, goes to the record instead, with no dialog. A record that can no longer
be read back goes there too.

## A reload never re-applies an edit route's one-shot extras

Three edit routes carry a one-shot `extra` that `buildVm` applies to the form
it opens: invoice "Add to invoice" (`cloneFrom`, the invoice with the task's or
expense's line appended, for review), the record screen's Contacts "+ Add"
(`addContact`, a blank contact on a client or vendor) and a tapped line
(`openLineItem`, the billing documents). The record a Save just wrote already
holds what the extra asked for, so applying it again was a bug each time: the
reloaded invoice showed the stale handoff draft, dirty, and the next Save
reverted the user's later edits; every Save added another blank contact; the
line's dialog reopened and the narrow strip jumped to Items after every Save.

So a screen with such an extra passes `reloadVm` — `buildVm` without it
(invoice, client, vendor) — and `BillingDocEditLayout` consumes
`openLineItem` once per form through `formUiState`
(`billing_doc_edit.opened_line`), which the reload carries across; the
reloaded strip opens on its usual tab (Items for a saved document, Details for
a new one), like any strip mounted after the request was served. Tests: `reload_skips_one_shot_extras_test.dart`,
`open_line_item_test.dart`.

## An edit typed while the save was out is kept

Where it still waits for the server (§ Save never waits for the server), `save()`
waits up to 30 s, and even a background save awaits the local write. An edit
typed meanwhile was not sent; latched clean, the reload threw it away and the guard let the user
leave without it. `save()` keeps the draft it sent and compares it, by value
(freezed `==`), with the draft at the end (`editedDuringSave`) — an edit typed
and undone is no edit. The draft is taken before the local write, which awaits
too, so a keystroke during it counts. And the scaffold looks once more right
before it swaps the reloaded view model in: an edit typed while the record was
read back keeps the form as it is, dirty, rather than going under the reload.

- **An existing record**: the form stays dirty with the edit, and the scaffold
  keeps that view model instead of reloading.
- **A new record**: its form still latches clean (it leaves `/x/new` either
  way, and the route's exit guard must not ask), and the edit rides to the
  record's editor. The scaffold parks the draft the save sent
  (`lastSentDraft`) beside the form's draft, by company and
  `<basePath>/<id>`; the editor that opens there takes it and adopts
  (`adoptUnsavedDraft`), dirty, the screen's `carryEdit` of the two over the
  stored record. An entry is one-shot — taken, or dropped when the record
  can't be read — and stale after a minute. A screen without `carryEdit`
  loses the edit, as before.

**Only what changed is carried.** The first version laid the whole create
form's draft over the record the server had just made, and the next Save
sent what that form never had: client and vendor contacts without ids (the
server's `ClientContactRepository::save` deletes and recreates them, so ids
and keys churn and queued references dangle), invitations without keys
(`BaseRepository::save` soft-deletes and recreates them, losing the keys and
the DocuNinja signing state), and blanks where the server had filled a value
(a due date from the payment terms). `carryChangedFields` (`carry_edit.dart`)
compares the sent and the edited draft on the wire (`toApiJson`) and lays
only the changed top-level keys over the stored record's. The record is
rebuilt from that map (`fromApi`), and each entity's function in
`carry_edit_entities.dart` puts back what the wire does not carry — the id,
local state, timestamps, documents, as its repository's decode overlays them
— and every list the edit left alone, as the stored objects themselves. An
edit that changed nothing on the wire carries nothing.

A list the edit did change keeps the server's identity the way the server
matches it, never by a place where an item may have been added or removed:

- **Invitations** by contact (`keepStoredInvitations`): the server finds an
  invitation by its key alone (`getInvitation`), so a key handed to the wrong
  contact would be that contact's link. An invitation for a contact the
  stored record already invites is that stored invitation (key, signing
  state, history); one newly ticked carries no key, and the server makes it;
  one unticked is gone.
- **Contacts** by place only while their number is unchanged
  (`CarriedList.byPosition`): the server updates a contact by `id` and
  deletes the stored ones a save leaves out (`ClientContactRepository::save`).
  A contact added or removed while the create was out can't be matched
  safely, so the stored contacts stay and the editor says so once ("Contacts
  changed while saving weren't kept. Add them again.").
- **Line items** carry no identity: the server drops a line's `id` / `_id`
  (`CleanLineItems::cleanItem`) and matches nothing by it, so the edited lines
  go as they are.

Tests: `generic_edit_view_model_edited_during_save_test.dart`, `carry_edit_test.dart` and the
scaffold cases in `entity_edit_screen_scaffold_after_saving_test.dart`.

## The reload keeps the scroll position

The remount would put a long form back at the top. Just before it, the
scaffold records the form's own scrolled vertical scroll views (a `GlobalKey`
per generation) — the outermost ones, never one inside a text field, whose
offset could otherwise land on another field when a sibling comes or goes —
each keyed by its place in the tree — the widget type
and child index of each element on the way down. After the remount it jumps
the scroll view at the same path back. Matching by count or by order failed on
the wide billing documents: the PDF pane's spinner turns into a preview with
scroll views of its own a frame later, and a multi-line field brings one too.
An offset past the extent the content has so far waits up to ten frames for
late content (a stream, a fetch) before settling for the end.

## The PDF preview keeps its last render across the reload

The remount also took the preview's last good render with it, so it flashed
to a spinner after every Save. The billing layout keeps a `BillingDocPdfMemo`
in `formUiState`; `BillingDocPdfView` writes it on every good render (and
clears it when it drops its PDF), and a new view that finds bytes in it shows
them at once and refreshes quietly — the `contentRevision` path of
docs/pdf-preview-refresh.md, so a failed refresh keeps them, marked stale.

## A new record moves to its own edit route, under the real id once its create landed

Staying on `/x/new` would make a second record on the next Save (`isCreate`
stays true), and a restart would restore a blank form. The scaffold resolves
the saved `tmp_` id through `id_remap` (`resolveAnyType`): the `tmp_` id after a save that went to the background (the usual case
online), offline, or after a timeout; the real id after a save that waited.
An editor on a `tmp_` id moves to the real id once the create lands, if its
form holds no edit (§ Save never waits for the server). One with an edit
stays on that route, rebased on the server's copy with its edit carried
(§ An editor whose create landed stands on the server's copy, before it can
move); a Save that still names the `tmp_` id is rebound to the real id by the
repository (the next section). Leaving `/x/new` replaces its history entry
(`isTransientCreateRoute`), and the edit route sits under the record's, so
Back and ✕ land on the record. A new record's Documents tab goes with the
create form: a saved record's files are on its record screen.

**The move waits until the editor is on screen.** `go` from a branch the
user has left switches back to it (`StatefulShellRoute.indexedStack` keeps
every visited branch mounted), so a create that landed while the user was in
Clients pulled them back into the invoice editor — and since focus leaving the
form is what released a held move, the sidebar click itself could fire it.
`_followLandedCreate` moves only while `_onStage()` — `TickerMode` on and the
route current in its navigator — and otherwise marks the move waiting, made
from `didChangeDependencies` when the editor is shown again (still subject to
the no-edit, focus-at-rest rule). Pinned by
`entity_edit_screen_scaffold_after_saving_test` › an editor whose create
landed while it was out of sight moves only once it is shown again.

**A refusal of the create is shown in this editor.** The form that made the
save is gone (`stopAwaiting` handed the row to the shell), and this one read
the outbox only as it opened, before the answer. So the 422 reached only the
shell's toast, whose View opened this same editor — a no-op — while the form
showed nothing but `SyncFirstBanner`. An editor on a `tmp_` id now listens to
`SyncRepository.events` for a `ValidationFailedEvent` / `DeadEvent` of its
record and re-runs `_hydrateFailedSync`, which links the failed create
(banner, inline field errors, Save sends the create again). While it is on
screen it owns the notice: `SyncEventListener` asks
`EntityEditScreenScaffold.showsFailuresOf(id)` and stays quiet (docs/sync.md
§ A failure names its record, once) — for a save only (a create or update,
what the form links): a Mark Sent or email queued against the record and
failed with its create still gets the shell's toast (`sync_event_listener_test`
› a new record's editor silences only its saves' failures). Out of sight, the shell's toast stands
and the form still shows the failure when the user returns. Pinned by › a new
record whose create is refused after its editor opened shows the refusal in
the form.

## A save rebound from a tmp_ id keeps the number the create got, and the ids of its contacts and invitations

`toApiJson` always sends `number`. A form opened on a record before its create
landed holds the blank number the create was sent with; when that record is
then saved as an update, the server's `TrimStrings` /
`ConvertEmptyStringsToNull` middleware turns `""` into null, `fill()` stores it
(`BaseRepository::save`), and `ApplyNumber::run` sees a blank number and takes
the next one from the counter — so the number the create got is skipped
(server `app/Services/Invoice/ApplyNumber.php`, with
`counter_number_applied` = `when_saved`, the default; the demo company reads
`when_saved`). Read-only probe on 2026-11-20: the demo's
`/api/v1/companies` settings carry `counter_number_applied: when_saved`; the
write itself was not probed, so the skipped number is the server source's
answer, not a measured one.

The repositories' `save()` already rebinds a `tmp_` id whose create landed;
`BaseEntityRepository.numberKeptOnRebind` now also keeps the stored record's
number there when the draft's is blank (invoice, quote, credit, recurring
invoice, purchase order, task, expense, recurring expense, project, client,
vendor, payment). Only on a rebind: a blank number on a record the form opened
with a number is the user clearing it, which does ask the server for a new
one.

The same draft names its contacts without ids and its invitations without
keys. The server deletes and recreates contacts a save sends without ids
(`ClientContactRepository::save`), so the rebind also gives the draft's
contacts the stored ids (`withStoredContactIds`,
`lib/domain/record_identity.dart`) — but only where it is sure which contact
is which, since a contact given another's id takes that one's portal link
(`contact_key`), password and invitations. Place alone is not enough: the
server stores and returns contacts primary first (`orderBy is_primary desc`,
and its contact repositories sort what a save sends the same way), where the
form keeps the user's order. So a unique email matches first; the rest are
paired in the server's order and stand only as the same person by name with no
email on either side; and a list of another length, or any pair that doesn't
stand — a contact removed and another added in its place — goes as the draft
has it. Invitations
take the stored invitation for the same contact, key and signing state
(`invitationsByContact`): the key goes on the wire only with `can_sign`, which
the server applies with it (client and vendor, and the five billing
documents).

An update queued *before* its record's create lands (offline: create, stay,
Save again) carries the blank number in its payload. When the create lands,
`OutboxDao.rewriteTempIdInPayloads` — which rewrites the queued rows' `tmp_` id
— also drops a blank `number` from such an update, so the server keeps the
number the create got; a number the user typed is sent as is. Its contacts get
the ids from the create's reply on the same rule
(`BaseEntityRepository.fillQueuedContactIds`, from the client and vendor
`applyCreateResponse`, matching on the payload's `email`, names and
`is_primary`). Its keyless invitations are left: the server soft-
deletes the invitations whose keys a save leaves out and then restores the
trashed one for the same contact (`BaseRepository::save`), so the key — and,
unless the request says otherwise, `can_sign` — survive.

## An editor whose create landed stands on the server's copy, before it can move

A new record's editor opens on the `tmp_` copy the device wrote: the create
form's draft, so no number, and blank wherever the user left a field to its
default — the terms and footer a new document shows muted (`createCascade`),
the client's public notes. The server fills those in on create
(`InvoiceService::fillDefaults`), and only on create: an update stores what
it is sent. The editor moves to the real id when the create lands only while
nothing holds it there (an edit, a focused field, another section on screen),
so a user still working in the form kept that copy. Then (invoiceninja/app#246,
a beta user's new invoice for a project):

- the terms field read blank where the record had the default terms, and
  the next Save sent them back blank — wiping them on the server;
- Print / Download PDF, which skip the save on a clean form, dispatched the
  draft and its `tmp_` id (`requireSynced`'s "sync first" toast);
- after the Save's reload remounted the strip, `SyncFirstBanner` found no
  create row and said "not synced yet" over a Sync now with nothing to send.

So `_followLandedCreate` first rebases the form in place
(`_rebaseOnLanded`): its original becomes the stored record, read through
`fetchExisting` with the `tmp_` id (the repository's `watch` follows
`id_remap`), and an edit in it is laid over that record by the screen's
`carryEdit` — only the wire keys the user changed, the rest as the server
has them. Nothing is rebuilt (the user may be typing, or have a picker
open), so a field shows what it showed until the form moves or reloads; the
Save and every action already act on the server's copy. Once only, never
while a save of the form is out (its landing reloads the form,
§ Save never waits for the server), and not on a screen without `carryEdit`.

The strip, for its part, treats a `tmp_` id with an `id_remap` row as synced:
a create that landed before it first looked says nothing
(`SyncFirstBanner._readLanded`).

Not covered: an update queued *before* the create landed (offline, or two
Saves inside a second) was written from the copy the form had then, and
still sends its blanks; only the number is dropped from it (the previous
section but one).

Tests: `test/ui/core/edit/landed_create_rebase_test.dart`;
`sync_first_banner_test.dart` › a record whose create already landed says
nothing.

## Save stays enabled, gives the focus back, and never creates twice

Save is enabled on an unchanged record too, as in React: a re-save makes the
server recalculate, and a click during a line-item cell's 250 ms commit is not
swallowed (a first version disabled it while the editor stayed open).

The save takes the focus away to commit the field the user was in; a Save
that keeps the editor open gives it back. The scaffold notes the focused node
when the save begins (`focusAtSaveOf`); on a form that stays, that node gets it
again, and on a reloaded one the focus node at the same place in the new tree
— the same path the scroll restore uses — a few frames given for it to build.

A held Enter repeats, and each repeat submitted the field again — a save per
repeat with Save always enabled. `FormSaveScope.trySubmit` submits once per
press and ignores the repeats until the key is up; a soft keyboard's Done,
with no key held, always submits.

A new record's form, once its create succeeded, refuses another Save
(`save()` returns null): `onSaved` awaits a few reads before it navigates away,
and a Save in that window made the record twice.

Tests: `test/ui/core/edit/entity_edit_screen_scaffold_after_saving_test.dart`,
`test/app/after_saving_controller_test.dart`,
`test/ui/core/list/go_after_entity_save_test.dart`,
`test/data/repositories/number_kept_on_rebind_test.dart`,
`test/ui/core/edit/generic_edit_view_model_edited_during_save_test.dart`,
`test/ui/features/billing_shared/edit/reload_skips_one_shot_extras_test.dart`,
`test/ui/features/billing_shared/edit/open_line_item_test.dart`.

## Print After Saving adds a print to a plain Save; ⌘P is the menu's Print PDF

Beta feedback asked for a setting that prints a document straight after it
is saved. "Print After Saving" is a device preference
(`DevicePrefKeys.printAfterSaving`, `PrintAfterSavingController`, Device
Settings → Forms, under After Saving), off by default, device scope like After
Saving. It applies to the editors that have a Print PDF — invoice, quote,
credit, recurring invoice and purchase order, each passing its
`<E>Action.printPdf` as `EntityEditScreenScaffold.printAction`; every other
editor passes none, and the setting and ⌘P do nothing there.

**The print is an add-on to Save, never a substitute for it.** With the setting
on, a plain Save — the button, Enter, ⌘S, the save-failed banner's Retry —
is still the whole plain Save (`EntityEditScaffold._onSave`): the "Saved"
toast, After Saving (stay in the editor or go to the record), the reload from
the stored record, a new record moving to its own edit route. Between the
toast and `onSaved` it runs the menu's print dispatch against the saved
record (`_printSaved`): a new record through `onAfterSaveActionOnCreate`
(`dispatchAfterSaveOnCreate` resolves its `tmp_` id first; its "took over
navigation" answer is ignored, since the Save's own navigation follows), an
existing one through `onAfterSaveAction`. No print code of its own.

A first version routed the setting through the menu's AFTER-SAVE path
(`_onAction`) instead, and so took the menu's quirks with it: no "Saved"
toast, no After Saving navigation and no reload on an existing record (the
form kept the draft it had sent — the stale draft § Staying on an existing
record reloads the form warns about), and a new record went to the record
whatever After Saving said.

**The print is awaited before `onSaved`, while the editor is mounted.** The
dispatch downloads the PDF and checks `context.mounted` before it prints;
`onSaved` may leave for the record (View Record) or remount the form on a
reloaded view model (Edit Record), and a print started after either would
print nothing. The menu's create path orders it the same way. The cost is
that the navigation waits for the download and, on desktop, for the print
dialog to close.

What the dispatch does is the menu's: offline, a new record's print says
"sync first" (`tmpGate`; the PDF is the server's) and an existing one's PDF
download fails with its error toast — either way the Save itself still
completes and navigates. A save refused (validation, a 422) or failed
(network, 5xx) never reaches the print.

**⌘P (Apple) / Ctrl+P (elsewhere) saves then prints in those editors whatever
the setting says** — exactly the menu's tap (`_onAction`), skip-redundant-save
included, so an unchanged record just prints, and an existing record stays as
it is afterwards, as with the menu's Email or Clone. It binds one modifier per
platform, not ⌘S's pair: ⌃P is Cocoa's previous-line key inside a Mac text
field, and Win+P is Windows' display switcher. The action is always enabled,
so the key is consumed even while the form is saving: on the web an
unconsumed ⌘P is the browser printing the page. The keyboard side — the hint
bar, the `?` dialog, and the focus owner that lets it fire with no click — is
in `docs/keyboard.md` § An edit form owns its focus, so ⌘S and ⌘P need no
click.

Tests: `test/ui/core/edit/entity_edit_scaffold_save_and_print_test.dart`
(the setting on and off, refused and failed saves, the create path, ⌘P), and
the `Print After Saving` group in
`entity_edit_screen_scaffold_after_saving_test.dart` (both After Saving
modes, existing and new records, the print landing while still mounted).
