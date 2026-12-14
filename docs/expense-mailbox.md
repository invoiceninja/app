# The expense mailbox and its forwarding recipe

Companion to CLAUDE.md § Settings screens. How Settings → Expense Settings shows the expense
mailbox, and why its "Forward receipts to it automatically" recipe says what it says. The widget
is `lib/ui/features/settings/widgets/expense_mailbox_recipe.dart`; the screen is
`expense_settings_screen.dart`.

## The mailbox is self-hosted only, as in React

React shows the mailbox block only when `isSelfHosted()`, and on hosted the server drops
`expense_mailbox` unless the account is on a paid Enterprise plan (`StoreCompanyRequest`). The
app follows React. The address must end in one of the server's `EXPENSE_MAILBOX_ENDINGS` and be
unique (`ValidExpenseMailbox`).

## The recipe is for the saved address only

`mailboxRecipeAddress` shows the recipe, and the field's Copy button, only for the address as
last saved and only while the field still holds it. A recipe built on a half-typed address would
send the user's mail nowhere.

## Gmail cannot auto-forward to the mailbox, and the recipe says so

Gmail asks a new forwarding address to confirm with a code (Google: "Automatically forward Gmail
messages to another account"). The server's inbound engine drops mail with no attachment, so the
confirmation never shows anywhere and the forward can't be turned on. The Gmail tab says that and
offers what works: forwarding by hand, or a Workspace admin's redirect. Making it work needs the
server to keep the confirmation mail (logged in `BACKEND.md`, a release 3 candidate).

Outlook's rules forward without a confirmation. Microsoft 365 tenants may block forwarding to
outside addresses by policy; that is the admin's call and not something the app can see.

## Forwarded mail comes from the user, so the senders settings decide whether it arrives

A forward's sender is the user's own address. The server's `validateExpenseSender` takes it if the
allow list holds the address or its domain, drops it if the banned list does, and otherwise lets it
in only through Allow All Senders or Allow Company Senders (a company user's address). The lists are
split on commas and matched as typed, letter case included (PHP's `in_array`), so `a.com, b.com`
never matches `b.com` and `Me@Acme.co` never matches `me@acme.co`.
`mailboxForwardVerdict` runs the same steps on the signed-in user's address and shows a warning
under Allow Company Senders when the mail would be dropped, naming the banned list when that is why.
An allow list that holds other senders only is no help, so it still warns.

The Copy button inside the address field shows under the same rule as the recipe: only while the
field still holds the saved address, since a Copy beside a half-typed address would copy the other.

Pinned by `test/ui/features/settings/widgets/expense_mailbox_recipe_test.dart`.
