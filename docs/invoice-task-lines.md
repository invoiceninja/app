# Invoice task lines

Companion to CLAUDE.md § Strict rules. How tasks added to an invoice become lines (one per task, one per day, grouped by project, grouped by person), why no choice merges two tasks into one line, and where the choice is made and remembered. Code: `lib/domain/billing/invoice_line_grouping.dart` (the choices and the clustering), `lib/ui/features/billing_shared/add_unbilled/unbilled_line_items.dart` (`tasksToLineItems`, `taskLineCount`), `task_lines_choice.dart` (the strip and the radios), `lib/app/task_lines_pref.dart` (the remembered choice).

## An invoice line never stands for two tasks

**An invoice line never stands for two tasks (or two expenses): a grouping splits a task into several lines or gathers whole-task lines under a heading, and never merges them.**

The server marks a task invoiced only through a line that carries its id. `InvoiceService::linkEntities` (`app/Services/Invoice/InvoiceService.php`) runs on every invoice save (`BaseRepository::save`, outside a transaction):

- It first sets `invoice_id = null` on every task and expense linked to the invoice.
- It then sets `invoice_id` again on each task whose id a line carries as `task_id`, and on each expense whose id a line carries as `expense_id`.

A line item has one `task_id` (`app/DataMapper/InvoiceItem.php`), so a line that bills three tasks would leave two of them unlinked. Those two stay in the uninvoiced list and the Add items sheet, are never locked by `invoice_task_lock`, and can be billed a second time. A second save would not help either, because linking reads the lines again.

Splitting is safe: several lines may carry the same `task_id`, and the task links all the same. Combined lines (one line for a whole day, project or person) need the server to link several tasks to one line. That is logged in `BACKEND.md` as a candidate.

Expenses have the same limit (`expense_id`), so expense grouping (Release 2) has to work the same way.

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

