# Meetings from the device's calendar

Companion to CLAUDE.md § Tasks layout view. These are the rules for offering meetings from the phone's or Mac's own calendar to log as time (Tasks Release 3b).
- The rules are in `lib/domain/tasks/device_meetings.dart`, with tests in `test/domain/tasks/device_meetings_test.dart`.
- The design is `~/.claude/plans/tasks-expenses/tasks-r3-design/` (area `meetings`, DESIGN-r3b.md).
- The channel's Dart side is `lib/data/services/device_calendar.dart` (`ChannelDeviceCalendar`). On a platform with no native reader (Windows, Linux, web), it reads as unavailable.
- The native readers: EventKit on iOS and macOS (`DeviceCalendar.swift`, `DeviceCalendarCore.swift`), CalendarContract `Instances` on Android (`calendar/DeviceCalendarChannel.kt`, `calendar/DeviceCalendarCore.kt`). Nothing in the app constructs `ChannelDeviceCalendar` until the screens land, so no permission is ever asked before then.
- Not built yet: the permission flow and the screens.

## Events live in memory for the days shown, never in Drift

The native readers hand over `DeviceCalendar`s and `DeviceEvent`s for the days on screen. Nothing is stored: there is no table and no `kTableRetention` entry. This is one of the listed exceptions to "Drift is the only thing the UI reads from".

`DeviceEvent.toCalendarEvent` maps an event onto the hosted calendar's `CalendarEvent` (`provider: 'device'`), so it draws as a hosted chip does. Attendee emails stay on the `DeviceEvent`, in memory. They only pick the client, and never leave the device. The event's notes are never read at all (they hold dial-in codes and pasted attendee lists), so only the title and the times can reach the server, on a logged meeting's task. Device suggestions never reach the widget snapshot, the watch, notifications, Spotlight or Siri.

## A meeting is offered only once it has ended, and never when all-day, free or declined

`meetingsToLog` offers a meeting when:
- it has ended;
- it is on a calendar that is on;
- the user hasn't hidden it.

It is never offered when it is all-day, shown as free, declined, cancelled (Exchange and Outlook keep "Canceled: …" events on the calendar), or zero-length. The results run by start, each in one state:
- **Maybe** (answered tentative) is offered muted.
- **Logged:** this device's record of logged meetings names it, or a task's `meta.calendar_event_id` does. It shows ticked, with the task.
- **Covered:** the user's own entries already hold at least 80% of it (`kMeetingCovered`), with overlapping entries counted once and a running timer counted up to now. It shows ticked and is not offered.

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

`clientForAttendees` counts the attendees per email domain. It leaves out public providers (`kPublicEmailDomains`, with their regional variants) and the user's own domains. It picks the client whose contacts share the best-represented domain, and returns the domain and the count for the reason line ("Suggested because 3 attendees are from acme.com, one of Acme Corp's contact domains."). When nothing matches, or two clients match as well, nothing is preselected. All of this happens on the device; nothing is sent anywhere.

## The native readers ship only with the screens

Apple's automated check flags a binary that uses the calendar APIs. Declaring `READ_CALENDAR` changes Play's data-safety listing. So the EventKit and CalendarContract code, the usage strings (`NSCalendarsFullAccessUsageDescription`, plus `NSCalendarsUsageDescription` for iOS 15 and 16), the macOS entitlement `com.apple.security.personal-information.calendars` and the Android permission ship only in the release that has the screens (5.1.48, with Tasks R3a). They are on main before the screens, so a hotfix cut before the screens land is cut with the readers commit reverted, or from the v5.1.47 tag. The App Store privacy label, Play's data-safety form and the review note are updated for that release.
