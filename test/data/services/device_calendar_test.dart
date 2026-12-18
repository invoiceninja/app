import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/services/device_calendar.dart';
import 'package:admin/domain/tasks/device_meetings.dart';

/// The device calendar's channel (docs/device-meetings.md): what the native
/// readers send is decoded without ever throwing, and a build with no reader
/// reads as unavailable.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(ChannelDeviceCalendar.kChannel);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('access answers', () {
    expect(parseDeviceCalendarAccess('granted'), DeviceCalendarAccess.granted);
    expect(
      parseDeviceCalendarAccess('notAsked'),
      DeviceCalendarAccess.notAsked,
    );
    // iOS 17's write-only access reads nothing.
    expect(parseDeviceCalendarAccess('writeOnly'), DeviceCalendarAccess.denied);
    expect(
      parseDeviceCalendarAccess('restricted'),
      DeviceCalendarAccess.restricted,
    );
    expect(parseDeviceCalendarAccess(null), DeviceCalendarAccess.unavailable);
    expect(parseDeviceCalendarAccess(7), DeviceCalendarAccess.unavailable);
  });

  test('calendars: classified, colours kept, junk skipped', () {
    final c = decodeDeviceCalendars([
      {
        'id': 'w',
        'name': 'Calendar',
        'account': 'jo@acme.com',
        'color': 0xFF2F7DC3,
        'type': 'caldav',
      },
      {'id': 'b', 'name': 'Birthdays', 'type': 'birthday'},
      {'id': 'p', 'name': 'Home', 'account': 'jo@gmail.com', 'type': 'google'},
      {'name': 'no id'},
      'junk',
      null,
    ]);
    expect(c.map((x) => (x.id, x.kind)), [
      ('w', DeviceCalendarKind.work),
      ('b', DeviceCalendarKind.birthdays),
      ('p', DeviceCalendarKind.personal),
    ]);
    expect(c.first.color, 0xFF2F7DC3);
    expect(c.first.account, 'jo@acme.com');
    expect(decodeDeviceCalendars('not a list'), isEmpty);
  });

  test('events: times, answers, attendees; anything unusable skipped', () {
    final start = DateTime.utc(2026, 3, 17, 10);
    final e = decodeDeviceEvents([
      {
        'id': 'uid-1',
        'calendarId': 'w',
        'calendarName': 'Work',
        'title': 'Acme kickoff',
        'start': start.millisecondsSinceEpoch,
        'end': start.add(const Duration(hours: 1)).millisecondsSinceEpoch,
        'response': 'tentative',
        'attendees': ['Jo@ACME.com ', 'not an email', 7],
      },
      {'id': 'no-times', 'calendarId': 'w'},
      {'id': 'nan', 'calendarId': 'w', 'start': double.nan, 'end': 1},
      {'calendarId': 'w', 'start': 1, 'end': 2},
      {'id': 'x', 'start': 1, 'end': 2},
      {
        'id': 'free',
        'calendarId': 'w',
        'start': 1,
        'end': 2,
        'free': true,
        'allDay': true,
        'cancelled': true,
      },
    ]);
    expect(e.map((x) => x.externalId), ['uid-1', 'free']);
    final m = e.first;
    expect(m.start, start);
    expect(m.end, start.add(const Duration(hours: 1)));
    expect(m.response, MeetingResponse.tentative);
    expect(m.attendeeEmails, ['jo@acme.com']);
    expect(m.title, 'Acme kickoff');
    expect(e.last.free, isTrue);
    expect(e.last.allDay, isTrue);
    expect(e.last.cancelled, isTrue);
    expect(m.cancelled, isFalse);
    expect(e.last.response, MeetingResponse.none);
  });

  test('a build with no reader is unavailable, never an error', () async {
    final source = ChannelDeviceCalendar(platform: TargetPlatform.iOS);
    expect(source.isAvailable, isTrue);
    expect(await source.access(), DeviceCalendarAccess.unavailable);
    expect(await source.calendars(), isEmpty);
    expect(
      await source.events(
        from: DateTime.utc(2026),
        to: DateTime.utc(2026, 1, 2),
        calendarIds: {'w'},
      ),
      isEmpty,
    );
  });

  test('no device calendar on Windows, Linux or the web', () {
    for (final p in [TargetPlatform.windows, TargetPlatform.linux]) {
      expect(ChannelDeviceCalendar(platform: p).isAvailable, isFalse);
    }
  });

  test('asks for the days and calendars shown; none asked for none', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'request' => 'granted',
        'events' => <Object?>[],
        _ => null,
      };
    });
    final source = ChannelDeviceCalendar(platform: TargetPlatform.android);
    expect(await source.request(), DeviceCalendarAccess.granted);
    final from = DateTime.utc(2026, 3, 17);
    await source.events(
      from: from,
      to: from.add(const Duration(days: 1)),
      calendarIds: {'w', 'a'},
    );
    await source.events(from: from, to: from, calendarIds: {'w'});
    await source.events(
      from: from,
      to: from.add(const Duration(days: 1)),
      calendarIds: {},
    );
    expect(calls.map((c) => c.method), ['request', 'events']);
    expect(calls.last.arguments, {
      'from': from.millisecondsSinceEpoch,
      'to': from.add(const Duration(days: 1)).millisecondsSinceEpoch,
      'calendarIds': ['a', 'w'],
    });
  });

  test('a native error reads as no answer', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => throw PlatformException(code: 'boom'),
    );
    final source = ChannelDeviceCalendar(platform: TargetPlatform.macOS);
    expect(await source.access(), DeviceCalendarAccess.unavailable);
    expect(await source.calendars(), isEmpty);
  });
}
