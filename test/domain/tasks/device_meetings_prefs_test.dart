import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/domain/tasks/device_meetings.dart';
import 'package:admin/domain/tasks/device_meetings_prefs.dart';
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart'
    show emptyTask;

DateTime _t(int h, [int m = 0]) => DateTime.utc(2026, 3, 17, h, m);

DeviceEvent _event({
  List<String> attendees = const [],
  DateTime? start,
  DateTime? end,
}) => DeviceEvent(
  externalId: 'e1',
  calendarId: 'c1',
  title: 'Acme kickoff',
  start: start ?? _t(10),
  end: end ?? _t(11),
  attendeeEmails: attendees,
);

void main() {
  group('DeviceMeetingsPrefs', () {
    test('round-trips, and a broken value is the defaults', () {
      const p = DeviceMeetingsPrefs(
        enabled: false,
        teaserDismissed: true,
        deniedDismissed: true,
        calendarsOn: {'b', 'a'},
      );
      final back = DeviceMeetingsPrefs.decode(p.encode());
      expect(back.enabled, false);
      expect(back.teaserDismissed, true);
      expect(back.deniedDismissed, true);
      expect(back.calendarsOn, {'a', 'b'});
      final broken = DeviceMeetingsPrefs.decode('{nope');
      expect(broken.enabled, isNull);
      expect(broken.calendarsOn, isNull);
      expect(DeviceMeetingsPrefs.decode('').teaserDismissed, false);
    });

    test('unchosen calendars are null, not none', () {
      expect(DeviceMeetingsPrefs.decode('{}').calendarsOn, isNull);
      expect(
        DeviceMeetingsPrefs.decode('{"calendars_on":[]}').calendarsOn,
        isEmpty,
      );
    });

    test('shown by default, unless a server calendar is connected', () {
      const unset = DeviceMeetingsPrefs();
      expect(meetingsShown(unset, serverCalendarConnected: false), isTrue);
      expect(meetingsShown(unset, serverCalendarConnected: true), isFalse);
      expect(
        meetingsShown(
          const DeviceMeetingsPrefs(enabled: true),
          serverCalendarConnected: true,
        ),
        isTrue,
      );
    });
  });

  group('MeetingsRecord', () {
    test('logged and hidden round-trip and come off again', () {
      var r = const MeetingsRecord()
          .withLogged('co1', 'k1', 't1')
          .withHidden('k2')
          .withHidden('k3');
      r = MeetingsRecord.decode(r.encode());
      expect(r.loggedIn('co1'), {'k1': 't1'});
      // Keyed by company: another company has none.
      expect(r.loggedIn('co2'), isEmpty);
      expect(r.hidden, ['k2', 'k3']);
      r = r.withoutHidden('k2').withoutLogged('co1', 'k1');
      expect(r.hidden, ['k3']);
      expect(r.logged, isEmpty);
    });

    test('keeps the newest 500 of each', () {
      var r = const MeetingsRecord();
      for (var i = 0; i < kMeetingsRecordMax + 5; i++) {
        r = r.withHidden('h$i').withLogged('co', 'l$i', 't');
      }
      expect(r.hidden, hasLength(kMeetingsRecordMax));
      expect(r.hidden.first, 'h5');
      expect(r.hidden.last, 'h${kMeetingsRecordMax + 4}');
      expect(r.logged, hasLength(kMeetingsRecordMax));
      expect(r.loggedIn('co').containsKey('l0'), isFalse);
    });
  });

  group('meetingAttendees', () {
    test('counts people and names the domain most share, never a public '
        'provider', () {
      final a = meetingAttendees(
        _event(
          attendees: [
            'a@acme.com',
            'b@acme.com',
            'c@gmail.com',
            'd@globex.com',
          ],
        ),
      );
      expect(a.people, 4);
      expect(a.domain, 'acme.com');
      expect(
        meetingAttendees(_event(attendees: ['x@gmail.com'])).domain,
        isNull,
      );
      expect(meetingAttendees(_event()).people, 0);
    });
  });

  group('coveringTask', () {
    Task task(String id, List<TimeEntry> log) =>
        emptyTask().copyWith(id: id, description: id, timeLog: log);

    test('the task with the most overlap, and how much', () {
      final a = task('a', [TimeEntry(start: _t(10), stop: _t(10, 25))]);
      final b = task('b', [TimeEntry(start: _t(10, 25), stop: _t(10, 30))]);
      final rows = [
        for (final t in [a, b])
          for (final e in t.timeLog) (task: t, entry: e),
      ];
      final c = coveringTask(_event(), rows, now: _t(12))!;
      expect(c.task.id, 'a');
      expect(c.overlap, const Duration(minutes: 25));
      expect(
        coveringTask(
          _event(start: _t(14), end: _t(15)),
          rows,
          now: _t(16),
        ),
        isNull,
      );
    });
  });

  test('a logged meeting matches only the entry at its exact times', () {
    final logged = MeetingSuggestion(_event(), MeetingState.logged);
    final open = MeetingSuggestion(_event(), MeetingState.toLog);
    final same = TimeEntry(start: _t(10), stop: _t(11));
    expect(entryMatchesMeeting(same, logged), isTrue);
    // To the second: the server keeps no milliseconds.
    final precise = MeetingSuggestion(
      _event(
        start: _t(10).add(const Duration(milliseconds: 400)),
        end: _t(11).add(const Duration(milliseconds: 900)),
      ),
      MeetingState.logged,
    );
    expect(entryMatchesMeeting(same, precise), isTrue);
    expect(entryMatchesMeeting(same, open), isFalse);
    expect(
      entryMatchesMeeting(TimeEntry(start: _t(10), stop: _t(10, 59)), logged),
      isFalse,
    );
    // A covered meeting marks every entry that overlaps it.
    final covered = MeetingSuggestion(_event(), MeetingState.covered);
    expect(
      entryMatchesMeeting(TimeEntry(start: _t(9), stop: _t(10, 30)), covered),
      isTrue,
    );
    expect(
      entryMatchesMeeting(TimeEntry(start: _t(11), stop: _t(12)), covered),
      isFalse,
    );
  });
}
