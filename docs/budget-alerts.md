# Budget display and alerts

Companion to CLAUDE.md § Tasks layout view. Where the remaining budget shows while time is entered, how the three budgets are measured, when an alert fires and when it stays quiet, and the colours. Code:

- `lib/domain/tasks/budget_standing.dart`: the figures, the thresholds, the ledger and the wording.
- `lib/domain/tasks/budget_alerts.dart`: which checks call for an alert.
- `lib/app/budgets/project_budget_loader.dart`: loading a project's inputs from Drift.
- `lib/ui/features/tasks/widgets/budget_alert_host.dart`: announcing.
- `lib/ui/features/settings/widgets/time_tracking_section.dart`: the setting.

Tasks Release 1. The mockups are in `~/.claude/plans/tasks-expenses/tasks-r1-design/` (area `budget`).

## Three budgets, each measured where it can be

**A task's estimate and a project's budgeted hours are a `TimeBudget` (seconds); a project's budgeted amount is a `MoneyBudget`, Decimal end to end and written through `Formatter.money` in the client's currency (`budgetFormat`). Nothing that is a booking counts as used.**

- **Task estimate:** `estimated_duration` against the task's worked time (`Task.workedTime`, so a booked block counts for nothing), the running session included.
- **Project hours:** `budgeted_hours` against the larger of the worked time of the project's tasks on this device (live, archived ones included, as the server counts them; a view's own tasks go over the loaded ones through `withTasks`) and a floor from the server's `current_hours`. That figure (`TaskRepository::calculateProjectDuration`) sums every entry of every task, bookings included, rounded to a whole hour, so the floor drops the bookings this device knows of and half an hour. Taking the server's figure as it stood counted a project's bookings as used and announced "80 %" for 10 h worked and 30 h booked of 50 h.
- **Project amount:** `budgeted_amount` against each task's billable worked hours at its rate, resolved through task → project → client → group → company (`resolveTaskRate`), as an invoice would bill them.

A screen that already holds the project's tasks passes them in live (`ProjectBudgetInputs.withTasks`). The weekly sheet passes its unsaved edits this way, and the task form passes its draft (`withTask`). So the figures move as time is typed or the clock runs, not only after a save.

## Where the remaining budget shows

**Wherever time is entered, the budget leads with what is left: "29m left of 3h", "7h · $640 left of 50h · $5,000", "1h 10m over 3h".**

- **The timer panel's card:**
  - The task line: "Task 29m left of 3h" with its bar, or "Task 4h 05m" with no estimate.
  - Under it, when the task's project has a budget: "Project 7h · $640 left of 50h · $5,000".
  - Both tick with the session. The controller loads each project once per refresh (`TimerPanelController.budgetLoader`).
- **The task form's timer card:**
  - A *Project budget* figure beside Logged · Billable · Booked · Estimate: what is left of the tighter budget, a bar, and the project's figures under it.
  - It is loaded for the draft's project and again when the Project field changes.
- **The weekly sheet:** beside each task's name, what is left of the row's tightest budget ("6h left", "$300 left", "1h 10m over"). Hovering gives every budget.

**Two budgets at once:** "tighter" means the larger share used (`tighterFigure`). With hours and money both left, the money figure is the tighter one when the money runs out first.

## The colour follows the alert thresholds

**Neutral below the lowest alert threshold, amber from it, red at 100 % and over (`BudgetFigure.levelFor`).** This holds whether or not alerts are on.

- On the timer card (an inverted surface), amber and red are `warningOnInverse` and `overdueOnInverse`. Each is the other brightness's colour, since a theme's own reads badly on `ink`. `overdueOnInverse` was added for this.
- The form card's estimate bar used to stay the accent until 100 %. It now turns amber from the first threshold too.
- The weekly marker adds a dot (amber or red) and writes an overrun in red. Colour is never the only signal: "over" is in the words.

## An alert fires on a crossing, once

**A threshold is announced only when a check sees it crossed. A budget first seen is recorded quietly, and each threshold is announced once (`BudgetAlertLedger`, `DevicePrefKeys.budgetAlertsAnnounced`).**

- **Two things can cross one:**
  - A running timer: the user's own, as the timer panel lists them, checked each minute while one runs.
  - A save: any task of the open company whose `updated_at` moves, through `watchRecentlyWorked`. That covers the weekly sheet, the form, quick log and syncs from elsewhere. A running task is left to the minute check.
- **The first emission is checked too**, which records where every budget stands, so opening the app on an old overrun is not news.
- **One alert per budget per check:** the highest threshold just crossed. A save from 70 % to 105 % says it is over, not also that it passed 80 %.
- **Falling back re-arms:** below a threshold again (the budget raised, time removed), the ledger forgets it, so crossing it again is announced again.
- **Only the user's own budgets are told (`BudgetCheck.mine`):** a task's estimate when the task is theirs (`isOwnTimer`: assigned to them, or unassigned and created by them), a project's hours or money (the whole project's figure) only while they have a task of their own in it, timed or open. Anyone else's crossing is recorded quietly in the ledger, so it isn't announced later either, for example once the task is assigned to them. A teammate's task timed on this device is still theirs. Hillel's call, 2026-12-14: with every task of the open company checked on save, a coworker stopping their timer at 82 % of their estimate toasted "Design reached 80 %" to everyone with the app open.
- **The alert is a toast:** amber for a threshold, red for over. It is "Design reached 80% of its estimate" or "Q1 relaunch is over budget", with the figure as detail and Open for a task or project in the open company. `BudgetAlertHost` is mounted once around the shell (`ScaffoldWithNav`).
- **Settings:** Device Settings → Time Tracking → Budget alerts (`DevicePrefKeys.budgetAlerts`, device scope), on at 80 % and 100 % when unset. The choices are 50 / 75 / 80 / 90 / 100. Turning the switch off stops alerts, but crossings are still recorded quietly, so turning it back on doesn't announce, days late, one made while it was off; the last threshold can't be unticked, since none at all is the switch's job.

A running timer that crosses one with the app in the background also goes out as a system notification (docs/tracking-reminders.md § Budget alerts in the background).

Tests: `test/domain/tasks/budget_standing_test.dart`, `budget_alerts_test.dart`, `test/ui/features/tasks/timer_panel/timer_panel_budget_test.dart`, `widgets/edit/task_edit_project_budget_test.dart`, `weekly_sheet_speed_widget_test.dart` (the marker), `budget_alert_host_test.dart`.
