# Editing time entries together

Companion to CLAUDE.md § Tasks layout view. How a task's time entries are chosen and changed together (Tasks Release 2, area 2), and why moving time between tasks, and merging tasks, are safe offline. The rules are `lib/domain/tasks/entry_edits.dart`; the form's selection lives on `TaskEditViewModel`; the bar is `lib/ui/features/tasks/widgets/edit/entry_selection_bar.dart` and its dialogs `entry_bulk_dialogs.dart`; the offline queueing is `TaskMerger` and `TaskRepository.queueMerge` / `saveInOrder`. The design is `~/.claude/plans/tasks-expenses/tasks-r2-design/` (area 2).

## Moving time between tasks, and merging tasks, offline is one outbox batch: the task gaining the time first, the ones losing it waiting on it

**Online** nothing changed: `TaskMerger` reads every task from the server, saves the one gaining the time, reads it back, and only then empties the others, so a task whose time this device hasn't all got is never emptied.

**Offline** there is no server to read, so the merge or the move is worked out from this device's copies (changes waiting to be sent included, since the outbox sends them first) and queued as one batch (`docs/sync.md` § A change queued in a batch waits for the batch's earlier rows):

- **Move time:** `saveInOrder([target, source])`: the target with the entries, then the source without them.
- **Merge tasks:** `queueMerge`: the kept task with all the time, then each other task emptied, then each archived (archived locally at once, as `archive` does). Not deleted, which asks for a password; emptied, or a report would count the time twice.

Each later row waits for the batch's earlier rows and dies if one fails or is discarded, so the time is never taken off a task unless the task gaining it was saved: never lost, never counted twice by this device's own saves. The same checks run as online (`taskMergeProblem`, `moveTimeEntries`: invoiced, running, another client, overlapping time), on the local copies. Two things keep the batch whole after it is queued:

- **A later save of either task rewrites its queued change in place** (`TaskRepository._write`): same outbox row, same place, same batch, the new body. Deduplicated into a new row (the usual `dedupPendingMutations`), it would leave the batch: the losing side would then go without waiting for the gaining side, or the gaining side would go after the losing one. Stopping the timer from the pill or saving the form does this.
- **A batch row that died holds its record's later changes** (`OutboxDao.hasEarlierActiveRowForEntity`), and a later save no longer replaces it (`dedupPendingMutations` keeps a dead batch row): its task's local copy is still without the time, so the next save would take the time off the server's copy too, though it never reached the other task. Retry in the Outbox releases it. Discard takes the saves held behind it too, then re-reads the task, time and all: each was made on top of the batch's change, so sent it would move the time after all, losing it or billing it twice (`SyncRepository._discardRow`, `OutboxDao.heldBehind`); the held row's text says so. Nor does the edit form's clean-up of a prior failed save take it (`findDeadSaveForEntity`, `supersedeDeadSave` and `deleteOlderDeadSaves` skip batch rows). The held save says why in the Outbox (`kHeldBehindFailedBatchError`), counts as waiting on another change, retries only once the user acts, and its form waits into "saving in background" rather than reporting it as failed. Residual: a dead batch change left alone until it is pruned as old (`pruneDeadRows`) no longer holds anything, and the save behind it then goes.

After a Move to task from the form, the form takes the stored copy (`adoptSavedRecord`) while it has no unsaved changes, or its next save would put the moved time back.

What offline can't know is time another device logged on the source meanwhile, which the source's save would then take away, as any edit of a task saved offline would. The toast says it was done on this device and syncs when back online (`kTaskMergeQueued`). Pinned by `test/domain/tasks/task_merge_test.dart` (the offline cases) and `task_repository_test.dart` (`saveInOrder`).

## The time log chooses entries, and the selection bar edits the draft

**Choosing.** The task form's time log table (852 px and wider; the checkbox slot is a full 48 px for touch) has a checkbox column and Select all in its header; the narrow rows choose with a long-press, and while any is chosen a tap adds or takes one away. The choice is indices into the draft's log (entries have no ids), so it ends whenever an entry is added or removed (`updateDraft` clears it when the log's length changes) and after every bulk edit, whose result is sorted. A locked (invoiced) log can't be chosen from.

**The bar** replaces nothing; it sits above the log while entries are chosen: ✕, "3 entries · 4h 30m", Billable ▾ (Billable / Not billable), Description, Shift times, Merge, the ⋮ (Split, Move to task) and Delete last. Below 640 px the middle actions go into the ⋮ too; Billable and Delete stay. Every action but Move to task changes the form's draft, which the user saves with the form, so there is nothing to undo but the form's own Cancel.

**The dialogs** each show the result before Save:

- **Description:** Replace, or Add to the end (on a new line in the stored text, shown with "; " in one-line previews).
- **Shift times:** Earlier or Later by an amount, or To another day at the same wall-clock times. Every chosen entry's times before and after are listed, and Save is disabled, with the reason, while the result would be refused (`timeLogProblem`). A running entry keeps running: only its start moves.
- **Merge:** one entry from the earliest start, as long as their times added up, so gaps are dropped and the billed time stays the same; descriptions joined with "; ", each once; billable if any was, and the dialog says so when they differed. Only two or more stopped entries starting on one day (`mergeEntriesRefusal`): from the earliest start, a merge across days would move time to another day.
- **Split:** "Split at", the middle of the entry to the quarter hour, the two halves shown; a time outside the entry is refused.
- **Where the server rounds task time, a split lands on a step of it** (`roundedSplitAt`): a whole number of rounding intervals after the entry's start. `TaskRepository::save` rounds each entry's end after it checked the log, so a split anywhere else stored the first half reaching into the second, and every later save of the task got a 422. Rounding down stores one step or less as nothing, and rounds again on every save (with 30-minute steps, a piece of 45 minutes becomes 30, then nothing), so there each half is at least two steps once rounded. An entry too short for that says so. The dialog shows the halves it will save; the timeline's line stands where it is dropped and the toast names the time it split at. The rounding is read from this device only (`lookupLocalTaskRounding`), so nothing waits on the network; a client not on the device falls back to the company's.

**Move to task** saves two tasks, so it waits for the form to be saved (disabled on a new task or with unsaved changes) and opens the Move time dialog with the chosen entries ticked. It warns when the target belongs to another client, who will be billed for the time.

## The Day view chooses across tasks

On the Day view (list or timeline) a Shift, ⌘ or Ctrl click chooses an entry instead of opening its task, a long-press chooses one on the list, and while any is chosen a tap on the list chooses too. The choice is held by value, a task id and the entry as it was (`DayEntrySelection`), since entries have no ids: an entry changed or gone since it was chosen simply drops out, and the choice ends on another day or company. An invoiced task, or one the user may not edit, can't be chosen from (`canChooseEntry`).

While anything is chosen, `DaySelectionBar` takes the header's place: ✕, the count and time, Billable ▾, Description, Shift times, Move to task, Merge, the ⋮ (Split) and Delete. Unlike the form's bar it saves. Description and Shift times are the form's dialogs over every task's chosen entries (`EntryGroup`), returning the change to make (`EntryOp`); `TimelineEdits.applyToGroups` checks it on every task first, so one the server would refuse saves nothing, then saves each task once over the log it was worked out from (`replaceTimeLog`). One task's change has Undo; several's have a toast only. Merge needs entries of one task and one day; Split needs one finished entry. Delete asks first while Confirm actions is on. Move to task with entries from one task is the Move time dialog with them ticked (and its warning when the client changes); from several, it asks only for the task and moves each source's entries as Move time does (offline, one batch per source).

**Split on the timeline** is a line across the block, at its middle to the quarter hour: drag it (15 minutes, Alt for 1), then Split, or Cancel / Esc. On a phone it is the selected block's Split; on a wide window it is the selection bar's Split while the day shows as the timeline (the Split dialog on the list). It saves as one change with Undo ("Split Homepage redesign at 12:30").

## A second offline move or merge waits for the first

**While any task it touches still has a row in an earlier offline batch, a move or merge offline is refused ("An earlier move of this time is still waiting to sync"; `TaskMerger._inBatch`).** A second batch's write of that task would replace its row (`dedupPendingMutations`), taking it out of the first batch: the side losing time could then go without the side gaining it. The Day view's Move to task from several tasks is therefore one batch offline (`TaskMerger.moveTimeFromMany`): the target first, then each source, so none is emptied unless the target took its time. Tests: `task_merge_test` (offline group).

