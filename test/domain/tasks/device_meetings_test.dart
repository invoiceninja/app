import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/api/calendar_connection_api_model.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/domain/tasks/device_meetings.dart';

/// Meetings from the device's calendar (docs/device-meetings.md): what is
/// offered, how one reads as the hosted calendar's event, and which client
/// it is for.
DateTime at(int h, [int m = 0]) => DateTime(2026, 3, 17, h, m).toUtc();

DeviceEvent meeting(
  String id, {
  int from = 10,
  int to = 11,
  String calendar = 'work',
  bool allDay = false,
  bool free = false,
  bool cancelled = false,
  MeetingResponse response = MeetingResponse.accepted,
  List<String> attendees = const [],
}) => DeviceEvent(
  externalId: id,
  calendarId: calendar,
  title: 'Meeting $id',
  start: at(from),
  end: at(to),
  allDay: allDay,
  free: free,
  cancelled: cancelled,
  response: response,
  attendeeEmails: attendees,
);

Task task(String id, {String meta = ''}) => Task(
  id: id,
  number: id,
  description: id,
  rate: Decimal.zero,
  invoiceId: '',
  clientId: '',
  projectId: '',
  statusId: 's1',
  statusOrder: 0,
  assignedUserId: '',
  timeLog: const [],
  meta: meta.isEmpty ? null : TaskMeta(calendarEventId: meta),
  customValue1: '',
  customValue2: '',
  customValue3: '',
  customValue4: '',
  updatedAt: DateTime.utc(2026),
  createdAt: DateTime.utc(2026),
  archivedAt: null,
  isDeleted: false,
);

void main() {
  final now = at(17);

  List<(String, MeetingState)> offered(
    List<DeviceEvent> events, {
    List<TimeEntry> entries = const [],
    List<Task> tasks = const [],
    Map<String, String> logged = const {},
    Set<String> hidden = const {},
    Set<String> on = const {'work'},
  }) => [
    for (final s in meetingsToLog(
      events,
      now: now,
      calendarsOn: on,
      entries: entries,
      tasks: tasks,
      logged: logged,
      hidden: hidden,
    ))
      (s.event.externalId, s.state),
  ];

  group('what is offered', () {
    test('ended meetings on calendars that are on, by start', () {
      expect(
        offered([
          meeting('b', from: 14, to: 15),
          meeting('a', from: 9, to: 10),
          meeting('later', from: 16, to: 18),
          meeting('personal', calendar: 'home'),
        ]),
        [('a', MeetingState.toLog), ('b', MeetingState.toLog)],
      );
    });

    test('never all-day, free or declined; Maybe is offered muted', () {
      expect(
        offered([
          meeting('allday', allDay: true),
          meeting('free', free: true),
          meeting('no', response: MeetingResponse.declined),
          meeting('cancelled', cancelled: true),
          meeting('maybe', response: MeetingResponse.tentative),
          meeting(
            'unanswered',
            response: MeetingResponse.none,
            from: 12,
            to: 13,
          ),
        ]),
        [('maybe', MeetingState.maybe), ('unanswered', MeetingState.toLog)],
      );
    });

    test('a hidden one is gone; a zero-length one is never offered', () {
      final m = meeting('a');
      expect(offered([m], hidden: {m.logKey}), isEmpty);
      expect(offered([meeting('z', from: 10, to: 10)]), isEmpty);
    });

    test('logged: by this device\'s record, or a task\'s meta', () {
      final a = meeting('a', from: 9, to: 10);
      final b = meeting('b', from: 12, to: 13);
      final s = meetingsToLog(
        [a, b],
        now: now,
        calendarsOn: {'work'},
        logged: {a.logKey: 't1'},
        // As the server saves it: `<userId>:` in front.
        tasks: [task('t2', meta: '42:${b.logKey}')],
      );
      expect(
        [for (final x in s) (x.state, x.loggedTo)],
        [(MeetingState.logged, 't1'), (MeetingState.logged, 't2')],
      );
    });

    test('covered when the user\'s entries hold 80% of it, overlaps once', () {
      final m = meeting('a', from: 10, to: 11);
      TimeEntry e(DateTime s, DateTime t) => TimeEntry(start: s, stop: t);
      // 10:00-10:30 twice over plus 10:30-10:45: 45 minutes, 75%.
      expect(
        offered(
          [m],
          entries: [
            e(at(10), at(10, 30)),
            e(at(10, 5), at(10, 30)),
            e(at(10, 30), at(10, 45)),
          ],
        ),
        [('a', MeetingState.toLog)],
      );
      // 9:50-10:50: 50 minutes inside it, 83%.
      expect(offered([m], entries: [e(at(9, 50), at(10, 50))]), [
        ('a', MeetingState.covered),
      ]);
    });
  });

  test('a running timer covers the meeting up to now', () {
    final m = meeting('a', from: 14, to: 15);
    expect(offered([m], entries: [TimeEntry(start: at(13), stop: null)]), [
      ('a', MeetingState.covered),
    ]);
  });

  test('the server\'s user prefix is dropped, and only that', () {
    expect(unscopedEventId('42:device:x@1'), 'device:x@1');
    expect(unscopedEventId('device:x@1'), 'device:x@1');
    expect(unscopedEventId('abc:device:x@1'), 'abc:device:x@1');
  });

  test('each occurrence of a recurring meeting is its own', () {
    final mon = meeting('weekly', from: 9, to: 10);
    final tue = DeviceEvent(
      externalId: 'weekly',
      calendarId: 'work',
      title: 'Weekly',
      start: mon.start.add(const Duration(days: 1)),
      end: mon.end.add(const Duration(days: 1)),
    );
    expect(mon.logKey, isNot(tue.logKey));
    expect(
      mon.logKey,
      'device:weekly@${mon.start.millisecondsSinceEpoch ~/ 1000}',
    );
  });

  test('reads as the hosted calendar\'s event', () {
    final m = meeting('a', response: MeetingResponse.tentative);
    final c = m.toCalendarEvent();
    expect(c.provider, 'device');
    expect(c.calendarEventId, m.logKey);
    expect(c.providerEventId, 'a');
    expect(c.startLocal, m.start.toLocal());
    expect(c.endLocal, m.end.toLocal());
    expect(c.status, 'tentative');
    expect(c.description, isEmpty, reason: 'notes never leave the device');
    final allDay = meeting('d', allDay: true).toCalendarEvent();
    expect(allDay.start, matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
  });

  test('calendars on by default: work and shared; never personal, '
      'birthdays, holidays or subscribed', () {
    DeviceCalendar c(DeviceCalendarKind kind) =>
        DeviceCalendar(id: 'x', name: 'x', kind: kind);
    expect(calendarOnByDefault(c(DeviceCalendarKind.work)), isTrue);
    expect(calendarOnByDefault(c(DeviceCalendarKind.shared)), isTrue);
    for (final k in [
      DeviceCalendarKind.personal,
      DeviceCalendarKind.birthdays,
      DeviceCalendarKind.holidays,
      DeviceCalendarKind.subscribed,
    ]) {
      expect(calendarOnByDefault(c(k)), isFalse, reason: '$k');
    }
  });

  test('what a calendar is, from what the reader sends', () {
    DeviceCalendarKind k({
      String type = 'caldav',
      String name = 'Calendar',
      String account = '',
      String owner = '',
      bool readOnly = false,
    }) => classifyDeviceCalendar(
      type: type,
      name: name,
      account: account,
      owner: owner,
      readOnly: readOnly,
    );
    expect(k(type: 'birthday'), DeviceCalendarKind.birthdays);
    expect(
      k(type: 'google', owner: 'en.usa#holiday@group.v.calendar.google.com'),
      DeviceCalendarKind.holidays,
    );
    expect(
      k(
        type: 'google',
        owner: 'addressbook#contacts@group.v.calendar.google.com',
      ),
      DeviceCalendarKind.birthdays,
    );
    expect(
      k(type: 'subscription', name: 'US Holidays'),
      DeviceCalendarKind.holidays,
    );
    expect(
      k(type: 'subscription', name: 'Fixtures'),
      DeviceCalendarKind.subscribed,
    );
    expect(
      k(type: 'exchange', account: 'jo@gmail.com'),
      DeviceCalendarKind.work,
    );
    expect(k(type: 'icloud', account: 'jo@acme.com'), DeviceCalendarKind.work);
    expect(k(type: 'icloud', account: 'iCloud'), DeviceCalendarKind.personal);
    expect(
      k(type: 'google', account: 'jo@gmail.com', owner: 'jo@gmail.com'),
      DeviceCalendarKind.personal,
    );
    expect(
      k(type: 'google', account: 'jo@gmail.com', owner: 'team@acme.com'),
      DeviceCalendarKind.shared,
    );
    expect(
      k(
        type: 'google',
        account: 'jo@gmail.com',
        owner: 'fixtures@club.org',
        readOnly: true,
      ),
      DeviceCalendarKind.subscribed,
    );
  });

  test('a personal calendar people are invited to starts on too', () {
    const cals = [
      DeviceCalendar(id: 'w', name: 'Work', kind: DeviceCalendarKind.work),
      DeviceCalendar(id: 'g', name: 'Gmail', kind: DeviceCalendarKind.personal),
      DeviceCalendar(id: 'h', name: 'Home', kind: DeviceCalendarKind.personal),
      DeviceCalendar(id: 'b', name: 'B', kind: DeviceCalendarKind.birthdays),
    ];
    final on = defaultCalendarsOn(cals, [
      meeting('client', calendar: 'g', attendees: ['jo@acme.com']),
      meeting('dentist', calendar: 'h'),
      meeting('party', calendar: 'b', attendees: ['x@y.com']),
    ]);
    expect(on, {'w', 'g'});
  });

  group('the client', () {
    final clients = {
      'acme': ['jo@acme.com', 'ops@acme.com'],
      'globex': ['ceo@globex.io'],
      'gmailer': ['someone@gmail.com'],
    };

    test('the one whose contacts share the most attendees\' domain', () {
      expect(
        clientForAttendees(
          ['a@acme.com', 'b@ACME.com', 'c@globex.io', 'me@studio.dev'],
          clientEmails: clients,
          ownDomains: {'studio.dev'},
        ),
        (clientId: 'acme', domain: 'acme.com', attendees: 2),
      );
    });

    test('never by a public provider or the user\'s own domain', () {
      for (final d in ['gmail.com', 'hotmail.co.uk', 'orange.fr']) {
        expect(
          clientForAttendees(
            ['x@$d'],
            clientEmails: {
              ...clients,
              'sole': ['owner@$d'],
            },
          ),
          isNull,
          reason: d,
        );
      }
      expect(
        clientForAttendees(
          ['a@acme.com'],
          clientEmails: clients,
          ownDomains: {'acme.com'},
        ),
        isNull,
      );
    });

    test('nothing when two clients match as well, or none does', () {
      expect(
        clientForAttendees([
          'a@acme.com',
          'c@globex.io',
        ], clientEmails: clients),
        isNull,
      );
      expect(
        clientForAttendees(['a@initech.com'], clientEmails: clients),
        isNull,
      );
      expect(emailDomain('not-an-email'), isNull);
      expect(emailDomain('trailing@'), isNull);
    });
  });
}
