# Meetings from the device's calendar

Companion to CLAUDE.md § Tasks layout view. These are the rules for offering meetings from the phone's or Mac's own calendar to log as time (Tasks Release 3b).
- The rules are in `lib/domain/tasks/device_meetings.dart`, with tests in `test/domain/tasks/device_meetings_test.dart`.
- The design is `~/.claude/plans/tasks-expenses/tasks-r3-design/` (area `meetings`, DESIGN-r3b.md).
- The channel's Dart side is `lib/data/services/device_calendar.dart` (`ChannelDeviceCalendar`). On a platform with no native reader (Windows, Linux, web), it reads as unavailable.
- The native readers: EventKit on iOS and macOS (`DeviceCalendar.swift`, `DeviceCalendarCore.swift`), CalendarContract `Instances` on Android (`calendar/DeviceCalendarChannel.kt`, `calendar/DeviceCalendarCore.kt`). `Services.deviceCalendar` builds `ChannelDeviceCalendar` on first use, by a meeting screen; nothing is asked before the teaser's Show meetings.
- The screens: `lib/ui/features/tasks/meetings/` (the model, the teaser, the refused line, the Meetings to log card, the explanation, the Calendars sheet, the Log meeting form and its view model), the lane's suggestions (`LaneSuggestion` in `timeline_lane.dart`), the Day view and the Calendar's Week, Device Settings → Time Tracking (`meetings_settings_section.dart`) and the Outbox's Already logged row.

## Events live in memory for the days shown, never in Drift

The native readers hand over `DeviceCalendar`s and `DeviceEvent`s for the days on screen. Nothing is stored: there is no table and no `kTableRetention` entry. This is one of the listed exceptions to "Drift is the only thing the UI reads from".

`DeviceEvent.toCalendarEvent` maps an event onto the hosted calendar's `CalendarEvent` (`provider: 'device'`), so it draws as a hosted chip does. Attendee emails stay on the `DeviceEvent`, in memory. They only pick the client, and never leave the device. The event's notes are never read at all (they hold dial-in codes and pasted attendee lists), so only the title and the times can reach the server, on a logged meeting's task. Device suggestions never reach the widget snapshot, the watch, notifications, Spotlight or Siri.

## A meeting is offered only once it has ended, and never when all-day, free or declined

`meetingsToLog` offers a meeting when:
- it has ended;
- it is on a calendar that is on;
- the user hasn't hidden it.

It is never offered when it is all-day, shown as free, declined, cancelled (Exchange and Outlook keep "Canceled: …" events on the calendar), zero-length, or longer than 12 hours (`kMeetingMaxLength`: a conference block or a trip kept as one event is not one meeting to log). A meeting across midnight is listed, counted and drawn on its start day only, the lane drawing it to that day's end. The results run by start, each in one state:
- **Maybe** (answered tentative) is offered muted.
- **Logged:** this device's record of logged meetings names it, or a `meta.calendar_event_id` on a task the user created does (a colleague's task never ticks a meeting both were at). Either counts only while its task still holds an entry overlapping the meeting: a task deleted, the entry moved off it, or a save the Outbox discarded offers the meeting again. A recorded task missing from the tasks read (archived: the views read active tasks) keeps its record; a recorded task the views don't list is looked up in any state (`lookUpTasks`, `getByIds`) whenever that set of ids changes, so an archived one still names the task, and a deleted one, or one the lookup doesn't return (purged: archived tasks are still returned), offers the meeting again. It shows ticked, with the task.
- **Covered:** the user's own entries already hold at least 80% of it (`kMeetingCovered`), with overlapping entries counted once and a running timer counted up to now. It shows ticked and is not offered.

The tasks read are the company's, unfiltered: a filter on the Day view never un-logs a meeting. The user's own tasks that can hold time on the days read, archived ones included (`watchOwnTasks`, the repository's `watchWorkedSince` with `enteredAhead: kMeetingsCoverageMargin`, a day before the days shown, never the month an old day would otherwise watch), count towards coverage too, and only entries around the meetings are measured. The answer is computed once per change, not once per widget that shows it; it is keyed on the minute as well, so a meeting that ended while the screen was open is offered at the next rebuild (nothing ticks).

`defaultCalendarsOn` decides which calendars start on, once, when access is first granted:
- work and shared calendars (`calendarOnByDefault`);
- any personal calendar whose recent events have attendees, such as a freelancer's client meetings on a Gmail calendar.

Personal calendars without meetings, and birthday, holiday and subscribed calendars, start off, so a private title never shows on the Tasks screen until the user turns its calendar on.

`classifyDeviceCalendar` sorts each calendar from the raw facts the native readers send (type, account, owner, read only):
- Exchange, or an account email that isn't at a public provider, is work;
- a calendar owned by someone else is shared, or subscribed when it is read only.

## A logged meeting is remembered per occurrence, on the task and on the device

`DeviceEvent.logKey` is `device:<external id>@<occurrence start>`. The external id must be the same on every device: EventKit's `calendarItemExternalIdentifier`, Android's `Events.UID_2445`, never `Instances.EVENT_ID` (a local row id). A calendar that keeps no UID falls back to `local:<row id>`, which matches only on that device. Whether Google's Android sync fills `UID_2445` is one of the device checks. A recurring event's occurrences share it, so the start tells them apart. The server saves the key with `<userId>:` in front (`TaskRepository::userScopedCalendarEventId`), so a task's meta is matched with that prefix dropped (`unscopedEventId`).

The key goes on a task the meeting creates (`meta.calendar_event_id`), and into a device-preference record of logged meetings. The record is needed for three reasons:
- servers before 5.13.23 drop `meta`;
- the server's duplicate guard is per company and creator;
- logging to an existing task writes no `meta`.

So logging to an existing task is de-duplicated only on this device. A save the server still refuses as a duplicate (422) reads "This meeting was already logged" in the Outbox.

## The client is preselected only when the attendees point at one client

`clientForAttendees` counts the attendees per email domain. It leaves out public providers (`isPublicEmailDomain`: `kPublicEmailDomains`, and every country domain of a `kPublicEmailBrands` brand, such as yahoo.co.jp or live.fr) and the user's own domains. Those domains are left out before the clients are looked up (`ClientDao.contactEmailsAtDomains`, active clients of the company only), not after. It picks the client whose contacts share the best-represented domain, and returns the domain and the count for the reason line ("Suggested because 3 attendees are from acme.com, one of Acme Corp's contact domains."). When nothing matches, or two clients match as well, nothing is preselected. All of this happens on the device; nothing is sent anywhere.

## The calendar permission text is in the user's language, on iOS

"Invoice Ninja reads your calendar to suggest time entries from your meetings, and suggests the client from the people invited. Nothing is written to your calendar." English is in both `Info.plist`s; the translations are in `ios/Runner/InfoPlist.xcstrings`.

**On the Mac it is English**, like its menus. A catalog there would declare the app's languages, and AppKit would then write its own menu items and panels in the user's language beside the English `MainMenu.xib` (docs/focus-filter.md); declaring Arabic, Persian or Hebrew could also move the window buttons (docs/desktop-window-state.md). It goes in when the Mac Runner is localized as a whole.

Pinned by `test/lint/calendar_permission_text_test.dart`.

## The native readers ship only with the screens

Apple's automated check flags a binary that uses the calendar APIs. Declaring `READ_CALENDAR` changes Play's data-safety listing. So the EventKit and CalendarContract code, the usage strings (`NSCalendarsFullAccessUsageDescription`, plus `NSCalendarsUsageDescription` for iOS 15 and 16), the macOS entitlement `com.apple.security.personal-information.calendars` and the Android permission ship only in the release that has the screens (5.1.48, with Tasks R3a). They are on main before the screens, so a hotfix cut before the screens land is cut with the readers commit reverted, or from the v5.1.47 tag. The App Store privacy label, Play's data-safety form and the review note are updated for that release.

## The meeting screens keep their choices as device preferences

Two `DevicePrefKeys` entries, no schema change:
- `deviceMeetings` (`device_meetings_json`, `PrefScope.device`): the Show meetings switch (null until chosen), the calendars on (null until access is first granted, when `defaultCalendarsOn` picks them), and the teaser's and the refused line's ×. Calendar ids are this device's, and so is the access, so it stays through a sign-out.
- `deviceMeetingsRecord` (`device_meetings_record_json`, `PrefScope.account`, kept for a returning user): the meetings hidden and the meetings logged (`<company id>|<logKey>` → task id, so a meeting logged in one company is still offered in another), each capped at 500, oldest first out. It names the account's tasks, so another identity signing in never inherits it. A meeting logged to a task made offline names its `tmp_` id; once the create synced, the model moves the record to the real id (`resolveTaskId`, the id remap). One run at a time, each `tmp_` id asked about once a session (again after a resume); one whose task is gone from the cache (its create discarded) is dropped; the record is read again just before the write and only the swaps are applied.

The switch starts off when a server calendar is connected (`meetingsShown`): its meetings already show on the Tasks calendar, and the same Google meeting would show twice. Its account's calendars also start off. The connection is read where the model is built and on every resume (`loadServerCalendarStatus`, through `CalendarConnectionRepository.statusIfStale`: one request shared by every caller, and none within `statusFreshFor`, five minutes, of the last answer), only where one can exist (`CalendarConnectMenu.isAvailable`: hosted, not the demo; elsewhere none is, and nothing is asked). A failed read leaves it unknown: the last answer, kept in the account's record with its email, stands in, and with none nothing shows and no default is picked (a guess of none would pick the Google calendars and show their meetings twice). A grant from the teaser turns the switch on. Turning the switch back on brings the teaser and the refused line back.

Where things show:
- **Phone, the Day list:** the teaser, the refused line or the Meetings to log card as its own card 12 px above the entries' panel, both in one scroll (a `CustomScrollView`, the panel a `DecoratedSliver`), the same above an empty day. The Day list is that one scroll view with or without the card, so the card coming or going keeps its place. The panel draws as `ContentPanel` does: each row's ink on a transparent `Material`, the end rows clipped to the rounded corners, the bottom safe inset paid once by the margin (the `+`'s clearance inside it is the FAB alone), and at least as tall as the pane leaves it.
- **The Day timeline and the Calendar's Week:** suggestions in the lane; the teaser and the refused line beside the Day lane where there is room, above it otherwise and always above the Week. `MeetingsLaneFrame` keeps one tree shape whatever shows, so the lane keeps its scroll, selection and drag.
- **Settings search** finds the card only where it is drawn (`meetingsSettingsShown`, `meetingsSettingsRowsShown`): a platform with a reader, access not restricted, and the Calendars and Calendar access rows only with the switch on.
- **The header:** "· 2 meetings to log" after the day's totals.
- **Device Settings → Time Tracking:** the Meetings from your calendar card, first, only where the platform has a reader and access is not restricted.

Access is asked again on every resume (`AppLifecycleListener`), so a change in the system settings shows at once.

## A meeting is logged to a task or a new task

The Log meeting form (`log_meeting_form.dart`) is a sheet on a phone, a popover beside the lane on a wide window. Its own view model (`LogMeetingViewModel`), never `CalendarConnectionViewModel`, which is the server source's:
- **Preselect:** `ClientDao.contactEmailsAtDomains` reads, on the device, the clients with a contact at the attendees' domains; `clientForAttendees` picks one, leaving out the user's own domain. The task preselected is that client's most recent (`lastUsedTask`); a client with no task opens on A new task. The reason line says why.
- **A task** appends one entry at the meeting's times through `replaceTimeLog`, over the log it read (a change meanwhile is refused, never written over). The entry carries no `meta`, so only this device's record de-duplicates it.
- **A new task** carries the client, the project, the first status, the entry and `meta.calendar_event_id` = `logKey`.
- **Both** record the meeting as logged and confirm with "Logged 1h on …", whose Undo takes the entry off again (a task made for the meeting is archived, since the server's duplicate guard skips archived tasks) and forgets the record.
- **Hide** (the card's ×, the lane's ×, the popover's Hide meeting) records the meeting as hidden, with Undo. Calendars → Hidden meetings → Show brings them all back: the record holds keys, not titles, since the events themselves never leave memory.

## On the lane a meeting to log is a dashed outline

`TimelineLane.suggestions` draws each meeting to log under the worked blocks, at its wall-clock minutes (`laneMinuteOf`): a 1.5 px dashed accent outline on the surface, dotted ink3 and MAYBE for a tentative one. Hover or focus adds a 2 px accent ring outside the dash and Log and Hide at line 2's end; a click opens the popover. In a narrow column (the Week's) the times move to line 2, Log and Hide stay off, and a Maybe keeps its mark as a small icon, its word a tooltip shown from the suggestion's own hover (the look ignores the pointer). A short meeting's one-line outline shows Log (an icon, its label in the tooltip) and Hide in the times' place on hover. Only a tap is the suggestion's own: its look ignores the pointer and its tap and hover layers are translucent, so a drag or a long press across its span still draws time on the lane. Each is one screen-reader button with Log and Hide as custom actions. The entry a logged meeting made (its times to the second, `entryMatchesMeeting`), or any entry overlapping a covered one, carries "Meeting logged" at the block's end in `paidInk`, with the meeting's title in its tooltip. A logged entry's times are the meeting's to the whole second, as the server keeps them.

## A meeting logged twice reads Already logged in the Outbox

The server refuses a second task for the same meeting (`TaskRepository::guardDuplicateCalendarEventTask`: a 422 on `meta.calendar_event_id`), when another device or the connected calendar logged it first. That dead row (`isAlreadyLoggedMeeting`) shows a neutral Already logged tag and a note in place of the error, since nothing is wrong and nothing counts twice; it offers no Retry (it would be refused again), and Discard removes it. The 422 names no task, so the note says "a task in this company".
