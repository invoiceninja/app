# Where an expense's values came from

Companion to CLAUDE.md § Forms. The labels under the expense form's fields that say where a value
came from: From receipt, From bank, From rule, From history. The rules are in
`lib/domain/expenses/expense_value_sources.dart` (`bankSourcesFor`, `watchExpenseBankOrigin`);
the view model's `valueSources` adds the predictions (`lib/domain/expenses/expense_defaults.dart`:
`predictExpenseCategory`, `predictBillable`); the label is `ExpenseValueSourceLabel`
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
| From history · 7 of 9 Uber expenses / last used for Uber | category (new expense) | the vendor's history (`categoryPrediction`) |
| From rule · *name* | category (new expense) | a bank rule matching the vendor, with no history |
| From history · 12 of 14 Acme expenses billed / not billed | Should be invoiced (new expense) | the client's history (`billablePrediction`) |

## An empty Currency says the company's, as a placeholder

A new expense's currency is blank until a vendor, a receipt or the user names one, and the server
saves a blank one as the company's (`StoreExpenseRequest`). The empty field says so:
`CompanyCurrencyHint` puts "USD · US Dollar" in as the hint, on the recurring expense form too.
Never as the value: a value would keep the vendor's own currency from filling the field, and make
an untouched draft count as edited.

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

## A new expense's category is the vendor's habit, else their last, else a rule

On New Expense, picking a vendor fills a blank category (invoiceninja/invoiceninja#2140, in
`ExpenseEditViewModel._followVendorCategory`) from `predictExpenseCategory`, over the vendor's
expenses dated in the past 365 days, newest first, at most 50
(`ExpenseRepository.expenseHistoryForVendor`):

1. **Most used**: the category used by more than half of all the vendor's expenses in the window,
   uncategorised ones and those whose category was archived included, so "N of M" is always a
   true majority: 3 Travel, 1 Food and 5 blank of 9 is no habit. Label "From history · 7 of 9
   Uber expenses" (`from_history_used`).
2. **Last**: no clear favourite, the newest expense's category, as before: the newest in the
   window with a usable one, else the vendor's newest over all time
   (`ExpenseRepository.lastCategoryForVendor`, `ExpenseDao.latestCategoryForVendor`, read only
   then), so a vendor used once a year still fills. "From history · last used for Uber"
   (`from_history_last_used`).
3. **Rule**: no usable category at all, a live debit bank rule whose own vendor is this one, else whose
   name criteria match the vendor's name (`ruleMatchesVendorName`); rules that disagree predict
   nothing. "From rule · Ride share" (`from_rule_named`, the bank-rule label). Rules are read only
   when there is no history.
4. Otherwise nothing, and a category this form predicted for the previous vendor is cleared.

An archived or deleted category is passed over (`usableCategoryIds`). With the vendor's name
unknown, the label is plain "From history".

In a right-to-left language the vendor's, client's or rule's name in a label is wrapped in a
first-strong isolate (`firstStrongIsolate`), added by `ExpenseValueSourceLabel` only when it draws
the line, so an English "Uber, Inc." keeps its order inside the Arabic or Hebrew sentence; `tr()`
output and the screen reader's label stay plain.

## Should be invoiced follows the client's history when 3 in 4 agree

Picking a client on New Expense (`_followClientBillable`) reads the client's recent expenses
the same way (`expenseHistoryForClient`); `predictBillable` sets the switch when at least 3 exist
and at least 3 in 4 of them agree, on or off. "From history · 12 of 14 Acme Corporation expenses
billed" / "… not billed" sits in the switch's subtitle, under the help line, so it is read with
the switch. Below the threshold the switch stays where it was, unlabelled. A later client with no
clear history puts back what the switch held before history set it, which is the company's
`mark_expenses_invoiceable` default when that had been applied (`seedCompanyDefaults` skips the
default once a prediction holds, and records it as the value to go back to).

## A rule or the user's own edit always wins; a prediction never overwrites a touched field

- **Category**: filled only while it is blank or still the one predicted here; `setCategoryId`
  forgets the prediction for good, so a later vendor change leaves the user's pick alone. A bank
  rule's own label (an expense made from a bank line) wins over history in `valueSources`.
- **Should be invoiced**: `setShouldBeInvoiced` marks it the user's; no client change moves it
  again. A clone never predicts it (its value is its source's): only a blank New Expense, or one
  opened on a vendor or client once the company defaults are in (`seedCompanyDefaults` then
  predicts from the staged vendor and client).
- **A restored unsaved draft is the user's** (`onUnsavedDraftRestored`): its category and Should
  be invoiced lose any prediction and label, the switch counts as touched, and an answer still out
  is dropped. (`seedCreateDefault` already refuses to land anything on a restored draft.)
- **An existing expense never reads the history**: the view model drops the lookup when
  `existing` is set, and every prediction checks `isCreate` again when its answer lands.
- Each prediction lands through `seedCreateDefault(..., rememberForReset: false)`: a default, not
  an edit (picking the vendor or client is what dirtied the form), not re-applied by Discard,
  which forgets the predictions and the user's switch.

## A stale answer never lands: every pick bumps a request counter

The history read is async (and may fetch). Each vendor change, category pick, client change and
switch flip bumps `_vendorCategoryRequest` / `_billableRequest`; an answer lands only if its
request is still the newest, the vendor or client is still the one it was asked about, and the
field is still the form's to fill; the fetched second answer also needs the field to hold what
the first left there. A label also needs the draft's vendor / client to be the one
its evidence is about, so the previous vendor's "7 of 9" is gone the moment another is picked.

## The device answers at once, then one fetch per vendor or client corrects it

`expenseHistoryForVendor` / `expenseHistoryForClient` read Drift (`recentForVendor` /
`recentForClient`, on the company + vendor / client + date indexes, active and archived), and the
form predicts from that at once, the all-time last category and the rules included: it never
waits on the network. On a large account the device may hold only the newest few of a client's
40 expenses, and three billed ones there read "3 of 3 … billed" when the server's majority is not
billed, so a device answer can be confidently wrong. So `fetchedExpenseHistoryForVendor` /
`fetchedExpenseHistoryForClient` then fetch their newest page (`vendor_id` / `client_id`,
`date|desc`, `status=active,archived`: the states the device read counts) once per session,
whatever the device holds, and read again; the view model predicts again from that and moves the
field and its label only while the field still holds the device's answer (the request counter,
the same vendor or client, `isCreate`, the user's switch untouched, the value unchanged). A
`tmp_` vendor or client is read from the device but never fetched. A failed fetch (offline) is
quiet, leaves the device's answer standing and is asked again on the next pick. The fetch is
shared while it is out (`_historyFetches`, a future per vendor or client), so picking A, then B,
then A again waits for A's fetch; the memo is keyed by `AppDatabase.dataGeneration`, so after a
wipe (a sign-out, then a sign-in in the same run) it fetches again. The page holds at most 50
expenses, so on a vendor with more the answer is the newest 50's, as the device's own read is.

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
taking one away, the screen-reader label, deleted and missing rules, each history wording, a phone
at a large text scale), `test/domain/expenses/expense_defaults_test.dart` (the predictor rules),
`test/ui/features/expenses/expense_edit_view_model_test.dart` § smarter defaults (each source, the
user's edit winning, re-prediction, stale answers, the billable threshold, existing expenses).
