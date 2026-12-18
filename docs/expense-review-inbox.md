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
- **discards** what its batch queued after it (an amount change made for the link, the other
  expenses picked with it), through `_discardRow`, so each record's dirty flag is released and it
  is read back. Not `_failBatchFollowers`: a dead batch row holds every later change of its record
  (`deadBatchRowAhead`), and `_markDead` keeps the flag;
- except a row a plain save rewrote in place (`kMergedSavePayloadKey`, below): that body carries
  the user's own edit, so it is failed with `kLinkRefusedHeldSaveError` and waits in the Outbox
  for Retry or Discard, the record still showing it;
- never calls `_noteLanded` / `_emitLanded`: an `awaitRow` reads it as discarded, and the review
  prompt never counts it as a win;
- emits one `RefusedEvent`, which the shell shows as a toast with the reason ("Not linked: the
  expense is already linked to another transaction."), never the failure modal — there is nothing
  in the Outbox to view or retry.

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
