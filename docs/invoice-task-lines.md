# Invoice task lines

Companion to CLAUDE.md § Strict rules. How tasks added to an invoice become lines (one per task, one per day, grouped by project, grouped by person), why no choice merges two tasks into one line, and where the choice is made and remembered; then the same for expenses (one per expense, or grouped by category, vendor or date) and the markup they are billed at. Code: `lib/domain/billing/invoice_line_grouping.dart` (the choices and the clustering), `lib/ui/features/billing_shared/add_unbilled/unbilled_line_items.dart` (`tasksToLineItems`, `taskLineCount`, `expensesToLineItems`, `expenseLineHeadingCount`), `task_lines_choice.dart` / `expense_lines_choice.dart` (the strips, the radios, the markup field), `lib/app/task_lines_pref.dart` / `lib/app/expense_lines_pref.dart` (the remembered choices, the default markup), `lib/domain/expense_invoice_line_item.dart` (the markup math), `expense_markup_removal.dart` (the toast's Remove).

## An invoice line never stands for two tasks

**An invoice line never stands for two tasks (or two expenses): a grouping splits a task into several lines or gathers whole-task lines under a heading, and never merges them.**

The server marks a task invoiced only through a line that carries its id. `InvoiceService::linkEntities` (`app/Services/Invoice/InvoiceService.php`) runs on every invoice save (`BaseRepository::save`, outside a transaction):

- It first sets `invoice_id = null` on every task and expense linked to the invoice.
- It then sets `invoice_id` again on each task whose id a line carries as `task_id`, and on each expense whose id a line carries as `expense_id`.

A line item has one `task_id` (`app/DataMapper/InvoiceItem.php`), so a line that bills three tasks would leave two of them unlinked. Those two stay in the uninvoiced list and the Add items sheet, are never locked by `invoice_task_lock`, and can be billed a second time. A second save would not help either, because linking reads the lines again.

Splitting is safe: several lines may carry the same `task_id`, and the task links all the same. Combined lines (one line for a whole day, project or person) need the server to link several tasks to one line. That is logged in `BACKEND.md` as a candidate.

Expenses have the same limit (`expense_id`), so expense grouping (Release 2) has to work the same way.

## A task bills the time it logged, zero included

**Once a task has time logged, its line's hours are that time, even when it comes to 0; only a task with nothing logged falls back to its estimate, then to 1** (`taskBillableHours`, invoiceninja/app#265).

A visit logged 10:00–10:00, or a task whose entries are all marked not billable, used to fall through to the estimate, or to one hour, and was charged at the task's rate for work nobody billed. React (`calculateTaskHours`) and v1 (`calculateDuration(onlyBillable: true)`) both write 0. The fallback stays for a task with no entries, or with bookings alone, where the line is an editable default: a booking from a quote line has to read the hours it was quoted at (`line_item_task_seed.dart`).

## What each choice makes

- **One per task:** what the app always did (`TaskLineGrouping.perTask` leaves `tasksToLineItems` exactly as it was).
- **One per day:** the task's worked entries are split by the local day each one starts on. Only days with billable time get a line.
  - Each line is the task's own line, built from that day's entries. The company's date log is switched on for these lines, so every line prints its date; with no company, a time-details block carries it.
  - A booking is no day's work.
  - A task with no billable worked time stays one line, billed on its estimate, after the days.
  - The days' hours add up to exactly what the task bills as one line (the money can differ by a cent a day, since the server rounds each line). Each day is rounded to three decimals, so the last day takes the difference. A day whose time rounds to no hours (a stray second) is no line, rather than a 0.000 line at 0.00.
- **Grouped by project / by person:** one line per task, gathered into runs; the first line of each run is headed (`<div class="project-header">`, the class every stock design styles).
  - By project, the heading is the project, or "No project", and it shows even when the company's project setting is off.
  - By person, the heading is the task's assignee, else its creator, else "Unassigned"; someone the user list doesn't name (removed, or not loaded) is "Unknown user", never filed under the person before.
  - By project, a task whose project couldn't be loaded gets no heading (it is not "No project"), and the project is not repeated in the item column. A time entry records no user, so the task is the finest grain.
  - A heading is HTML-escaped, since it may be anyone's name, and so is One per task's project header ("R&D <EU>" used to lose "<EU>").
- With any choice but By project, the project moves to the item column whenever the company shows the project at all. Another heading has taken the project header's place.

## Where the choice is made, and remembered

**The choice is a device preference (`DevicePrefKeys.invoiceTaskLines`), written wherever it is made and read wherever tasks become lines.**

- **The Add items sheet:** a strip above the footer while tasks are picked, "Task lines [One per task ▾] 1 task → 2 lines". It is a menu with a pointer and a sheet of radios on a phone.
- **The Add to invoice dialog:** radios, when tasks are being added. The dialog writes the choice on Add, and the caller reads it back. Each choice's line count leaves out the tasks already on the chosen invoice (`tasksNotOnInvoice`), since adding leaves them out.
- **Device Settings → Forms → Items → Task lines:** shown only when the company uses tasks.
- **Invoice task (new invoice) and the project actions:** these use the remembered choice without asking. A project's tasks are grouped within that project.

Tests: `test/ui/features/billing_shared/task_line_grouping_test.dart`, `line_item_picker_task_lines_test.dart`.

## One-click Invoice task says how its lines were made, and Change makes them again

Invoice task (a task's actions, the list's bulk action) builds its lines with the remembered choice (`TaskLinesPref`) and opens an unsaved invoice; it asks nothing first (Confirm actions does not apply: nothing is saved). The new invoice's screen shows the toast "Added as one line per day" (`TaskActions.taskLinesAddedKey`) with **Change**, which opens the Task lines sheet (`showTaskLinesSheet`, the phone strip's) and makes the action's lines again the picked way, where they stood among the invoice's lines, and remembers the pick (`TaskActions.regroupInvoiceTaskLines`).

- **How the toast reaches the unsaved invoice.** `Services.stageCreateEditorHook('/invoices', hook)`, staged right after the draft; the invoice create screen hands its view model and context to it once, as `buildVm` reads the staged draft (`takeCreateEditorHook`). A new stage drops an old hook.
- **Lines edited since are left as they are** ("These lines were edited, so they stay as they are"): making them again would bill the same time twice. Lines the user added stay, in place.
- **Not drawn:** the action's menu subtitle naming the choice: `EntityActionItem` has no subtitle, and the toast names it at the moment it matters.
- Tests: `test/ui/features/tasks/invoice_task_lines_change_test.dart`.

## Expense lines are one per expense, under a heading at most

**Expenses become lines one per expense, each with its own `expense_id`; a grouping (by category, vendor or date) only orders the lines into runs and heads the first line of each, and never merges two expenses.** The server links an expense the same way it links a task (§ An invoice line never stands for two tasks), so a line standing for three expenses would leave two of them unbilled and billable again.

- **One per expense:** what the app always did. The one-tap actions keep building it with `expenseInvoiceLineItem`, with the notes of the section below; the Add items sheet's line is `expenseToLineItem`, whose notes also fall back to the expense's `#number`.
- **Every run is headed, so every line sits under its own run's heading.** An unheaded run reads as part of the run above it: an archived category once printed its lines under the previous category's name.
- **Grouped by category / vendor:** runs by name (folded as search folds it, `foldSearchText`, so "Étude" sorts with the e's; then the id after a `\u0000`, which sorts below every character, so "Travel" comes before "Travel Air" whatever their ids); then one run of every category or vendor that can't be named, under "Unnamed category" / "Unnamed vendor"; then the run with none, under "Uncategorized" / "No vendor". The names come from archived-inclusive reads (`ExpenseCategoryRepository.namesOf`, `VendorRepository.headingNames`), never the pickers' active-only ones, and a blank name stays blank: the vendor pickers' maps put an id in place of a blank name, which would print on the invoice.
- **Grouped by date:** a run per expense date, in date order, headed by the date in the company's format; the undated last, under "No date".
- Inside a run, by expense date, then the order picked. The heading is the task lines' `<div class="project-header">`, HTML-escaped.
- Each choice shows how many headings it prints ("No headings", "3 headings"), since the line count never changes: beside the choice, or under its help in a window under `Breakpoints.wide` or above 1.5× text, where beside it took a phone dialog's whole width and the tile threw. Decided from the window, not a `LayoutBuilder`: `AlertDialog` asks its content for an intrinsic width.

**Where it is made and remembered.** A device preference, `DevicePrefKeys.invoiceExpenseLines` (`ExpenseLinesPref`), as the task lines are:

- **The Add items sheet:** a strip above the footer while expenses are picked, "Expense lines [Grouped by category ▾] Markup [10 %] 4 expenses → 4 lines". On a phone the strip is one control, "Grouped by category · +10%", opening a sheet with both choices as radios and the markup field, and a Done that closes it; each choice applies as it is made, and a markup left invalid when the sheet closes goes back to the last valid one. Its note that each expense is marked invoiced on save shows only on an invoice (`BillingDocType.linksExpenses`): the server links an expense line's expense in `BaseRepository::save` for an `Invoice` alone, so on a quote or credit the expense stays unbilled.
- **The Add To Invoice dialog** (an expense's action, and the Expenses list's bulk action): the same four radios and the markup, with the lines and their total at that markup. Written on Add.
- **Device Settings → Forms → Items → Expense lines:** beside Task lines, shown only when the company uses expenses.
- **Invoice expense (one tap, single or bulk) and the project actions (Invoice project, bulk or not, and Add to invoice):** use the remembered choice without asking. A project's expenses are grouped within that project.
- **Not the AI assistant**, whose project invoice still bills expenses one per line with no markup.
- **A project's grouped expenses never sit over its tasks.** `projectInvoiceLineItems` lists expenses, then tasks; under a grouping the last expense run's heading would claim task lines that carry no heading of their own, so then the tasks go first. One line per expense keeps the old order (`expense_line_grouping_test`).
- **The Add To Invoice dialog counts only what will be added:** its count, total and headings leave out an expense the picked invoice already holds (`expensesNotOnInvoice`, as `tasksNotOnInvoice` does for tasks), and the action leaves it out too. When every expense is already on the picked invoice, Add is disabled and a line says so ("This expense is / These expenses are already on this invoice."). Expenses in more than one currency show their count and lines with no total, as the markup toast does: two currencies don't add up to one amount.

Tests: `test/ui/features/billing_shared/expense_line_grouping_test.dart`, `line_item_picker_expense_lines_test.dart`, `test/ui/core/widgets/add_to_invoice_expense_lines_test.dart`, `test/ui/features/expenses/widgets/expense_invoice_markup_test.dart`.

## New Expense on the Add items sheet

**The Expenses tab's New Expense opens a short form over the sheet (`showExpenseCreateDialog`), and the expense it makes is ticked at once, so a part bought for the job goes on the invoice without leaving it; it runs on the full form's own view model and wiring (`expense_edit_wiring.dart`), never a second set of rules.** A handyman adding three parts to an open invoice had to leave it for each one (invoiceninja/invoiceninja discussion 13641).

- **What it asks:** amount, currency, date and taxes, the receipt (read as on the full form), vendor, category, and a description, which is the public notes and so the line's text. What leads away from the invoice is left out: Split into expenses, Manage categories, Tax Settings.
- **What it decides** (`seedForInvoice`): the client is the document's and Should be invoiced is on, over the company's default and the client's history. Both are defaults, not edits, so an untouched form closes without asking.
- **The invoice's currency** is worked out at each Save (`convertForInvoice`), by the sheet's own cascade: the client's, else its group's, else the company's. The same currency, or a rate that can't be worked out, converts nothing.
- **No markup field:** the strip above the sheet's footer has it, and shows as soon as the expense is ticked.
- **The sheet stays open**, and a filter that would hide the new expense is cleared.
- **Offline the line carries a `tmp_` id,** which the sync engine rewrites in the queued invoice once the expense lands. The open draft keeps the old id, so `openLineItemPicker` also leaves out the real one (`idRemapDao.resolveAllAnyType`); without that the expense was offered a second time, and could be billed twice.
- **A failed pull still lists what the device has,** on the Tasks and Expenses tabs, under a row that says so and offers Retry. An error in place of the list left no New Expense offline.
- **Needs `create_expense`.** Nothing here needs the server to change: it links the line's `expense_id` when the invoice is saved, as for any other expense line.

Tests: `test/ui/features/billing_shared/line_item_picker_create_expense_test.dart`, `test/ui/features/expenses/expense_edit_view_model_test.dart` ("entered from inside an invoice").

## An expense with no public notes says what it was

**A line's notes are what the user typed for it, else the expense's public notes, else a suggestion from the expense's own facts (`suggestedExpenseLineText`): "Parking (City Parking, Dec 12, 2026)".** Before, Invoice expense and Add To Invoice sent a line with no text at all, and the Add items sheet, the project actions and any grouped bill sent `#0042`, which means nothing to a client.

- **What it is made of:** the category, then the vendor and the date in the company's format. What is missing is left out; a vendor named like the category is said once; a date alone is no description, so there is no suggestion and the line is what it was, blank or the number as above.
- **Never the cost or the tax:** beside a marked-up price they would show the client the markup.
- **Under a heading** the suggestion leaves out what the heading says (`suggestedExpenseLine`): under "Parking", "City Parking, Dec 12, 2026", and the date alone when there is no vendor, since the heading says what it was.
- **A vendor is named only by its own name** (`VendorRepository.headingNames`), never the contact's name or email a list shows for a vendor without one: this prints on the client's invoice.
- **Plain text, not isolated for right to left:** it is saved on the invoice.
- **Names come from the device** (`loadExpenseLineNames`), so a vendor never loaded here is left out. The bill never waits for the network.
- **Where it can be changed:** the expense form offers it under blank public notes with Use, only while the expense is to be invoiced and isn't yet (nothing is written until Use); an expense's Add To Invoice, single or bulk, has a field per expense (a project's has none). The dialog returns only what was typed, by expense id, so an untouched line follows a change of grouping; a cleared one is sent blank.
- **Not the AI assistant**, whose lines carry no names.

Tests: `test/domain/expenses/expense_line_text_test.dart`, `test/ui/features/billing_shared/expense_line_grouping_test.dart`, `test/ui/core/widgets/add_to_invoice_expense_lines_test.dart`, `test/ui/features/expenses/expense_edit_notes_suggestion_test.dart`, `test/ui/features/expenses/widgets/expense_invoice_markup_test.dart`.

## An expense's markup is built into its price, from the user's own default

**A markup is built into the line's price — `cost = base × fx × (1 + markup / 100)`, rounded to the invoice currency's precision — never a separate line or a note; its default is the user's own synced setting for the company (`flutter_expense_billing.markup`, empty for none), and every way of billing an expense starts from it.** The client sees $453.20, not "$412.00 + 10%". The tax rates stay as they were, so tax is charged on the marked-up price; a by-amount tax keeps its rate (`expenseInvoiceLineItem`). React and Flutter v1 have no markup and no grouping, so there was nothing to match.

- **Set in Expense Settings → Billing expenses → Default markup.** It is saved with the page's Save, but through `patchSettings`, not the company PUT (a page whose only change is the markup sends no company save), and Discard and its Undo cover it (`ExpenseSettingsViewModel`). An empty field removes the key. It is this user's, on every device, for this company; other users set their own. A company-wide default would need the server.
- **Changeable each time you bill**, in the Add items strip (or its phone sheet) and the Add To Invoice dialog, seeded from the default. A change there is for that bill only and never changes the default.
- **Typed as a percent** in the company's decimal format (`parseExpenseMarkupPercent`): blank is none, a trailing `%` is allowed, 0 to 1000 with at most four decimal places. Anything else is shown as invalid where it was typed (under the field in the dialog and Expense Settings, beside it in the strip) and holds back Add and Save; it is never read as "no markup".
- **Rounded to the invoice's currency** through the same cascade the Add items sheet uses: the client's currency, else its group's, else the company's. A yen company billing a client whose group bills in dollars rounds $100.50 at 10% to $110.55, not ¥111; the dialog's total and the toast's amounts are in that currency too (`ExpenseBillingContext`).
- **The actions that don't ask** (one-tap Invoice expense, single or bulk, and the project actions) apply the default and say so: "Added with your 10% markup: $412.00 → $453.20", with **Remove** (`ExpenseMarkupNotice`). With no default, or no expense line, they are what they always were, with no toast. The AI assistant does not apply it.

## Remove reaches the new invoice's open form through its draft

**The toast's Remove is tied to the draft object (`ExpenseMarkupRemoval.attachTo`, an `Expando`), and `InvoiceEditScreen` ties its view model to it when it takes that draft, a staged create or an "Add to invoice" hand-off (`bindEditor`); Remove then edits the open form, and only lines still at their marked-up price go back.** The draft travels through `Services.stageCreateDraft` / `goEntityEditWithDraft`, so the action that made it never sees the editor; re-staging an unmarked draft would recreate the editor and lose whatever the user had typed since. Remove is a form edit like any other (nothing is saved until Save) and works once. A price the user has changed since is theirs. It is marked `undo`, so ⌘Z / Ctrl+Z reaches it while the toast shows.

**The markup toast is the bill's only toast.** A phone draws only the newest toast, so what the bill would otherwise have toasted on its own (the "another currency" warning, "Added 2 of 3", a project's "Added N items") rides in the markup toast's body. Expenses billed in more than one currency can't be added up, so the toast then names the markup only, never a before → after. In a right-to-left language the amounts and the percent are isolated left to right (`ltrIsolate`, display only) and the → turns to ←, as it does in the strip's "4 expenses → 4 lines", the phone strip's "+10%" and the dialog's total.

**Add to invoice hands its draft over through `goEntityEditWithDraft`, never a route `extra`, which the edit route ignores (a44b1a8f1)** — the single-expense action did, and its invoice opened with nothing added.

**A Remove that can't take the markup off says so, never nothing** (`ExpenseMarkupRemovalResult`): once the editor is gone (saved, closed, or reloaded by a stay-in-editor Save) a toast says the invoice is no longer open and its lines are to be edited there; when every marked-up price was changed since, it says there was nothing left to take off. ⌘Z runs the same action, so it says the same.

**No Undo after Add items.** The approved mockup showed an Undo toast after adding lines from the Add items sheet; the app has no such Undo for added task lines, so there is none for expenses either. Removing the added lines in the editor is the way back.

