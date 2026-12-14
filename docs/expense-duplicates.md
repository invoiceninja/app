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

## Keep both is remembered on this device

On a new expense it lasts as long as the form. For a saved expense (one the mailbox brought in)
it is a pair in `DevicePrefKeys.expenseDuplicatesKept` (`recordKeptBoth`), so another device
may ask again; a synced "reviewed" flag needs the server (release 3).

Tests: `duplicate_expenses_test.dart`, `expense_repository_test.dart` § possible duplicates.
