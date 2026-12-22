import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/api/calendar_connection_api_model.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/prefs/device_pref.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/services/device_calendar.dart';
import 'package:admin/domain/tasks/device_meetings.dart';
import 'package:admin/domain/tasks/device_meetings_prefs.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/ui/features/tasks/meetings/device_meetings_model.dart';
import 'package:admin/ui/features/tasks/meetings/meetings_views.dart'
    show meetingLoggedTo;
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart'
    show emptyTask;

import '_fake_device_calendar.dart';

final _now = DateTime(2026, 3, 17, 14, 40);
final _day = Date(2026, 3, 17);

DeviceEvent _event(
  String id,
  String calendar, {
  int hour = 10,
  MeetingResponse response = MeetingResponse.accepted,
  List<String> attendees = const ['a@acme.com'],
}) => DeviceEvent(
  externalId: id,
  calendarId: calendar,
  title: id,
  start: DateTime(2026, 3, 17, hour),
  end: DateTime(2026, 3, 17, hour + 1),
  response: response,
  attendeeEmails: attendees,
);

const _work = DeviceCalendar(
  id: 'work',
  name: 'Work',
  account: 'me@acme-studio.com',
  kind: DeviceCalendarKind.work,
);
const _personal = DeviceCalendar(id: 'home', name: 'Home', account: 'iCloud');
const _google = DeviceCalendar(
  id: 'g',
  name: 'Google',
  account: 'me@gstudio.com',
  kind: DeviceCalendarKind.work,
);

void main() {
  late DevicePrefsStore store;
  late DevicePref<String> prefs;
  late DevicePref<String> record;
  late ValueNotifier<CalendarConnection?> server;

  setUp(() {
    store = DevicePrefsStore(null);
    prefs = DevicePref(store, DevicePrefKeys.deviceMeetings, fallback: '');
    record = DevicePref(
      store,
      DevicePrefKeys.deviceMeetingsRecord,
      fallback: '',
    );
    server = ValueNotifier(const CalendarConnection(connected: false));
  });

  DeviceMeetingsModel model(
    FakeDeviceCalendar source, {
    Future<String> Function(String)? resolve,
    Future<List<Task>> Function(String, Iterable<String>)? lookUp,
    Stream<List<Task>> Function({
      required String companyId,
      required DateTime since,
      required String userId,
    })?
    watchOwn,
  }) {
    final m = DeviceMeetingsModel(
      source: source,
      prefs: prefs,
      record: record,
      serverCalendar: server,
      listenForResume: false,
      resolveTaskId: resolve,
      lookUpTasks: lookUp,
      watchOwnTasks: watchOwn,
      now: () => _now,
    );
    addTearDown(m.dispose);
    return m;
  }

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  test('no calendar on this platform: nothing, and nothing is asked', () async {
    final source = FakeDeviceCalendar(available: false);
    final m = model(source);
    await settle();
    expect(m.phase, MeetingsPhase.none);
    expect(source.requests, 0);
  });

  test('for the drafts: one still on too, never one hidden or logged, on a '
      'calendar that is off, or of another day', () async {
    await prefs.set(const DeviceMeetingsPrefs(calendarsOn: {'work'}).encode());
    final m = model(
      FakeDeviceCalendar(
        state: DeviceCalendarAccess.granted,
        calendarList: [_work, _personal],
        eventList: [
          _event('past', 'work'),
          _event('hidden', 'work', hour: 11),
          _event('logged', 'work', hour: 12),
          _event('still on', 'work', hour: 14),
          _event('private', 'home', hour: 9),
        ],
      ),
    );
    await m.load(_day);
    await settle();
    await settle();
    await m.hide(_event('hidden', 'work', hour: 11).logKey);
    await m.markLogged('co', _event('logged', 'work', hour: 12).logKey, 't1');
    List<String> drafted(Date day) => [
      for (final e in m.toDraft(
        day,
        m.suggestions(tasks: const [], userId: 'u', companyId: 'co'),
      ))
        e.title,
    ];
    expect(drafted(_day), ['past', 'still on']);
    expect(
      [
        for (final e in m.toDraft(
          _day,
          m.suggestions(tasks: const [], userId: 'u', companyId: 'co'),
          handled: (e) => e.title != 'still on',
        ))
          e.title,
      ],
      ['past', 'logged', 'still on'],
      reason: 'logged by approving a draft of it, which may be only a part',
    );
    expect(drafted(_day.addDays(-1)), isEmpty);
    await m.setShown(false);
    expect(drafted(_day), isEmpty);
  });

  test('access given on another screen is seen once the switch is '
      'on', () async {
    final source = FakeDeviceCalendar(calendarList: [_work]);
    final m = model(source);
    await settle();
    expect(m.phase, MeetingsPhase.teaser);
    source.state = DeviceCalendarAccess.granted;
    await prefs.set(
      const DeviceMeetingsPrefs(enabled: true, calendarsOn: {'work'}).encode(),
    );
    await settle();
    expect(m.phase, MeetingsPhase.meetings);
  });

  test('never asked: the teaser, until its × hides it for good', () async {
    final m = model(FakeDeviceCalendar());
    await settle();
    expect(m.phase, MeetingsPhase.teaser);
    await m.dismissTeaser();
    expect(m.phase, MeetingsPhase.none);
    // Device Settings' switch back on brings it back.
    await m.setShown(true);
    await settle();
    expect(m.phase, MeetingsPhase.teaser);
  });

  test('refused: the one line, until its ×', () async {
    final m = model(FakeDeviceCalendar(state: DeviceCalendarAccess.denied));
    await settle();
    expect(m.phase, MeetingsPhase.denied);
    await m.dismissDenied();
    expect(m.phase, MeetingsPhase.none);
  });

  test('a grant picks work calendars and personal ones with meetings, then '
      'reads the day', () async {
    final source = FakeDeviceCalendar(
      calendarList: [_work, _personal],
      eventList: [
        _event('kickoff', 'work'),
        _event('dentist', 'home', hour: 12, attendees: const []),
      ],
    );
    final m = model(source);
    await settle();
    await m.load(_day);
    expect(await m.requestAccess(), DeviceCalendarAccess.granted);
    expect(m.justGranted, isTrue);
    expect(m.calendarsOn, {'work'});
    expect(m.phase, MeetingsPhase.meetings);
    await settle();
    expect(m.events.map((e) => e.externalId), ['kickoff']);
    final read = source.reads.last;
    expect(read.from, DateTime(2026, 3, 17));
    expect(read.to, DateTime(2026, 3, 18));
  });

  test('the Week reads seven days', () async {
    final source = FakeDeviceCalendar(
      state: DeviceCalendarAccess.granted,
      calendarList: [_work],
    );
    await prefs.set(const DeviceMeetingsPrefs(calendarsOn: {'work'}).encode());
    final m = model(source);
    await settle();
    await m.load(_day, days: 7);
    expect(source.reads.last.to, DateTime(2026, 3, 24));
  });

  test(
    'a connected server calendar: off by default, its account off too',
    () async {
      server.value = const CalendarConnection(
        connected: true,
        email: 'me@gstudio.com',
      );
      final source = FakeDeviceCalendar(
        calendarList: [_work, _google],
        eventList: [_event('a', 'work'), _event('b', 'g')],
      );
      final m = model(source);
      await settle();
      expect(m.shown, isFalse);
      expect(m.phase, MeetingsPhase.none);
      await m.setShown(true);
      await m.requestAccess();
      expect(m.calendarsOn, {'work'});
    },
  );

  test('suggestions: hidden ones go, logged ones tick, a Maybe is muted, '
      'and a meeting logged in one company is offered in another', () async {
    final source = FakeDeviceCalendar(
      state: DeviceCalendarAccess.granted,
      calendarList: [_work],
      eventList: [
        _event('a', 'work', hour: 9),
        _event('b', 'work', hour: 10, response: MeetingResponse.tentative),
        _event('c', 'work', hour: 11),
      ],
    );
    await prefs.set(const DeviceMeetingsPrefs(calendarsOn: {'work'}).encode());
    final m = model(source);
    await settle();
    await m.load(_day);
    await m.hide(source.eventList[2].logKey);
    await m.markLogged('co1', source.eventList[0].logKey, 't1');
    // A colleague's task the meeting was logged to: logged in that company
    // by the record, but covering nothing of the user's elsewhere.
    final theirs = emptyTask().copyWith(
      id: 't1',
      userId: 'other',
      timeLog: [
        TimeEntry(
          start: DateTime(2026, 3, 17, 9),
          stop: DateTime(2026, 3, 17, 10),
        ),
      ],
    );
    List<(String, MeetingState)> run(String company) => [
      for (final x in m.suggestions(
        tasks: [theirs],
        userId: 'me',
        companyId: company,
      ))
        (x.event.externalId, x.state),
    ];
    expect(run('co1'), [('a', MeetingState.logged), ('b', MeetingState.maybe)]);
    expect(run('co2'), [('a', MeetingState.toLog), ('b', MeetingState.maybe)]);
    await m.unhide(source.eventList[2].logKey);
    await m.unmarkLogged('co1', source.eventList[0].logKey);
    expect(
      m.suggestions(tasks: const [], userId: 'me', companyId: 'co1').length,
      3,
    );
  });

  test('server calendar status unknown: nothing shows yet', () async {
    server.value = null;
    final m = model(FakeDeviceCalendar());
    await settle();
    expect(m.phase, MeetingsPhase.none);
    server.value = const CalendarConnection(connected: false);
    expect(m.phase, MeetingsPhase.teaser);
  });

  test('a grant from the teaser turns Show meetings on', () async {
    server.value = const CalendarConnection(connected: true, email: 'x@y.z');
    final m = model(FakeDeviceCalendar(calendarList: [_work]));
    await settle();
    await m.requestAccess();
    expect(DeviceMeetingsPrefs.decode(prefs.value).enabled, isTrue);
    expect(m.shown, isTrue);
  });

  test('a meeting across midnight is listed on its start day only', () async {
    final late = DeviceEvent(
      externalId: 'late',
      calendarId: 'work',
      title: 'late',
      start: DateTime(2026, 3, 16, 23),
      end: DateTime(2026, 3, 17, 0, 30),
      response: MeetingResponse.accepted,
    );
    final source = FakeDeviceCalendar(
      state: DeviceCalendarAccess.granted,
      calendarList: [_work],
      eventList: [late],
    );
    await prefs.set(const DeviceMeetingsPrefs(calendarsOn: {'work'}).encode());
    final m = model(source);
    await settle();
    await m.load(_day);
    expect(m.events, isEmpty);
    await m.load(Date(2026, 3, 16));
    expect(m.events.single.externalId, 'late');
  });

  test('a record naming a task made offline moves to its real id', () async {
    await record.set(
      const MeetingsRecord().withLogged('co1', 'k', 'tmp_9').encode(),
    );
    final source = FakeDeviceCalendar(
      state: DeviceCalendarAccess.granted,
      calendarList: [_work],
    );
    await prefs.set(const DeviceMeetingsPrefs(calendarsOn: {'work'}).encode());
    final m = model(source, resolve: (id) async => id == 'tmp_9' ? '42' : id);
    await settle();
    await m.load(_day);
    await settle();
    expect(MeetingsRecord.decode(record.value).loggedIn('co1'), {'k': '42'});
  });

  Future<DeviceMeetingsModel> granted({
    List<DeviceEvent>? events,
    Future<String> Function(String)? resolve,
    Future<List<Task>> Function(String, Iterable<String>)? lookUp,
    Stream<List<Task>> Function({
      required String companyId,
      required DateTime since,
      required String userId,
    })?
    watchOwn,
  }) async {
    await prefs.set(const DeviceMeetingsPrefs(calendarsOn: {'work'}).encode());
    final m = model(
      FakeDeviceCalendar(
        state: DeviceCalendarAccess.granted,
        calendarList: [_work],
        eventList: events ?? [_event('a', 'work', hour: 9)],
      ),
      resolve: resolve,
      lookUp: lookUp,
      watchOwn: watchOwn,
    );
    await settle();
    await m.load(_day, companyId: 'co1', userId: 'me');
    await settle();
    return m;
  }

  Task holding(String id, {bool deleted = false, String userId = 'me'}) =>
      emptyTask().copyWith(
        id: id,
        userId: userId,
        isDeleted: deleted,
        archivedAt: DateTime(2026, 3, 18),
        timeLog: [
          TimeEntry(
            start: DateTime(2026, 3, 17, 9),
            stop: DateTime(2026, 3, 17, 10),
          ),
        ],
      );

  test('an archived task keeps its logged meeting; a deleted one, or one '
      'gone from the cache, offers it again', () async {
    final key = _event('a', 'work', hour: 9).logKey;
    await record.set(
      const MeetingsRecord().withLogged('co1', key, 't1').encode(),
    );
    var mode = 'archived';
    final asked = <Set<String>>[];
    final m = await granted(
      lookUp: (company, ids) async {
        asked.add(ids.toSet());
        return [if (mode != 'gone') holding('t1', deleted: mode == 'deleted')];
      },
    );
    Future<List<MeetingState>> run() async {
      // The first read asks after the task the views don't list.
      m.suggestions(tasks: const [], userId: 'me', companyId: 'co1');
      await settle();
      return [
        for (final s in m.suggestions(
          tasks: const [],
          userId: 'me',
          companyId: 'co1',
        ))
          s.state,
      ];
    }

    expect(await run(), [MeetingState.logged]);
    expect(asked, [
      {'t1'},
    ]);
    mode = 'deleted';
    await m.refresh();
    expect(await run(), [MeetingState.toLog]);
    mode = 'gone';
    await m.refresh();
    expect(await run(), [MeetingState.toLog]);
  });

  test('an archived task\'s time still covers a meeting', () async {
    final m = await granted(
      watchOwn: ({required companyId, required since, required userId}) =>
          Stream.value([holding('t9')]),
    );
    expect(
      m
          .suggestions(tasks: const [], userId: 'me', companyId: 'co1')
          .single
          .state,
      MeetingState.covered,
    );
  });

  test('the server\'s last answer stands in when it can\'t be asked, and '
      'keeps its account\'s calendars off', () async {
    await record.set(
      const MeetingsRecord().withServer(true, 'me@gstudio.com').encode(),
    );
    server.value = null;
    final m = model(
      FakeDeviceCalendar(
        calendarList: [_work, _google],
        eventList: [_event('a', 'work'), _event('b', 'g')],
      ),
    );
    await settle();
    expect(m.serverCalendarKnown, isTrue);
    expect(m.shown, isFalse);
    await m.setShown(true);
    await m.requestAccess();
    expect(m.calendarsOn, {'work'});
  });

  test('the server\'s answer is kept with the account', () async {
    final m = model(FakeDeviceCalendar());
    server.value = const CalendarConnection(connected: true, email: 'x@y.z');
    await settle();
    final r = MeetingsRecord.decode(record.value);
    expect(r.serverConnected, isTrue);
    expect(r.serverEmail, 'x@y.z');
    expect(m.serverCalendarConnected, isTrue);
  });

  test('a tmp_ id is asked about once a session, and dropped once its '
      'create is gone', () async {
    await record.set(
      const MeetingsRecord()
          .withLogged('co1', 'k1', 'tmp_pending')
          .withLogged('co1', 'k2', 'tmp_gone')
          .encode(),
    );
    final asked = <String>[];
    final m = await granted(
      resolve: (id) async {
        asked.add(id);
        return id;
      },
      lookUp: (company, ids) async => [
        for (final id in ids)
          if (id == 'tmp_pending') holding(id),
      ],
    );
    await m.load(_day.addDays(1), companyId: 'co1', userId: 'me');
    await settle();
    expect(asked.where((id) => id == 'tmp_pending'), hasLength(1));
    expect(MeetingsRecord.decode(record.value).loggedIn('co1'), {
      'k1': 'tmp_pending',
    });
  });

  test('the same inputs give the same answer, computed once', () async {
    final m = await granted();
    final tasks = <Task>[];
    final a = m.suggestions(tasks: tasks, userId: 'me', companyId: 'co1');
    final b = m.suggestions(tasks: tasks, userId: 'me', companyId: 'co1');
    expect(identical(a, b), isTrue);
  });

  test('a covered meeting\'s minutes round as a logged one\'s', () {
    final e = _event('a', 'work', hour: 9);
    final t = emptyTask().copyWith(
      id: 'c',
      timeLog: [
        TimeEntry(
          start: DateTime(2026, 3, 17, 9),
          stop: DateTime(2026, 3, 17, 9, 25, 40),
        ),
      ],
    );
    final logged = meetingLoggedTo(
      MeetingSuggestion(e, MeetingState.covered),
      [(task: t, entry: t.timeLog.single)],
      [t],
    );
    expect(logged!.minutes, 26);
  });

  test('only the user\'s own entries cover a meeting', () {
    final mine = emptyTask().copyWith(id: 'a', assignedUserId: 'me');
    final theirs = emptyTask().copyWith(id: 'b', assignedUserId: 'them');
    final unassigned = emptyTask().copyWith(id: 'c', userId: 'me');
    final e = TimeEntry(start: _now, stop: _now);
    final own = DeviceMeetingsModel.ownRows([
      (task: mine, entry: e),
      (task: theirs, entry: e),
      (task: unassigned, entry: e),
    ], 'me');
    expect(own.map((r) => r.task.id), ['a', 'c']);
  });
}
