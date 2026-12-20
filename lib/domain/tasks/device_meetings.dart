import 'package:admin/data/models/api/calendar_connection_api_model.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';

/// Meetings from the device's own calendar, offered to log as time (Tasks
/// Release 3b, docs/device-meetings.md). The rules, with no platform code:
/// what the native readers hand over ([DeviceCalendar], [DeviceEvent]), which
/// meetings are offered ([meetingsToLog]), and which client one is for
/// ([clientForAttendees]).
///
/// Events live in memory for the days shown, never in Drift. Attendee emails
/// never leave the device: they only pick the client.

/// What a device calendar is, as far as the defaults care.
enum DeviceCalendarKind {
  personal,
  work,
  shared,
  subscribed,
  birthdays,
  holidays,
}

class DeviceCalendar {
  const DeviceCalendar({
    required this.id,
    required this.name,
    this.account = '',
    this.color,
    this.kind = DeviceCalendarKind.personal,
  });

  final String id;
  final String name;

  /// The account it belongs to ("iCloud", "work@acme.com"), for the picker.
  final String account;

  /// ARGB, or null for the theme's.
  final int? color;

  /// From the native reader's facts, by [classifyDeviceCalendar].
  final DeviceCalendarKind kind;
}

/// What a calendar is, from the facts the native readers send:
/// - [type]: EventKit's `birthday`, `subscription`, `exchange`, `caldav`,
///   `icloud`, `local`; Android's `google`, `exchange`, `local`, `caldav`;
/// - [account]: the account's name, often its email;
/// - [owner]: Android's owner account (a Google holiday or birthday calendar
///   is owned by a `#holiday@` / `#contacts@` group address), empty on Apple;
/// - [readOnly]: the user may not add events to it.
///
/// A work account is Exchange, or one whose email is not at a public
/// provider; a calendar owned by someone else is shared, or subscribed when
/// read only.
DeviceCalendarKind classifyDeviceCalendar({
  required String type,
  String name = '',
  String account = '',
  String owner = '',
  bool readOnly = false,
}) {
  final t = type.toLowerCase();
  final o = owner.toLowerCase();
  final n = name.toLowerCase();
  if (t == 'birthday' ||
      o.contains('#contacts@') ||
      o.contains('addressbook#')) {
    return DeviceCalendarKind.birthdays;
  }
  if (o.contains('#holiday@') ||
      (t == 'subscription' && n.contains('holiday'))) {
    return DeviceCalendarKind.holidays;
  }
  if (t == 'subscription') return DeviceCalendarKind.subscribed;
  if (t == 'exchange') return DeviceCalendarKind.work;
  if (o.isNotEmpty && account.isNotEmpty && o != account.toLowerCase()) {
    return readOnly ? DeviceCalendarKind.subscribed : DeviceCalendarKind.shared;
  }
  final domain = emailDomain(account);
  if (domain != null && !isPublicEmailDomain(domain)) {
    return DeviceCalendarKind.work;
  }
  return DeviceCalendarKind.personal;
}

/// The calendars on before the user chooses: [calendarOnByDefault]'s, plus
/// any personal one that [recent] events show people are invited to (a
/// freelancer's client meetings on a Gmail calendar). Read once, when access
/// is first granted.
Set<String> defaultCalendarsOn(
  Iterable<DeviceCalendar> calendars,
  Iterable<DeviceEvent> recent,
) {
  final withPeople = {
    for (final e in recent)
      if (e.attendeeEmails.isNotEmpty) e.calendarId,
  };
  return {
    for (final c in calendars)
      if (calendarOnByDefault(c) ||
          (c.kind == DeviceCalendarKind.personal && withPeople.contains(c.id)))
        c.id,
  };
}

/// On before the user chooses, by kind alone: work and shared calendars.
/// Personal, birthday, holiday and subscribed calendars start off, so a
/// private title never shows on the Tasks screen by default; a personal one
/// with meetings is turned on by [defaultCalendarsOn].
bool calendarOnByDefault(DeviceCalendar c) => switch (c.kind) {
  DeviceCalendarKind.work || DeviceCalendarKind.shared => true,
  DeviceCalendarKind.personal ||
  DeviceCalendarKind.birthdays ||
  DeviceCalendarKind.holidays ||
  DeviceCalendarKind.subscribed => false,
};

/// The user's answer to the invitation.
enum MeetingResponse { none, accepted, tentative, declined }

class DeviceEvent {
  const DeviceEvent({
    required this.externalId,
    required this.calendarId,
    required this.title,
    required this.start,
    required this.end,
    this.calendarName = '',
    this.location = '',
    this.allDay = false,
    this.free = false,
    this.cancelled = false,
    this.response = MeetingResponse.none,
    this.attendeeEmails = const [],
  });

  /// The event's id, the same on every device and shared by every
  /// occurrence of a recurring one: EventKit's
  /// `calendarItemExternalIdentifier`, Android's `Events.UID_2445` (never
  /// `Instances.EVENT_ID`, a local row id that differs between devices).
  final String externalId;
  final String calendarId;
  final String calendarName;

  /// Only the title and the times can reach the server (on a logged
  /// meeting's task); the notes are never read, since they hold dial-in
  /// codes and pasted attendee lists.
  final String title;
  final String location;

  /// This occurrence's start and end, as instants. For an all-day event, the
  /// local midnights of its first day and of the day after its last: the
  /// native reader converts Android's UTC midnights.
  final DateTime start;
  final DateTime end;
  final bool allDay;

  /// Shown as free (availability), so not a meeting to bill.
  final bool free;

  /// Cancelled by its organizer but still on the calendar (Exchange and
  /// Outlook keep "Canceled: …" events): never offered.
  final bool cancelled;
  final MeetingResponse response;

  /// The other attendees' emails, lowercased; never the user's own.
  final List<String> attendeeEmails;

  /// The id a logged meeting is remembered by, on the task's
  /// `meta.calendar_event_id` and in the device's record: one per occurrence,
  /// since a recurring event's occurrences share [externalId].
  String get logKey =>
      'device:$externalId@${start.millisecondsSinceEpoch ~/ 1000}';

  /// The same event as the hosted calendar's [CalendarEvent], so it draws as
  /// a hosted chip does.
  CalendarEvent toCalendarEvent() => CalendarEvent(
    id: logKey,
    calendarEventId: logKey,
    provider: 'device',
    providerEventId: externalId,
    calendarId: calendarId,
    calendarName: calendarName,
    title: title,
    location: location,
    start: allDay ? _day(start) : start.toUtc().toIso8601String(),
    end: allDay ? _day(end) : end.toUtc().toIso8601String(),
    allDay: allDay,
    status: response == MeetingResponse.tentative ? 'tentative' : 'confirmed',
  );

  static String _day(DateTime t) {
    final l = t.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${l.year.toString().padLeft(4, '0')}-${two(l.month)}-${two(l.day)}';
  }
}

/// Where a meeting stands.
enum MeetingState {
  /// Ended, accepted or not answered: Log.
  toLog,

  /// Answered Maybe: offered, muted.
  maybe,

  /// Logged from here before (this device's record, or a task's
  /// `meta.calendar_event_id`).
  logged,

  /// An entry of the user's already covers most of it: shown ticked, not
  /// offered.
  covered,
}

class MeetingSuggestion {
  const MeetingSuggestion(this.event, this.state, {this.loggedTo});

  final DeviceEvent event;
  final MeetingState state;

  /// The task it was logged to, when known.
  final String? loggedTo;
}

/// How much of a meeting the user's own entries must cover for it to count
/// as logged already.
const double kMeetingCovered = 0.8;

/// The longest a timed event may run and still be offered: a longer one (a
/// conference block, a trip kept as one event) is not one meeting to log.
const Duration kMeetingMaxLength = Duration(hours: 12);

/// The meetings to offer, by start: only ones that have ended, on a calendar
/// that is on, not hidden. All-day, free and declined events are never
/// offered, nor one longer than [kMeetingMaxLength].
///
/// [entries] are the user's own time entries around the meetings; [tasks]
/// are the user's tasks, unfiltered, looked through for a
/// `meta.calendar_event_id` naming one (only those [userId] created: a
/// colleague's task never ticks a meeting both were at); [logged] is this
/// device's record of logged meetings (`logKey` → task id), which outlives
/// a server that drops `meta`.
///
/// A record or a `meta` counts only while its task still holds an entry
/// overlapping the meeting: a task deleted, an entry moved off it, or a save
/// the Outbox discarded offers the meeting again. A recorded task missing
/// from [tasks] (archived, or not loaded) keeps its record.
List<MeetingSuggestion> meetingsToLog(
  Iterable<DeviceEvent> events, {
  required DateTime now,
  required Set<String> calendarsOn,
  Iterable<TimeEntry> entries = const [],
  Iterable<Task> tasks = const [],
  Map<String, String> logged = const {},
  Set<String> hidden = const {},
  String? userId,
}) {
  final byId = {for (final t in tasks) t.id: t};
  final byMeta = <String, Task>{
    for (final t in tasks)
      if (userId == null || t.userId == userId)
        if (t.meta?.calendarEventId case final id? when id.isNotEmpty)
          unscopedEventId(id): t,
  };
  bool holds(Task? t, DeviceEvent e) =>
      t != null &&
      !t.isDeleted &&
      t.timeLog.any((x) {
        final s = x.start;
        if (s == null) return false;
        final stop = x.stop ?? now;
        return s.isBefore(e.end) && stop.isAfter(e.start);
      });
  // Only the entries around the meetings are measured against them.
  DateTime? from, to;
  for (final e in events) {
    if (from == null || e.start.isBefore(from)) from = e.start;
    if (to == null || e.end.isAfter(to)) to = e.end;
  }
  // A running timer covers up to now.
  final worked = [
    if (from != null && to != null)
      for (final e in entries)
        if (e.start case final start?)
          if ((e.stop ?? now) case final stop
              when stop.isAfter(start) &&
                  start.isBefore(to) &&
                  stop.isAfter(from))
            e.copyWith(stop: stop),
  ];
  final out = <MeetingSuggestion>[];
  for (final e in events) {
    if (e.allDay || e.free || e.cancelled) continue;
    if (e.response == MeetingResponse.declined) continue;
    if (!e.end.isAfter(e.start) || e.end.isAfter(now)) continue;
    if (e.end.difference(e.start) > kMeetingMaxLength) continue;
    if (!calendarsOn.contains(e.calendarId)) continue;
    final key = e.logKey;
    if (hidden.contains(key)) continue;
    final recordedId = logged[key];
    final recorded = byId[recordedId];
    final meta = byMeta[key];
    // A recorded task missing from [tasks] (archived, or not loaded) keeps
    // the record: only one present that no longer holds the time, or
    // deleted, makes it stale.
    final String? loggedTo = recordedId != null && recorded == null
        ? recordedId
        : holds(recorded, e)
        ? recorded!.id
        : holds(meta, e)
        ? meta!.id
        : null;
    if (loggedTo != null) {
      out.add(MeetingSuggestion(e, MeetingState.logged, loggedTo: loggedTo));
      continue;
    }
    if (_covered(e, worked) >= kMeetingCovered) {
      out.add(MeetingSuggestion(e, MeetingState.covered));
      continue;
    }
    out.add(
      MeetingSuggestion(
        e,
        e.response == MeetingResponse.tentative
            ? MeetingState.maybe
            : MeetingState.toLog,
      ),
    );
  }
  out.sort((a, b) => a.event.start.compareTo(b.event.start));
  return out;
}

/// [id] without the `<userId>:` the server puts in front of every
/// `meta.calendar_event_id` it saves (`TaskRepository::userScopedCalendarEventId`),
/// so a task saved from another device still names the meeting.
String unscopedEventId(String id) => id.replaceFirst(RegExp(r'^\d+:'), '');

/// The share of [e] the entries cover, overlaps between them counted once.
double _covered(DeviceEvent e, List<TimeEntry> entries) {
  final spans = <(DateTime, DateTime)>[];
  for (final x in entries) {
    final from = x.start!.isAfter(e.start) ? x.start! : e.start;
    final to = x.stop!.isBefore(e.end) ? x.stop! : e.end;
    if (to.isAfter(from)) spans.add((from, to));
  }
  if (spans.isEmpty) return 0;
  spans.sort((a, b) => a.$1.compareTo(b.$1));
  var total = Duration.zero;
  var (from, to) = spans.first;
  for (final (f, t) in spans.skip(1)) {
    if (f.isAfter(to)) {
      total += to.difference(from);
      (from, to) = (f, t);
    } else if (t.isAfter(to)) {
      to = t;
    }
  }
  total += to.difference(from);
  final length = e.end.difference(e.start).inMilliseconds;
  return length <= 0 ? 0 : total.inMilliseconds / length;
}

/// Email providers anyone can sign up to: an attendee there says nothing about
/// which client a meeting is for.
const Set<String> kPublicEmailDomains = {
  'gmail.com',
  'googlemail.com',
  'outlook.com',
  'outlook.de',
  'hotmail.com',
  'hotmail.co.uk',
  'hotmail.fr',
  'live.com',
  'live.co.uk',
  'msn.com',
  'yahoo.com',
  'yahoo.co.uk',
  'yahoo.fr',
  'ymail.com',
  't-online.de',
  'orange.fr',
  'free.fr',
  'libero.it',
  'mail.ru',
  'comcast.net',
  'btinternet.com',
  'sky.com',
  '126.com',
  'naver.com',
  'tuta.io',
  'tutanota.com',
  'icloud.com',
  'me.com',
  'mac.com',
  'aol.com',
  'proton.me',
  'protonmail.com',
  'pm.me',
  'gmx.com',
  'gmx.net',
  'gmx.de',
  'web.de',
  'mail.com',
  'zoho.com',
  'yandex.com',
  'yandex.ru',
  'fastmail.com',
  'hey.com',
  'qq.com',
  '163.com',
  'wanadoo.fr',
  'laposte.net',
  'sfr.fr',
  'seznam.cz',
  'wp.pl',
  'o2.pl',
  'interia.pl',
  'onet.pl',
  'virgilio.it',
  'tiscali.it',
  'alice.it',
  'rambler.ru',
  'inbox.ru',
  'list.ru',
  'bk.ru',
  'ukr.net',
  'abv.bg',
  'bigpond.com',
  'att.net',
  'sbcglobal.net',
  'verizon.net',
  'rogers.com',
  'shaw.ca',
  'rediffmail.com',
  'uol.com.br',
  'bol.com.br',
  'terra.com.br',
  'hanmail.net',
  'daum.net',
  'foxmail.com',
  'sina.com',
  'yeah.net',
  'rocketmail.com',
  'aim.com',
  'mail.de',
  'freenet.de',
  'arcor.de',
  'hushmail.com',
  'zoho.eu',
};

/// The free-mail brands whose every country domain is public (yahoo.co.jp,
/// hotmail.it, outlook.de, live.fr, gmx.at, …): matched by the label before
/// the country part, not listed one by one.
const Set<String> kPublicEmailBrands = {
  'yahoo',
  'ymail',
  'hotmail',
  'outlook',
  'live',
  'msn',
  'gmx',
  'aol',
  'yandex',
};

/// Whether [domain] is a provider anyone can sign up to: [kPublicEmailDomains],
/// or any country domain of a [kPublicEmailBrands] brand ("yahoo.com.br",
/// "hotmail.co.uk", "live.fr").
bool isPublicEmailDomain(String domain) {
  final d = domain.trim().toLowerCase();
  if (kPublicEmailDomains.contains(d)) return true;
  final dot = d.indexOf('.');
  if (dot <= 0) return false;
  final brand = d.substring(0, dot);
  final rest = d.substring(dot + 1);
  // A brand then only a country / generic suffix ("co.uk", "fr", "com.br"),
  // never a company's subdomain under someone else's name ("live.acme.com"
  // has three labels after the brand only when it is a country pair).
  return kPublicEmailBrands.contains(brand) &&
      RegExp(r'^(com?\.)?[a-z]{2,3}$').hasMatch(rest);
}

/// The domain of [email], lowercased, or null.
String? emailDomain(String email) {
  final at = email.lastIndexOf('@');
  if (at < 1 || at == email.length - 1) return null;
  return email.substring(at + 1).trim().toLowerCase();
}

/// Why a client was preselected: [attendees] of the meeting's attendees are
/// from [domain], one of the client's contacts' domains.
typedef ClientMatch = ({String clientId, String domain, int attendees});

/// The client a meeting is likely for: the one whose contacts share an email
/// domain with the most attendees. Public providers and the user's own
/// domains ([ownDomains]) don't count. Null when nothing matches, or two
/// clients match as well: then nothing is preselected.
///
/// [clientEmails] is each client's contact emails, by client id. All on the
/// device; nothing is sent anywhere.
ClientMatch? clientForAttendees(
  Iterable<String> attendeeEmails, {
  required Map<String, Iterable<String>> clientEmails,
  Set<String> ownDomains = const {},
}) {
  final byDomain = <String, int>{};
  for (final email in attendeeEmails) {
    final d = emailDomain(email);
    if (d == null || isPublicEmailDomain(d) || ownDomains.contains(d)) {
      continue;
    }
    byDomain[d] = (byDomain[d] ?? 0) + 1;
  }
  if (byDomain.isEmpty) return null;
  ClientMatch? best;
  var tie = false;
  for (final MapEntry(key: client, value: emails) in clientEmails.entries) {
    final domains = {
      for (final e in emails)
        if (emailDomain(e) case final d? when byDomain.containsKey(d)) d,
    };
    if (domains.isEmpty) continue;
    // The client's best-represented domain among the attendees.
    final domain = domains.reduce(
      (a, b) =>
          byDomain[a]! > byDomain[b]! ||
              (byDomain[a] == byDomain[b] && a.compareTo(b) < 0)
          ? a
          : b,
    );
    final n = byDomain[domain]!;
    if (best == null || n > best.attendees) {
      best = (clientId: client, domain: domain, attendees: n);
      tie = false;
    } else if (n == best.attendees) {
      tie = true;
    }
  }
  return tie ? null : best;
}
