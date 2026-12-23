import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/domain/tasks/auto_timesheets_privacy.dart'
    show kDiscoveryDismissed;
import 'package:admin/domain/tasks/time_check_prefs.dart';
import 'package:admin/ui/features/settings/widgets/time_tracking_section.dart';
import 'package:admin/ui/core/list/entity_create_fab.dart';
import 'package:admin/ui/features/tasks/time_check/time_check_screen.dart';
import 'package:admin/ui/features/tasks/time_check/time_check_views.dart';
import 'package:admin/ui/features/tasks/views/task_calendar_screen.dart';
import 'package:admin/ui/features/tasks/views/task_daily_screen.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_lane.dart';

import '../../shell/_shell_test_helpers.dart';

/// Two days ago, so every entry is finished and inside the last 14 days.
final _day = DateTime.now().subtract(const Duration(days: 2));
DateTime _at(int hour, [int minute = 0]) =>
    DateTime(_day.year, _day.month, _day.day, hour, minute);
int _s(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

Future<ShellFixture> _fixture(
  WidgetTester tester, {
  Map<String, dynamic> settings = const {},
}) async {
  final fixture = await buildFixture(
    companies: [
      FakeCompany(
        id: 'co1',
        name: 'Co',
        isAdmin: true,
        isOwner: true,
        settings: settings,
      ),
    ],
    online: true,
    httpClient: MockClient((_) async => throw http.ClientException('x')),
  );
  addTearDown(fixture.dispose);
  await tester.pump();
  await tester.runAsync(() async {
    await fixture.db.userSettingsDao.upsert(
      const UserSettingsCompanion(
        companyId: Value('co1'),
        userId: Value('me'),
        tableColumnsJson: Value('{}'),
        extraJson: Value('{}'),
        updatedAt: Value(0),
      ),
    );
    await fixture.services.auth.restore();
  });
  return fixture;
}

Future<void> _seed(
  ShellFixture fixture,
  String id,
  String name,
  List<(DateTime, DateTime)> log, {
  String invoiceId = '',
}) => fixture.db.taskDao.upsert(
  TasksCompanion.insert(
    id: id,
    companyId: 'co1',
    updatedAt: 1,
    description: Value(name),
    payload: jsonEncode({
      'id': id,
      'description': name,
      'assigned_user_id': 'me',
      'invoice_id': invoiceId,
      'updated_at': 1,
      'time_log': jsonEncode([
        for (final (a, b) in log) [_s(a), _s(b), '', true],
      ]),
    }),
  ),
);

Future<List<TimeEntry>> _log(ShellFixture fixture, String id) async =>
    (await fixture.services.tasks.getByIds(
      companyId: 'co1',
      ids: [id],
    )).single.timeLog;

/// Unmounts, so the Drift watches and the toasts' timers end in the test.
Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 10));
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  setUp(() => debugTimeCheckShown = true);
  tearDown(() => debugTimeCheckShown = false);

  testWidgets('an overlap offers both sides; a fix saves, Undo puts it back', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = await _fixture(tester);
    await tester.runAsync(() async {
      await _seed(fixture, 't1', 'Design', [(_at(10), _at(12))]);
      await _seed(fixture, 't2', 'Review', [(_at(11), _at(13))]);
      // Beside a real entry: a task's only one offers no Delete.
      await _seed(fixture, 't3', 'Quote', [
        (_at(15), _at(15)),
        (_at(16), _at(17)),
      ]);
    });
    await tester.pumpWidget(
      wrapWithShell(fixture.services, const TimeCheckScreen()),
    );
    await _settle(tester);

    expect(find.text('2 to check'), findsOneWidget);
    expect(find.text('Overlap · 1h'), findsOneWidget);
    expect(find.text('Design and Review'), findsOneWidget);
    expect(find.text('End Design at 11:00 AM'), findsOneWidget);
    expect(find.text('Start Review at 12:00 PM'), findsOneWidget);
    expect(find.text('Empty entry'), findsOneWidget);
    expect(find.text('Delete entry'), findsOneWidget);
    expect(
      find.bySemanticsLabel('End Design at 11:00 AM, leaving 1h'),
      findsOneWidget,
    );

    await tester.tap(find.text('End Design at 11:00 AM'));
    await _settle(tester);
    var log = await tester.runAsync(() => _log(fixture, 't1'));
    expect(log!.single.stop, _at(11).toUtc());
    expect(find.text('Design now ends at 11:00 AM'), findsOneWidget);
    // Fixed: the overlap is gone, the empty entry is left.
    expect(find.text('Overlap · 1h'), findsNothing);
    expect(find.text('1 to check'), findsOneWidget);

    final toast = fixture.services.toasts.toasts.last;
    expect(toast.action?.label, 'Undo');
    toast.action!.onPressed();
    await _settle(tester);
    log = await tester.runAsync(() => _log(fixture, 't1'));
    expect(log!.single.stop, _at(12).toUtc());
    expect(find.text('Overlap · 1h'), findsOneWidget);
    await _unmount(tester);
  });

  testWidgets("after a second fix the first toast's Undo still puts its own "
      'back', (tester) async {
    tester.view.physicalSize = const Size(900, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = await _fixture(tester);
    await tester.runAsync(() async {
      await _seed(fixture, 't1', 'Design', [
        (_at(8), _at(8)),
        (_at(10), _at(10)),
      ]);
      await _seed(fixture, 't2', 'Review', [
        (_at(15), _at(15)),
        (_at(17), _at(18)),
      ]);
    });
    await tester.pumpWidget(
      wrapWithShell(fixture.services, const TimeCheckScreen()),
    );
    await _settle(tester);
    expect(find.text('Delete entry'), findsNWidgets(3));
    await tester.tap(find.text('Delete entry').first);
    await _settle(tester);
    await tester.tap(find.text('Delete entry').last);
    await _settle(tester);
    final toasts = fixture.services.toasts;
    expect(toasts.toasts, hasLength(2));
    toasts.toasts.first.action!.onPressed();
    await _settle(tester);
    var design = await tester.runAsync(() => _log(fixture, 't1'));
    final review = await tester.runAsync(() => _log(fixture, 't2'));
    expect((design!.length, review!.length), (2, 1));

    await _unmount(tester);
  });

  testWidgets('a later fix on the same task takes the earlier toast away', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = await _fixture(tester);
    await tester.runAsync(() async {
      await _seed(fixture, 't1', 'Design', [
        (_at(8), _at(8)),
        (_at(10), _at(12)),
      ]);
      await _seed(fixture, 't2', 'Review', [(_at(11), _at(13))]);
    });
    await tester.pumpWidget(
      wrapWithShell(fixture.services, const TimeCheckScreen()),
    );
    await _settle(tester);
    await tester.tap(find.text('Delete entry'));
    await _settle(tester);
    await tester.tap(find.text('End Design at 11:00 AM'));
    await _settle(tester);
    final toast = fixture.services.toasts.toasts.single;
    expect(toast.message, 'Design now ends at 11:00 AM');
    toast.action!.onPressed();
    await _settle(tester);
    final log = await tester.runAsync(() => _log(fixture, 't1'));
    expect(log!.single.stop, _at(12).toUtc());
    await _unmount(tester);
  });

  testWidgets('a company that rounds task time: no one-tap fix, the entry '
      'opens instead', (tester) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = await _fixture(
      tester,
      settings: const {'task_round_to_nearest': 900, 'task_round_up': true},
    );
    await tester.runAsync(() async {
      await _seed(fixture, 't1', 'Design', [(_at(10), _at(12))]);
      await _seed(fixture, 't2', 'Review', [(_at(11), _at(13))]);
    });
    await tester.pumpWidget(
      wrapWithShell(fixture.services, const TimeCheckScreen()),
    );
    await _settle(tester);
    expect(find.text('Overlap · 1h'), findsOneWidget);
    expect(find.textContaining('End Design'), findsNothing);
    expect(find.textContaining('Start Review'), findsNothing);
    expect(find.byKey(const Key('time_check_open_entry')), findsOneWidget);
    await _unmount(tester);
  });

  testWidgets('rounding turned on while the screen is open: the tap changes '
      'nothing, and the fix gives way to Open entry', (tester) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = await _fixture(tester);
    await tester.runAsync(() async {
      await _seed(fixture, 't1', 'Design', [(_at(10), _at(12))]);
      await _seed(fixture, 't2', 'Review', [(_at(11), _at(13))]);
    });
    await tester.pumpWidget(
      wrapWithShell(fixture.services, const TimeCheckScreen()),
    );
    await _settle(tester);
    final fix = find.text('End Design at 11:00 AM');
    expect(fix, findsOneWidget);
    await tester.runAsync(() async {
      final db = fixture.db;
      await (db.update(db.companies)..where((c) => c.id.equals('co1'))).write(
        CompaniesCompanion(
          settings: Value(
            jsonEncode({'task_round_to_nearest': 900, 'task_round_up': true}),
          ),
        ),
      );
    });
    await _settle(tester);
    expect(fix, findsOneWidget, reason: 'not asked again until the tap');
    await tester.tap(fix);
    await _settle(tester);
    final log = await tester.runAsync(() => _log(fixture, 't1'));
    expect(log!.single.stop, _at(12).toUtc());
    expect(fixture.services.toasts.toasts, isEmpty);
    expect(fix, findsNothing);
    expect(find.byKey(const Key('time_check_open_entry')), findsOneWidget);
    await _unmount(tester);
  });

  testWidgets('Looks right hides an issue until Undo or Show again', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = await _fixture(tester);
    await tester.runAsync(
      () => _seed(fixture, 't3', 'Quote', [(_at(15), _at(15))]),
    );
    await tester.pumpWidget(
      wrapWithShell(fixture.services, const TimeCheckScreen()),
    );
    await _settle(tester);
    expect(find.text('Empty entry'), findsOneWidget);

    await tester.tap(find.byKey(const Key('time_check_looks_right')));
    await _settle(tester);
    expect(find.text('Empty entry'), findsNothing);
    expect(find.text('Hidden from Time check'), findsOneWidget);
    expect(find.byKey(const Key('time_check_empty')), findsOneWidget);
    expect(find.text('1 hidden'), findsOneWidget);
    final stored = TimeCheckDismissals.decode(
      fixture.services.devicePrefs.read(DevicePrefKeys.timeCheckDismissed),
    );
    expect(stored.of('co1'), hasLength(1));

    await tester.tap(find.byKey(const Key('time_check_show_again')));
    await _settle(tester);
    expect(find.text('Empty entry'), findsOneWidget);
    await _unmount(tester);
  });

  testWidgets('an invoiced side offers only the other side', (tester) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = await _fixture(tester);
    await tester.runAsync(() async {
      await _seed(fixture, 't1', 'Survey', [
        (_at(8), _at(9, 15)),
      ], invoiceId: 'inv1');
      await _seed(fixture, 't2', 'Sync', [(_at(9), _at(9, 25))]);
    });
    await tester.pumpWidget(
      wrapWithShell(fixture.services, const TimeCheckScreen()),
    );
    await _settle(tester);
    expect(find.text('Start Sync at 9:15 AM'), findsOneWidget);
    expect(find.textContaining('End Survey'), findsNothing);
    expect(
      find.text(
        'Both ran 9:00 AM – 9:15 AM. Survey is invoiced, so only Sync can '
        'change.',
      ),
      findsOneWidget,
    );
    await _unmount(tester);
  });

  testWidgets('the settings card: off, the long setting, Show again', (
    tester,
  ) async {
    final fixture = await _fixture(tester);
    await tester.runAsync(
      () => fixture.services.timeCheckDismissedPref.set(
        TimeCheckDismissals.empty.add('co1', 'k').encode(),
      ),
    );
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        const SingleChildScrollView(child: TimeCheckSection(ignoreGate: true)),
      ),
    );
    await _settle(tester);
    expect(find.text('Check my time'), findsOneWidget);
    expect(
      find.text('1 you marked as right. Hidden on this device only.'),
      findsOneWidget,
    );

    await tester.tap(find.text('12h'));
    await _settle(tester);
    expect(
      TimeCheckPrefs.decode(fixture.services.timeCheckPref.value).longHours,
      12,
    );

    await tester.tap(find.byKey(const Key('time_check_show_again')));
    await _settle(tester);
    expect(find.text('Nothing marked as right.'), findsOneWidget);

    await tester.tap(find.byKey(const Key('time_check_enabled')));
    await _settle(tester);
    expect(
      TimeCheckPrefs.decode(fixture.services.timeCheckPref.value).enabled,
      isFalse,
    );
    expect(find.text('Flag entries longer than'), findsNothing);
    await _unmount(tester);
  });

  testWidgets('the Day view: a panel when wide, a banner when not, and the '
      'lane keeps its state across the line', (tester) async {
    tester.view.physicalSize = const Size(1500, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = await _fixture(tester);
    await tester.runAsync(() async {
      await fixture.services.devicePrefs.write(
        DevicePrefKeys.timeViewLayouts,
        'daily:timeline',
      );
      await _seed(fixture, 't1', 'Design', [(_at(10), _at(12))]);
      await _seed(fixture, 't2', 'Review', [(_at(11), _at(13))]);
    });
    await tester.pumpWidget(
      wrapWithShell(fixture.services, const TaskDailyScreen()),
    );
    await _settle(tester);
    expect(find.byKey(const Key('time_check_panel')), findsOneWidget);
    // Today is the focused day, so the overlap two days ago is a row.
    expect(find.text('Overlap · 1h'), findsOneWidget);
    expect(find.text('OTHER DAYS'), findsOneWidget);
    expect(find.byKey(const Key('time_check_banner')), findsNothing);
    // The panel ends above the New Task button, never under it.
    expect(
      tester.getRect(find.byKey(const Key('time_check_panel'))).bottom,
      lessThanOrEqualTo(tester.getRect(find.byType(EntityCreateFab)).top),
    );
    final lane = tester.state(find.byType(TimelineLane));

    tester.view.physicalSize = const Size(1000, 900);
    await _settle(tester);
    expect(find.byKey(const Key('time_check_panel')), findsNothing);
    expect(find.byKey(const Key('time_check_banner')), findsOneWidget);
    expect(find.text('1 in the last 14 days'), findsOneWidget);
    expect(tester.state(find.byType(TimelineLane)), same(lane));
    await _unmount(tester);
  });

  testWidgets('in a short window the panel with nothing to check scrolls, its '
      'footer in sight', (tester) async {
    tester.view.physicalSize = const Size(1500, 560);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = await _fixture(tester);
    // Where automatic timesheets is offered it takes the panel's place.
    await tester.runAsync(
      () => fixture.services.devicePrefs.write(
        DevicePrefKeys.autoTimesheetsDiscoveryHidden,
        kDiscoveryDismissed,
      ),
    );
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        TaskDailyScreen(focusDate: Date(_day.year, _day.month, _day.day)),
      ),
    );
    await _settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.byType(TimeCheckEmpty), findsOneWidget);
    final panel = tester.getRect(find.byKey(const Key('time_check_panel')));
    expect(
      tester.getRect(find.byType(TimeCheckFooter)).bottom,
      lessThanOrEqualTo(panel.bottom),
    );
    await _unmount(tester);
  });

  testWidgets('one entry checked is "1 entry"', (tester) async {
    tester.view.physicalSize = const Size(1500, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = await _fixture(tester);
    await tester.runAsync(() async {
      await fixture.services.devicePrefs.write(
        DevicePrefKeys.timeViewLayouts,
        'daily:timeline',
      );
      await _seed(fixture, 't1', 'Design', [(_at(10), _at(12))]);
    });
    await tester.pumpWidget(
      wrapWithShell(fixture.services, const TaskDailyScreen()),
    );
    await _settle(tester);
    expect(
      find.textContaining('Checked 1 entry on this device'),
      findsOneWidget,
    );
    await _unmount(tester);
  });

  testWidgets('a phone month marks a day without overflowing its cell', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = await _fixture(tester);
    final now = DateTime.now();
    final midnight = DateTime(now.year, now.month, now.day);
    await tester.runAsync(() async {
      await _seed(fixture, 't3', 'Quote', [(midnight, midnight)]);
    });
    await tester.pumpWidget(
      wrapWithShell(fixture.services, const TaskCalendarScreen()),
    );
    await _settle(tester);
    expect(find.byType(TimeCheckDayMark), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _unmount(tester);
  });

  testWidgets('the lane stripes an overlap and previews the fix under the '
      'pointer', (tester) async {
    tester.view.physicalSize = const Size(1500, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = await _fixture(tester);
    await tester.runAsync(() async {
      await fixture.services.devicePrefs.write(
        DevicePrefKeys.timeViewLayouts,
        'daily:timeline',
      );
      await _seed(fixture, 't1', 'Design', [(_at(10), _at(12))]);
      await _seed(fixture, 't2', 'Review', [(_at(11), _at(13))]);
    });
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        TaskDailyScreen(focusDate: Date(_day.year, _day.month, _day.day)),
      ),
    );
    await _settle(tester);
    final handle = tester.ensureSemantics();
    expect(
      find.bySemanticsLabel(
        RegExp(r'^Design, .*Overlap, 11:00 AM to 12:00 PM$'),
      ),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel(RegExp('Preview:')), findsNothing);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(
      tester.getCenter(
        find.byKey(const ValueKey('time_check_fix_end_earlier')),
      ),
    );
    await _settle(tester);
    expect(
      find.bySemanticsLabel(
        RegExp(
          'Preview: 11:00 AM – 12:00 PM comes off Design, which then '
          r'ends at 11:00 AM$',
        ),
      ),
      findsOneWidget,
    );
    await mouse.moveTo(Offset.zero);
    await _settle(tester);
    expect(find.bySemanticsLabel(RegExp('Preview:')), findsNothing);
    handle.dispose();
    await _unmount(tester);
  });

  testWidgets('in Device Settings once shipped, hidden before', (tester) async {
    final fixture = await _fixture(tester);
    await tester.pumpWidget(
      wrapWithShell(fixture.services, const TimeCheckSection()),
    );
    await _settle(tester);
    expect(
      find.text('Check my time'),
      kTimeCheckShipped ? findsOne : findsNothing,
    );
  });
}
