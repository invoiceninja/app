# Where a new record's form puts the caret

Companion to CLAUDE.md § Forms. The rule lives there as one line; this doc carries which field each create screen focuses, why touch is left out, and the traps in focusing a picker (invoiceninja/app#250).

## A new record's form puts the caret in its first field to fill, on a pointer device only, never on edit

A keyboard user who clicks New Payment should be able to type the client's name straight away instead of reaching for the mouse (invoiceninja/app#250; v1 autofocused new payments, clients, expenses and products). Every create screen therefore focuses the first field the user fills, through one gate, `createAutofocus(vm.isCreate)` (`lib/ui/core/edit/create_autofocus.dart`):

| Screen | Field | Opened on a client |
|---|---|---|
| Payment | Client | Amount, while it is zero; else nothing |
| Invoice, Quote, Credit, Recurring Invoice | Client | nothing: the line items come next, and which to start on is the user's call |
| Purchase Order | Vendor | — |
| Task | Client | Description, while it is blank (also when opened on a project, which locks the Client) |
| Recurring Expense | Amount (the schedule above it opens on defaults) | — |
| Bank Transaction | Amount (Deposit / Withdrawal above it has a default) | — |
| Client, Vendor, Project | Name | — |
| Product | Product | — |
| Tax Rate, Payment Term, Group, Task Status, Tag, Expense Category, Bank Account, Token, Transaction Rule, Payment Link, Design | Name | — |
| Webhook | Target (the URL) | — |
| User | First Name | — |
| Schedule | Name, once a template is chosen (the landing step is a card grid) | — |
| Expense | **nothing** — see below | — |
| Company Gateway | nothing: create opens on a grid of provider logos | — |

"Opened on a client" means the draft's client was set as the form mounted (New Payment from a client's page, a staged create draft, a clone). Each field reads the condition once, as it mounts: picking a client afterwards moves nothing.

**Touch is left out.** On a phone or tablet the focus raises the soft keyboard over half of a form the user has not looked at, and on a picker over a field they may mean to tap through. The gate is `Env.isTouchPrimary` — the platform, not the viewport, like every touch decision (`docs/touch-targets.md`): a narrow desktop window still has a keyboard, and a phone browser is touch.

**The four that came first still focus on touch.** Client Name, Vendor Name, Project Name and Product were `autofocus: vm.isCreate` before #250 and were left so; they raise the keyboard on a phone. Moving them onto `createAutofocus` would make every create screen behave alike — a product decision, not made silently.

**A new expense focuses nothing.** Every early field of the expense form — Amount and its taxes, Currency, Date, Vendor — is one a receipt read fills, and a field with the caret holds the read off itself (`ExpenseEditViewModel.noteReceiptFieldFocus`: "a half-typed value isn't in the draft yet"). macOS and Windows read a receipt dropped on a new expense on their own (`docs/receipt-ocr.md`), so an autofocused Amount would leave the amount and its taxes unfilled, and would also hold the possible-duplicate check until the user left it. Focusing it needs that guard to tell a focus the user gave from one the form took.

Pinned by `test/ui/core/edit/create_form_autofocus_test.dart`.

## A picker that takes the caret on its own leaves its list closed until the user types or clicks

`RawAutocomplete` opens its options whenever the field gains focus with options to show, and a fresh field always has some: `_lastFieldText` starts null, so the selection `EditableText` places on focus counts as a text change and runs the options builder with an empty query, which answers with the whole list. A Tab into a picker therefore opens it — the user asked. A picker that focuses itself must not: the list would cover the form in answer to a gesture nobody made. So the self-focusing pickers start **quiet** — the options builder answers an empty query with nothing until the user types (a non-empty query clears it), clicks the field (`_reopenOptions` clears it), or leaves (a blur clears it, and the next focus the user gives the field bounces its text, as a click does, because `RawAutocomplete` would otherwise show the empty list it last computed — so a Tab back in opens the list as any Tab does). Esc, a click away and the ▾ work as before.

Two pickers implement it, the same way: `ClientPickerField.autofocus` (which already did, for the payment form's remount after a declined client switch) and `SearchableDropdownField.quietAutofocus` (through `EntityPickerField.quietAutofocus` and `VendorPickerField.autofocus`). `SearchableDropdownField.autofocus` stays what it was — it **opens** the list, for a field the user just asked for (the weekly sheet's Add row).

Both request focus after their data is in: the client picker once the selected client's name is in the field (a focused field is never re-synced), the dropdown once the live field replaces the "Loading" placeholder. A request that cannot land clears the quiet flag in a microtask, so it can never quiet a later Tab. Pinned by `test/ui/core/widgets/searchable_dropdown_quiet_autofocus_test.dart`.

## A late focus request is made only while the focus rests above the field

A text field's `autofocus: true` is applied once, as it mounts, and only while its focus scope has focused nothing — so it never takes the caret from a dialog, the command palette or the assistant. A picker cannot use it: it focuses itself *after* its data loads, by which time the edit form's resting owner (`_EditFormFocusOwner`, `docs/keyboard.md`) has claimed the scope. So the late request asks `focusIsAtRestAbove(node)` instead — nothing focused, or an ancestor of the field (that resting owner, the shell) — the test `EntityEditScreenScaffold._autofocusAfterProvisional` already makes. A dialog, the palette, the assistant's composer or a field the user clicked into is not above the picker, and keeps the caret.

Enter-to-save and the form's shortcuts need nothing: the caret sits inside the form's `FormSaveScope` and below its `Shortcuts`, where a click would have put it.
