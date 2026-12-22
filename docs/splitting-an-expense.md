# Splitting an expense

Companion to CLAUDE.md § Forms. How New Expense shares one receipt out over several expenses: the
arithmetic (`lib/domain/expenses/expense_split.dart`), what the dialog holds while it is filled in
(`ExpenseSplitDraft`) and what is queued (`ExpenseRepository.createSplit`).

## The parts always add up to the receipt, to the last digit

The parts plus what is left out equal the whole: the total, each of the three taxes, and the
converted amount. `shareByWeight` rounds every share toward zero and gives the digits left one each
to the shares that lost the most; `checkExpenseSplit` refuses anything that doesn't add up, and Create
stays off until it does. `expense_split_test` runs 2,000 random splits.

- **An amount is worked out only when there is one answer.** With one amount typed, the first row
  nobody typed in takes what remains, and an added row starts blank rather than taking it over. A
  typed amount is never changed: the line under the expenses says how much is missing or too much.
- **Tax is shared by amount only when that can't be wrong**: a tax typed as a rate covers the whole
  expense, and so, as far as the form can tell, does a single amount. Two amounts are two rates on
  different items, which only the receipt says, so each expense's tax is asked for; the last one is
  what the others leave, unless a part is left out, whose tax nobody typed.
- **Nothing is finer than the currency.** ¥999 + 8% is ¥1,078.92, which no whole-yen parts make, and
  an amount takes arithmetic, so `127.93/2` is 63.965. The whole is rounded first (`roundedForSplit`)
  and each typed amount as it is counted; the field shows the rounded one once it is left
  (`ExpenseSplitDraft.settle`), never while it is typed in. An emptied field is, once left, one nobody
  typed.
- **Taxes are saved by amount.** A rate over a rounded part can come out a cent off its share, and
  the parts would no longer make the receipt.

## What the parts share, and what each has of its own

Vendor, date, currency, payment, tags, custom fields and private notes are the form's, on every part.
Client, project, category, public notes and Should be invoiced belong to each: the first starts with
the form's, the others blank.

- A number typed on the form goes to the first part only: the server refuses one used twice.
- A row's project goes when its client changes: the server would move the expense back to the
  project's client.
- Another client's part is invoiced in that client's currency, as picking the client on the form would
  do. An invoice currency picked on a form with no client is the user's own choice and stays.
- **Show the receipt to the client is off, whatever the form says**: the receipt lists the other parts
  and what was paid.

## The split replaces the save, and is all or nothing

The form is checked as Save checks it first (`validateAsSave`), so its errors show on the form and not
over the dialog. Then every part's create and its own upload of each file are queued in one
transaction. They are not an outbox batch: a part the server refuses holds no other back, and shows in
the Outbox like any other.

**The form is emptied in the same step (`ExpenseEditViewModel.createSplit`), not by whoever opened the
dialog.** The card that opened it is rebuilt when the window crosses the two-column width, so its
context is gone by the time the dialog closes: the form would stay full, and its Save book the receipt
a second time. What was made waits in `takeSplitResult`.

The dialog's Back, Esc and a click outside keep the split while the form is open; Cancel drops it,
asking first. The form's Save still makes one expense, so a split left that way is said under the
button. Opened again, the first expense follows the form wherever it still held the form's own value,
and a tax taken off the form takes what was typed for it along.

Not offered on a saved expense, nor on a new one whose save already failed: that save's rows would be
left behind.

## Every part sends the same file, so the last upload deletes the copy

A shared or photographed receipt is one app-owned copy named by one upload row per part. The first
upload used to delete it, and the others then died with "The attached file is no longer available".
`SharedIntakeFiles.deleteUploaded` now counts the rows naming the copy (`OutboxDao.uploadLocalPaths`)
and leaves it while there is another. → `docs/sharing-files-into-the-app.md`

## Two parts of one receipt are not duplicates of each other

They share a file, a vendor and a date, which is what `docs/expense-duplicates.md` looks for. Each
part's private notes hold "Part 1 of 2 of a receipt for $127.93", which reaches every device.
`SplitPartNote` reads it back by its numbers, since the words are in whatever language the split was
made in: a line of exactly three, two of them whole and at most `kExpenseSplitMaxParts`. So a
translation of `expense_split_note` must hold no digit of its own, and keep the part beside the count.
Two parts match only with the same words, count and total and another part number, so the same part
twice (the receipt split twice) is still a duplicate, and so is a new expense with the whole receipt.
The note is read only once a pair already matches: it is far dearer than the match. If it is edited
away, the question can appear; Keep both answers it.

## A part is never offered as a payment with a tip

One bank payment covers all the parts, so a part always looks underpaid. The review inbox would offer to
raise it to the bank's amount, on top of the other parts, so `reviewCards` pairs a part only with a
payment of exactly its own amount.

## Known and accepted

- The payment for a split receipt shows in the review inbox as needing an expense, and Create expense
  there books it again. To link it instead: Transactions, open the payment, Link Expense, tick every
  part (the picker shows their total), then Link. Matching the sum of the parts by itself comes later.

## The vendor's emails are said before Create

With the company's "notify vendor when paid" on, the server emails the vendor for each expense saved
with a payment date (`ExpenseRepository::save`, `VendorExpenseNotify`), so once per part, with that
part's amount, to every contact that has an address and takes email. An email can't be taken back, so
the dialog says so above Create, and only when it is true (`emailsPaidVendor`): not for an unpaid
expense, a payment reference without a date, an archived vendor, one with no such contact, or a split that makes a
single expense. A vendor this device has never loaded is fetched when the dialog opens; offline, the
line can't be shown for it. One email for a whole split needs the server (BACKEND.md § The vendor
payment email).
