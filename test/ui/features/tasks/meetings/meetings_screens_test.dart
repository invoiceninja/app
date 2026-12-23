import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/calendar_connection_api_model.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/services/device_calendar.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart'
    show ActivityRecord, kAutoTimesheetsShipped;
import 'package:admin/domain/tasks/auto_timesheets_privacy.dart'
    show
        AutoTimesheetsConsent,
        kAutoTimesheetsConsentVersion,
        kDiscoveryDismissed;
import 'package:admin/domain/tasks/device_meetings.dart';
import 'package:admin/domain/tasks/device_meetings_prefs.dart';
import 'package:admin/ui/features/settings/widgets/meetings_settings_section.dart';
import 'package:admin/ui/features/sync/views/outbox_screen.dart'
    show isAlreadyLoggedMeeting;
import 'package:admin/ui/features/tasks/auto_timesheets/drafts_column.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/meetings_source.dart';
import 'package:admin/ui/features/tasks/meetings/meetings_views.dart'
    show MeetingsCard;
import 'package:admin/ui/features/tasks/views/task_calendar_screen.dart';
import 'package:admin/ui/features/tasks/views/task_daily_screen.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_lane.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/ui/core/utils/fab_clearance.dart' show kFabClearance;
import 'package:flutter/gestures.dart' show PointerDeviceKind;

import '../../../../_localization_helper.dart';

import '../../shell/_shell_test_helpers.dart';
import '_fake_device_calendar.dart';

/// Yesterday, so every meeting has ended.
final _y = DateTime.now().subtract(const Duration(days: 1));
final _day = Date(_y.year, _y.month, _y.day);
DateTime _at(int hour, [int minute = 0]) =>
    DateTime(_y.year, _y.month, _y.day, hour, minute);
int _s(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

const _work = DeviceCalendar(
  id: 'work',
  name: 'Work',
  account: 'me@studio.dev',
  kind: DeviceCalendarKind.work,
);

/// Its times carry milliseconds, as a calendar's may: the entry a log makes
/// is to the whole second, as the server keeps it.
DeviceEvent _kickoff() => DeviceEvent(
  externalId: 'kickoff',
  calendarId: 'work',
  title: 'Acme kickoff call',
  start: _at(10).add(const Duration(milliseconds: 500)),
  end: _at(11).add(const Duration(milliseconds: 250)),
  response: MeetingResponse.accepted,
  attendeeEmails: const ['a@acme.com', 'b@acme.com', 'c@acme.com'],
);

DeviceEvent _checkin() => DeviceEvent(
  externalId: 'checkin',
  calendarId: 'work',
  title: 'Globex check-in',
  start: _at(13),
  end: _at(13, 30),
  response: MeetingResponse.tentative,
  attendeeEmails: const ['x@globex.com'],
);

/// [serverStatus] is the server calendar's status as already read; null
/// leaves it to the screens, whose read fails here (the client is offline).
Future<ShellFixture> _fixture(
  WidgetTester tester,
  FakeDeviceCalendar calendar, {
  CalendarConnection? serverStatus = const CalendarConnection(connected: false),
  bool isHosted = true,
  List<String>? requests,
  bool answerStatus = false,
}) async {
  final fixture = await buildFixture(
    companies: [
      FakeCompany(id: 'co1', name: 'Co', isAdmin: true, isOwner: true),
    ],
    online: true,
    isHosted: isHosted,
    httpClient: MockClient((r) async {
      requests?.add(r.url.path);
      if (answerStatus && r.url.path.endsWith('/calendar_connection')) {
        return http.Response(
          '{"data":{"calendar_connection":{"connected":false}}}',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      throw http.ClientException('x');
    }),
  );
  addTearDown(fixture.dispose);
  fixture.services.deviceCalendar = calendar;
  fixture.services.calendarConnection.connectionState.value = serverStatus;
  await tester.pump();
  await tester.runAsync(() => fixture.services.auth.restore());
  return fixture;
}

Future<void> _seedClient(ShellFixture fixture) =>
    fixture.db.clientDao.upsertAll([
      ClientsCompanion.insert(
        id: 'c1',
        companyId: 'co1',
        updatedAt: 1,
        payload: jsonEncode({
          'id': 'c1',
          'name': 'Acme Corp',
          'settings': <String, dynamic>{},
          'contacts': [
            {'id': 'ct1', 'email': 'Pat@Acme.com'},
          ],
        }),
        name: 'Acme Corp',
        number: '',
        email: 'pat@acme.com',
        displayName: 'Acme Corp',
        balance: '0',
      ),
    ]);

Future<void> _seedTask(
  ShellFixture fixture,
  String id,
  String name, {
  String clientId = '',
  required String userId,
  List<(DateTime, DateTime)> log = const [],
}) => fixture.db.taskDao.upsert(
  TasksCompanion.insert(
    id: id,
    companyId: 'co1',
    updatedAt: 1,
    description: Value(name),
    payload: jsonEncode({
      'id': id,
      'description': name,
      'client_id': clientId,
      'assigned_user_id': userId,
      'user_id': userId,
      'updated_at': 1,
      'time_log': jsonEncode([
        for (final (a, b) in log) [_s(a), _s(b), '', true],
      ]),
    }),
  ),
);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 10));
}

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(400, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _granted(ShellFixture fixture) =>
    fixture.services.devicePrefs.write(
      DevicePrefKeys.deviceMeetings,
      const DeviceMeetingsPrefs(calendarsOn: {'work'}).encode(),
    );

void main() {
  testWidgets('the teaser asks nothing until Show meetings, then explains, '
      'asks once and opens Choose calendars', (tester) async {
    _phone(tester);
    final calendar = FakeDeviceCalendar(
      calendarList: [_work],
      eventList: [_kickoff()],
    );
    final fixture = await _fixture(tester, calendar);
    await tester.pumpWidget(
      wrapWithShell(fixture.services, TaskDailyScreen(focusDate: _day)),
    );
    await _settle(tester);
    expect(find.text('See meetings to log'), findsOneWidget);
    expect(calendar.requests, 0);

    await tester.tap(find.text('Show meetings'));
    await _settle(tester);
    expect(find.text('Suggests the client from who attended'), findsOneWidget);
    expect(calendar.requests, 0);

    await tester.tap(find.text('Continue'));
    await _settle(tester);
    expect(calendar.requests, 1);
    expect(find.text('Choose calendars'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Show meetings'));
    await _settle(tester);

    expect(find.text('See meetings to log'), findsNothing);
    expect(find.text('Meetings to log · 1'), findsOneWidget);
    expect(find.text('Acme kickoff call', findRichText: true), findsOneWidget);
    expect(find.text('3 people from acme.com'), findsOneWidget);
    await _unmount(tester);
  });

  testWidgets('the teaser\'s × hides it for good', (tester) async {
    _phone(tester);
    final fixture = await _fixture(tester, FakeDeviceCalendar());
    await tester.pumpWidget(
      wrapWithShell(fixture.services, TaskDailyScreen(focusDate: _day)),
    );
    await _settle(tester);
    await tester.tap(find.byTooltip('Dismiss'));
    await _settle(tester);
    expect(find.text('See meetings to log'), findsNothing);
    expect(
      DeviceMeetingsPrefs.decode(
        fixture.services.devicePrefs.read(DevicePrefKeys.deviceMeetings),
      ).teaserDismissed,
      isTrue,
    );
    await _unmount(tester);
  });

  testWidgets('refused: one line pointing at the settings, never asked again', (
    tester,
  ) async {
    _phone(tester);
    final calendar = FakeDeviceCalendar(state: DeviceCalendarAccess.denied);
    final fixture = await _fixture(tester, calendar);
    await tester.pumpWidget(
      wrapWithShell(fixture.services, TaskDailyScreen(focusDate: _day)),
    );
    await _settle(tester);
    expect(find.text('Calendar access is off'), findsOneWidget);
    expect(find.text('Open settings'), findsOneWidget);
    expect(calendar.requests, 0);
    await _unmount(tester);
  });

  testWidgets('Hide drops a meeting for this user, and Undo brings it back', (
    tester,
  ) async {
    _phone(tester);
    final calendar = FakeDeviceCalendar(
      state: DeviceCalendarAccess.granted,
      calendarList: [_work],
      eventList: [_kickoff(), _checkin()],
    );
    final fixture = await _fixture(tester, calendar);
    await tester.runAsync(() => _granted(fixture));
    await tester.pumpWidget(
      wrapWithShell(fixture.services, TaskDailyScreen(focusDate: _day)),
    );
    await _settle(tester);
    expect(find.text('Meetings to log · 2'), findsOneWidget);
    expect(find.text('MAYBE'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('Globex check-in, tentative')),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('Hide').last);
    await _settle(tester);
    expect(
      find.descendant(
        of: find.byType(MeetingsCard),
        matching: find.textContaining('Globex check-in', findRichText: true),
      ),
      findsNothing,
    );
    expect(find.text('Meetings to log · 1'), findsOneWidget);
    final toast = fixture.services.toasts.toasts.last;
    expect(toast.message, 'Hid Globex check-in');
    toast.action!.onPressed();
    await _settle(tester);
    expect(
      find.descendant(
        of: find.byType(MeetingsCard),
        matching: find.textContaining('Globex check-in', findRichText: true),
      ),
      findsOneWidget,
    );
    await _unmount(tester);
  });

  testWidgets('Log preselects the client the attendees point at and its last '
      'task, appends one entry with no meta, and ticks the meeting', (
    tester,
  ) async {
    _phone(tester);
    final calendar = FakeDeviceCalendar(
      state: DeviceCalendarAccess.granted,
      calendarList: [_work],
      eventList: [_kickoff()],
    );
    final fixture = await _fixture(tester, calendar);
    final me = fixture.services.auth.session.value!.userId;
    await tester.runAsync(() async {
      await _granted(fixture);
      await _seedClient(fixture);
      await _seedTask(
        fixture,
        't1',
        'Homepage redesign',
        clientId: 'c1',
        userId: me,
        log: [(_at(7), _at(8))],
      );
      await _seedTask(fixture, 't2', 'Other', userId: me);
    });
    await tester.pumpWidget(
      wrapWithShell(fixture.services, TaskDailyScreen(focusDate: _day)),
    );
    await _settle(tester);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Log'));
    await _settle(tester);

    expect(find.text('Log meeting'), findsOneWidget);
    expect(find.textContaining('Homepage redesign'), findsWidgets);
    expect(
      find.text(
        "Suggested because 3 attendees are from acme.com, one of Acme Corp's "
        'contact domains.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Log 1h'));
    await _settle(tester);

    final task = (await tester.runAsync(
      () => fixture.services.tasks.getByIds(companyId: 'co1', ids: ['t1']),
    ))!.single;
    expect(task.timeLog, hasLength(2));
    expect(task.timeLog.last.start, _at(10).toUtc());
    expect(task.timeLog.last.stop, _at(11).toUtc());
    expect(task.meta?.calendarEventId ?? '', isEmpty);
    final record = MeetingsRecord.decode(
      fixture.services.devicePrefs.read(DevicePrefKeys.deviceMeetingsRecord),
    );
    expect(record.loggedIn('co1'), {_kickoff().logKey: 't1'});
    expect(find.text('Logged to Homepage redesign · 1h'), findsOneWidget);
    expect(
      fixture.services.toasts.toasts.last.message,
      'Logged 1h on Homepage redesign',
    );
    await _unmount(tester);
  });

  testWidgets('A new task carries the meeting as meta.calendar_event_id', (
    tester,
  ) async {
    _phone(tester);
    final calendar = FakeDeviceCalendar(
      state: DeviceCalendarAccess.granted,
      calendarList: [_work],
      eventList: [_kickoff()],
    );
    final fixture = await _fixture(tester, calendar);
    await tester.runAsync(() => _granted(fixture));
    await tester.pumpWidget(
      wrapWithShell(fixture.services, TaskDailyScreen(focusDate: _day)),
    );
    await _settle(tester);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Log'));
    await _settle(tester);
    await tester.tap(find.text('A new task'));
    await _settle(tester);
    await tester.tap(find.text('Log 1h'));
    await _settle(tester);

    final tasks = await tester.runAsync(
      () => fixture.services.tasks.watchAllActive(companyId: 'co1').first,
    );
    final made = tasks!.singleWhere(
      (t) => t.meta?.calendarEventId == _kickoff().logKey,
    );
    expect(made.timeLog.single.start, _at(10).toUtc());
    expect(
      MeetingsRecord.decode(
        fixture.services.devicePrefs.read(DevicePrefKeys.deviceMeetingsRecord),
      ).loggedIn('co1')[_kickoff().logKey],
      made.id,
    );
    await _unmount(tester);
  });

  testWidgets('the timeline draws a meeting to log as a suggestion with Log '
      'and Hide as screen-reader actions', (tester) async {
    tester.view.physicalSize = const Size(1500, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final calendar = FakeDeviceCalendar(
      state: DeviceCalendarAccess.granted,
      calendarList: [_work],
      eventList: [_kickoff()],
    );
    final fixture = await _fixture(tester, calendar);
    await tester.runAsync(() async {
      await _granted(fixture);
      await fixture.services.devicePrefs.write(
        DevicePrefKeys.timeViewLayouts,
        'daily:timeline',
      );
    });
    await tester.pumpWidget(
      wrapWithShell(fixture.services, TaskDailyScreen(focusDate: _day)),
    );
    await _settle(tester);
    final key = ValueKey('suggestion-${_kickoff().logKey}');
    expect(find.byKey(key), findsOneWidget);
    final node = tester.getSemantics(
      find
          .descendant(of: find.byKey(key), matching: find.byType(Semantics))
          .first,
    );
    expect(node.label, contains('Acme kickoff call'));
    expect(node.label, contains('from your calendar'));
    final actions = node.getSemanticsData().customSemanticsActionIds ?? [];
    expect(actions, hasLength(2));
    expect(find.textContaining('1 meeting to log'), findsOneWidget);
    await _unmount(tester);
  });

  testWidgets('Device Settings: the switch, the calendars and the access', (
    tester,
  ) async {
    _phone(tester);
    final calendar = FakeDeviceCalendar(
      state: DeviceCalendarAccess.granted,
      calendarList: [
        _work,
        const DeviceCalendar(id: 'home', name: 'Home', account: 'iCloud'),
      ],
    );
    final fixture = await _fixture(tester, calendar);
    await tester.runAsync(() => _granted(fixture));
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        const SingleChildScrollView(child: MeetingsSettingsSection()),
      ),
    );
    await _settle(tester);
    expect(find.text('Meetings from your calendar'), findsOneWidget);
    expect(find.text('Work · 1 of 2 on'), findsOneWidget);
    expect(find.text('Allowed'), findsOneWidget);

    await tester.tap(find.byKey(const Key('meetings_shown')));
    await _settle(tester);
    expect(
      DeviceMeetingsPrefs.decode(
        fixture.services.devicePrefs.read(DevicePrefKeys.deviceMeetings),
      ).enabled,
      isFalse,
    );
    expect(find.text('Calendar access'), findsNothing);
    // Settings search finds only what the card draws: no rows with the
    // switch off.
    expect(meetingsSettingsShown(), isTrue);
    expect(meetingsSettingsRowsShown(), isFalse);
    await _unmount(tester);
  });

  testWidgets('automatic timesheets\' switch explains and asks once, then is '
      'Show meetings to log itself; refused, it opens the system\'s '
      'settings', (tester) async {
    _phone(tester);
    final calendar = FakeDeviceCalendar(calendarList: [_work]);
    final fixture = await _fixture(tester, calendar);
    Future<void> open() async {
      await tester.pumpWidget(
        wrapWithShell(
          fixture.services,
          MeetingsSource(builder: (_, control) => Center(child: control)),
        ),
      );
      await _settle(tester);
    }

    final toggle = find.byKey(const Key('auto_timesheets_meetings_switch'));
    bool on() => tester.widget<Switch>(toggle).value;
    await open();
    expect(on(), isFalse);
    await tester.tap(toggle);
    await _settle(tester);
    expect(calendar.requests, 0);
    await tester.tap(find.text('Continue'));
    await _settle(tester);
    expect(calendar.requests, 1);
    await tester.tap(find.widgetWithText(FilledButton, 'Show meetings'));
    await _settle(tester);
    expect(on(), isTrue);
    await tester.tap(toggle);
    await _settle(tester);
    expect(on(), isFalse);
    expect(
      DeviceMeetingsPrefs.decode(
        fixture.services.devicePrefs.read(DevicePrefKeys.deviceMeetings),
      ).enabled,
      isFalse,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    calendar.state = DeviceCalendarAccess.denied;
    await open();
    expect(toggle, findsNothing);
    expect(
      find.byKey(const Key('auto_timesheets_meetings_settings')),
      findsOneWidget,
    );
    await _unmount(tester);
  });

  testWidgets('no device calendar: no card in Device Settings', (tester) async {
    _phone(tester);
    final fixture = await _fixture(
      tester,
      FakeDeviceCalendar(available: false),
    );
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        const SingleChildScrollView(child: MeetingsSettingsSection()),
      ),
    );
    await _settle(tester);
    expect(find.text('Meetings from your calendar'), findsNothing);
    await _unmount(tester);
  });

  testWidgets('access restricted: no card, and settings search finds none of '
      'it', (tester) async {
    _phone(tester);
    meetingsSearchState = null;
    addTearDown(() => meetingsSearchState = null);
    final fixture = await _fixture(
      tester,
      FakeDeviceCalendar(state: DeviceCalendarAccess.restricted),
    );
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        const SingleChildScrollView(child: MeetingsSettingsSection()),
      ),
    );
    await _settle(tester);
    expect(find.text('Meetings from your calendar'), findsNothing);
    expect(meetingsSettingsShown(), isFalse);
    expect(meetingsSettingsRowsShown(), isFalse);
    await _unmount(tester);
  });

  testWidgets('Undo after a log takes the entry off and offers the meeting '
      'again; after a new task it archives that task', (tester) async {
    _phone(tester);
    final calendar = FakeDeviceCalendar(
      state: DeviceCalendarAccess.granted,
      calendarList: [_work],
      eventList: [_kickoff()],
    );
    final fixture = await _fixture(tester, calendar);
    await tester.runAsync(() => _granted(fixture));
    await tester.pumpWidget(
      wrapWithShell(fixture.services, TaskDailyScreen(focusDate: _day)),
    );
    await _settle(tester);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Log'));
    await _settle(tester);
    await tester.tap(find.text('A new task'));
    await _settle(tester);
    await tester.tap(find.text('Log 1h'));
    await _settle(tester);
    final made = (await tester.runAsync(
      () => fixture.services.tasks.watchAllActive(companyId: 'co1').first,
    ))!.single;
    expect(made.timeLog, hasLength(1));

    fixture.services.toasts.toasts.last.action!.onPressed();
    await _settle(tester);
    final after = (await tester.runAsync(
      () => fixture.services.tasks.getByIds(companyId: 'co1', ids: [made.id]),
    ))!.single;
    expect(after.timeLog, isEmpty);
    expect(after.archivedAt, isNotNull);
    expect(
      MeetingsRecord.decode(
        fixture.services.devicePrefs.read(DevicePrefKeys.deviceMeetingsRecord),
      ).loggedIn('co1'),
      isEmpty,
    );
    expect(find.text('Meetings to log · 1'), findsOneWidget);
    await _unmount(tester);
  });

  testWidgets('a drag across a suggestion still draws time on the lane', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1500, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final calendar = FakeDeviceCalendar(
      state: DeviceCalendarAccess.granted,
      calendarList: [_work],
      eventList: [_kickoff()],
    );
    final fixture = await _fixture(tester, calendar);
    await tester.runAsync(() async {
      await _granted(fixture);
      await fixture.services.devicePrefs.write(
        DevicePrefKeys.timeViewLayouts,
        'daily:timeline',
      );
    });
    await tester.pumpWidget(
      wrapWithShell(fixture.services, TaskDailyScreen(focusDate: _day)),
    );
    await _settle(tester);
    final box = find.byKey(ValueKey('suggestion-${_kickoff().logKey}'));
    final from = tester.getCenter(box) + const Offset(-200, 0);
    final gesture = await tester.startGesture(
      from,
      kind: PointerDeviceKind.mouse,
    );
    for (var i = 1; i <= 6; i++) {
      await gesture.moveTo(from + Offset(0, i * 20.0));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await gesture.up();
    await _settle(tester);
    expect(find.text('New entry'), findsOneWidget);
    expect(find.text('Log meeting'), findsNothing);
    await _unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('a suggestion fits a narrow Week column without overflowing', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final suggestion = LaneSuggestion(
      key: 'k',
      day: _day,
      startMinute: 600,
      endMinute: 660,
      title: 'Acme kickoff call with a long title',
      range: '10:00 – 11:00 AM · 1h',
      who: '3 people from acme.com',
      semantics: 'Acme kickoff call',
      logLabel: 'Log 1h',
      onLog: (_) {},
      onHide: () {},
      maybe: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.light().copyWith(
          extensions: <ThemeExtension<dynamic>>[InTheme.light],
        ),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(
          body: TimelineLane(
            days: [for (var i = 0; i < 7; i++) _day.addDays(i - 3)],
            tasks: const [],
            canEdit: (_) => false,
            onCommit: (_, _, _) async {},
            onOpen: (_) {},
            maxColumns: 2,
            suggestions: [suggestion],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('Acme kickoff call with a long title'), findsOneWidget);
    // The times move to line 2 in a narrow column; Maybe stays, as an icon.
    expect(find.text('10:00 – 11:00 AM · 1h'), findsOneWidget);
    expect(find.byIcon(Icons.help_outline), findsOneWidget);
    // Its word shows over the meeting, the look still ignoring the pointer.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(
      location: tester.getCenter(find.byKey(const ValueKey('suggestion-k'))),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Maybe'), findsOneWidget);
    await mouse.removePointer();
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('the Week has the teaser too, above its lane', (tester) async {
    tester.view.physicalSize = const Size(1500, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = await _fixture(tester, FakeDeviceCalendar());
    await tester.runAsync(
      () => fixture.services.devicePrefs.write(
        DevicePrefKeys.timeViewLayouts,
        'calendar:week',
      ),
    );
    await tester.pumpWidget(
      wrapWithShell(fixture.services, const TaskCalendarScreen()),
    );
    await _settle(tester);
    expect(find.byType(TimelineLane), findsOneWidget);
    expect(find.text('See meetings to log'), findsOneWidget);
    await _unmount(tester);
  });

  testWidgets('the Day lane keeps its State when the teaser goes, and a '
      'desktop teaser says one click', (tester) async {
    tester.view.physicalSize = const Size(1500, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = await _fixture(tester, FakeDeviceCalendar());
    await tester.runAsync(() async {
      final prefs = fixture.services.devicePrefs;
      await prefs.write(DevicePrefKeys.timeViewLayouts, 'daily:timeline');
      // It waits while automatic timesheets is offered (below).
      await prefs.write(
        DevicePrefKeys.autoTimesheetsDiscoveryHidden,
        kDiscoveryDismissed,
      );
    });
    await tester.pumpWidget(
      wrapWithShell(fixture.services, TaskDailyScreen(focusDate: _day)),
    );
    await _settle(tester);
    expect(
      find.textContaining('in one click', findRichText: true),
      findsOneWidget,
    );
    final lane = tester.state(find.byType(TimelineLane));
    await tester.tap(find.byTooltip('Dismiss'));
    await _settle(tester);
    expect(find.text('See meetings to log'), findsNothing);
    expect(tester.state(find.byType(TimelineLane)), same(lane));
    await _unmount(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  for (final (layout, height) in [
    ('timeline', 1000.0),
    ('list', 1000.0),
    // Too short for the offer and Time check together.
    ('timeline', 700.0),
  ]) {
    testWidgets(
      'the teaser waits while automatic timesheets is offered beside the '
      '$layout, and comes at its Not now ($height px)',
      (tester) async {
        tester.view.physicalSize = Size(1500, height);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final fixture = await _fixture(tester, FakeDeviceCalendar());
        await tester.runAsync(
          () => fixture.services.devicePrefs.write(
            DevicePrefKeys.timeViewLayouts,
            'daily:$layout',
          ),
        );
        await tester.pumpWidget(
          wrapWithShell(fixture.services, TaskDailyScreen(focusDate: _day)),
        );
        await _settle(tester);
        final notNow = find.byKey(const Key('auto_timesheets_not_now'));
        expect(notNow, findsOneWidget);
        expect(find.text('See meetings to log'), findsNothing);
        // The card scrolls, and the test font is taller than the app's.
        await tester.ensureVisible(notNow);
        await tester.pump();
        await tester.tap(notNow);
        await _settle(tester);
        expect(notNow, findsNothing);
        expect(find.text('See meetings to log'), findsOneWidget);
        await _unmount(tester);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
      skip: !kAutoTimesheetsShipped,
    );
  }

  group('with automatic timesheets agreed to', () {
    final notNow = find.byKey(const Key('auto_timesheets_not_now'));
    final teaser = find.text('See meetings to log');
    final agreed = AutoTimesheetsConsent(
      version: kAutoTimesheetsConsentVersion,
      at: _at(8),
    ).encode();

    Future<ShellFixture> open(WidgetTester tester, String layout) async {
      tester.view.physicalSize = const Size(1500, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final fixture = await _fixture(tester, FakeDeviceCalendar());
      await tester.runAsync(
        () => fixture.services.devicePrefs.write(
          DevicePrefKeys.timeViewLayouts,
          'daily:$layout',
        ),
      );
      return fixture;
    }

    Future<void> show(WidgetTester tester, ShellFixture fixture) async {
      await tester.pumpWidget(
        wrapWithShell(fixture.services, TaskDailyScreen(focusDate: _day)),
      );
      await _settle(tester);
    }

    for (final layout in ['timeline', 'list']) {
      testWidgets('the teaser does not wait beside drafts, which leave no room '
          'for the offer ($layout)', (tester) async {
        final fixture = await open(tester, layout);
        await tester.runAsync(
          () => fixture.db.activityRecordsDao.insertAll([
            ActivityRecord(
              appId: 'com.figma.Desktop',
              appName: 'Figma',
              title: 'Homepage redesign',
              start: _at(9),
              end: _at(10),
              gaps: const [],
            ),
          ]),
        );
        await show(tester, fixture);
        expect(notNow, findsOneWidget);
        expect(teaser, findsNothing);
        await tester.runAsync(
          () => fixture.services.autoTimesheetsConsent.set(agreed),
        );
        await _settle(tester);
        await _settle(tester);
        expect(find.byType(DraftsColumn), findsOneWidget);
        expect(notNow, findsNothing);
        expect(teaser, findsOneWidget);
        await _unmount(tester);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('the teaser follows recording turned on and off ($layout)', (
        tester,
      ) async {
        final fixture = await open(tester, layout);
        Future<void> record(bool on) async {
          await tester.runAsync(
            () => fixture.services.autoTimesheetsRecording.set(on),
          );
          await _settle(tester);
        }

        await tester.runAsync(
          () => fixture.services.autoTimesheetsConsent.set(agreed),
        );
        await show(tester, fixture);
        expect(notNow, findsOneWidget);
        expect(teaser, findsNothing);
        await record(true);
        expect(notNow, findsNothing);
        expect(teaser, findsOneWidget);
        await record(false);
        expect(notNow, findsOneWidget);
        expect(teaser, findsNothing);
        await _unmount(tester);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
    }
  }, skip: !kAutoTimesheetsShipped);

  testWidgets('the phone card is the Day list\'s first item, scrolling with '
      'the entries', (tester) async {
    _phone(tester);
    final calendar = FakeDeviceCalendar(
      state: DeviceCalendarAccess.granted,
      calendarList: [_work],
      eventList: [_kickoff()],
    );
    final fixture = await _fixture(tester, calendar);
    final me = fixture.services.auth.session.value!.userId;
    await tester.runAsync(() async {
      await _granted(fixture);
      await _seedTask(
        fixture,
        't1',
        'Site survey',
        userId: me,
        log: [(_at(8), _at(8, 45))],
      );
    });
    await tester.pumpWidget(
      wrapWithShell(fixture.services, TaskDailyScreen(focusDate: _day)),
    );
    await _settle(tester);
    // Its own card above the entries' panel, in the one scroll.
    expect(
      find.descendant(
        of: find.byType(CustomScrollView),
        matching: find.byType(MeetingsCard),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(DecoratedSliver),
        matching: find.byType(MeetingsCard),
      ),
      findsNothing,
    );
    await _unmount(tester);
  });

  testWidgets('a hosted server calendar not read yet (offline): nothing '
      'shows, as a connected one may be there', (tester) async {
    _phone(tester);
    final fixture = await _fixture(
      tester,
      FakeDeviceCalendar(),
      serverStatus: null,
    );
    await tester.pumpWidget(
      wrapWithShell(fixture.services, TaskDailyScreen(focusDate: _day)),
    );
    await _settle(tester);
    expect(find.text('See meetings to log'), findsNothing);
    expect(fixture.services.calendarConnection.connectionState.value, isNull);
    await _unmount(tester);
  });

  testWidgets('self-hosted: no status request, and no server calendar to '
      'double up', (tester) async {
    _phone(tester);
    final requests = <String>[];
    final fixture = await _fixture(
      tester,
      FakeDeviceCalendar(),
      serverStatus: null,
      isHosted: false,
      requests: requests,
    );
    await tester.pumpWidget(
      wrapWithShell(fixture.services, TaskDailyScreen(focusDate: _day)),
    );
    await _settle(tester);
    expect(find.text('See meetings to log'), findsOneWidget);
    expect(requests.where((p) => p.contains('calendar_connection')), isEmpty);
    await _unmount(tester);
  });

  testWidgets('the server calendar is asked once, shared, and not again '
      'while fresh', (tester) async {
    _phone(tester);
    final requests = <String>[];
    final fixture = await _fixture(
      tester,
      FakeDeviceCalendar(),
      serverStatus: null,
      requests: requests,
      answerStatus: true,
    );
    int asked() =>
        requests.where((p) => p.endsWith('/calendar_connection')).length;
    final repo = fixture.services.calendarConnection;
    await tester.runAsync(() => Future.wait([repo.status(), repo.status()]));
    expect(asked(), 1);
    for (var i = 0; i < 2; i++) {
      await tester.pumpWidget(
        wrapWithShell(fixture.services, TaskDailyScreen(focusDate: _day)),
      );
      await _settle(tester);
      await _unmount(tester);
    }
    expect(asked(), 1);
  });

  testWidgets('the Day list keeps its scroll view and place when the '
      'meetings card goes, and the panel pays the safe inset once', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 700);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(bottom: 34);
    addTearDown(tester.view.reset);
    final fixture = await _fixture(tester, FakeDeviceCalendar());
    final me = fixture.services.auth.session.value!.userId;
    await tester.runAsync(() async {
      for (var i = 0; i < 12; i++) {
        await _seedTask(
          fixture,
          't$i',
          'Task $i',
          userId: me,
          log: [(_at(7, i * 4), _at(7, i * 4 + 3))],
        );
      }
    });
    await tester.pumpWidget(
      wrapWithShell(fixture.services, TaskDailyScreen(focusDate: _day)),
    );
    await _settle(tester);
    expect(find.text('See meetings to log'), findsOneWidget);
    final scroll = find.byType(CustomScrollView);
    final state = tester.state<ScrollableState>(
      find.descendant(of: scroll, matching: find.byType(Scrollable)),
    );
    await tester.drag(scroll, const Offset(0, -200));
    await _settle(tester);
    expect(state.position.pixels, greaterThan(0));
    await tester.runAsync(
      () => fixture.services.deviceMeetingsPref.set(
        const DeviceMeetingsPrefs(teaserDismissed: true).encode(),
      ),
    );
    await _settle(tester);
    expect(find.text('See meetings to log'), findsNothing);
    expect(
      tester.state<ScrollableState>(
        find.descendant(of: scroll, matching: find.byType(Scrollable)),
      ),
      same(state),
    );
    expect(state.position.pixels, greaterThan(0));
    // A long day's panel ends the `+`'s clearance past its last row: the
    // FAB and the safe inset, paid once, for on a phone the panel runs to the
    // bottom of the screen and has no margin to pay it.
    await tester.drag(scroll, const Offset(0, -3000));
    await _settle(tester);
    expect(
      tester.getSize(find.byKey(const ValueKey('daily-entries-foot'))).height,
      kFabClearance + InSpacing.sm + 34,
    );
    await _unmount(tester);
  });

  testWidgets("a short Day list's panel still reaches the pane's foot", (
    tester,
  ) async {
    _phone(tester);
    final fixture = await _fixture(tester, FakeDeviceCalendar());
    final me = fixture.services.auth.session.value!.userId;
    await tester.runAsync(
      () => _seedTask(
        fixture,
        't1',
        'Site survey',
        userId: me,
        log: [(_at(8), _at(8, 45))],
      ),
    );
    await tester.pumpWidget(
      wrapWithShell(fixture.services, TaskDailyScreen(focusDate: _day)),
    );
    await _settle(tester);
    final scroll = tester.getRect(find.byType(CustomScrollView));
    final foot = tester.getRect(
      find.byKey(const ValueKey('daily-entries-foot')),
    );
    expect(scroll.bottom - foot.bottom, moreOrLessEquals(0));
    // Its first row's ink is clipped to the rounded corner.
    expect(
      find.ancestor(
        of: find.text('Site survey'),
        matching: find.byType(ClipRRect),
      ),
      findsWidgets,
    );
    await _unmount(tester);
  });

  testWidgets('a short meeting gets Log and Hide on hover, and a narrow '
      'column keeps its Maybe mark', (tester) async {
    tester.view.physicalSize = const Size(900, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    LaneSuggestion suggestion(String key, int from, int to, Date day) =>
        LaneSuggestion(
          key: key,
          day: day,
          startMinute: from,
          endMinute: to,
          title: 'Standup',
          range: '9:00 – 9:15 AM · 15m',
          who: '',
          semantics: 'Standup',
          logLabel: 'Log 15m',
          onLog: (_) {},
          onHide: () {},
          maybe: true,
        );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.light().copyWith(
          extensions: <ThemeExtension<dynamic>>[InTheme.light],
        ),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(
          body: TimelineLane(
            days: [_day],
            tasks: const [],
            canEdit: (_) => false,
            onCommit: (_, _, _) async {},
            onOpen: (_) {},
            suggestions: [suggestion('short', 540, 555, _day)],
          ),
        ),
      ),
    );
    await tester.pump();
    final at = tester.getCenter(find.byKey(const ValueKey('suggestion-short')));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: at);
    await tester.pump();
    expect(find.byTooltip('Log 15m'), findsOneWidget);
    expect(find.byTooltip('Hide'), findsOneWidget);
    await mouse.removePointer();
  });

  testWidgets('the reason highlights the client token, not the first match '
      'of its name', (tester) async {
    _phone(tester);
    final calendar = FakeDeviceCalendar(
      state: DeviceCalendarAccess.granted,
      calendarList: [_work],
      eventList: [_kickoff()],
    );
    final fixture = await _fixture(tester, calendar);
    await tester.runAsync(() async {
      await _granted(fixture);
      await fixture.db.clientDao.upsertAll([
        ClientsCompanion.insert(
          id: 'c1',
          companyId: 'co1',
          updatedAt: 1,
          payload: jsonEncode({
            'id': 'c1',
            'name': 'acme',
            'contacts': [
              {'email': 'pat@acme.com'},
            ],
          }),
          name: 'acme',
          number: '',
          email: '',
          displayName: 'acme',
          balance: '0',
        ),
      ]);
    });
    await tester.pumpWidget(
      wrapWithShell(fixture.services, TaskDailyScreen(focusDate: _day)),
    );
    await _settle(tester);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Log'));
    await _settle(tester);
    final rich = tester
        .widgetList<RichText>(find.byType(RichText))
        .map((r) => r.text)
        .whereType<TextSpan>()
        .firstWhere((t) => t.toPlainText().startsWith('Suggested because'));
    final spans = <TextSpan>[];
    rich.visitChildren((s) {
      if (s is TextSpan && s.text != null) spans.add(s);
      return true;
    });
    final highlighted = spans.where(
      (s) => s.style?.fontWeight == FontWeight.w600,
    );
    expect(highlighted.single.text, 'acme');
    // It is the token after "one of", not the "acme" in acme.com.
    final i = spans.indexOf(highlighted.single);
    expect(spans[i - 1].text, endsWith('one of '));
    await _unmount(tester);
  });

  test('a task the server refused for its meeting reads Already logged', () {
    expect(
      isAlreadyLoggedMeeting(
        state: 'dead',
        entityType: 'task',
        fieldErrors: const {
          'meta.calendar_event_id': ['A task already exists'],
        },
      ),
      isTrue,
    );
    expect(
      isAlreadyLoggedMeeting(
        state: 'dead',
        entityType: 'task',
        fieldErrors: const {
          'description': ['required'],
        },
      ),
      isFalse,
    );
    expect(
      isAlreadyLoggedMeeting(
        state: 'pending',
        entityType: 'task',
        fieldErrors: const {
          'meta.calendar_event_id': ['x'],
        },
      ),
      isFalse,
    );
  });
}
