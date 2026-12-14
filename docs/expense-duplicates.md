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
they all land on this form.

- **Attach to it** is offered only when the form holds files and the match isn't the same file.
  It is the filled button only when the match has no file of its own: two coffees with a receipt
  each are usually two coffees. It queues one upload per file on the match (offline too),
  records their fingerprints against it, and hands the files over (`handOverDocuments`, so the
  queued rows keep them), then goes to the next receipt (Make an expense for each) or the
  match's record. When the form holds values the user typed beyond what the read filled
  (`attachDiscardsTypedValues`), it asks first. An upload can't be cleanly taken back once it
  lands, so there is no Undo; the question stands in for it.
- **Open EXP-xxxx**, and a tap on the card, go to the match's record (`goEntityFullDetail`);
  the form's unsaved changes are kept like any other leave.
- **Several matches** (up to three): "Attach to one…" asks which, the one with no receipt
  preselected.
- **A save** records the files' fingerprints against the new expense's id.
- **On a phone** the prompt hides while the keyboard is up, like the strip, and the amount
  carries "May be a duplicate of EXP-xxxx · See" (See closes the keyboard).

Tests: `expense_duplicate_check_test.dart`.

## Keep both is remembered on this device

On a new expense it lasts as long as the form. For a saved expense (one the mailbox brought in)
it is a pair in `DevicePrefKeys.expenseDuplicatesKept` (`recordKeptBoth`), so another device
may ask again; a synced "reviewed" flag needs the server (release 3).

Tests: `duplicate_expenses_test.dart`, `expense_repository_test.dart` § possible duplicates.
