# Expense review inbox: safe bank links and the matcher

Companion to CLAUDE.md § Sync — non-obvious rules. How a receipt-expense is linked to a bank
transaction without the server's silent skips, stale saves or vendor emails getting in the way.
The link handler is `lib/data/repositories/bank_link_guard.dart`; the claims are
`lib/domain/expenses/bank_link_claims.dart`; the refusal's settle path is
`SyncRepository._settleRefused`; the matcher is `lib/domain/expenses/review_inbox.dart`. Pinned by
`test/integration/bank_link_guard_test.dart` and `test/domain/expenses/review_inbox_test.dart`.

This is the base the review inbox (Expenses Release 3) builds on, and it already guards the
Transactions panel's Link expense.

## A link is checked before and after

`POST /bank_transactions/match {transactions:[{id, expense_id}]}` runs
`MatchBankTransactions::linkExpense` on the server, which:

- links only an expense that exists in the company (`withTrashed`, so a deleted one too) and has
  no `transaction_id`;
- sets the expense's `transaction_id`, `payment_date` (the transaction's date) and, when empty,
  `transaction_reference` (its description), straight on the model, so no vendor email goes out;
- comma-appends to the transaction's `expense_id` and sets it converted (status 3), checking
  neither its status nor its `base_type`;
- answers 200 with `data: []` when it skips, and also for a re-sent link that already landed.

The app's handler used to return null on that empty answer, and the dispatcher counted it as
landed: a skipped link looked linked until the next refresh. So:

- **After** (every `link_to_expense` row): an empty answer reads the transaction back. If its
  `expense_id` names the expense, the link landed (and is applied); otherwise it was refused, and
  the reason is read from the expense alone (`linkExpense` never looks at the transaction, which
  another expense of the same pick may just have converted). A non-empty answer counts only when
  it names the expense. A read-back that fails (a dropped connection) leaves it unknown, so the
  handler throws `LinkReadBackFailedException` and `_attempt` retries the row as that failure —
  never `_settleCommitted`, which would count it landed and send what its batch built on the link
  (a payment date the link never set, a vendor email). A re-sent link is harmless: the server
  skips one that landed, and the read-back then finds it.
- **Before** (rows queued with `linkToExpense(checkFirst: true)`, carried as
  `kCheckLinkFirstPayloadKey` in the payload and never sent): read the transaction. If it already
  names the expense, the link landed on an attempt whose answer was lost (`DeliverySafety` is
  idempotent for links), so nothing is posted. Otherwise the transaction must be a live, unconverted
  withdrawal with no expense, and each expense live with no transaction (`linkRefusalReason`).
- A 400 / `NotFoundException` from either read is a refusal, never left to `_settleFailed`, which
  would park it a year as a conflict.

Every read runs inside the row's `RequestScope`, and a read never marks it committed.

## A refused link is its own settle path

The handler applies the fresh copies it read (`applyUpdateResponse`, through `applyEchoTemplate`,
so a queued edit is not overwritten) and throws `LinkRefusedException(reasonKey)`.
`SyncRepository._attempt` catches it before the `scope.committed` branch — a refusal found after
the post is still a link that did not happen — and `_settleRefused`:

- deletes the row: a re-send meets the same records, so it is never retried;
- **discards** what its batch built on it (an amount change made for the link), through
  `_discardRow`, so each record's dirty flag is released and it is read back. Not
  `_failBatchFollowers`: a dead batch row holds every later change of its record
  (`deadBatchRowAhead`), and `_markDead` keeps the flag;
- leaves the batch's later `link_to_expense` rows queued — the other expenses picked with it
  ("Choose another…") are links of their own, so e1 landing, e2 refused and e3 free still links
  e3. When the refused row was the checked-first one, the first of them is checked first in its
  place (`withCheckLinkFirst`): no link of the pick has landed. Only a refusal about the
  transaction itself (`kTransactionLinkRefusals`: gone, a deposit, linked already) discards them
  too, since every one would meet it;
- except a row a plain save rewrote in place (`kMergedSavePayloadKey`, below): that body carries
  the user's own edit, so it is failed with `kLinkRefusedHeldSaveError` and waits in the Outbox
  for Retry or Discard, the record still showing it;
- never calls `_noteLanded` / `_emitLanded`: an `awaitRow` reads it as discarded, and the review
  prompt never counts it as a win;
- emits one `RefusedEvent`, which the shell shows as a toast with the reason ("Not linked: the
  expense is already linked to another transaction."), never the failure modal — there is nothing
  in the Outbox to view or retry. The toast names the expense (`link_refused_named`, ":reason
  (:name)"): `BankLinkGuard` labels every refusal it throws with the expense's `#number`, else its
  vendor's name, as the device holds them (`LinkRefusedException.label`), so two refusals of one
  bulk Confirm read apart.

## A queued link is a claim, not a projection

`BankTransactionRepository` has no `localDao` and writes nothing on the device until the server
answers, so a queued change can't be projected onto the two records. Instead every pending,
in-flight or unconfirmed `bank_transaction` row of a link, match, convert, unlink, archive or
delete *claims* the transactions and expenses it names (`bankLinkClaimsOf`, watched through
`BankTransactionRepository.watchLinkClaims`, from `OutboxDao.watchActiveRowsFor`):

- the Transactions panel holds a claimed transaction behind "waiting to sync"
  (`kTransactionConversionKinds` only);
- Move receipt is not offered on a claimed expense (`moveReceiptOffered(claimedIds:)`), and
  `moveReceiptsAndDelete` checks again, before the downloads and inside its write, throwing
  `ExpenseLinkedException` for an expense linked, invoiced or claimed since;
- a row that dies or is discarded drops its claim, and the records are free again by themselves.

## A conversion the server skipped is refused too

Create payment, Link payment and Create expense (`match_to_payment`, `link_to_payment`,
`match_to_expense`) had the same fault: `MatchBankTransactions` skips a transaction already
converted, and a payment already linked, and answers 200 with `data: []`. Queued offline and
overtaken by another device, the change counted as landed and what the user picked was gone without
a word. `BankLinkGuard.convert` reads the transaction back after an empty answer: converted the way
the row asked (that payment; a payment of those invoices, or of the ones the deposit reached, since
the server names only those; an expense with that vendor and category) it landed, its first answer
lost; otherwise it settles as a refused link does, with "Not converted: …" naming the transaction,
and the fresh copy. The invoices and payment it named are read back outside the row's scope, whose
follow-ups run only when it lands. A refused Create payment says to check the invoices' payments
first: `createPayment` saves the payment before the transaction's status, so one cut short looks
unconverted. There is no check before the post: the server already refuses a converted
transaction. `convert_matched` answers per row and is not checked.

## An expense save never sends its link

The app's expense PUT used to send `transaction_id`, which the server fills from whatever arrives:
a stale `''` unlinked a transaction linked since, and a stale id re-linked one unlinked. The
outbox body of an expense create or update is now `toApiJson(forWire: true)`, which leaves the key
out (an absent key leaves the server's value alone: `fill` takes only what is sent, and the rule
is `sometimes`). Links change only through the bank routes. This departs from React's whole-object
PUT on purpose; React's form never sets the field either.

The local copy (the Drift `payload`) keeps the key: without it every saved linked expense would
read as unlinked — Move receipt offered, the Banking section empty.

`payment.dart`'s `transaction_id` has the same stale-unlink risk for payments; that is outside
this change.

## A transaction save never sends its link

The same fault from the other side. A transaction PUT used to send `expense_id`, `vendor_id` and
`ninja_category_id`, which the server fills (`BankTransaction::$fillable`):

- An edit made on a copy older than the link sent them blank: the transaction stayed Converted with
  no expense, while the expense still named it.
- Even an up-to-date edit broke it. `UpdateBankTransactionRequest` runs `decodePrimaryKeys`, which
  turns `expense_id` into the number behind it, and the transformer returns that column as it is
  (it holds hashed ids, comma-joined), so View expense opened `/expenses/5`.

`BankTransactionsApi.update` leaves the three keys out of the request, so an edit queued by an
older version is covered as well; the outbox row and the local copy keep them. A create sends them,
always blank. Links change only through `match` and `unlink`. React sends the whole transaction and
has the same fault, so this departs from it on purpose (BACKEND.md § Editing a bank transaction
breaks its expense link). The app doesn't repair a link already broken. By hand: Unlink the
transaction, delete the expense (the server clears its `transaction_id` then), restore it and link
them again.

## An update queued behind a link carries what the link will set

`ExpenseRepository.save(batchId:)` queues an update behind a link in one batch, so it goes only
if the link lands. Built as the record *after* the link (its `payment_date` the transaction's
date, its `transaction_reference` the description when it was empty), it neither wipes what the
link set nor sends a different non-empty `payment_date` — which, with `notify_vendor_when_paid`
on, makes the server email the vendor (`VendorExpenseNotify`). A plain save of the same expense
while that row waits rewrites it in place, in its batch, as `TaskRepository` does, keeping a
payment date or reference the new body leaves blank (`_keepingLinkFields`), and marks the row
(`kMergedSavePayloadKey`, stripped by the dispatcher) so a refused link fails it rather than
discarding the user's edit.

## A save while its link waits leaves the link's fields alone

An exact Confirm, Choose another, Create in place and the Transactions panel's Link expense queue
only a `bank_transaction` row, so a form save of that expense — offline, or inside the parked Undo
window — is an ordinary unbatched update that goes *after* the link. Its body carried the form's
`payment_date` (`''`, or an older date) and `transaction_reference`: the link set both, and the
PUT then wiped them, or sent a different non-empty date, which emails the vendor
(`VendorExpenseNotify`). So while an active `bank_transaction` row of a conversion kind names the
expense (`bankLinkClaimsOf` over `activeRowsFor`; a `tmp_` id counts, and follows the create's
remap), `ExpenseRepository._leaveLinkFieldsToLink` leaves both out of the body — an absent key
leaves the server's value — unless the user changed them: the value differs from the device's
stored copy, or an update the save replaces carried a change of it — exactly the rows
`dedupPendingMutations` replaces (`updateRowsReplacedBySave`): the pending updates and the failed
(dead) ones, since a payment date changed in a save that failed is still the user's. A replaced row queued after the link carries the field only when the user changed it (this
same rule), so it is kept; one queued before it would have gone before the link, which sets the
payment date whatever it held and a reference only over none, so only its non-empty reference is
kept. The device's copy is the form's, unchanged. Pinned by the "A plain save while its link
waits" group in `test/integration/review_inbox_2b_test.dart`.

## A form opened before its link landed sends none of the link's fields

Once the link lands its row is gone, so the rule above no longer applies, and the landing's
expense refresh skips a dirty row (`upsertAllPreservingDirty`); an edit form open since before
the link never rebases. Saved, it wiped the payment date and reference the link set, or sent an
older date, which emails the vendor. Both sides are closed:

- **On landing** `BankLinkGuard` writes what the server's `linkExpense` set onto each local expense,
  dirty or not (`ExpenseRepository.applyLinkLanded`): the link, the transaction's date as the
  payment date, and its description as the reference when the expense had none. Nothing else.
- **On save** `ExpenseRepository.save(original:)` compares the form's link with the device's before
  copying the stored one on: a form whose `transactionId` differs was opened before a link landed
  (or an unlink). It then sends `payment_date` and `transaction_reference` only where the user
  changed them from the record the form opened on (`ExpenseEditViewModel` passes its `original`),
  and neither without one — a rare deliberate date edit in a stale form lost beats an email to the
  vendor. The fields left out keep the device's values, so the next form opens on the server's.

Pinned by the "A form opened before its link landed" group in
`test/integration/review_inbox_2b_test.dart`.

A save also keeps the link the device holds (`transactionId` from the stored row): its body never
changes the link, and a form opened before a link landed would otherwise store it as none until
the server's echo arrived — long enough for Move receipt to be offered on a linked expense.

## The matcher

`reviewCards(ReviewInputs)` is pure Dart over what the device holds, so the controller can run it
off the UI isolate and `expenses.review_inbox_match` can time it. It returns exact pairs, then
near pairs, then the rest, each newest first.

- **What it pairs:** withdrawals that are live (not deleted or archived, in an active account,
  amount above zero, not claimed), unmatched or matched by a rule, inside the window (60 days;
  "Show older" 365); and expenses that are live, unlinked on both sides (no `transaction_id`, not
  named in any transaction's `expense_id`), not claimed, not a duplicate, with a date and a gross
  above zero — with a receipt or not: linking one that has none is still the bookkeeping done.
  Amounts compare on `grossAmount`, never `amount`, and only by multiplication; the gross is
  rounded to the currency's own precision first, because an exclusive tax rounds to two places
  whatever the currency (¥999 + 8% reads 1,078.92, and the bank charges ¥1,079).
- **When:** the bank date from one day before to five days after the receipt's.
- **Exact:** the same currency (an empty `currency_id` is the company's) and the same amount. It
  needs no vendor, but a rule's vendor on the transaction that names another vendor rules it out.
  Only exact pairs confirm in bulk.
- **Near**, which needs the vendor to agree — the transaction's own vendor (a rule's), else the
  one its description names once a card processor's prefix is gone (`merchantOf`, then
  `VendorMatcher`):
  - a tip: the bank 5–30% above the receipt, same currency;
  - a conversion within 3%, at the expense's own `exchange_rate` when it converts to the
    transaction's currency, else `crossCurrencyRate`; no card without a rate.
- **Greedy:** candidates sort by score (exact 300, near 200, a vendor that agrees +50, 5 off per
  day apart), then the newer transaction, then ids; each transaction and expense is used once. A
  dismissed pair (`pairKey`) is never a candidate, so the next best one shows. The pair keeps how
  many other free expenses would pair with its transaction, and the best of them.
- **The rest:** a withdrawal nothing pairs needs an expense; a converted one whose expenses are
  all on the device, none deleted (the server unlinked a deleted one; the device learns so at the
  next refresh), and none has a receipt needs one (a queued upload counts; the mailbox's
  `E-Mail.html` does not), unless dismissed; a receipt with no vendor, no amount or (when the
  company has categories) no category needs details — never one with no date, which the server
  always sets; R1's duplicates show only as duplicates.
- **No bank cards** without the Transactions module or the right to link (`bankCards: false`):
  only receipts and duplicates.

Every card has a stable `key` (`pair:<t>|<e>`, `receipt:<t>`, `expense:<t>`, `details:<e>`,
`duplicate:<e>`) for focus, selection and dismissals.

## The inbox screen and its controller

`/expenses/review` (`ReviewInboxScreen`, `lib/ui/features/expenses/review/`) lists the matcher's
cards; `ReviewInboxController` (`lib/app/review_inbox_controller.dart`, built once in `Services`
and provided as `ReviewInboxController?`) is the one computation behind it, the Expenses list's
Review button, and later the badge and the dashboard card. Pinned by
`test/app/review_inbox_controller_test.dart`, `review_inbox_source_test.dart`,
`review_inbox_route_test.dart`, `test/integration/review_inbox_links_test.dart` and
`test/ui/features/expenses/review_inbox_screen_test.dart`.

- **What it reads, narrowed in SQL** (`DriftReviewInboxSource`): live withdrawals dated in the
  window (`BankTransactionDao.watchReviewWindow`), live expenses dated from the window less the
  five days a bank may post after a receipt (`ExpenseDao.watchReviewWindow`), and, whatever their
  date, the expenses the window's converted transactions name (`watchByIds`) — whether one holds
  a receipt decides a "needs a receipt" card. Then the claims, the expenses with a document upload
  still on its way (`OutboxDao.watchUploadingEntityIds`), the active vendors, the active bank
  accounts (an archived or deleted one is gone), whether the company has a category, R1's
  duplicates (`olderDuplicates`, with `expenseDuplicatesKept`, as the list does) and the
  dismissals.
- **Only while someone listens.** The watches start with the first listener and stop with the
  last, so a session that shows no reader of it pays nothing. So the app provides it through
  `reviewInboxProvider` (an `InheritedProvider` with no listener of its own), never a
  `ChangeNotifierProvider`, which listens from the first read for the app's life; readers `read`
  it and listen through a `ListenableBuilder` that goes with them.
- **Debounced, and a stale run is dropped.** A burst of emissions is one run, 300 ms after the
  last; a run overtaken by a newer emission never replaces its answer.
- **Coverage.** When the screen opens, the controller pages what the server holds in the window
  into Drift, once per session per company: `bank_transactions?client_status=matched,unmatched,
  withdrawals&active_banks=true&date_range=…` and `expenses?match_transactions=true&date_range=…`,
  each through its repository's `ensurePageLoaded(extraFilters:)` (a narrowed fetch, so the delta
  cursor is neither read nor moved), at most 20 pages. A badge never starts it (CLAUDE.md
  § Sidebar counters). Until it finishes the screen says "Checking for more…" and never "All
  caught up"; offline with nothing to show it says so, and a failed or offline try is forgotten,
  so the next opening asks again — and so does coming back online with the screen open
  (`Services.backOnline`). It is keyed by user, company and `AppDatabase.dataGeneration`, so a
  wipe in the same session asks again. It announces itself after a yield: the screen asks from
  `initState`, while its ancestors build.
- **A run that fails** (a read throws) leaves the cards as they were and sets `runFailed`; the
  screen offers Retry rather than "Checking for more…" for ever.
- **Gates** (`reviewInboxGates`): the inbox needs the Expenses module and `view_expense`; bank
  cards also the Transactions module (bit 256), `view_bank_transaction`, and admin or
  `edit_bank_transaction` — narrower than the server's link (which takes `create` too) because
  Undo's unlink needs `edit`. Without them the matcher runs with `bankCards: false` and no
  transaction is watched or fetched; with no inbox at all the screen says it is not available.

### Dismissals

"Not a pair" and "No receipt needed" write the card's key (`pairKey`, `needsReceiptKey`) to
`DevicePrefKeys.reviewDismissals` (`lib/domain/expenses/review_dismissals.dart`): account scope,
kept for a returning user, per company, at most 500, the oldest dropped first. A key naming a
`tmp_` record is read through `id_remap` once its create lands, as R1's kept-both pairs are. The
card leaves at once; the toast's Undo forgets the key in the company it was made in, whatever is
open by then. Two devices can disagree until the server
has a `reviewed_at`.

### Confirm and its Undo

`ReviewInboxLinks` queues a pair's link checked first (`linkToExpense(checkFirst: true)`) in a
batch of its own, **parked for the toast's Undo**: `enqueueMutation(notBefore:)` sets its
`next_attempt_at` to the toast's own time (`ToastController.durationOf`) plus two seconds. Without
it the drain the enqueue kicks claims the row within milliseconds, and offline the failed check
sets its error — either way the take-back refused although nothing had reached the server. The
drain leaves a parked row; `SyncRepository`'s retry timer, armed at the end of the pass the
enqueue kicked, sends it when the wait is up, and so does any drain after it (a reconnect). An
Undo by ⌘Z after the toast has gone (within `undoChordFor`) may find it sent. Confirm N is one such row per exact pair, each its own batch, so a refusal
costs only its own pair and is toasted by its own `RefusedEvent`. The toast's Undo takes back a
row that was never tried — `pending`, no attempt, no error — together with the rest of its batch,
in one transaction (`OutboxDao.takeBackUnsentBatch`, called only by
`SyncRepository.takeBackUnsent`: outbox deletes belong to the sync engine), which then releases
the rows and kicks a drain, as a discard does. A row already sent is
not undone here by a take-back, but by an Undo after landing (§ Undo after the link landed). One
still on its way says "Still being sent. Try Undo again in a moment." — or, offline, "Connect to
undo…", since it then waits for a connection (`ReviewInboxLinks.notTakenBack`).

### The other actions

Add details opens the expense's edit screen; Add receipt its record; Create expense makes the
expense in place (§ Create expense in place); Not a business expense archives the transaction
(its toast's Undo restores it); a duplicate's Open is the newer expense's record, where R1's
banner offers Move receipt, and Keep both writes `expenseDuplicatesKept` as that banner does, with
a toast whose Undo forgets the pair (`forgetKeptBoth`) unless it was kept already.

The route sits before `/expenses/:id` (`EntityHandlers.listPageRoutes`, the branch's
`initialLocation` kept on the list), is a link target (`kEntityListPagePaths`) and survives a
company switch, since it follows the active company. Its help topic is `expenses.review`.

## Confirm, use bank amount

A tip pair offers "Confirm, use $50.40" when the expense has no tax or taxes by amount, is not
invoiced, and is in the transaction's currency (`bankAmountOffered`,
`lib/domain/expenses/review_amounts.dart`). It queues the link, checked first, then in the same
batch `ExpenseRepository.save(batchId:)` with the expense built as the record **after** the link:

- the amount is the bank's when tax is inclusive, or the bank's less the tax when it is added on
  top; the tax amounts stay (`expenseAtBankAmount`), and the converted amount follows as the edit
  form keeps it;
- the payment date is the transaction's date, and the reference its description when the expense
  had none (`expenseAfterLink`) — exactly what `linkExpense` sets, so the update neither wipes it
  nor sends a different payment date (which emails the vendor).

Those predicted fields are named, with their values, in the row's payload under
`kLinkPredictionPayloadKey` (`__link_prediction`) — and, for the bank amount, `amount` and
`foreign_amount` when it moves with it (`bankAmountLinkPrediction`) — which the dispatcher strips and
`_keepingLinkFields` carries into a plain save merged into the row. A refused link discards the
update. If a plain save had been merged in, the row is the user's and is held dead
(`kLinkRefusedHeldSaveError`) — but first `SyncRepository._settleRefused` takes out of it each
predicted field still holding the predicted value (`withoutLinkPrediction`; a date the user typed
since stays): a Retry then sends the user's edit and leaves the server's payment date and
reference alone, since an absent key is untouched. The device's copy follows: a dirty row skips
the guard's apply, so before it refuses the guard puts the server's payment date and reference
back wherever the local value still is the prediction (`ExpenseRepository.revertLinkPrediction`),
and the amounts too, or the form's next save would send the date the link never set, or the
bank's amount.

An Undo of it (toast or ⌘Z) takes nothing back once a form save has been merged into the batch's
update (`kMergedSavePayloadKey`): taking the batch back would delete that edit.
`OutboxDao.takeBackUnsentBatch` refuses inside its transaction, and the toast says "This expense
was edited since. To undo, unlink it from the transaction once it is sent."
(`UndoLandedOutcome.editedSince`).

A batched save replaces nothing outside its batch (`dedupPendingMutations` is skipped): an edit
queued before it is the user's and goes first. And neither this nor an Undo after landing is
offered over an expense with a change of its own waiting to sync, active or failed
(`OutboxDao.watchEntityIdsWithChanges`, `hasChangesForEntity`; uploads aside): the button is
hidden, and the Undo says "This expense has changes waiting to sync".

## Undo after the link landed

The toast's Undo (and ⌘Z) first takes back what was not sent. A link that already landed is undone
by `ReviewInboxLinks.undoLanded`, which:

- refuses over an expense with a change waiting to sync, which a restore built on the server's
  copy would overwrite;
- reads the transaction and the expense from the server; it goes on only while the transaction
  holds exactly this expense (an unlink detaches every expense on it), and otherwise says why —
  other expenses too, not linked any more, still being sent, or offline;
- builds the restore from the server's copy (`expenseRestoredAfterUnlink`): the amount back only
  while it is the bank amount the update wrote, the reference back only while it is the one the
  link set, and the payment date cleared only when the link set it over none and it is still that
  date — otherwise the server's own. So the restore sends a payment date that is empty or the
  server's current one, never another;
- queues the unlink and then, in the same batch, the restore.

An unlink answers 200 even when it did nothing (no `edit` on the line, a trashed expense), so the
Undo's unlink names its expense (`kUnlinkExpensePayloadKey`) and its handler,
`BankLinkGuard.unlink`, reads the transaction back: one that still names the expense refuses the
row (`kUnlinkRefusedStillLinked`), its restore is discarded, and the refusal's toast says so. A
guard in the handler rather than a check in the action, because the action is long gone by the
time the unlink is sent. Choose another's several links and a created expense are not undone
after landing here; the toast says to use the transaction's Unlink.

## Create expense in place

"Create expense" on a transaction that needs one makes the expense on the device, as the server's
convert would (`expenseForTransaction`, after `MatchBankTransactions::matchExpense`): the amount,
currency and date, the vendor and category a rule set, and the company's invoiceable and
invoice-documents defaults. It queues, in one parked batch, the create, the link naming the `tmp_`
id, then any receipt (`ReviewInboxLinks.createAndLink`); the sync engine rewrites the id once the
create lands. The receipts come last: an upload writes no field, so a refused link does not hold
it and the receipt still lands, and a failed upload never kills the link. The create sends **no** `payment_date` or `transaction_reference`
(`kReviewCreateLeavesOut`): a create with a vendor and a payment date emails the vendor, and the
link sets both without one. It works offline. Undo before sending takes back the batch from the
create, and `takeBackUnsent` removes the `tmp_` expense as `_discardRow` does a discarded ghost:
the record, every row queued against it outside the batch (an edit or upload made in the Undo
window, which ⌘Z reaches for 30 s), and what names it elsewhere (`_failTmpDependents`). A photo
captured for it is released from `shared_intake/` (`releaseCapturedPhotos`). "Scan" asks for a receipt first — the camera on a touch device, a file
elsewhere (`pickReviewReceipt`) — and uploads it in the same batch.

## Choose another

"Choose another…" on a pair, and "Choose expense…" on a transaction that needs one, open the shared
picker the Transactions panel's Link expense uses (`pickLinkExpenses`,
`lib/ui/features/transactions/widgets/link_expenses_picker.dart`): React's multi-select with a
running total, on each expense's gross amount, over the server's `match_transactions=true` page
and what the device holds, less what a queued bank change has claimed (`linkableExpenses`). It opens
at once on the device's rows and takes in the server's when they land (`liveItems`); a second tap
while one is opening opens nothing. Several
picks are one batch of links, only the first checked first: once it lands the transaction is
converted, and a pre-flight would refuse the rest, which are checked after an empty answer only.
A pair with a runner-up says "1 other possible match", which opens the picker with the runner-up
listed first (`expensesListedFirst`) and nothing ticked. Each row is titled by the expense's vendor,
else "Expense" (`linkExpenseTitle`), and its subtitle is `#number` once it has one, the date and the
amount, through `Formatter` and held left to right in RTL (`linkExpenseSubtitle`): never an id,
which for an expense not yet synced is a `tmp_` token.

## Filters

The Filters button (a dialog on a wide screen, a bottom sheet on a phone, `useSafeArea`) holds the
bank account (the active ones; the matcher still runs over every account — a receipt that pairs
with another account's charge is no lone receipt — and the cards are filtered after it; a switch
of company clears it, so does leaving the inbox, one naming no active account is ignored, and
while one is set the Filters button names it; an empty inbox with one set offers Remove filter,
and Show older while the window is the normal one), the window
(the last 60 days, or "Show older"'s 365, also a row at the end of the list; the watches and the
check for more follow it) and "Show dismissed", which lists the dismissals with Restore.

## Keys

The screen binds a fixed map (`docs/keyboard.md` § A record screen's own keys are a fixed map, not
catalog entries) over one retained focus node behind a `FocusOwnerKeeper`: ↓ / J and ↑ / K move
the focus between cards (on a pointer device the first card has it when the screen opens, so Enter
works at once), Enter runs the focused card's primary action, X ticks an exact pair, and
the menu key opens its other actions. They act only while the screen's own node holds the focus
(handled in its `onKeyEvent`, not a `CallbackShortcuts` above the body): a button Tab reached keeps
its own Enter. Enter, X and the menu key never act on a held key's repeats. When the focused card
leaves, the one that takes its place takes the focus. A pointer device shows J K, Enter and X as
caps under the chips, each key by its printed name, only while the screen's node holds the focus
(the room is kept), and X only while an exact pair it could tick is on screen; the menu key has no
cap (a Mac has none). The node takes the focus when the screen opens and again after a card's
action, a chip, Filters or Show older has been used, unless a dialog, a sheet or another screen
took it.

For a screen reader each card is a container (`Semantics(container: true)`, never merged) labelled
with a summary (`ReviewCardView.semanticsSummary`: its kind, each side, its reason — the text it
draws is then left out, `summarized`), whose double-tap runs the primary action and whose other
actions are custom actions. The checkbox and the buttons stay its own children, so VoiceOver on a
Mac and Narrator or NVDA on Windows announce each as Tab reaches it; the checkbox alone carries
the tick (the card has no `checked` / `selected`). The bulk tick's custom action says what it will
do: "Include in Confirm N" or "Leave out of Confirm N", N the banner's count.

### What a card says

- An exact pair whose transaction has no description has no bank name to give: the reason is the
  sentence without it ("Same amount and day."), never "the bank calls it .".
- A tip pair's primary is "Confirm, keep $42.00" (the receipt's amount), beside "Confirm, use
  $50.40".
- A duplicate's primary is "Open #N", naming the newer expense it opens.
- A receipt missing its amount is titled "Receipt · date", and its amount slot is a dash.
- The bulk banner says "N pairs agree completely." and, for two or more, "Confirm them together."

## Dismissal pruning

After each run the dismissals are read against the records they name, whatever their state or
date: one whose transaction or expense is deleted, or a "Not a pair" whose expense is now linked or
whose transaction now holds an expense, is dropped (`reviewDismissalsToPrune`). Each id is read
against its own table — a key's first id is a transaction's, its second an expense's — since one
Hashids salt gives expense #7 and transaction #7 the same id. One naming a record
the device does not hold stays: that proves nothing.

## The badge

Expenses' sidebar badge has a `review` mode (`kBadgeModeReview`), and it is the Expenses default
(`defaultBadgeModeFor`). Its count is the review inbox's cards — `ReviewInboxController.totalCount`,
whatever the inbox's account filter — through `reviewInboxCount`, which `countWatchers[EntityType.expense]`
returns for that mode, so `ExpenseDao.watchBadgeCount` never sees it. It is the one mode not
counted by a DAO predicate (docs/entity-lists.md § The count and the rows are one predicate), so it
has no status tab.

- **A listener only while it shows.** The badge's stream adds a listener to the controller on
  subscribe and removes it on cancel; a row on another mode (or on none) opens no stream, so the
  controller stays idle.
- **Never a fetch.** It counts what Drift holds; the coverage fetch stays the screen's and the
  dashboard panel's (CLAUDE.md § Sidebar counters).
- **Unknown is not zero.** Nothing is emitted until the first run has worked the cards out.
- **No bank account, no badge.** The mode carries `requiresBankAccount`, which
  `availableBadgeModes(hasBankAccount:)` filters (the sidebar and the Sidebar counters card read the
  active bank accounts from Drift — they are bundled on login and refresh). For such a company
  `modeFor(available:)` finds neither the stored mode nor the default offered and falls back to
  none.
- **Who moves to it.** Only choices other than the default are stored, and `none` was the Expenses
  default, so it was never stored. So **everyone without a stored non-None Expenses mode moves to
  Review** — including a user who once picked another mode and then deliberately went back to
  None, since that None was removed from the store as the default. One whose stored choice is
  total, unpaid, pending, logged or assigned to me keeps it.

The list's Review button shows the same count. Tapping the row still opens the Expenses list.

## The dashboard panel

"Expenses to review" (`DashboardKind.expensesReview`, gated in `enabledPanelKinds` on the Expenses
module and `view_expense`, ranked last) shows the inbox's cards by kind — receipts
to pair with transactions, transactions with no expense, transactions that need a receipt,
receipts that need details, possible duplicates (the two transaction rows are `*_label` keys: the
old "Payments…" ones were translated, and Payments is another entity) — a zero-count kind with no row. Each row opens the inbox on that kind's
chip (`/expenses/review?kind=<ReviewCardKind.name>`, `reviewCardKindFromQuery`; an unknown value is
All), and "Review N" opens it whole: never a blind Confirm.

It reads the device, so its emptiness is the view model's: `DashboardViewModel` listens to the
controller only while the panel is offered and shown, and calls it empty only once the cards are
worked out **and** the check for more is done — before that it is a skeleton or "Checking for
more…", never "nothing to show". The panel asks for the check for more when it shows, again for a
new company (its State outlives a switch) or once the controller's answer is gone (a wipe), and
again when the device comes back online after an offline or failed try (the badge never asks). A
run that failed shows an inline error with Retry, not a skeleton, and so does a check for more
that failed online (its Retry asks again); offline it says to connect, and goes again by itself. On the wide grid it never spans a
row (`kNeverSpanPanels`): its label … count rows would stretch across it.

A row or Review N opens the inbox as a fresh visit (`ReviewInboxVisit`, which keys the screen), so
it opens on that kind's chip even if the branch kept a screen left on another. "Show older" lasts
for the visit: the screen puts the normal window back when it goes, so the badge and the panel
never keep counting a year of cards.

## Not built in Release 3

Follow-ups, on purpose out of Release 3:

- Scan on the "needs a receipt" card (it opens the expense's record, where a file is attached).
- The card's masked number on a transaction ("ending 4821"): the subtitle names the account only.
- A Delete action on the toast of a refused Create expense: the expense made in place stays.
- Move receipt directly on the duplicate card: Open goes to the newer expense, whose banner has it.
- Running the matcher on an isolate: it runs on the main isolate, debounced.
