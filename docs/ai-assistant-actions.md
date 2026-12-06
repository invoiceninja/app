# AI assistant — the changes it can make

Companion to CLAUDE.md § AI assistant and `docs/ai-assistant.md`. The list of changes (writes) the
assistant offers at launch, in the order they are built, and the rules every one of them follows.
Each row is one curated tool: its server definition (`AssistantTools.php`), its MCP mapping and floor
entry in the app (`assistant_tools.dart` + the shared fixture), its plan and outcome on the device
(`assistant_write_plan.dart` / `assistant_write_runner.dart`), its card and receipt, its tests and an
eval task.

## Rules for every change

- **Nothing changes without a tap**, on a card that names the action and shows exactly what it does.
- **Only what MCP exposes** (`app/Mcp/ReviewedOperations.php`, `InputGuard::BULK_ACTIONS` /
  `ENTITY_ACTIONS`), and never:
  - delete, purge or merge;
  - refunds;
  - `auto_bill` (it charges a card);
  - `set_payment_link`;
  - recurring start/stop/`send_now` or price changes;
  - settings, users, tokens, gateways, webhooks or designs;
  - `cancel`, because the server has no undo for it.
- **The app's floor pins each one** — tool, operation, bulk action, data keys — so a wrong mapping
  can't reach anything else.
- **Card read at tap time:** a bulk card re-reads its records when tapped, skips what no longer
  qualifies (permissions, status, e-invoice filing), and sends only what it showed.
- **Create cards show the record the server will save**, defaults included.
- **Unknown outcomes** are settled by reading back, never by retrying.
- **E-invoicing:** anything that marks an invoice sent (email, mark sent, mark paid on a draft)
  files it with the tax authority on a VeriFactu company or a Peppol sender. An unfiled invoice is
  skipped there with "send it from the invoice screen".
- **A reversible change says how to reverse it** on its receipt; one that can't be reversed says so
  (emails).

## The list

Status: ✅ built · 🔨 in progress · ⬜ to do. Order is the build order: most asked-for first, and each
group reuses the one before it.

| # | Change (curated tool) | MCP call | Card | Notes |
|---|---|---|---|---|
| 1 | Create an invoice (`create_invoice`) | `invoices.store` | create | ✅ |
| 2 | Mark invoices paid (`mark_invoices_paid`) | `invoices.bulk` mark_paid | bulk | ✅ |
| 3 | Email invoices (`email_invoices`) | `invoices.bulk` email, `email_type: invoice` | bulk + recipients | ✅ |
| 4 | Send a reminder (`send_invoice_reminders`) | `invoices.bulk` email, `email_type: reminder1-3` | bulk + recipients | ✅ the level the user names (`reminder` 1-3), else the card picks it: the first of `reminderN_sent` still empty on each invoice (the scheduler's count; manual sends leave no mark), capped at 3, and the lowest across the card (one bulk call, one template), shown in its header. The explicit template is sent whatever the reminder schedule (most companies have none). A draft is skipped (email it instead); one not yet due is flagged, not skipped. The floor pins `email_type` to `reminder1-3` here (never `reminder_endless`, never absent when sent) and to `invoice` for `email_invoices` |
| 5 | Mark invoices sent (`mark_invoices_sent`) | `invoices.bulk` mark_sent | bulk | ✅ for an invoice delivered some other way: no email. Drafts only (the server's `MarkSent` changes only a draft and answers 200 for the rest; the invoice menu offers it only on a draft); a sent, partial or paid one is skipped "Already sent". A locked draft still goes, as in the menu. On an e-invoicing company every draft is skipped (marking sent files it). The card shows each draft's number, or "Number assigned when sent", its client and amount, a total per currency, and a note that it assigns the number and due date where missing and adds the amount to the client's balance; no email gate. Settled from `status_id` (a lost answer too: a draft that is no longer one was marked sent); the receipt names each invoice by the number it got and says it can't go back to draft, only be cancelled or deleted |
| 6 | Duplicate an invoice (`clone_invoice`) | `invoices.store`, built from `invoices.show` of the invoice it copies | create (copy) | ✅ not the bulk `clone_to_invoice`, which saves nothing (`CloneInvoiceFactory` replicates without saving and the bulk answer lists the source; pinned by a server test). The model sends one `invoice_id`; its proposal is the read of that invoice (the floor's `proposal` exception), and the app builds the copy from it (`assistantCloneData`): the menu's Clone, saved. It carries the client, lines (less an unpaid gateway fee, a task or expense link; an expense line becomes a product line), public and private notes, terms, footer, PO number, discount, taxes and inclusive mode, custom values and surcharges, design, assigned user, location and the invited contacts; never the number, dates, partial, status, payments, project, subscription, auto-bill flag, exchange rate, e-invoice or documents. The floor pins the copy's keys per tool, so `create_invoice` can't send them. Skipped: a deleted (or missing) invoice, no `create_invoice` permission, a deleted client. The card names the invoice ("Copy of 0042", client, amount, line count), says the copy is a draft dated today, numbered on save or when sent, due from the client's terms, that documents and payments aren't copied and the original isn't changed, and flags the client's own public notes (the server puts them over the copy's). At the tap the invoice is read again and a copy that would differ is not sent (`assistant_skip_changed`). Settled as a create (its answer, the id MCP names, or the one new draft); the receipt opens the new draft and offers Delete draft, and flags a saved total that differs from the original's. No Edit in form |
| 7 | Create a quote (`create_quote`) | `quotes.store` | create | ✅ the invoice create card, for a quote: T1, Edit in form (New Quote), Delete draft. The model's `valid_until` is the quote's `due_date`; one in the past goes back to the model (the server refuses it), and one the user didn't name is left blank, which the server fills when the quote is *sent* (its date + the `valid_until` setting), so the card says that day, or that it never expires. Needs `create_quote` and the quotes module, else the card says why and can't be approved. Numbered like an invoice (`counter_number_applied`). Its receipt offers no next step until #15 and #16 |
| 8 | Find a setting, open a screen (`find_setting`, `open_screen`) | the app's settings search catalog (`kSettingsSearchCatalog`, localized, test-pinned) and its routes, run on the device | none (navigation) | ✅ "where do I change the footer?" → up to three links, each with its breadcrumb, that open the page and flash the field; "take me to recurring invoices" → its link. One tap, never by itself: a reply lands seconds later, when the user may be mid-form. Read-only conversations have both. What the user can't open is never linked and the reply says why (an admin's page, a module that is off, no permission, a client's settings being edited); a page the plan lacks is marked Pro or Enterprise; no match links Settings. docs/ai-assistant.md § Tools run on the device |
| 9 | Read settings (`get_settings`) | the company's settings already on the device | none (read) | ✅ "what are my payment terms?", "when do reminders go out?", "is online payment on?", "what tax do I charge?" → each setting with its value as its page shows it (ids by name, days, dates and rates in the company's format) and a link to where it is changed. The model asks by topic (ten, each a handful of settings, so one question shows two rows, not forty); which settings those are is the app's own list (`kAssistantSettings`), and a test names every one, since adding one is deciding to send it to Anthropic. Admins and owners only. Never a secret, a key, a bank detail, an address or email, or code; of online payments only whether there are any, and of terms and footers (drawn in full) only whether they are set: they hold bank details no pattern is sure of. The company's own values only: a tap leaves a client's settings |
| 10 | Review my account (`review_account`) | fixed checks the app runs on the device over Drift and settings | findings list (read) | ✅ 22 checks in three sections. **Money at risk:** overdue, failed payments (30 days, the client still owes and hasn't paid as much since), invoice emails that bounced, drafts over a week old, billable expenses (over a week old), quotes about to expire, unpaid invoices of deleted clients. **Setup** (admins): online payments, a gateway left in test mode, reminders off while something is overdue, lost bank connections, logo, address, tax number (where tax is charged). **Housekeeping:** changes that may not have reached the server, tasks not invoiced that would bill something (over a week old), payments and credits not applied while the client owes, clients with no email address, recurring paused or on its last invoice, quotes that expired unanswered (60 days). Each has one button: the list narrowed to it, the one record, the page it is set up on, or (overdue) "Send reminders" said for the user, which leads to the normal card. A check passes only where a Sync proved the device holds everything it reads; the rest "found nothing on this device". A Setup finding can be "Not for me", and shown again. Nobody is told about a list they can't open. docs/ai-assistant.md § The account review |
| 11 | Am I using what I should? (`feature_usage`) | the account's own counts and settings vs what the app offers | suggestions (read) | ✅ up to three of eight, each with the user's own figures: online payments, reminders, recurring invoices (one client billed the same amount by hand in 3 of 6 months), bank feeds, e-invoicing, expenses, time tracking, quotes. Nothing used already (the server is asked where this device can't tell, and unknown is not suggested), turned off, not theirs to set up, or that they said is "Not for me" (remembered for the user as `flutter_assistant.dismissed`). Pro and Enterprise are named, never sold. Left out: client portal, mobile app, multi-currency and custom designs, of which no record says the user needs them |
| 12 | Custom reports (`build_report`) | the app's report engine (`ReportDefinition`, filters, grouping, charts, comparisons) | none (read): a chart, the top five, the total; Open full report; Save this view | ✅ the app runs the report itself, as the Reports screen does, and every figure is the engine's. `group_by` is one of the report's own ready-made views or a period, `measure` one of its headline figures; what a report doesn't have goes back to the model with what it has. No status named: invoices are what was billed (no draft, nothing cancelled) and payments what came in, and the card says so ("Paid, Unpaid"). **Open full report** opens it exactly as configured, **Save this view** is the report's own saved view; nothing opens by itself. A report that is only a file (profit and loss, aging, tax, client and product sales…) is a link to its page on that period, as is one that takes over a minute. Pro, `view_reports` and the report's own permission and module, as its screen. Tasks is left out: its totals need a second run, and Task Items answers the same. Grouped by person or bank account, and ungrouped, what names each line stays on screen; a client or vendor is named to the model only where this device knows that is its own name, since the server falls back to its contact's. Payments say they are before refunds, and a comparison that couldn't be had says so. The client and product reports take no period: theirs is when a record was added |
| 13 | Cash-flow outlook, who pays late (`cashflow_outlook`, `late_payers`) | `charts.cashflow_forecast`; `charts.client_payment_analytics` | none (read): a bar for each of by now, 30, 60 and 90 days; a list of clients | ✅ **Outlook:** the server's estimate (an invoice's date plus its client's average days to pay), which the card says in plain words, in the company's currency, others converted. Recurring invoices to be sent, open quotes and upcoming expenses are beside it, never in the total. Money expected by now leads to what is overdue. **Who pays late:** "Pays in 41 days on average", "7 of 12 paid after the due date": the ten who did most often, or (`client_id`) the one asked about. Only paid invoices count, so the card says someone who hasn't paid isn't there and offers the overdue ones, whose own chips send reminders. Never the server's risk score or its names, and nothing that judges anyone. Both need `view_dashboard`; someone without all records gets what they created, and is told. Not "days late", which the server doesn't have. docs/ai-assistant.md § What is expected, and who pays late |
| 14 | Explain an invoice or a quote; "Ask about this" (`explain_invoice`, `explain_quote`, record-menu entry) | `invoices.show` / `quotes.show`, taken apart by the app's own totals code; a menu item on an invoice, a quote and a client | none (read): a waterfall | ✅ items, their discounts, fees, the discount, each tax (one in the prices is "Includes", never added), surcharges, the total, then what was paid and is due. The server's total wins, and what the steps don't come to is a row of its own (Rounding, or Adjustment). The items open in place (no step can open its line: the record has no anchors); a button opens the document. A draft, a cancelled and a reversed invoice say why nothing is due, and a deposit that it comes first. The model explains only the odd step. Two tools, so each stays one call and an id is never the wrong record's. **Ask about this** is there only where the assistant is, opens it with the record attached and offers "Explain this total". docs/ai-assistant.md § How a total is made up, § Ask about this |
| 15 | Email quotes (`email_quotes`) | `quotes.bulk` email | bulk + recipients | ⬜ |
| 16 | Mark quotes sent (`mark_quotes_sent`) | `quotes.bulk` mark_sent | bulk | ⬜ |
| 17 | Convert quotes to invoices (`convert_quotes`) | `quotes.bulk` convert_to_invoice | bulk | ⬜ approved / sent quotes; receipt links the invoices |
| 18 | Enter a payment (`enter_payment`) | `payments.store` | create (payment) | ⬜ client, amount, date, type, invoices it pays (≤ balance); never a gateway charge |
| 19 | Email payment receipts (`email_payment_receipts`) | `payments.bulk` email | bulk + recipients | ⬜ the bulk `email` action sends a receipt; `email_receipt` only rides a create (docs/entering-a-payment.md) |
| 20 | Create a client (`create_client`) | `clients.store` | create (client) | ⬜ name, contact name / email / phone, currency; duplicate-name warning |
| 21 | Create a product (`create_product`) | `products.store` | create (product) | ⬜ key, notes, price, tax |
| 22 | Create a task (`create_task`) | `tasks.store` | create (task) | ⬜ description, client, project, rate, a time entry |
| 23 | Start / stop a task timer (`start_tasks`, `stop_tasks`) | `tasks.bulk` start / stop | bulk | ⬜ |
| 24 | Create an expense (`create_expense`) | `expenses.store` | create (expense) | ⬜ vendor, category, amount, date, client (billable) |
| 25 | Create a project (`create_project`) | `projects.store` | create (project) | ⬜ |
| 26 | Invoice a project's tasks (`invoice_project`) | `projects.bulk` invoice | bulk | ⬜ unbilled tasks → a draft invoice; receipt opens it |
| 27 | Create a vendor (`create_vendor`) | `vendors.store` | create (vendor) | ⬜ |
| 28 | Archive / restore records (`archive_records`, `restore_records`) | `<entity>.bulk` archive / restore | bulk | ⬜ invoices, quotes, clients, products, tasks, expenses, projects, vendors; reversible both ways |

Reads added alongside (no card, but each needs a projection with an allowlist):

- **quotes:** `find_quotes`, `get_quote` (✅ with #7: a row has its status in words and its
  `valid_until`, never a balance)
- **tasks:** `find_tasks`
- **expenses:** `find_expenses`
- **projects:** `find_projects`
- **vendors:** `find_vendors`
- **credits:** `find_credits`
- **recurring invoices:** `find_recurring_invoices`
- **figures:** `get_revenue_summary` (`charts.totals_v2`)

## After launch

| Change or feature | How | Notes |
|---|---|---|
| Change a setting (`update_settings`) | the app's own settings save path (MCP doesn't reach company settings), behind a card showing old → new | admins only; a curated set of safe fields (terms, footers, default due days, number formats, reminder schedule); never gateways, email setup, users, tokens, security or e-invoicing |
| First-run setup guide | `open_screen` + the create actions, one step at a time | company details, logo, payment gateway, first invoice |
| Daily digest | a notification ("3 invoices became overdue") | needs background delivery and a per-user opt-in |
| Voice input on phones | the platform's dictation into the composer | |
| A supplier's invoice PDF into an expense | builds on the device receipt OCR | |

## Not offered at launch

| Not offered | Why |
|---|---|
| Delete or purge anything | Hard to undo. |
| Refunds, `auto_bill` | They move money. |
| `cancel` | It can't be undone through the API. |
| Updating an existing invoice or quote (lines, dates) | `update` replaces the whole document, so a partial change from a model is easy to get wrong; Edit in form covers it. |
| Recurring start/stop/send now/price changes; payment links; purchase orders; bank transactions; subscriptions; documents | Lower value now, each with its own review. |
