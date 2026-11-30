# Entering a payment

Companion to CLAUDE.md § Sync — non-obvious rules. How the payment create / edit form (`lib/ui/features/payments/widgets/edit/payment_edit_layout.dart`) is laid out, how a new payment is applied to invoices, and how its receipt is sent. Payment types have their own doc: `docs/payment-types.md`.

## A payment's receipt is sent by the bulk email action, and email_receipt only rides a create

The server reads `?email_receipt=` in exactly one place: `PaymentRepository::applyPayment` on the server sends the receipt `if (! $is_existing_payment && ...)`. A `PUT /payments/{id}?email_receipt=true` sends nothing. For a long time the record's Send Email action did exactly that — re-saved the payment with `sendEmail: true` — and toasted "Emailed" for a receipt that never went (the PUT also echoed the whole cached record back).

So:

- **An existing payment's receipt** is `PaymentRepository.emailReceipt` → an outbox row of `MutationKind.emailEntity`, payload `{id}` → `POST /payments/bulk {action: 'email', ids: [id]}` (the handler is in `_wirePayment`). This is the route React (`bulk([id], 'email')`) and v1 (`EmailPaymentRequest` → `bulkAction`) use. A payment still being created is fine: the row waits behind the create, and its temp id is rewritten when the create lands.
- **A new payment's receipt** rides the create: the form's Email receipt switch (`PaymentEmailReceiptSwitch`) sets `sendEmail`, which `PaymentsApi.create` lifts to `?email_receipt=true|false` — always sent, so the server's own default never applies.
- **`PaymentEditViewModel.performSave` sends `sendEmail: false` on every update**, and `sendEmail: isCreate && …` on a create (a failed create re-saved from its record has no switch).
- **The new-payment form offers no Send Email action** (`PaymentActions.editScreenItemsFor`). The edit scaffold runs an action by saving first and then dispatching it, so on a new payment Send Email would have created the payment — with the switch's receipt — and then sent another. The edit form of an existing payment keeps the action and has no switch.

Tests: `test/ui/features/payments/widgets/payment_actions_test.dart` (the edit screen's action bar), `test/ui/features/payments/payment_edit_view_model_test.dart` (email receipt group), `test/data/repositories/payment_repository_test.dart` (`emailReceipt enqueues an email row, not a re-save`).

## The Email receipt switch starts at client_manual_payment_notification

`seedPaymentReceiptDefault` resolves the settings cascade's `client_manual_payment_notification` (Settings → Online Payments → Emails) for the chosen client — client, group, company — and the company's before a client is chosen; it re-seeds on every client change until the user flips the switch (`PaymentEditViewModel.seedSendEmail`). React seeds the company's. Switching it on checks the client's primary contact has an address (`ensureRecipientEmail`, `invitations: null` = the primary contact, which `EmailPayment` mails) and offers to add one; declined, the switch stays off.

## A new payment is applied through the Apply to invoices table

Once a client is chosen, `PaymentApplyInvoicesSection` (`payment_apply_invoices.dart`) lists the client's open invoices as ticked rows — number, due date (the partial due date first, red in `overdue` ink once past due), balance, and an editable applied amount per ticked row — with Select All. It replaced a picker row per invoice and a Select Invoices dialog. Before a client is chosen, the Received from card's invoice picker (`PaymentInvoicePicker`) is the way in: picking an invoice picks its client, and the table opens with that invoice ticked — as does an invoice's Enter Payment (`stageCreateDraft`).

- **The Client field is `ClientPickerFieldWithCreate`, and nothing on the form holds a whole table.** It was a `SearchableDropdownField` over every client, built in `build` under the form's `ListenableBuilder`, so each keystroke re-read and re-decoded up to 5,000 clients (a slow laptop with a large account, measured by `screens.payment_edit_typing`: ~340 ms a keystroke before, see docs/performance-tracking.md). Switching client with something allocated still asks first; backing out remounts the field so it shows the client the payment still holds (the field commits its pick before telling the form), and the remounted field takes focus back once its name is in (`ClientPickerField.autofocus`), so a keyboard user carries on from it. The invoice picker holds only the newest fifty payable invoices (`InvoiceRepository.watchPayable`, made once per client, its clients read by id) and searches the whole cache, then the server, for a typed query (`SearchableDropdownField.searchItems`). The Apply table's rows are re-derived only when a stream emits or the ticks change, never per keystroke.
- **Ticking goes through `applyInvoiceSelection`**: a ticked row starts at the partial when the invoice has one, else the balance, capped by what is left of an amount the user typed. While the Amount is untouched it follows the ticks (`replacePaymentables`).
- **An allocated row always shows** (`payableInvoicesForApply`), even an invoice archived since or not cached on the device — what the payment applies is never hidden.
- **The list is what the device has cached after `ensureUnpaidForClientLoaded` and a drafts fetch.** When either did not fit one page the table says "Not every open invoice is shown", offers a filter that also searches the server (`client_status` draft + unpaid, the typed text), and runs the record's oldest-first fetch (`sort: date|asc`, as `oldestUnpaidInvoice` does).
- **Auto-apply oldest is offered only once "oldest" is known** — the answer was complete, or the oldest-first fetch landed — and is disabled at a zero amount. It skips drafts (nothing is owed on an unsent invoice), pays every partial before any full balance, then the balances oldest first (`autoApplyOldestFirst`), and sets the rows exactly (`setInvoiceAllocations`).
- **Edit mode applies nothing.** The server treats every `invoices[]` entry on an update as a new application, so the edit form hides the table, and `PaymentRepository.save` strips `invoices` / `credits` from the PUT. The record's Apply action is the way to apply an existing payment's unapplied money.

## Applied and Unapplied, never credit

The footer under the table shows **Applied** (the invoices net of the credits that pay them too, `netApplied`) and **Unapplied** (what the amount received leaves over, `unappliedAmount`). Money left on a payment stays on the payment; it is not a credit note, so it is never labelled "credit". The save rules it shows in error are the ones `validateForSave` enforces: credits outweighing invoices (`credit_payment_error`), invoices outweighing the amount plus credits (`amounts_do_not_balance`, the server's `PaymentAmountsBalanceRule`), and — while the company has Manual Overpayments (`enable_applying_payments`) off — any amount left unapplied (`over_payments_disabled`). v1 hid the Amount field in that state, so a payment was always the sum of what it applied; the company flag is read once the form opens.

## The form is laid out for the slide-over panel

`/payments/new` opens in a 440–560 px slide-over by default (`_kEditDefaultsToSlide`), so the single column is the layout most users see. Main column: Received from, Details (Amount | Currency, Date | Type, Number | Transaction reference, each a `FormFieldPair`), the create-only Apply to invoices table, Credits and the Applied / Unapplied footer, Tags, and the create-only Email receipt switch. On a new payment with a client chosen, the Apply to invoices block moves up between Received from and Details: picking invoices is the next step after the client, and below Details it sat a phone screen down (invoiceninja/app#213). Both blocks are keyed (`payment-apply`, `payment-details`), so the move reorders them rather than remounting the Details fields. The sidebar (below the main column when narrow): Currency conversion, Notes (private, with the "Only your team sees this" hint), Documents (`FormDocumentsCard` and its plan gate), Custom fields.

## A payment shows its effect at once

A payment used to change only its own row: the invoices it paid and its client kept their old balance and status until the server answered and the follow-up refetch (`_refreshRelated`, after landing) came back — seconds on a large account, forever offline. Now `PaymentRepository.create` and `apply` write a **projection** of the server's side effects in the same transaction as the enqueue (`PaymentProjectionStore.project`, rules in `lib/domain/payments/payment_projection.dart`).

**The rules are the server's**, read from `PaymentRepository::applyPayment`, `Invoice\MarkSent` and `Invoice\ApplyPayment`:

- **A draft is marked sent first**: status Sent, its balance grows by its amount (a draft's server balance is 0 — `InvoiceSum` leaves it alone), and so does the client's balance.
- **Less than a partial (deposit) still owed**: the partial, the balance and paid-to-date move by the payment; the status is not touched (stage 1 never calls `setStatus`).
- **Otherwise**: the payment, capped at the balance, moves from balance to paid-to-date; Paid when it covered the balance, else Partial; a partial in play is cleared with its due date. `updateBalance` makes it Paid whenever the balance rounds to zero at 2.
- **The client's balance** moves by what came off each invoice (plus each draft's amount). **Its paid-to-date** moves only on a create, by the whole amount received (unapplied money included; a zero amount means the allocations' sum, as `StorePaymentRequest` derives it). An applied existing payment moves nothing: it was counted when created.

Money is `Decimal` throughout; balances are differences of stored values, never re-rounded, so there is no scale to choose beyond the server's own 2-decimal "rounds to zero" test.

**Left to the server's copy**, because the outcome is not certain from the device:

- a payment with an exchange rate other than 1, or in a currency other than its client's (the whole projection is skipped);
- the client's side when the payment also applies credits (`ApplyCreditPayment` moves the client too), or when any allocated invoice was not projected (its share of the client's balance is unknown) — the projected invoices still show, their allocation amounts are exact;
- a cancelled or reversed invoice, a deleted one, one of another client, and a draft with a local edit (its stored amount may not be the server's);
- the due date `setDueDate` may fill in, reminders, the auto-archive of a paid invoice, the payment's own `applied` after an Apply, refunds and gateway fees.

**A projected row is written `is_dirty`**, which keeps it on screen while the payment waits (every fetch writes through `upsertAllPreservingDirty`, which skips a dirty row) and shows the record as not yet synced. Offline it stays until the payment goes. How the server's copy then wins: docs/sync.md § A projection gives way to the server's copy. A status verb or archive of the same invoice (docs/sync.md § A status verb writes its result locally first) shares the flag: when that row dies, is discarded, or an Undo takes an unsent archive back, the flag stays while a queued payment still projects onto the record (`PaymentProjectionStore.holds`, asked by `SyncRepository._releaseDeadLifecycleDirty`, `_reconcileDiscardedDirty` and `BaseEntityRepository.restore`).

**A reverted projection is never silent.** A payment create or apply that dies (a 422, any permanent 4xx, retries spent) surfaces through `SyncEventListener` as "Payment not saved" — toast or, online and unwatched, the modal — saying its invoices and client show their balances from before it, with View. The engine passes the row's kind on `DeadEvent` / `ValidationFailedEvent.mutationKind` for this (`_revertsPaymentProjection`). A discard is the user's own gesture on the Outbox, so it reverts with no toast. The invoices' Unsynced pill still says "pending outbox" with no mention of the payment: naming it would mean an outbox lookup per row for a pill that has no other reason to read the outbox, so it is left as is.

**A re-save of a payment whose create is still queued** (the form saved, the send failed and stayed pending, Save again) does not project twice: the same allocations keep what is shown; changed ones release the old projection for the server's copy and project nothing new, because a cleared partial or a draft's status cannot be taken back exactly.

Tests: `test/domain/payments/payment_projection_test.dart` (the rules), `test/data/repositories/payment_projection_test.dart` (through the real sync engine: projected at once, kept offline, replaced when the payment lands, kept under a queued invoice edit and under another queued payment, reverted on a 422 and on a discard, Apply without paid-to-date).

## The Apply dialog opens at once

The payment record's Apply action (`applyPaymentToOldestInvoice`) used to run a page fetch and up to three re-fetches (`oldestUnpaidInvoice`) before its dialog appeared, with nothing on screen. `ApplyPaymentDialog` now opens on the oldest candidate the device has cached (`cachedOldestUnpaidInvoice`, a Drift read) with a "Checking the balance…" line, while the same check runs behind it:

- **Apply stays off until the check confirms an invoice.** The confirmed one replaces the cached one when it differs — because the cached one was paid since, or because the check's page fetch turned up an older unpaid invoice the device had never cached.
- **A change is said in words, and "paid" only when it is known.** When the confirmed invoice is not the cached one, a line says why the number, balance and amount just changed. A different invoice alone does not prove the cached one was paid (the second case above leaves it unpaid), so `checkApplyTarget` re-reads the cached invoice after `oldestUnpaidInvoice`: the check re-fetches each candidate it passes over, so one it found paid reads as paid (paid status, or a zero balance on an invoice not cancelled, reversed, draft or deleted), while one it never reached keeps its cached unpaid row. `ApplyTargetCheck.cachedPaid` true → ":number was paid since. This is the next oldest."; otherwise the neutral ":number is no longer the oldest unpaid invoice." With nothing cached the dialog says "Looking for an unpaid invoice…", not "Checking the balance…" over an empty body.
- **No invoice after the check** says "No unpaid invoices" and keeps Apply off. A stale pick (`StaleApplyTargetsException`) asks to try again and offers **Retry** in Apply's place, which runs the check again (`ApplyPaymentDialog.check` is a function for that reason; an answer to a superseded run is ignored).
- **A check that cannot run** — offline, most likely — enables Apply on the cached invoice with a note that the server will check the balance when the change syncs: the outbox holds it, and the server validates the amount then. With nothing cached it says no unpaid invoice is saved on the device and offers Retry, never a bare "An error occurred".
- **The status line is a live region** (`Semantics(container: true, liveRegion: true)` — its own node, so the region is the status line alone), so a screen reader hears the check finish — the moment Apply comes on. A check that confirms the cached invoice changes nothing visible: the line just empties, which a live region does not announce, so the dialog sends "Balance checked" through `SemanticsService.sendAnnouncement` (the non-deprecated form of `announce`).
- A company switch under the check closes the dialog.

The refund screen needs no such change: it reads only Drift. Tests: `test/ui/features/payments/widgets/apply_payment_dialog_test.dart` (the dialog: both wordings, the announcement) and `payment_apply_test.dart` § `checkApplyTarget` (paid when the check passed over it, not paid when an older uncached invoice turned up).
