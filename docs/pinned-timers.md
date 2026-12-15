# Pinned timers

Companion to CLAUDE.md § Tasks layout view. A pin is a task plus a description (plus Billable), optionally with its own label, started in one tap from the timer panel (Tasks Release 2, area 5). The rules are `lib/domain/tasks/pinned_timers.dart`; the panel's section, the store and the edit dialog are `lib/ui/features/tasks/timer_panel/pinned_section.dart`. The design is `~/.claude/plans/tasks-expenses/tasks-r2-design/` (area 5).

## A pin is kept on the device per company, and starts a new session with its own description

**Kept.** `DevicePrefKeys.pinnedTimers` (account scope, kept for the same user's return), eight per company at most (`PinnedTimers.maxPerCompany`), the same task and description once (`sameAs`). A pin of a task that is gone, invoiced or deleted is not drawn (the panel reads the pins' tasks from Drift, `getByIds`); `PinnedTimers.keepTasks` / `renameTask` exist for dropping such pins and following a task's real id once its offline create lands.

**Started.** One tap on a pin's ▶ starts its task through the panel's own start (`TaskActions.startFromPanel`), so every rule a start keeps holds: a running task refused, a booking claimed or asked about, the In progress status. The pin's description and Billable go on the new session only (`TaskRepository.startTimer(description:, billable:)` applies them when the plan appends a session): a claimed booking keeps the note it was booked with, and a resume the entry it continues. With one timer running the ▶ is a switch, and the old timer stops only once the start worked, as everywhere in the panel.

**Pinning.** The running timer's ⋮ → Pin this timer (its task, the running entry's description and Billable); a start row's ⋮ → Pin (the task's last entry's). The toast says what happened: pinned, already pinned, or full; a company's first pin adds the tip "Pinned timers start in one tap from here and the menu bar."

**Editing.** The panel's ⋮ → Edit pinned timers, shown while the company has pins: drag to reorder, each pin's label (blank for the task's name), description and Billable, and ✕ to remove; Save writes them, Cancel leaves them. A dialog on a wide window, a sheet on a phone.

**The panel.** A Pinned section above "Start a timer" lists every pin of the company: its label or task, the description and client in `ink3`, "Not billable" when so, and ▶ (Switch while a timer runs). No pins, no section.

**Not yet:** the menu bar and tray menus listing the pins (they need the native menus to carry a pin's description and Billable into the quick start the app works out in advance).
