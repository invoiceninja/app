import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/db/salvage.dart';
import 'package:admin/data/services/device_calendar.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';
import 'package:admin/domain/tasks/auto_timesheets_privacy.dart';
import 'package:admin/domain/tasks/timesheet_learning.dart';
import 'package:admin/ui/core/unsaved_changes/unsaved_changes_guard.dart';
import 'package:admin/ui/core/widgets/in_time_field.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';
import 'package:admin/ui/features/settings/widgets/auto_timesheets_section.dart';
import 'package:admin/ui/features/settings/widgets/setting_row.dart';

import '../../../../_localization_helper.dart';
import '../../tasks/auto_timesheets/_auto_timesheets_fixture.dart';

class _Services extends Fake implements Services {
  _Services(this.toasts, this.unsavedChangesGuard);

  @override
  final ToastController toasts;

  @override
  final UnsavedChangesGuard unsavedChangesGuard;

  @override
  final DeviceCalendarSource deviceCalendar = _NoCalendar();
}

class _NoCalendar extends Fake implements DeviceCalendarSource {
  @override
  bool get isAvailable => false;
}

/// Automatic timesheets in Device Settings → Time Tracking (design 1d, 4a,
/// 4b; docs/automatic-timesheets.md § Recording starts only after consent).
void main() {
  late AutoTimesheetsFixture f;
  setUp(() => f = AutoTimesheetsFixture.create());
  tearDown(() => f.dispose());

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: AutoTimesheetsSection(controls: f.controls),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> consent() => f.consent.set(
    AutoTimesheetsConsent(
      version: kAutoTimesheetsConsentVersion,
      at: DateTime.utc(2027, 3, 16, 12),
    ).encode(),
  );

  Finder key(String k) => find.byKey(Key(k));

  testWidgets('never consented: one row and Set up…, no switch', (
    tester,
  ) async {
    await pump(tester);
    expect(key('auto_timesheets_settings_set_up'), findsOneWidget);
    expect(key('auto_timesheets_switch'), findsNothing);
    expect(key('auto_timesheets_delete'), findsNothing);
  });

  testWidgets('a switch on with no consent record stays off', (tester) async {
    await f.controls.setTracking(true);
    expect(f.tracking.value, isFalse);
  });

  testWidgets('consented: the switch, the excluded apps (password managers '
      'by default) and retention', (tester) async {
    await consent();
    await pump(tester);
    expect(key('auto_timesheets_switch'), findsOneWidget);
    expect(find.text('1Password'), findsOneWidget);
    expect(find.text('Keychain Access'), findsOneWidget);
    await tester.tap(find.text('7 Days'));
    await tester.pump();
    expect(f.retention.value, '7');
    expect(f.pruned, 1, reason: 'a shorter keep applies at once');
  });

  testWidgets('how long it is kept, with several companies too; and what '
      'Add app deletes', (tester) async {
    await consent();
    await pump(tester);
    final several = find.textContaining('With more than one company');
    expect(several, findsNothing);
    f.several = true;
    await f.retention.set('90');
    await tester.pump();
    expect(several, findsOneWidget);
    await tester.tap(find.text('Add app…'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('What was recorded of the app you pick is deleted'),
      findsOneWidget,
    );
  });

  group('Remind me to review', () {
    Finder toggle() => find.descendant(
      of: find.ancestor(
        of: find.text('Remind me to review'),
        matching: find.byType(SettingRow),
      ),
      matching: find.byType(Switch),
    );

    testWidgets('off at first, asking for nothing', (tester) async {
      await consent();
      await pump(tester);
      expect(tester.widget<Switch>(toggle()).value, isFalse);
      expect(find.byType(InTimeField), findsNothing);
      expect((f.notifications.started, f.notifications.prompts), (false, 0));
    });

    testWidgets('turned on, it says what will show, then the system asks; '
        '5:30 PM, and another time', (tester) async {
      await consent();
      await pump(tester);
      await tester.tap(toggle());
      await tester.pumpAndSettle();
      expect(f.notifications.prompts, 0);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(f.notifications.prompts, 1);
      expect(f.reminder.value, '1050');
      expect(key('auto_timesheets_reminder_settings'), findsNothing);
      await tester.enterText(find.byType(InTimeField), '6:15 PM');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(f.reminder.value, '1095');
      await tester.tap(toggle());
      await tester.pumpAndSettle();
      expect(f.reminder.value, isEmpty);
    });

    testWidgets('refused, it says so with a way back; allowed there, the '
        'line goes', (tester) async {
      await consent();
      await pump(tester);
      await tester.tap(toggle());
      await tester.pumpAndSettle();
      f.notifications.answer = false;
      // No way round the system's question but the switch.
      expect(find.text('Not now'), findsNothing);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(f.notifications.prompts, 1);
      expect(f.reminder.value, '1050');
      expect(key('auto_timesheets_reminder_settings'), findsOneWidget);
      f.notifications.answer = true;
      await tester.tap(key('auto_timesheets_reminder_settings'));
      await tester.pumpAndSettle();
      expect(f.notifications.prompts, 2);
      expect(key('auto_timesheets_reminder_settings'), findsNothing);
    });

    testWidgets('allowed already, it asks nothing', (tester) async {
      f.notifications.allowed = true;
      await consent();
      await pump(tester);
      await tester.tap(toggle());
      await tester.pumpAndSettle();
      expect(find.text('Continue'), findsNothing);
      expect(f.reminder.value, '1050');
    });
  });

  testWidgets('Delete everything recorded: the confirm dialog opens on '
      'Cancel; Enter keeps everything', (tester) async {
    await consent();
    await tester.runAsync(
      () => f.db.activityRecordsDao.insertAll([_record('com.figma.Desktop')]),
    );
    await pump(tester);
    await tester.ensureVisible(key('auto_timesheets_delete'));
    await tester.tap(key('auto_timesheets_delete'));
    await tester.pumpAndSettle();
    final cancel = find.widgetWithText(OutlinedButton, 'Cancel');
    expect(cancel, findsOneWidget);
    final focus = FocusManager.instance.primaryFocus!.context!;
    var onCancel = false;
    focus.visitAncestorElements((a) {
      onCancel = identical(a, cancel.evaluate().single);
      return !onCancel;
    });
    expect(onCancel, isTrue, reason: 'Cancel has the focus');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(f.disposer.calls, isEmpty);
  });

  testWidgets('Delete everything recorded goes through LocalDataDisposer: '
      'the record and the learned choices go, the rules stay', (tester) async {
    await consent();
    await f.learning.set(
      const TimesheetLearningStore()
          .withCompany(
            'co',
            const TimesheetLearning(
              rules: [TimesheetRule(id: 'r', appId: 'm', notWork: true)],
            ).learn(
              appId: 'a',
              titleKey: 'secret plan.key',
              destination: const ExistingTaskDestination('t'),
              at: DateTime.utc(2027, 3, 16, 9),
            ),
          )
          .encode(),
    );
    await tester.runAsync(
      () => f.db.activityRecordsDao.insertAll([_record('com.figma.Desktop')]),
    );
    await pump(tester);
    await f.handled.set('{"2027-03-16":[[1,2]]}');
    await tester.ensureVisible(key('auto_timesheets_delete'));
    await tester.tap(key('auto_timesheets_delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(f.disposer.calls, ['forgetRecordedActivity']);
    expect(f.handled.value, '', reason: 'its times go with the record');
    final apps = await tester.runAsync(f.db.activityRecordsDao.recordedApps);
    expect(apps, isEmpty);
    final left = TimesheetLearningStore.decode(f.learning.value).of('co');
    expect(left.learned, isEmpty);
    expect(left.rules.single.id, 'r');
  });

  group('Delete everything recorded says how it went', () {
    late ToastController toasts;
    late UnsavedChangesGuard guard;
    setUp(() {
      toasts = ToastController();
      guard = UnsavedChangesGuard();
    });
    tearDown(() {
      toasts.dispose();
      guard.dispose();
    });

    void anOldCopy() => f.copies = [
      RetainedStore(
        path: '/x/invoiceninja.sqlite.unrecovered.1',
        keptAt: DateTime.utc(2027, 3, 1),
        bytes: 1,
        unrecovered: true,
      ),
    ];

    Future<GoRouter> deleteAll(WidgetTester tester) async {
      await consent();
      tester.view.physicalSize = const Size(1000, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => Scaffold(
              body: SingleChildScrollView(
                child: AutoTimesheetsSection(controls: f.controls),
              ),
            ),
          ),
          GoRoute(
            path: '/settings/device_settings/data',
            builder: (_, _) => const Text('the copies'),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        Provider<Services>.value(
          value: _Services(toasts, guard),
          child: MaterialApp.router(
            theme: buildInTheme(InTheme.light),
            localizationsDelegates: kTestLocalizationsDelegates,
            supportedLocales: kTestSupportedLocales,
            routerConfig: router,
          ),
        ),
      );
      await tester.pump();
      await tester.tap(key('auto_timesheets_delete'));
      await tester.pumpAndSettle();
      expect(toasts.toasts, isEmpty, reason: 'nothing is deleted yet');
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      return router;
    }

    testWidgets('done, and no copy: no mention of one', (tester) async {
      await deleteAll(tester);
      expect(f.disposer.calls, ['forgetRecordedActivity']);
      final toast = toasts.toasts.single;
      expect(toast.variant, NotifyVariant.success);
      expect((toast.message, toast.detail), ('Deleted', null));
      toasts.clearAll();
    });

    testWidgets('an old copy of the database is still here: it says so until '
        'dismissed, and View goes to where it can be deleted', (tester) async {
      anOldCopy();
      await deleteAll(tester);
      final toast = toasts.toasts.single;
      expect(toast.message, 'Deleted');
      expect(toast.detail, contains('An old copy of local data'));
      expect(toast.untilDismissed, isTrue);
      toast.action!.onPressed();
      await tester.pumpAndSettle();
      expect(find.text('the copies'), findsOneWidget);
    });

    testWidgets('View over a form with edits asks first: the toast outlives '
        'the page it came from', (tester) async {
      anOldCopy();
      await deleteAll(tester);
      final edits = ValueNotifier(true);
      addTearDown(edits.dispose);
      addTearDown(
        guard.register(
          isDirty: () => edits.value,
          source: edits,
          onDiscard: () => edits.value = false,
        ),
      );
      final view = toasts.toasts.single.action!.onPressed;
      view();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(find.text('the copies'), findsNothing);
      expect(edits.value, isTrue);
      view();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(find.text('the copies'), findsOneWidget);
    });

    testWidgets('failed: an error, and never that it is done', (tester) async {
      f.disposer.fails = true;
      await deleteAll(tester);
      final toast = toasts.toasts.single;
      expect(toast.variant, NotifyVariant.error);
      expect(toast.message, 'An error occurred');
      toasts.clearAll();
    });
  });

  test('Delete everything recorded drops the span open now: it holds what is '
      'being deleted', () async {
    await consent();
    await f.tracking.set(true);
    f.recorder.attach();
    await pumpEventQueue();
    f.bridge.calls.clear();
    await f.controls.deleteEverything();
    await pumpEventQueue();
    expect(f.bridge.calls, ['stop', 'discard', 'start']);
  });

  test('excluding an app forgets the choices learned from it, and an app open '
      'now can be excluded before it is recorded', () async {
    TimesheetLearning learn(TimesheetLearning l, String app) => l.learn(
      appId: app,
      titleKey: 'k',
      destination: const ExistingTaskDestination('t'),
      at: DateTime.utc(2027, 3, 16, 9),
    );
    await f.learning.set(
      const TimesheetLearningStore()
          .withCompany(
            'co',
            learn(
              learn(const TimesheetLearning(), 'com.apple.MobileSMS'),
              'com.figma.Desktop',
            ),
          )
          .encode(),
    );
    f.bridge.running = [
      {'id': 'com.apple.MobileSMS', 'name': 'Messages'},
      {'id': 'com.1password.1password', 'name': '1Password'},
      'junk',
    ];
    final offered = await f.controls.appsToExclude();
    expect(offered.map((a) => a.name), ['Messages']);
    await f.controls.exclude(offered.single);
    final left = TimesheetLearningStore.decode(f.learning.value).of('co');
    expect(left.learned.map((c) => c.appId), ['com.figma.Desktop']);
  });

  test('excluding an app forgets what was recorded of it, through the '
      'disposer, and Add app offers what was recorded', () async {
    await f.db.activityRecordsDao.insertAll([
      _record('com.apple.MobileSMS', name: 'Messages'),
      _record('com.figma.Desktop'),
    ]);
    final offered = await f.controls.appsToExclude();
    expect(offered.map((a) => a.name), containsAll(['Messages', 'Figma']));
    expect(offered.map((a) => a.name), isNot(contains('1Password')));
    await f.controls.exclude(const ExcludedApp('com.apple.MobileSMS', 'X'));
    expect(f.disposer.calls, ['forgetRecordedApp com.apple.MobileSMS']);
    expect((await f.db.activityRecordsDao.recordedApps()).map((a) => a.id), [
      'com.figma.Desktop',
    ]);
    expect(
      f.controls.excluded.map((a) => a.id),
      contains('com.apple.MobileSMS'),
    );
    await f.controls.include(kDefaultExcludedApps.first);
    expect(f.controls.excluded, isNot(contains(kDefaultExcludedApps.first)));
    expect(
      (await f.controls.appsToExclude()).map((a) => a.id),
      contains(kDefaultExcludedApps.first.id),
    );
  });
}

ActivityRecord _record(String appId, {String name = 'Figma'}) {
  final start = DateTime.utc(2027, 3, 16, 12);
  return ActivityRecord(
    appId: appId,
    appName: name,
    title: 'Doc',
    start: start,
    end: start.add(const Duration(minutes: 30)),
    gaps: const [],
  );
}
