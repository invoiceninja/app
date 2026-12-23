# Automatic timesheets

Companion to CLAUDE.md § Tasks layout view. These are the rules for automatic timesheets: what the desktop app records of the user's day, how long it keeps it, and how the day's drafts are made from it. Slice S1 is the domain layer; S2 the Mac recorder and its indicator; S3 the consent and the privacy controls; S4 the drafts: approving (S4a), the Drafts column (S4b).
- The design is `~/Desktop/automatic-timesheets/` (DESIGN.md, option C; UX-REVIEW.md) and the plan `~/.claude/plans/automatic-timesheets.md`.
- The record and its retention: `lib/domain/tasks/auto_timesheets.dart`. The table: `lib/data/db/tables/activity_records_table.dart` and `ActivityRecordsDao`.
- The suggestion engine: `lib/domain/tasks/timesheet_drafts.dart` (`draftTimesheet`). Rules and learned choices: `lib/domain/tasks/timesheet_learning.dart`.
- The Mac recorder: `macos/Runner/NinjaActivityRecorder.swift` and `NinjaActivityCore.swift`; Dart's side `lib/app/activity_recorder.dart` and `lib/domain/tasks/activity_recording.dart`; the indicator in `NinjaMenuBarTimer.swift` and `lib/ui/features/shell/widgets/recording_sidebar_row.dart`.
- The consent and privacy controls: `lib/app/auto_timesheets_controls.dart` (`Services.autoTimesheets`), `lib/domain/tasks/auto_timesheets_privacy.dart`, the screens in `lib/ui/features/tasks/auto_timesheets/` and `lib/ui/features/settings/widgets/auto_timesheets_section.dart`.
- Tests: `test/app/activity_recorder_test.dart`, `test/domain/tasks/auto_timesheets_privacy_test.dart`, `test/ui/features/tasks/auto_timesheets/auto_timesheets_consent_test.dart`, `test/ui/features/settings/widgets/auto_timesheets_section_test.dart`, `native_tests/apple/Tests/ActivityTests`, `MenuBarTests/MenuBarRecordingTests.swift`, `test/domain/tasks/auto_timesheets_test.dart`, `timesheet_drafts_test.dart`, `timesheet_learning_test.dart`, `test/data/db/dao/activity_records_dao_test.dart`, and `migration_test` (v26 → v27).

## Nothing shows until kAutoTimesheetsShipped

`kAutoTimesheetsShipped` is `false` until the last slice is reviewed. Every screen, setting and recorder hook checks it; the domain code and the table exist meanwhile and record nothing, because nothing writes to them.

## The activity record never leaves the device

One `activity_records` row is one stretch of the day: the app in front (bundle id or process, and its name), the window title when titles are recorded, the calendar meeting it overlapped, the idle and away inside it, the start and end, the recorder (`device`) and the company that claimed it. It sits in the encrypted store (SQLCipher on native; the recorder runs only on desktops). No code sends it anywhere; the assistant opt-in, when built, is a separate path with its own consent.

A meeting is kept as its occurrence key, its title and the attendees' email **domains**, never their addresses: the client match only needs domains, and this matches the assistant's "only @domain is sent" promise.

## A record never crosses local midnight, and its stored day is the only day

`ActivityRecordsDao.insertAll` cuts every record at each local midnight (`splitAtMidnights`), so each row has one `day`, and a day can be reviewed and deleted on its own. That stored `day` is the one source of truth: the DAO filters on it and hands it to `ActivityRecord.day`, which the engine filters on too. It is never recomputed from the start instant, because after a time-zone change a row near midnight would then fall out of both days. Pinned by `activity_records_dao_test` › a row stays on the day it was stored on, and the engine's twin test.

## An unclaimed record is offered in every company; a claimed one only in its own

`company_id` is `''` until an approved draft claims the row (`ActivityRecordsDao.claim`, unclaimed rows only). A company reads unclaimed rows and its own (`recordsOn`), never another's. So Unassigned and Away show in every company until one claims them. A company purge (`wipeForCompany`) takes the rows it claimed and leaves the unclaimed ones, which are the device's.

## The table is a cache, and its retention is its own

`activity_records` and `activity_reviews` are `TableRetention.cache`: nothing in them is unsynced work, so a repair may drop them and a reset does not carry them, which only deletes the record sooner than retention would. A row with ten minutes away or more left in it is never claimed (`_finished`), so it goes by the reviews of every company. Retention, as pure functions over `ActivityDaySummary`:
- An unreviewed day goes `retentionDays` after it (`kActivityRetentionChoices` 7 / 30 / 90, default 30).
- A reviewed day goes `kActivityKeptAfterReview` (7) days after its review, or at its expiry when sooner (`activityDeleteOn`). `ActivityRecordsDao.prune` applies it row group by row group (next section).

## A review is per company, and an unclaimed row is reviewed once every company has reviewed its day

`markReviewed(companyId:, day:, at:)` writes one `activity_reviews` row; it touches no record. `reviewedAt` reads only that company's, over the rows it can draft (unclaimed and its own). For deletion (`prune`):
- A claimed row follows its company's review of the day.
- An unclaimed row follows `unclaimedReviewedAt`: reviewed only once **every** company signed in on the device has reviewed the day, at the latest of those reviews; until then it lasts the full retention, because a company that has not looked may still claim it. With one company this is simply that company's review.
- A review left with no rows goes with them.

A review stands only while less than `kReviewReopensAfter` (15 minutes) was recorded after it, worked or away with work after it but not the night that follows (`reviewStands`; a claimed row is dealt with and leaves nothing to review, so a day two companies share can be reviewed in both. Read by `reviewedAt` and `prune` alike), or an early review of today would delete the evening's record a week later unseen.

## In a narrow window the column is a sheet

Under `kTimeCheckPanelMinPane` (1080 px) there is no room beside the day. `DraftsBar` above it says how many drafts wait and how long they are, and the first thing the column would warn of (time logged twice, a record about to be deleted, a pause that waits for a review, time that may not be here yet), and opens the same `DraftsColumn` in a dialog (`draftsSheetRoute`); so does a draft clicked on the timeline, at that draft. There is no second layout. A sheet opens under the pointer and over everything, so it needs what a column does not: it takes no click for the length of a double click, or the second one on a timeline draft would approve what is under it; it keeps Tab inside (`closedLoop`, which a bare `DialogRoute` does not default to), names its day, hangs from the top so rows do not move when the list grows, binds ⌘Z itself, and keeps the focus on `_sheetNode` while nothing in it has it. While the sheet is open the side column is not drawn, so two lists never share the model's focus and hover, also when the window is widened under it. The screen owns the route: it takes it away when it goes itself, and builds it again when the company's formats arrive.

## A day is reviewed once its last draft is dealt with, or with "Done with this day"

`TimesheetDraftsModel` marks it, in the approvals' turn: when a pass finds no draft left after one was approved or marked Not work, never merely because the day was looked at, or logged by hand; or when the user presses **Done with this day**, whatever drafts are left, which stay until the record goes. On the day itself the review is dated to where the record read by the last pass ended, so what is recorded but not drafted yet counts as after it. An Undo of an approval, of a Not work or of the review takes back **every** company's review of the day: time given back is offered to each of them again.

With several companies an unclaimed row waits for each of them, and most users only look at one. So a review also counts for every other company that the last look found with nothing surely drafted on that day (`markReviewedAlong`), only while the reviewing company's own review stands. A company sure of time not dealt with keeps its own review, also where this company is sure of it too and left it. A look that failed, was never made, or is from before an Undo marks nobody, nor does one speak for a company never opened on this device (`openedHere`): nothing can match there, which is not nothing waiting. The record is only kept longer.

Nothing may be deleted that nobody was shown, so a review never reaches past what was read: where the record goes on 15 minutes or more past the pass's `readTo`, the review is dated to that, and `insertAll` takes back a review once that much was stored from before it since (the clock set back), added up over what the recorder hands over. The companies waited for are `Services.autoTimesheetsCompanies`, those with Tasks on: another could never review, and would hold every record for the full retention.

## Delete everything recorded goes through LocalDataDisposer

`LocalDataDisposer.forgetRecordedActivity(learning:)` deletes every record and review, in every company, and the learned choices in the preference (through its owner, `Services.autoTimesheetsLearning`), because those hold title keys and meeting series taken from the record. The user's own rules stay: they wrote them. `test/lint/local_data_disposal_test.dart` pins `deleteAllActivity()` and a bare `delete(activityRecords).go()` to the disposer and the DAO. A sign-out that wipes local data takes the tables with the rest (`AppDatabase.wipe` walks `allTables`).

**An old copy of the database is said, never deleted along.** A reset keeps the store it replaced (`.broken.<ts>`, `.unrecovered.<ts>`), which may hold a record made before it. It can also hold unsynced work, so only the user deletes it. When `listRetainedStores` finds one, the "Deleted" toast says a copy may still hold some of what was recorded, stays until dismissed, and its View opens Device Settings → Data, where each copy has its Delete (asking first about unsaved edits, since the toast outlives the page) (`AutoTimesheetsControls.oldCopyKept`). It says "may" because the copy is not opened to look. With no copy it is a plain "Deleted", and a delete that failed says so.

**The learned choices of a user who signed out go as well.** A sign-out puts them aside for that user's return (`accountPrefsKept`), and the dialog says everything recorded on this computer, so `DevicePrefsStore.editKept` takes them out of every kept copy. That user's rules and other preferences stay.

**What is deleted leaves memory too.** The drafts keep the past they read (`TimesheetDraftsModel._history`, `OtherCompanyDrafts._history`), and the Day view stays alive behind Settings. Every deletion of records on their own (retention, an app added to Never recorded, Delete everything recorded) moves `ActivityRecordsDao.deletions`, which drops both, the other companies' lines, and any pass or look under way: before it, a deleted title could still match new time. A wipe of the store or of a company does not move it: those take the tasks the titles would match too. Anything new that keeps records in memory listens to it.

**An approval waits for the shown company's tasks to be fetched** (`TimesheetDraftsModel._refresh`, over `TaskRepository.fetchWorkedSince`), eight seconds at most. The drafts read only the cache, so an hour logged on the web in a company just switched to was drafted here and could be logged twice. The fetch starts when a company or an earlier day is shown, a microtask later (a switch tells its listeners before the token changes, and an immediate request brought the old company's tasks under the new one's id; `fetchWorkedSince` also checks before each page), and reaches a week further back than the day. It holds for ten minutes for showing a day and one for an approval; the drafts themselves show at once. `_approve` then reads the tasks again and refuses what they cover. Offline, or too late, approving goes on and one line says time from another device may be missing; an hour logged twice that way is one Time check finds, unless both entries start on the same second. An approval whose company is no longer shown logs nothing and says it was not saved, and so does one that outlasts a sign-out, a wipe or a switch (`identity`): it would write to an emptied store, or with nothing to check against. One whose view was closed goes on, and `DraftApprovalQueue`, one for every view, keeps a view opened again from offering that draft. A task with an unsent local edit keeps its own time log, so an hour added to it on the web is unknown until that edit is sent. Another company's tasks cannot be fetched while this one is active, so time logged there on the web since it was last open is still unknown here.

## Rules and learned choices are a device preference, not the activity table

`DevicePrefKeys.autoTimesheetsLearning` (`TimesheetLearningStore`, JSON by company) holds the user's rules ("Next time…" ticked) and learned choices (what they picked for an app and title key). Not the activity table, because a choice must outlive the 30-day record it came from, and a cache table may be dropped by a repair. Account-scoped, because it names the account's tasks and clients: a sign-out keeps it for the same identity's return, like the meetings record, and another identity signing in wipes it. At most 200 learned choices per company, the least recently used out, and a choice unused for `kLearnedChoiceExpiry` (90 days) no longer counts and goes at the next write.

**S3's consent copy must say "Corrections you make are remembered until you delete them."** Learned choices outlive the 30-day record by design, so the retention line alone would not be true of them.

## The matching order is rules, learned, names, domains, history

`draftTimesheet` tries, for each record (title and meeting title together):
1. **Rules**: the first rule that fits decides alone. A not-work rule keeps the time out of the drafts (`TimesheetDay.notWork`).
2. **Learned** (only choices used within 90 days): the user's past choice for this app and title key (`activityTitleKey`: the document before the app's decoration), and a meeting whose series (`ActivityEvent.seriesKey`) a task's `meta.calendar_event_id` names.
   - The title key is only part of the title: `index.html` stands for every client's. Where the part left out, or the meeting, names another client, that client comes first and the choice is one more place, to check. A name inside the key was there when the user chose, so it changes nothing.
   - A series logged for tasks of two clients or projects is to check, the latest first, until the user picks one for it.
3. **Names and numbers**: `#<number>` (or a number with letters) of an open task, a task's name (4+ characters), a project's name (3+), a client's name (3+), as whole words. A bare all-digit number never matches: it is in too many file names.
4. **Domains**: the meeting's attendee domains and any domain or address in the title, against each client's contact and website domains; public providers and `ownDomains` (the user's own email domain, `buildTimesheetDraftsModel`) never count (the meetings' `isPublicEmailDomain`).
5. **History**: tasks whose entries covered this app and title key in the retained record, today included, 5 minutes or more, top three.

A rule or learned choice naming a task that can no longer take time never makes a sure draft: a task that is deleted, archived or invoiced becomes a new task under its client and project, and the draft is `check`; a task this device does not hold is skipped, and the next rule or tier decides.

A broad candidate that a more specific one agrees with is dropped (a client under its project or task), and the specific one keeps the better tier. A task that is invoiced (or archived, from history) becomes a new task under its client and project.

## A draft is sure only when one destination fits

`sure`: one destination, or the top one comes from a rule or a learned choice. `check`: more than one fits; every candidate is listed with its reason (`DraftReason`: the tier and what matched). `unassigned`: nothing matched. A merged draft is sure only if every matched part is. An existing task's time is appended to it; anything else is a `NewTaskDestination` per client + project, named from the draft's top evidence (the meeting's title, else the title key in its own case).

## Never draft time already logged, a running timer, or idle and away

Every non-booking entry of the user's own tasks covers its time, the running one up to `now`; so does `loggedElsewhere` (another company's logged time). Idle and away inside a record are never counted. Idle or away of `kAwayMinLength` (10 minutes) or more, less covered time, is the Away group, with the meeting it overlapped for Add as…; shorter is dropped. A booking (today's, not started) covers nothing.

## Time on a task that isn't yours

"The user's own tasks" are those assigned to them and those they made that nobody has (`isOwnTimer`). An admin's time is often on others: an unassigned one a colleague made, or a colleague's. The server says who made a task, never who logged an entry of it, so for these the app goes by what was done on this device (`logged_here.dart`):

- **Every save of a task's time here is noted** (`TaskRepository.onTimeLogged`, `recordLoggedHere`, `DevicePrefKeys.autoTimesheetsLoggedHere`): company, task and start, only with the consent, the newest 600 and for as long as a record can live. An entry moved to another start or task stays whose it was, so putting a colleague's right does not make it the user's.
- **A timer started here is theirs** on anyone's task, and so is time entered here on a task nobody has: never drafted, in any company, and dealt with for the review too (`Services.loggedOnOthersSince`).
- **What can't be told is asked.** Time entered here on a colleague's task may be the colleague's own, and an entry from elsewhere on a task nobody has may be the user's, from their phone (counted only for the same client, or a busy team's tasks would hold up every draft). A draft with five minutes or more of either waits under Check, names the task, and has **Already logged** beside its places (`DraftRow.maybeLogged`), which leaves out only the part that may be logged. An Unassigned draft says it as well: picking a place without knowing would log it twice. Picking a place settles it. One that turns up while an approval waits for the server is refused.

Pinned by `logged_here_test` and, through the app itself, `assign_draft_dialog_test`.

## Each minute is drafted once: where records overlap, the stronger match takes it

Records can overlap (a meeting over the app in front). `draftTimesheet` hands out each minute once, in `_strength` order: the user's own word first (a rule, a learned choice, not work); then a meeting that matched anything, because the meeting is what the time was booked for and an app in front during it is usually the screen being shared; then any other match, by tier; then an unmatched meeting; then the rest. Ties go to the earlier start, then the row id. The weaker record keeps what is left. Idle in one record that another record worked is not Away.

## Adjacent spans to one place merge across a five-minute gap

Two spans with the same destination merge when the gap is `kDraftMergeGap` (5 minutes) or less and no logged time lies in it. A run of unmatched time under `kDraftAbsorbMax` between two spans to the same place joins them (a glance at Finder mid-design), so the evidence sums to the draft. A draft under `kDraftMinLength` (5 minutes) is not offered. `draftedElsewhere` (another company's drafts) is taken out of this company's unassigned time only. The same inputs in any order give the same drafts.

## The day's drafts are worked out, never stored

`TimesheetDraftsModel` drafts one day for one company from what is on the device: the record, the user's own tasks, the clients and projects, the rules and choices, and the calendar. It drafts again whenever one of them changes, once for a burst, and at most every 15 seconds for the recorder's own writes; the clients and projects are read when a company is shown and half a minute after one of them changed. Until the first pass `loaded` is false, which is not "no drafts"; `failed` then means Retry. A company or day change drops a pass under way, or one company's drafts would be approved into another.

Where the user sent a draft and how they resized it are held in memory by its start, the one thing that stays while time is still being recorded onto its end. **What the user says about a draft holds for the time they saw:** that time is held as one block (`draftTimesheet(held:)`), and what is recorded after it is a draft of its own (under five minutes, none, as anywhere). Held time stays one draft whatever its parts match later. Without that, approving one `logo.ai` draft moved the `logo.ai` part of another the user had already placed: the history rule reads today's entries, so an approval teaches it even with "Next time" unticked, and Approve-all would have logged that part to the wrong task. Held time is sure only where the rest of it is a glance: half of a split that is mostly something else is to check, whatever its other few minutes match. An Undo puts back what was said along with the time. A row carries its company and day, and one held past a change of either is refused.

**Meetings are read from the calendar each time and never stored**, only while Show meetings to log is on, with attendees' email domains only, and only on a day this device recorded. Declined, all-day, free and cancelled ones and those over 12 hours are left out; one past midnight is cut there. Time the recorder saw the user away or idle in one is Away, offered with the meeting's name, not counted.

- **The Day view's own calendar model is what is read** (`DeviceMeetingsModel.toDraft`), so there is one switch, one list of calendars and one record of what was logged or hidden. A meeting hidden or logged there is no draft; an approval marks it logged there and an Undo takes that back.
- **A meeting the drafts speak for is not also offered under Meetings to log** (`TimesheetDraftsModel.meetingKeys`): not in the card, the lane or the header's count, where half of its time so far that isn't logged is in a draft, in Away, in another company's line, approved or marked Not work. One too short for a draft or Away is offered there, as on a day with nothing recorded or whose drafts failed. Where the drafts aren't shown (recording off, nothing left), only what was approved or marked Not work is kept out.
- **Logged by approving part of it, the rest of a meeting is still drafted** (`handledPartOf`): the other half of a split, or what came after an approval while it was on. One logged from Meetings to log is not drafted.
- **One answered Maybe is never sure**, so Approve all leaves it, and takes no time from an app that matched something.
- **The switch is in the setup's second step and in What it records** (`MeetingsSource`), and is Show meetings to log itself. The first time, it says what is read before macOS asks.

Pinned by `timesheet_drafts_model_test`.

`timesheet_drafts_random_test` drafts 3,000 made-up days: a draft is only ever time recorded, never logged time, never in two drafts.

## Time dealt with once is never drafted again

`HandledTime` (`DevicePrefKeys.autoTimesheetsHandled`) keeps the times approved or marked "Not work", by day, and the task an approval saved them on: no app and no title. Every company's drafts leave them out. The entries alone would not do:

- With task rounding on, the server can store an approved 9:00 to 9:50 as 9:00 to 9:45, and the last five minutes would be drafted again.
- An entry on a colleague's task is not among the user's own tasks.
- Meetings have no record row to claim, so another company would draft them again.

"Not work" is that day's only, and in every company: it is the time that wasn't work. **It marks only the time shown, so nothing unseen is ever hidden**: a meeting still on is left out from then on in memory alone, and other work recorded during it is still drafted. A rule is what makes it last. A record row goes to a company only once nothing of it is left to draft, and is given back when an Undo leaves some; until then every company is offered the rest. The times go when a day's record can no longer exist (`pruneRecordedActivity`), on a sign-out, and with Delete everything recorded. Time logged in other companies is left out too (`loadLoggedElsewhere`).

**Approved time whose entry is gone is drafted again** (`_releaseLost`, `HandledTime.approvedOn`): the server refused the save and the user discarded it, or someone deleted the entry or its task. Only once the task has nothing unsent, and judged by the entries as saved, never by the time drafted: rounding joins pieces into one entry, moves them and cuts them off, so time that was billed can have no entry over it. Read from the time log itself, as an entry rounded up past now on a task due today passes for a booking. It is asked about, never sure (`ApprovedMark.lost`): the entry may have been moved, to another time, day or task, with minutes billed that it is not over. Of an approval that saved several entries only the time of those gone comes back, and of a task that is only not on this device none.

## Approving writes only what the user saw

`TimesheetDraftsModel.approve` takes the rows as they were on screen, and that time, place and name is what is saved, whatever has been recorded since. The user's tasks are read again first: time logged meanwhile, by a sync, a timer or another approval, is refused and stays a draft. `TimesheetApprovals` then makes one save per place, through `replaceTimeLog` or `create`, so through the outbox and offline too; an invoiced or missing task is refused, and one place failing never loses what the others did.

- **What reaches the server is the times and a new task's name.** No app name, window title or evidence. The suggested name can come from a window title or a meeting (only one that matched, never a glance absorbed into the draft), so **the row and the Approve tooltip must always show it**. A blank name is refused.
- **Approve, Undo and Not work run one after another** (`_inTurn`): each reads a log or the time dealt with and writes it back whole, so two at once would lose one. Their rows leave the screen at the press.
- **Undo is one step and takes off only what it added**: the same start, and an end no further off than the task's rounding. An entry described, stretched or made non-billable since stays, as does other time on the task. A task made for it is archived once empty, if it is still as made. What could not be taken back is said.
- **Only a place the user picked is learned**, for the document or meeting series most of the draft was about, and not one given to several drafts at once (`assignAll`): their "Next time" box is out of sight.
- **A meeting that is all of a new task, and no other task's, carries `meta.calendar_event_id`**, and is marked logged on the device, as the Log meeting form does.

- **Time that turns out to be logged twice is said** (`loggedTwice`): an approval that went on without the latest tasks (offline, or after eight seconds) is compared with what arrives later, and the column names the times until it is put right or dismissed. In memory only. Time check finds other overlaps, but not two entries that start on the same second, as one meeting logged on two devices does.

Pinned by `timesheet_approvals_test`.

**With task rounding on, drafts are fitted to it before they are saved** (`fitDrafts`, the client's own rounding over the company's). The server rounds each entry alone, after it checked the log, so pieces saved as they were would be rounded up one by one, be stored as nothing, or overlap and have every later save of the task refused (422).

- Pieces less than a step apart become one entry, as long as they add up to; one that would reach the next entry on the task starts less than a step earlier, or is cut to the steps that fit.
- **No entry comes to cover time still to be reviewed** (`busy`): it would read as logged and its draft would vanish. What is to be reviewed is taken as the button is pressed, as the user can leave the day while the approval waits.
- **What the server then rounds an entry up over stays to be reviewed**: `HandledTime` keeps the approved end beside the stored one (`RoundedMark`), and `loggedSpansOf` and the history read the entry as long as was approved, or the time after it would be sure for the wrong client. The mark is its task's alone and goes once the entry is gone or the user gives it another end (`settled`), as the user's own times are as long as they say. The next draft for the same task starts after the stored end, as its entries can't overlap.
- **A draft over time the task already holds is refused, never moved** (rounding on or off): a booking, a running timer, a colleague's entry. An entry rounded down to nothing that has no description is taken off instead, as it would split the draft.
- Rounding down stores one step or less as nothing and rounds again on every save, so a draft none of which lasts is refused and says why. One refused never holds back the others for its task.
- The toast and the receipt say the time as saved, and five minutes or more left out by the rounding is said. A draft with no room for one step says that, not that it is logged.
- How each client's time is rounded is asked before the checks, not between them and the save: it can take seconds.

Pinned by `draft_rounding_test`, 6,000 random logs included.

**Names are looked up by word, never tried one by one** (`_WordIndex`, by the rarest word of each name; history by day). A pass runs again on every change to the day while it is on screen, and trying every title against every client, project and task took over two seconds on a large account (5,000 clients, 2,000 projects, 1,500 tasks); it takes about 30 ms. The clients' and projects' indexes stay with the list they were made from, so a caller replaces that list and never changes it. Benchmark: `tasks.timesheet_drafts`.

## The Drafts column logs nothing but by Approve

`DraftsColumn` sits beside the Day view where the pane has room for Time check's panel (1080 px), above that panel, once the user has consented; `timesheet_drafts_builder.dart` feeds it from the device alone, and nothing is read for a user who has not consented. The day's drafts come by client, then **Check** (more than one place fits), **Unassigned**, and **Away**, closed and not counted.

- **Approve-all takes only the sure ones** and the ones the user placed, and its tooltip lists where each goes first. Assign, a picked candidate and Split change the draft and log nothing.
- **Add as… logs time away at once** (`awayRow`): being away is never work by itself, so it is no draft, and naming its place is the user's whole word. The dialog says the time and its button says Add. It starts from the meeting the time overlapped, under its name and where the engine would send it, and goes through the same approval as a draft: refused if logged meanwhile, dealt with in every company, one Undo. It teaches nothing, by the history rule neither: that counts only the work in a record, or lunch logged to a task would take the document left open around it there too (`_historyIndex`). It is the meeting itself only when it is all of it (`AwaySpan.wholeEvent`): of one partly worked, the worked part says what the meeting was. What a draft was stretched over is that draft's, and not offered. A record row with ten minutes away left is not claimed (`_finished`), so every company is offered them.
- **Every approval and every Not work has one Undo**, in its toast (⌘Z). The receipt above the list says what was added and where.
- **One draft is open at a time.** It shows every place with the reason it was suggested, what the draft is made of (the parts sum to it), and Split, Not work and Approve.
- **"Next time, put … on …" shows only for a place the user picked**, on by default. Unticked, the approval teaches nothing (`TimesheetDraftsModel.setRemember`).
- **A split is refused unless both halves are drafts**: a piece under five minutes is no draft (`kDraftMinLength`) and would be gone from sight. Both halves are held from then on, so they keep every minute, the place, the choice and a resize.
- **A task that is not the user's own recent one is read by id to be named** (`_taskOf`): Assign offers a colleague's task, and a rule can name one from long ago.
- **Without `create_task` a draft for a new task is never approved** (`DraftRow.ready`): it says Assign…, and its new-task places are not offered. The server would refuse the task after the time had been marked as dealt with.
- **Keys**: ↑ and ↓ go from draft to draft in the order listed, Enter opens a draft and approves an open one, Shift+Enter approves the sure ones, Space ticks, Esc lets go of the ticks or closes the open one, and for the draft with the focus 1 to 3 pick a place (on a closed one only where it shows its places) and N is Not work. A click on a row takes the focus, and a draft that is dealt with hands it to the next one, or the keys would stop there. The keys are listed at the column's foot on a desktop. They stand aside for the G leader (`_Keys`, `GuardedShortcutAction`), and a held key counts once: a held Enter would open a draft and log it.
- **Several at once** (`tick`, `tickedRows`): Space, ⌘ (Ctrl off Apple) and a click, or the box a row shows under the pointer. While any is ticked none is open, a click on a row ticks, the rows' own buttons, Add as…, Approve-all and Shift+Enter are out of use, N is for all of them, and a bar offers Merge, Assign… and Not work. The buttons keep their place, so nothing moves from under the next click; where an open draft closed, a second click within a double-click's time is let go. Assigning several to one new task makes one task.
- **Merge is for drafts one after the other in time, with nothing drafted, logged or left out by a rule between them and no end moved there** (`mayMerge`): an entry deleted later would leave a draft inside the merged one, whose end could then not go past it, and one draft has two ends, so a cut or a stretch in its middle would be lost. It goes where the user put the longest of those they placed, for this once unless all were put there, stays sure where all were sure of one place, and is otherwise matched as a whole. Splitting it takes it apart again.
- **A draft just split or merged takes nothing more until the next pass** (`_changing`): the old rows are still on the screen, and what was said about one then put its time in two drafts, or in none. A pass that fails is tried three times more, a second apart; after that the column offers Try again above the drafts it has (`_fail`), since nothing else would bring them back.
- **The second click of a double-click is ignored** (`_settling`, `_opening`): a row that left moves the next one under the pointer, and a row just opened would close.
- **A client or task this device did not load is read by id for its name**, so a draft for an archived client never reads "No client".

The header adds what is left, "4h 35m in drafts", after the day's totals.

Pinned by `drafts_column_test`, `assign_draft_dialog_test`.

## The evening reminder shows only when time is left to review

"Remind me to review" (Device Settings → Time Tracking, after consent) is off until turned on; 5:30 PM is where it starts (`DevicePrefKeys.autoTimesheetsReminder`, minutes of the day, forgotten with the consent).

- **It has a gate of its own.** `TimesheetsReminderHost` is mounted where automatic timesheets are, not behind `kRemindersShipped`, which waits on an Android check; it switches none of the other reminders on (a budget alert's notification is behind `kRemindersShipped` too, as this reminder makes `LocalNotifications` ready).
- **The clock on the wall is read once a minute** (`TimesheetsReminder`), so a new time zone moves it. Nothing is handed to the system ahead: only at the time is it known whether anything is left, and nothing is recorded while the app is closed. One long timer would stand still while the Mac sleeps and ring hours late. Asleep at the time, it shows on waking, the same day only; once a day (`autoTimesheetsReminded`), and never for a time already past when the app starts. A session refresh is no change: only signing in or out, consent or another time starts it over.
- **What is left** (`timesheetsLeftToReview`) is the time worked, unclaimed, not handled and not logged in any company by hand or by draft; none once every company opened here has reviewed the day. Under a quarter hour it says nothing. The open company's tasks are fetched first (8 s at most); time logged elsewhere in another company, and pieces too short to draft on their own, can still make it a little more than the drafts say.
- **It names nothing:** no app, title, client or length. A notification shows on a locked screen.
- **Permission is asked when it is turned on,** after a dialog saying what will show (`askForNotifications`, shared with the other reminders), never by consenting to recording.
- **A click opens the Day view on the day it was about** with the keys on the first draft, in the column or the sheet (`DraftsReviewRequest`, taken once and within a minute, so none moves a Day view opened by hand later). Only by a Day view in front: one behind a dialog, or in a tab at the back, would give the keys to a draft nobody sees. It is asked again when what lay over the Day view closes, which the Day view itself is not told of. Under a lock the click waits (`ArrivalGate`). From a company without Tasks it switches to the one the day waits in, which the payload carries, and says so. A sign-out takes the notification out of the list.

## Recording pauses when seven work days wait for review

Recording a user nobody reviews is the weakest place to be, so `TimesheetsBacklog` pauses it at `kUnreviewedDaysToPause` (7) work days: past days with `kWorkDayMinActive` (30 minutes) left that nobody claimed, logged or marked Not work, and that no company has reviewed. The recording is the device's, so one company's review is enough here, though the record waits for every company's.

- **"Paused · Review to resume"**, in the sidebar, the menu bar, Settings and the column. Resume reads Review there and opens the oldest of the days (`ActivityRecorder.review`); it lifts once fewer than seven are left. Only with none left does Resume resume: not while nothing can show the day (the shell is not up behind the lock) or a look failed.
- **The pause is stored, with its days** (`autoTimesheetsPausedUntil`, `review:<chosen end>:<days>`), and ends when one of them is dealt with (`pausedUntilAfter`). A pause the user chose goes on underneath and has its own end. A day that was only deleted lifts nothing: counted afresh, the pause would end by itself a month later and record on, a day at a time, for nobody.
- **The server is asked before it pauses**, for the open company's tasks, as a day logged on the phone is no day to review.
- **Kept a week, it never comes:** no more than six past days are there, and one due for deletion does not count while it waits for `prune`. That is the user's choice of a short record.
- It is worked out at the start, a second after a review or an approval, hourly, and within five minutes of midnight. A session refresh is no reason to. The tasks take longest to read and only make it less, so they are read only where the record alone would pause it or names a day.

**An unreviewed day is named for three days before it is deleted** (`kActivityReminderLead`): a line in the column with the date, which opens that day, and the evening reminder says so where today itself has nothing left.

Pinned by `timesheets_backlog_test`, `activity_recorder_test`, `drafts_column_test`, `MenuBarRecordingTests`.

## Another company's drafts are a line, never rows

"1h 20m drafted for Northwind Studio · Switch", one line for each of the user's other companies with Tasks on, at most three, the most time first (`OtherCompanyDrafts`, `TimesheetDraftsModel.draftedElsewhere`).

- **Only what that company would be sure of**, and a new task only where the user may make one. A guess there is no reason to take the time from here.
- **That time is not Unassigned here** (`draftTimesheet(draftedElsewhere:)`), so it is not said twice. A draft that matches something here stays, and so does one the user placed, resized or split (`_heldWithEnds`).
- **Time two companies are both sure of waits under Check in each**, naming both (`DraftRow.alsoFor`): it is not `settled`, so Approve-all skips it, with an end moved or not. Any of them counts, with a line or not, from five minutes in common on. A place the user picks settles it. Approve-all asks the other companies itself (`approve(unseen:)`, `_sureNow`) for the day it was pressed on, whatever is shown by then, and leaves out what they are sure of; where that fails or takes longer than `refreshWait` it goes on.
- **It is a draft here and is not in the line**, while it is being approved or brought back by an Undo too, and neither is what was logged or dealt with since the look: the line is worked out against the day as shown.
- **Only the companies with a line take time from Unassigned** (`kOtherCompanyLines`). A fourth company's time stays here, or it would show nowhere.
- **The day's own drafts never wait for it or fail with it.** It is as much work again for every company, so it runs after a pass and at most every `othersEvery` (a minute). The past is read once for each day looked at, names again after ten minutes, and a look at a day no longer shown is given up between companies.
- **Switch keeps the day** (`_keepDay`): a switch of company otherwise starts the Day view at today. It goes through `switchCompanyGuarded`.

Pinned by `other_company_drafts_test`, `drafts_column_test`. The kept day is not: the screen shows no drafts while the flag is off.

## Drafts show in their gaps on the timeline

While the column shows, the Day view's timeline draws each draft and each time away where it was (`laneDraftsOf`, `LaneDraftView`), under the logged blocks. The outline is faint and the text is not: it keeps the contrast of any secondary text. Pointing at a row in the column lights its draft, and pointing at Approve-all lights what it would log (`TimesheetDraftsModel.lit`).

- **One draft is open, in both places** (`TimesheetDraftsModel.opened`). A click on the timeline opens it in the column, scrolls to it there and gives it the focus, so Enter, N and 1 to 3 work at once (`takeReveal`); one opened in the column scrolls the timeline to it.
- **Only the open one has grips.** They move an end by quarter hours (Alt: by the minute), as an entry's do, and stop at what is logged, marked Not work or drafted beside it, at the day's ends and at now (`roomOf`), and before nothing recorded is left in it. `resize` holds the same limits, so no other caller can pass them. An end moved into a break leaves the break one, since another draft can come back there; a stretch counts whole, whatever was recorded in it. Only the end that was moved is kept (`DraftEnds`); the other stays the draft's own, to the second. Shift+↑ and Shift+↓ move the end from the column, and a screen reader has the two as actions.
- **A moved end never covers time another draft or entry has.** What is recorded up to an end moved outwards is held with the draft (`_heldWithEnds`), or it would be drafted a second time, and logged time is always taken out of what is shown (`_resized`). Without either, the draft stayed on the screen and every approval of it was refused. An end also stops at another draft as it shows, which can be inside this one's own time once an end was moved in (`roomOf`). Split inside a stretch, one half has only what was recorded there and is held for it; the half with the draft's first own minute keeps its key.
- **A moved end does not make a sure draft one to check** (`DraftRow.kept`): it stays sure of its place whatever else it takes in. The halves of a split are each as sure as their own time makes them.
- **Only a tap is a draft's own**: a drag that starts on one draws an entry, and its look lies under the logged blocks, so an entry logged inside an open draft stays in reach. Only the grips lie over them.
- **Pointing at a row asks the drafts alone** (`LaneDraft.isLit`), never the whole timeline.
- **Time away is only drawn**: a click there logs an entry, as on empty space.
- One under about 25 minutes is an outline without text: the column names it.

Pinned by `drafts_column_test` (`on the timeline`) and `timesheet_drafts_model_test`.

## The Mac recorder reads only the app in front, its window title with Screen Recording, and idle

Slice S2. `macos/Runner/NinjaActivityRecorder.swift` runs only while Dart has started it (`ActivityRecorder`, `lib/app/activity_recorder.dart`), over the `invoice_ninja/activity` channel the idle prompt already uses (`recorderStart` / `recorderStop` / `recorderStatus` / `requestScreenRecording`, and `recorderSpans` back). It records only when the build ships it (`kAutoTimesheetsShipped`), on a Mac, signed in, with tracking on (`DevicePrefKeys.autoTimesheetsRecording`, account-scoped, off by default and not kept across a sign-out: the consent was that person's).
- **The app in front** comes from NSWorkspace's activation notifications, not polling.
- **The window title** comes only from `CGWindowListCopyWindowInfo`'s `kCGWindowName`, which macOS fills only with Screen Recording granted. Never ScreenCaptureKit, never an image (the titles spike: that is what raises the monthly re-ask). Titles are read again every 15 seconds while the user works, since a document change in the same app sends no notification. Whether titles can be read is what the list shows (another app's window came back named), else `CGPreflightScreenCaptureAccess`.
- **A browser's title is never kept**: `NinjaActivityCore.browserBundleIds` (an id and every id under it, so Chrome's and Safari's web apps too). With a browser in front no window is looked at. With another app in front, macOS hands over the list of every window on screen, a browser's behind it included, and only the front app's title is taken from it, so say "never kept" or "never recorded", not "never read"; the span builder drops a browser title whatever it is given; Dart drops it again (`kBrowserBundleIds`, kept equal to the Swift list by `activity_recorder_test`). The list is only the floor: an app macOS offers for opening an https link (`urlsForApplications(toOpen:)`, read again when an app not seen before comes forward) is a browser too, so a new one needs no release. The cost is that a few others that register for web links (iTerm2, for one) give no title either.
- **Idle** is `CGEventSource`'s seconds since the last input, read every 15 seconds (the same reading as the idle prompt, `NinjaActivityRecorder.secondsSinceInput`). Five minutes without input opens an idle gap back at the last input.
- **Away**: sleep, the display sleeping, a locked screen (`com.apple.screenIsLocked`, observed only) and another user's session (fast user switching) are an away gap until every one of them has ended. Idle that runs into away is away from where the idle began. A switch still settling (2 seconds) when the user goes away is dropped, nothing comes forward while away, and the lock screen and screen saver (`NinjaActivityCore.awayApps`) are never a span: a lock is never stored as work. The two lock notifications are observed with `suspensionBehavior: .deliverImmediately`: by default macOS holds them back from an app that is not in front, which is whenever the user works in another, and an unlock held back would record nothing until the next one. Should one still be missed, input at two looks in a row with an app in front that is not the lock screen ends the away (`seenWhileAway`).
- **App Nap**: while recording it holds a `userInitiatedAllowingIdleSystemSleep` activity, so a hidden window's ticker keeps time; the Mac can still sleep. A pause or stop ends it.
- **It never asks for a permission on its own.** `requestScreenRecording` runs only from a button the user pressed: the consent's second step and the Window titles row (`AutoTimesheetsControls.askForTitles`), which opens System Settings → Screen & System Audio Recording once macOS has asked.

The pure part (`NinjaActivityCore.swift`, Foundation only, tested in `native_tests/apple/Tests/ActivityTests`): a switch counts once the new app or title has stayed 2 seconds (⌘Tab passing through is folded into the span it interrupted); the span so far is handed over every 10 minutes while the user works, and at the start of an away, so a crash or a Mac that never wakes loses little; nothing is handed over while idle or away.

Dart stores each span as an `ActivityRecord` (`recordFromSpan`): company `''`, device `mac`, gaps clipped to the span. A span with no active time and no idle or away of `kAwayMinLength` is not written. **A pause stops the runner's recorder** (`RecordingPause`: 15 minutes, 1 hour, until the next local midnight; `DevicePrefKeys.autoTimesheetsPausedUntil`), so nothing is recorded while paused, and a span handed over after a stop is dropped (writes go through the same queue as the stops, and a run that has ended stores nothing). **Quit stops recording**: the open span is kept on `NSApplication.willTerminateNotification`, with the user it was recorded for, and stored at the next start only for that user. It waits in the Keychain (`NinjaPendingKeychain`, this Mac only), never the app's defaults: the user is told everything is stored encrypted, and those are a plain file. Any stop, a sign-out, a wipe and a launch with recording off forget it (`recorderDiscard`). A failed write logs the error's type only, since a database error can carry the title. **A sign-out stores nothing more**, even what arrives late, and `onBeforeDataWipe` stops it before the table goes.

## The Windows and Linux recorders share one core

`native/activity_core.h` (C++17, the standard library only) is `NinjaActivityCore.swift` again for the C++ runners: what is kept of a title, an excluded app as only the marker, and the span builder with its 2-second settle, 5-minute idle, 10-minute hand-over and away reasons. `native_tests/cpp/activity_core_test.cc` repeats the Swift tests case by case, so a rule changed on one side is changed on both. It has three things the Swift does not need:
- **A title is made valid UTF-8 first** (`CleanUtf8`): another program wrote it, and one bad byte makes Dart refuse the whole message.
- **`CatchUp`** comes before every other call: more than two minutes with no news means nothing ran, so the time between is away. A PC does not always say it slept, and the first news afterwards may be the sleep told of late, a lock or a switch of program; checked only at a tick, any of those made the whole night work.
- **`pending::Encode` / `Decode`** hold what a quit kept, as bytes the runner encrypts. Bytes that are not whole, or another user's, give nothing.

## The Windows recorder reads the program in front and its title, and asks nobody

Slice S5. `windows/runner/activity_recorder.cpp` owns the whole `invoice_ninja/activity` channel, idle included. It is behind its own switch, `kAutoTimesheetsOnWindows`, so the Mac ships without waiting for it; turn it on only after it has been tried on a real PC.
- **Windows asks no permission** for the program in front or its window's title, so the consent screen and the switch for window titles are the only gate: titles are off until this user turns them on (`titlesNeedPermission`).
- **The program in front** comes from `SetWinEventHook(EVENT_SYSTEM_FOREGROUND)`, out of context, so no code of ours runs in another program. Its id is its file's name in small letters (`winword.exe`), its name the file's own description. A Store app draws inside a frame that belongs to Windows (`ApplicationFrameHost`); the app is the child window of another process, which can come a moment later, so it looks again after a second. A program Windows won't name ends the span before it and is never stored.
- **A title is read with `GetWindowTextW`**, which for another program's window comes from Windows, so a program that hangs can't hold ours up. A dialog gives the title of the window it belongs to, only within the same program: a window can belong to a browser's.
- **A browser's title is never read**: `kBrowserPrograms` goes to the runner with each start, so there is one list, and without it no title is read at all. Whatever Windows offers for opening https links is a browser too, listed or not (`WebPrograms`: a desktop program by its file's name, a Store app by its application ID). Any doubt is a yes: a Windows that doesn't answer (asked again at the next tick), a name that says neither, or a program it hasn't answered about since it came forward, whatever an older list says. Dart drops a browser's title again.
- **A program is looked up on a thread of its own** (its name, and the browsers): a program on a network drive that is gone would hold the app up. Until the answer is in it goes by its file's name, with no title.
- **The stack is written over after each look** (`ScrubStack`): a freeze report holds every thread's stack, and an old title could sit in a slot a later call never wrote. It covers only what was called, so whatever handles a title is `ACTIVITY_NOINLINE`.
- **Away** is a locked screen and another user's session (`WTSRegisterSessionNotification`), sleep (`WM_POWERBROADCAST`, asked for with `RegisterSuspendResumeNotification`, or a PC with Modern Standby does not tell) and this session's display going off (`GUID_SESSION_DISPLAY_STATUS`).
- **What a quit was in the middle of** waits in `%LOCALAPPDATA%\InvoiceNinja\activity.dat`, encrypted for that Windows user (DPAPI) and given only to the Invoice Ninja user it was recorded for. Any stop, a sign-out, a wipe and a launch with recording off delete it.
- **Nothing is there while it is off**: its hidden window, timers and hook exist only between a start and a stop.
- **The words** that name the Mac, its menu bar or System Settings each have a PC's (`kPcRecordingKeys`, read through `recordingKey`); `recording_platform_test` fails on one that has none. Meetings are not mentioned, since a PC has no calendar to read.
- **The indicator** is the taskbar icon, with the same dot and bars (`TrayMark`), and its menu opens with the same section. Windows may tuck the icon under the ^ arrow and an app can't prevent it, so the sidebar's row is the one that always shows. While it records or is paused, closing the window only hides it, or a recording would end unseen; the first time, a notice says so (`trayRecordingHintShown`, apart from the timer's).

## The Linux recorder runs on X11 only, outside a sandbox

Slice S6. `linux/runner/activity_recorder.cc`, with Flutter's part in `activity_channel.cc`, behind its own switch, `kAutoTimesheetsOnLinux`.
- **Only where the app can see which window is in front** (`linuxShowsWindows`, and the runner's `Supported()` checks the same): an X11 session. On Wayland no program sees another's window, and through XWayland only some of them, which would record the wrong program. Not in a Snap or a Flatpak: there the installed browsers can't be told, so an unlisted one's page title could be kept. Anywhere else nothing of the feature shows; the timer's own prompts stay as they are.
- **The program is its windows' class** (`WM_CLASS`, in small letters): a process id would not do, since a sandboxed program gives the one it has inside. Its name, and whether it opens web links, come from the desktop file that matches (`ProgramKeys`), read again after one is installed or removed.
- **A browser** is one on the list (`kBrowserClasses`), one whose desktop file handles https, or a window that says so itself (`WM_WINDOW_ROLE` `browser` or `pop-up`; a site installed from Chromium, `crx_…`). A dialog is asked through the windows it belongs to, and one such window is enough for all of its program's: developer tools don't say so themselves, so a program's open windows are all asked when its first title would be read. **Any doubt is a yes** (`MayShowWebPages`): a program no desktop file matches may be a browser run from its download, so it has a name and no title. With no https handler found at all, no title is read.
- **What changes it**: `_NET_ACTIVE_WINDOW` on the root window, and the 15-second look for a title that changed. Idle is the X server's own `IDLETIME` counter, so it works on every desktop, not only GNOME.
- **Nothing in front** (the desktop, or the last program closed) ends the span as an excluded program does.
- **It asks first whether the user is away** (logind's session, the screen saver's `GetActive`) and reads nothing until it knows, or for one tick at most: a pause can run out under a locked screen. An app started from GNOME's dock isn't told its session, so logind is asked for `auto`.
- **Away** is told over D-Bus: logind's `PrepareForSleep`, and its session's `LockedHint` and `Active`; and `ActiveChanged` of the desktop's screen saver. Where a bus says nothing, a sleep is caught by `CatchUp` and a lock shows as idle.
- **A quit stores the open span itself**: Linux has no encryption tied to the user to keep it with, so Dart stops the recorder before the app goes (`ActivityRecorder.stopForQuit`). A kill loses at most ten minutes.
- **It needs no new library**: `x11` and `xext` are GTK's own. `tools/native_tests_linux_desktop.sh` runs it against a real X server with made-up programs (`docs/native-tests.md`); it has not run on anybody's desktop yet.

## Nothing recorded reaches a log or a crash report

The diagnostics log is kept and shared with support, and Sentry gets an uncaught error's text and the log's last lines. So the feature logs a plain line and an error's type (`${e.runtimeType}`), never the error: SQLite's quotes the row it was writing, a window title included. Where one can leave the feature it is told without its values (`dbErrorText`): the record's own writes (`ActivityRecordsDao._quietly`), a preference that failed to save, whichever it is (`DevicePrefsStore`; what is kept for a returning user holds several at once), and the salvage of a damaged store. The Mac's recorder logs nothing.

Pinned by `timesheets_not_logged_test`, which reads every file of the feature and makes storing, deleting and saving a choice fail.

## The recording indicator can't be hidden while recording

Design 2a/2b. Guideline 2.5.14 wants a visible indicator and a pause.
- **The menu bar item** (`NinjaMenuBarTimer`): a red dot cut into the ninja's corner while recording, two bars while paused (`marked`). Its menu opens with Automatic timesheets: the status line ("Recording on this Mac · since 8:02 AM", "Recording (apps only)" without titles, "Paused until 3:40 PM"), then Pause for 15 minutes / 1 hour / until tomorrow, or Resume. Quit reads "Quit Invoice Ninja (stops recording)". `menuBarRecording` words every line in Dart.
- **It can't be hidden**: while recording, the item shows whatever Show Timer in Menu Bar says and with no company (`MenuBarTimer` sends a recording-only state: the section, Open, Quit), its `behavior` drops `.removalAllowed` so ⌘-drag can't take it off, and the setting's line says "Shown while Automatic timesheets is recording". Closing the window then hides it, as with a timer.
- **Review today** follows the pause choices, with the time worked that is neither logged nor dealt with (`TimesheetsBacklog.today`, read every five minutes), so it can be a few minutes off the drafts' own total. Without the time under App Lock; not at all under fifteen minutes, or while recording is paused for an older day's review. It opens the Day view on the drafts, as the reminder does.
- **In the app**: `RecordingSidebarRow` heads the sidebar's pinned rows: the dot, Recording (and "titles off"), Pause with the same three choices; Paused, until when, and Resume. Nothing while off. On the collapsed rail, the dot alone, with the same menu.
- **Not detected**: macOS hiding the item itself (behind the notch, or macOS 26's menu bar settings). The design's "if the system hides it, recording pauses" needs a reliable signal; the window's occlusion state also reads hidden for a full-screen app, which would pause a day's work. To check on a real Mac.

## Recording starts only after consent

Slice S3, design 1a–1d, 4a, 4b (UX review must-fix 6).
- **The consent record is the gate.** `DevicePrefKeys.autoTimesheetsConsent` (`AutoTimesheetsConsent`: the screen's version and when) is written only by the consent screen's Turn on (`AutoTimesheetsControls.consentAndTurnOn`), before tracking. `ActivityRecorder` records only with a current one, whatever tracking says; the settings switch turns tracking on only over one. A consent to an older `kAutoTimesheetsConsentVersion` is none: when what is recorded grows, bump it, and the user is asked again. Account-scoped and not kept for a returning user, like tracking. Pinned by `activity_recorder_test` › no consent record, no recording.
- **Consent has no default button.** Focus starts on Cancel, so Enter cancels; Turn on is the tonal button with no ↵ hint (never `PrimaryDialogAction`). Everywhere else Enter-to-save stays: the second step's Done is a `PrimaryDialogAction`. Pinned by `auto_timesheets_consent_test`.
- **The consent copy is exactly true.** It names the retention in force (`:days`), says "Corrections you make are remembered until you delete them" (learned choices outlive the record), promises no private-window behaviour (browser titles are never recorded at all) and, while Websites has no source on the Mac, no Websites row (decision 1: no "coming soon").
- **Screen Recording is optional.** The second step shows Apps in front and Time away as on, and Window titles as an Open System Settings… button, or a switch where macOS already allows them; recording runs either way, and without it the indicator reads "titles off". **Titles are off until this user says so** (`DevicePrefKeys.autoTimesheetsTitles`, set by that button or either switch): macOS's grant belongs to the app, so an earlier user's would otherwise read this one's titles. Both screens look again when the app comes back from System Settings. That look (`status()`) asks the window list whether any window has a name, titles on or not, since the preflight alone can be stale; it keeps none of them.
- **The Day view's card** (`AutoTimesheetsDiscoveryCard`) sits in the side column, above Time check, where the pane is wide enough, until the user turns it on, says Not now (two weeks) or closes it (for good): `DevicePrefKeys.autoTimesheetsDiscoveryHidden`. Device Settings → Time Tracking opens with the feature (`AutoTimesheetsSection`). The card is offered only before the consent: turned off since, they know where it is. While the card is offered, "See meetings to log" waits: both ask for the calendar, and two offers at once is clutter. In a column under 720 px the card has it to itself, Time check's banner above, or its buttons would be out of sight; beside drafts it does not show.
- **Nothing of an excluded app is kept.** `DevicePrefKeys.autoTimesheetsExcludedApps` (blank is the password managers, `kDefaultExcludedApps`) goes to the runner with each start; while recording a change is a second start that only changes settings. The runner notes an excluded app only as `kExcludedAppMarker`, with no name and no title read (`NinjaActivityCore.shown`), and Dart drops it, and any span of an excluded id, before storing. Excluding an app also forgets what was recorded of it and the choices learned from it (`LocalDataDisposer.forgetRecordedApp`). Add app offers the apps recorded so far and those open now (`runningApps`), so an app can be excluded before anything of it is kept.
- **Retention is applied, not only stated.** `Services.pruneRecordedActivity` runs `ActivityRecordsDao.prune` with the chosen `DevicePrefKeys.autoTimesheetsRetentionDays` at attach, at each start, every six hours and when the choice changes, recording or not. Never while the preferences could not be read (`DevicePrefsStore.loadSucceeded`): a 90-day choice would read as 30. Pinned by `auto_timesheets_prune_test`.
- **Delete everything recorded** asks through `showConfirmActionDialog` (Cancel focused), drops the open span (`ActivityRecorder.forgetOpenSpan`, it holds what is being deleted), then calls `LocalDataDisposer.forgetRecordedActivity`: the record and learned choices go, the rules stay. Pinned by `auto_timesheets_section_test`.
- **Before `kAutoTimesheetsShipped` turns on:** with several companies, "a week after you review the day" means every company's review of it (`unclaimedReviewedAt`): S4's review must say so.
- **Not in S3:** a switch each for Apps in front and Time away (4a), since turning either off leaves little to draft from; Only during work hours and Remind me to review (4a) wait for S4's reminder; What's been recorded and Rules it has learned (4b) for S4's review screens; the assistant card (4b, 4c) for the assistant opt-in; "What this Mac can record" (4a) until a second platform records.

## The Mac needs no new entitlement, and the privacy manifest no new reason

Screen Recording is a TCC permission, not an entitlement. `NSWorkspace`, `CGWindowListCopyWindowInfo`, `CGPreflightScreenCaptureAccess` / `CGRequestScreenCaptureAccess`, `CGEventSource.secondsSinceLastEventType` and the distributed lock notifications are not required-reason APIs; neither is the Keychain, where a quit's span waits. Nothing is collected (nothing leaves the device), so the privacy label does not change.

## App Review note (Mac App Store)

Paste into the review notes when the feature ships:

> Automatic timesheets (Settings → Device Settings → Time Tracking) is off by default. When the user turns it on, after a screen that explains exactly what is recorded, the app notes which app is in front and, only if the user also turns on window titles (a separate choice, off until made) and grants Screen Recording, the title of its front window, plus when the Mac is idle or locked, so it can suggest time entries at the end of the day. Window titles are read with CGWindowListCopyWindowInfo only; the app never captures the screen, never uses ScreenCaptureKit and never keeps a browser's window title. Everything stays on the device, in the app's encrypted database, and is deleted after 30 days (the user can choose 7 or 90) or a week after the day is reviewed; nothing is sent to us or anyone else. While it records, a red dot shows on the app's menu bar item, which cannot be removed while recording, and in the app's sidebar, with Pause next to it; quitting the app stops recording. To try it: turn it on, grant or decline Screen Recording, use a few apps, then open Tasks → Day.
