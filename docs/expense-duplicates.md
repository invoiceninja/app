# Duplicate expenses

Companion to CLAUDE.md § Adding a new entity. How the app spots an expense that may already
exist, and what the user can do about it. The rules are in
`lib/domain/expenses/duplicate_expenses.dart`; the store query is
`ExpenseDao.duplicateCandidates`, read through `ExpenseRepository.possibleDuplicates`.

## A likely duplicate is a prompt, never a block and never a silent create

The user keeps both, opens the other, or attaches the receipt to it. Nothing is created or
merged without that choice, and Save is never held back.

## A match is the same file, or the same vendor and amount within three days

- **The same file.** The server's document `hash` is a random storage name (Laravel's
  `hashName()`), not a digest of the content, so the device keeps its own: the SHA-256 of each
  receipt it attaches (`receiptFingerprint`), recorded per company in
  `DevicePrefKeys.receiptFingerprints` (account scope, newest 500) against the expense it went to.
  An owner recorded under its `tmp_` id is looked up through `id_remap`. A file attached on
  another device, or by the mailbox, still matches by the same name and the same byte count on a
  stored document; a zero size proves nothing.
- **The same details.** Same vendor, same amount (as typed, or with its taxes, either side) in
  the same currency (none = the company's), dates at most `kDuplicateDayWindow` (3) days apart.
  Nothing is matched until vendor, amount and date are all set (`canMatchDetails`).
- Two parts of one split receipt never match each other (`arePartsOfOneReceipt`).
  → `docs/splitting-an-expense.md`
- Deleted expenses never match. At most `kDuplicateMaxShown` (3) are shown: same file first,
  then the nearest date, then the newest.
- Only what is on the device is searched: a prompt that waited on the network would arrive
  after the user saved.

## New Expense asks in the banner slot, once the user has finished the field

`DuplicateExpensePrompt` sits under the receipt strip (`expense_edit_screen.dart`'s
`bannerBuilder`), never as a dialog. The check (`ExpenseEditViewModel.checkDuplicates`, through
the screen's `duplicateLookup`) runs 300 ms after a receipt read lands, a file is added or
removed, or vendor, amount, date or currency change — but not while the amount or the date has
focus (`ReceiptFieldFocus`), so it never flickers with each key; leaving the field runs it. It
covers every way a receipt arrives (share, Scan Receipt, drop, paste, the phone tiles), because
they all land on this form, and a form opened on files schedules the check itself: where no read
fills anything (no engine, or nothing found) nothing else would. Files over 256 KB are hashed off
the UI isolate (`compute`), as `photoBytesToSend` does.

- **Attach to it** is offered only when the form holds files and the match isn't the same file.
  It is the filled button only when the match has no file of its own: two coffees with a receipt
  each are usually two coffees. It queues one upload per file on the match (offline too),
  records their fingerprints against it, and hands the files over (`handOverDocuments`, so the
  queued rows keep them), then goes to the next receipt (Make an expense for each) or the
  match's record. When the form holds values the user typed beyond what the read filled
  (`attachDiscardsTypedValues`: any field off the untouched form that no read filled as it now
  stands, so a client or notes typed before the read count), it asks first. A field that moves
  with a filled one (the category with the vendor, the payment date with the date, the other tax
  slots with a tax) counts as the read's only where the read changed it and it still holds
  that, and private notes the read added its receipt number to count as the read's only when
  they held nothing typed then. A second tap while
  the uploads queue does nothing. An upload can't be cleanly taken back once it
  lands, so there is no Undo; the question stands in for it.
- **Open EXP-xxxx**, and a tap on the card, go to the match's record (`goEntityFullDetail`);
  the form's unsaved changes are kept like any other leave.
- **Several matches** (up to three): "Attach to one…" asks which, the one with no receipt
  preselected.
- **A save** records the fingerprints of the files still on the form (a removed file's goes
  with it) against the new expense's id, and any Keep both made on the form as pairs with it.
- **Its own attempt never matches.** After a create the server refused, the form's
  `recoveryTempId` record is still on the device; the check passes it as dismissed.
- **On a phone** the prompt hides while the keyboard is up, like the strip, and the amount
  carries "May be a duplicate of EXP-xxxx · See" (See closes the keyboard).

Tests: `expense_duplicate_check_test.dart`.

## Keep both is remembered on this device

A pair in `DevicePrefKeys.expenseDuplicatesKept` (`recordKeptBoth`), so another device may ask
again; a synced "reviewed" flag needs the server (release 3). On New Expense it hides the prompt
while the form is open, and Save records each pair with the new expense, or its list row and
record would ask straight away. That id is often a `tmp_` one: `olderDuplicates(keptBothJson:)`
reads the pairs itself and resolves their `tmp_` ids through `id_remap`
(`keptBothIndexRemapped`), so the pair still holds once the create lands.

## A saved expense is flagged only as the newer of a pair, worked out once per list of rows

Mostly for what the expense mailbox brings in: a receipt the user already entered arrives again
as its own expense. The same rule as a new expense (`findDuplicateExpenses`), with the saved
expense's own documents as its files, over the expenses that came before it
(`olderDuplicateOf`, `isOlderExpense`: created earlier, the id breaking a tie, a `tmp_` or
unstamped record the newest). So of two alike expenses only the newer is flagged, and the older
never points back at it.

- **The list.** `ExpenseListViewModel.possibleDuplicates` is recomputed 300 ms after the loaded
  rows (a new list instance; Drift re-emits on any write, and identical rows are dropped by
  `listEquals` first) or the kept pairs last changed (`duplicatesDebounce`): a sync re-emits the
  rows in bursts. A run still out when they change again is dropped. The kept pairs are decoded
  once per run (`keptBothIndex`), and each row is compared only with the candidates indexed under
  its vendor or one of its files' name and size (`olderDuplicatesAmong`), never with all of up to
  two thousand on the UI isolate. One store read covers every row
  (`ExpenseRepository.olderDuplicates` → `ExpenseDao.duplicateCandidatesForMany`): each vendor's
  dates widened by the window and merged into ranges, OR-ed with the rows' file names, the terms
  built as a balanced tree because a left-deep chain of a few hundred passes SQLite's depth
  limit. The rows are never queried one by one, and a row draws a flag it is handed
  (`ExpenseListTile.possibleDuplicate`, `PossibleDuplicateChip`): on the second line on a phone,
  in the end slot (wrapping to two lines) on the wide table.
- **The record screen.** `ExpenseDuplicateBanner`, under the state banner in
  `bannerForItem`, asks the same method for its one expense, so the banner and the chip never
  disagree. Not on a deleted expense.
- **Came in by email** is said only when the expense holds the email body the mailbox attaches
  (`E-Mail.html`, `InboundMailEngine::processHtmlBodyToDocument`): nothing else on the record
  says where it came from.

## The mailbox's email body is never a match and never moved

Every expense made from one email carries the same `E-Mail.html`, so two receipts in one email
would match each other by name and size. `receiptDocumentsOf` leaves it out of the file probes and
out of Move.

## Move receipt queues the files to the older expense, then this one's delete, and needs a connection

Move fetches each receipt the other expense does not already hold (`DocumentsApi.download`),
then in one transaction queues an upload of each to the other expense (`BytesUploadSource`, the
ordinary `documentUpload` row) and this expense's ordinary delete behind them
(`ExpenseRepository.moveReceiptsAndDelete`). Nothing is queued unless every file arrived (an
empty body is a missing file), so a failed fetch changes nothing. The delete asks for no
password, and is restorable from the Deleted filter, with its files still on it. The
moved files' fingerprints are recorded against the other expense, and the screen goes to it:
this one is deleted. The jump is resolved before the move starts (`goEntityRecordLater`): the
delete takes the banner off the screen as it is queued, and a `mounted` check after the awaits
skipped the jump.

- **A file the other expense already holds is not sent again** (`receiptsToMove`: the same name
  and size, the matcher's rule; a zero size proves nothing). The mailbox case is matched by the
  same file, so the older expense usually holds it already, and Move used to leave it there twice.
  With every receipt already there, Move is the delete alone: the button says **Delete this
  duplicate**, the confirm says the other expense already has the receipt, the toast says so,
  and it needs neither a connection nor the attachments permission.
- **The delete waits for the uploads.** They are one outbox batch (`docs/sync.md` § A change
  queued in a batch waits for the batch's earlier rows): the delete goes only once every upload
  has landed, waits while one retries or may already have gone through (`unconfirmed`), and dies
  unsent — the expense coming back — if one dies or is discarded. The receipt never ends up only
  on a deleted expense. A delete that died holds the expense's later changes (an edit
  made after it came back waits in the Outbox) until it is retried or discarded, as every dead
  batch row does: a retried delete then goes first, and a discarded one lets the edit go.
- **The other expense is checked again** as Move starts and again inside the transaction: gone
  from the device or deleted (another device, a sync, this one), Move queues nothing, says so
  (`DuplicateGoneException`) and the banner checks again.
- **Online only** when there is a file to send: the bytes have to be fetched. Offline the button
  is disabled and a line says why.
- **Not offered** when this expense is invoiced or linked to a bank transaction (deleting it would
  undo either), has no receipt, or either expense is unsynced, and only where the user may edit
  both (and attach documents, when there is a file to send). A confirm dialog names the file and
  both expenses first.

Tests: `duplicate_expenses_test.dart`, `expense_repository_test.dart` § possible duplicates and
§ saved duplicates, `expense_list_view_model_test.dart` § possible duplicates,
`expense_duplicate_banner_test.dart`.
