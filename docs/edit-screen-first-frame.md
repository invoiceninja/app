# What an editor shows before its record is read

Companion to CLAUDE.md § Forms. The code is `_seedFor`, `_provisional` and `_load` in `lib/ui/core/edit/entity_edit_screen_scaffold.dart`; the test is `test/ui/core/edit/entity_edit_screen_scaffold_first_frame_test.dart`.

## An editor opened from a list shows its form on the first frame, inert until the stored read

**What was slow.** `EntityEditScreenScaffold` built its view model only after `fetchExisting` answered: a Drift read of the row and, for an invoice, `resolveInvoiceLockReason`, which awaits the settings cascade. Until then the editor was a spinner under a "Edit" title. On a slow Windows laptop with 10,000 invoices that was a visible beat on every Edit, on top of the route transition.

**What it does now.** When the editor opens beside a master-detail list (`MasterDetailNavScope`), the list has already rendered the record: `itemById(id)` is the same decoded row the record screen seeds itself from (`EntityDetailScaffold`). The scaffold builds the view model from it in `didChangeDependencies`, so the form is on screen in the first frame, and then runs `fetchExisting` as before. Until that answers the form is *provisional*:

- the form body (not the header: Cancel and the close button stay live) sits under an `IgnorePointer` and an `ExcludeFocus`, so no pointer reaches a field and Tab cannot reach one, and nothing typed can be lost if the form is rebuilt from the stored row; the pointer shows the busy cursor over it. The wrappers are always in the tree with their values flipped, never added or dropped, so a field keeps its element (docs/form-fields.md);
- `canSave` is false, which also turns off Enter-to-save and ⌘S;
- the record's actions do nothing (`EntityEditScaffold.actionsEnabled`): the ⋮ menu's Mark Sent, Email, Clone, Cancel and ⌘P / Ctrl+P. A SAVE-PARAM action on an existing record does not ask `canSave` (an untouched record must still Mark Sent), so before this a tap in the window queued a full save of the list's copy — possibly older than the stored row, which the queued save then overwrote — or emailed / cloned that copy. Pinned by "while provisional the record's actions do nothing".

When the stored read answers:

| Stored row | What happens |
|---|---|
| equal to the seed (deep freezed `==`; the common case, often the same instance) | the provisional view model stands; the form becomes live, and its autofocus field takes the focus (below) |
| different | a view model is built from the stored row; the form remounts on it (a new generation and form key, as a stay-in-editor Save does); the seeded one is disposed after the frame |
| missing | not found, as before |
| the read throws | "An error occurred" with **Retry**, which reads again behind the spinner; the seeded view model is disposed. It used to leave the provisional form inert for good — no input, Save off, nothing said — and an unseeded editor's spinner never stopped (`_loadFailed`; the test's "a stored read that fails offers Retry") |
| an invoice the lock check refuses | the lock dialog and the pop, as before: the form was never editable |

**Why this is not the `peek_is_seed_only` exception it looks like.** That lint (`test/lint/peek_is_seed_only_test.dart`) exists because a seed that anything *branches on* becomes a second, unsynchronised copy of state Drift owns. The seed here never decides anything: nothing can be typed into or saved from the form it builds, and the stored row replaces it whenever the two differ. It is also not a repository `peek`, so no allowlist entry was needed: it is the list's own last emission, the seed the record screen already uses.

**What is not seeded.** A deep link, a cold start or any route with no list beside it (no `MasterDetailNavScope`, or the row not in the list's window) keeps the spinner. So does a create's carried edit (`_carriedEdits`), which only the stored read can merge.

**A staged hand-off is never seeded.** `buildVm` may take a one-shot hand-off (`Services.takeEditDraft`, an "Add to invoice" draft). When the stored row differs from the seed, `buildVm` runs a second time, and a seeded first build would already have taken the draft, so the form that stands would open without the added lines. So while `Services.hasEditDraft` says one is waiting for this record, the editor is not seeded: one build, from the stored row, exactly as before. Pinned by "a staged hand-off is not taken by a seeded build" in the test.

**A line to open is never seeded.** The record screen's tap on a line opens the editor with that line's dialog up (`OpenLineItemRequest`, `BillingDocEditLayout.openLineItem`), served once, as the form mounts. A seeded form that the stored row then replaced served it twice: the layout's one-shot mark lives in the view model's `formUiState`, and the replacement starts with an empty one, so a second dialog opened, and whatever was typed in the first went back to a form already disposed (`edit_line_item_flow.dart`'s `if (!context.mounted) return`). On a phone that is the common case, not a race: the list under the full-page record is offstage with its watches paused (docs/offstage-watches.md), so after a save on the record its row is the pre-save copy and the seed differs from the stored row. The five billing editors pass `seedFromList: openLineItem == null`, so such an editor waits for the stored row, as before seeding. Pinned by `test/ui/features/billing_shared/edit/open_line_item_seed_test.dart`.

**A paused list's seed is still trusted, and that is deliberate.** It can be older than the stored row (the phone case above), but nothing can act on it: the form is inert, its actions do nothing, and `_seed == existing` replaces it with a form built from the stored row. What remains is a frame or two of the older values under the busy cursor — the same flash the record screen's own seed already accepts (`EntityDetailScaffold`).

**The autofocus field takes the focus once the form is live.** Autofocus is applied once, as a field mounts (`EditableText` asks its `FocusScope` in `didChangeDependencies`), and a seeded field mounts under the provisional `ExcludeFocus`, where it cannot take it — so a document's Name, opened from the Documents list beside it, lost its autofocus. When the seeded form stands, `_autofocusAfterProvisional` gives the first autofocus field under the form the focus after the flip, only while the focus is at rest above it (the form's resting owner, the route's scope), never taken from a dialog or a field the user moved to. A form rebuilt from the stored row mounts afresh and autofocuses as before. Pinned by "the autofocus field has the focus once the form is live".
