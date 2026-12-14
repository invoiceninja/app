# Where an expense's values came from

Companion to CLAUDE.md § Forms. The labels under the expense form's fields that say where a value
came from: From receipt, From bank, From rule, From history. The rules are in
`lib/domain/expenses/expense_value_sources.dart` (`bankSourcesFor`, `watchExpenseBankOrigin`);
the view model's `valueSources` adds history; the label is `ExpenseValueSourceLabel`
(`lib/ui/features/expenses/widgets/edit/expense_value_source_label.dart`), which defers to the
receipt marker (`docs/receipt-ocr.md`).

## A label shows only while the field holds that source's value

`bankSourcesFor(draft, origin)` is a pure function of the draft and its bank line, worked out on
every build, so there is no latched state to go stale: change the amount and its From bank goes;
type the bank's figure back and it returns. One label per field, in the field's existing `helper`
slot (`amountHelper`, the pickers' and the date's `helper`), so the form keeps its layout. It sits
in the `InputDecoration`, so a screen reader hears it with the field
(`find.bySemanticsLabel(RegExp('Amount[\s\S]*From bank'))` in the widget test).

Like the receipt marker, a field the user is in shows the label it had when focus arrived, and
only that one (`valueSources`, snapshotted in `noteReceiptFieldFocus` through `ReceiptFieldFocus`):
typing never takes one away or brings one in mid-edit, so the form never shifts under the finger.
Once they leave, the field shows what it now holds. Fields without a focus scope (the category)
always show their current label.

| Source | Fields | Reads |
|---|---|---|
| From receipt | amount, date, currency, vendor (and the taxes) | the read on this form (`ReceiptFieldMarker`) |
| From bank | amount, date, currency | the linked bank transaction (`Expense.transactionId`) |
| From rule · *name* | vendor, category | the rule the transaction names (`BankTransaction.transactionRuleId`) |
| Last used for this vendor (From history) | category | the vendor's last expense (`isCategoryFromVendor`) |

## The receipt marker wins, then bank and rule, then history

`ExpenseValueSourceLabel.of` draws the receipt marker whenever there is one: a read is the newest
thing to have set the value. They do meet: Read receipt on a saved expense can read a bank-made
one. A receipt's offer alone (the date it printed, with Use, which never fills the date) is no
marker, so the field keeps its From bank and the offer sits under it: that is what the user weighs
it against. A rule wins over history for the category (`valueSources`).

## From bank compares what the field shows: the amount, never the gross

The server's conversion (`MatchBankTransactions::convertToExpense`, `ProcessBankRules` for an
auto-convert) copies the line's `amount`, `currency_id` and `date` onto the expense. The label
compares the field's own value to the line's: `draft.amount`, not `grossAmount`. With exclusive
taxes the gross can equal the line while the field holds the net, a figure the bank never said;
with inclusive taxes the amount is the gross and stays labelled. Decimals compare by value
(`38.5 == 38.50`). A zero line labels nothing (the field is blank), nor does a line with no date or
currency. A draft linked to another transaction, or to none, gets no bank or rule labels.

## Only the rule itself vouches for a vendor or category

A matching debit rule writes its `vendor_id` and `category_id` onto the line
(`bank_transaction.vendor_id`, `ninja_category_id`), but converting the line writes over both with
whatever the user picked (`MatchBankTransactions`: `$this->bt->vendor_id = $input['vendor_id']`,
and `resolveCategory`). So the line's own vendor and category are no proof the rule set them, and
the label compares the draft with the rule's `vendorId` / `categoryId` only. The user's own pick at
conversion is therefore unlabelled, unless it happens to be what the rule sets.

- **A deleted rule** is kept on the device as a soft-deleted row
  (`TransactionRuleRepository.applyDeleteResponse`), still carrying what it set: the label reads
  "From rule · a deleted rule" (`from_deleted_rule`), without its old name.
- **A rule this device doesn't hold** labels nothing. Falling back to the line's vendor and
  category would label the user's conversion pick as the rule's.
- **A rule with no name** reads plain "From rule".

The bank account is never in a label: the Banking card already shows it.

## The bank line and rule come from the device store, and the form never waits on them

`watchExpenseBankOriginIn(services, companyId, transactionId)` watches the transaction
(`Services.bankTransactions.watch`) and, as it names one, the rule
(`Services.transactionRules.watch`), re-subscribing if the line names another; no network call.
The view model takes the stream as `bankOrigin`, listens from its constructor and notifies on
each emission, so the labels appear once the rows are read and track a later sync. A line not on
the device means no bank or rule labels. Only an existing expense with a `transactionId` gets a
stream; New Expense and a clone (which clears the link) get none.

## From history is the category the vendor's last expense used

On New Expense, picking a vendor fills a blank category from its last expense
(invoiceninja/invoiceninja#2140, `_followVendorCategory`). That category reads "From history ·
reads "Last used for this vendor" (`last_used_for_this_vendor`, the 5.1.45 wording, translated in
every locale) with the history icon while it is still the one filled in; picking another category
takes it away for good. Same behaviour as the old `LastUsedMarker('last_used_for_this_vendor')`,
which Payments still uses for its client.

## What the labels cannot know

- **A rule deleted or edited elsewhere.** Rules arrive in the login/refresh bundle, which sends
  only live rules and is applied upsert-only, so a rule deleted on the web stays on the device
  and its label keeps the name; one edited since the conversion is compared as it is now.
- **A line linked rather than converted.** Matching a bank line to an existing expense
  (`MatchBankTransactions::linkExpense`) sets `transaction_id` without copying anything, and the
  device can't tell the two apart: a linked expense's amount, date or currency reads From bank
  when it happens to equal the line's.

Tests: `test/domain/expenses/expense_value_sources_test.dart` (the rules, the stream),
`test/ui/features/expenses/expense_value_sources_form_test.dart` (the labels on the form, an edit
taking one away, the screen-reader label, deleted and missing rules, history).
