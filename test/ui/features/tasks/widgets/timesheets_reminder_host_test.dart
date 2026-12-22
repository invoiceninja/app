import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/drafts_review_request.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/timesheets_backlog.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/prefs/device_pref.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/local_notifications.dart';
import 'package:admin/ui/features/tasks/widgets/timesheets_reminder_host.dart';

import '../../../../_localization_helper.dart';
import '../auto_timesheets/_auto_timesheets_fixture.dart';

const _session = AuthSession(
  baseUrl: 'https://x',
  isHosted: false,
  accountId: 'a',
  currentCompanyId: 'co',
  userId: 'u1',
  companies: [
    AuthCompany(
      id: 'co',
      name: 'Co',
      displayName: 'Co',
      permissions: '',
      isAdmin: true,
      isOwner: true,
    ),
  ],
);

class _Auth extends Fake implements AuthRepository {
  @override
  final session = ValueNotifier<AuthSession?>(_session);
  @override
  final credentials = ValueNotifier<ApiCredentials?>(
    const ApiCredentials(baseUrl: 'https://x', token: 't'),
  );
  @override
  final ValueNotifier<bool> appLocked = ValueNotifier(false);
}

class _Notifications extends FakeNotifications {
  final clicks = StreamController<LocalNotificationResponse>.broadcast(
    sync: true,
  );
  @override
  Stream<LocalNotificationResponse> get responses => clicks.stream;
}

class _Backlog extends Fake implements TimesheetsBacklog {
  @override
  void Function(Date day)? onReview;
}

class _Services extends Fake implements Services {
  _Services(this.fx);
  final AutoTimesheetsFixture fx;
  @override
  final _Auth auth = _Auth();
  @override
  final _Notifications localNotifications = _Notifications();
  @override
  final _Backlog timesheetsBacklog = _Backlog();
  @override
  final draftsReview = DraftsReviewRequest();
  @override
  late final autoTimesheets = fx.controls;
  @override
  late final DevicePref<String> autoTimesheetsConsent = fx.consent;
  @override
  late final DevicePref<String> autoTimesheetsReminder = fx.reminder;
  @override
  late final DevicePref<String> autoTimesheetsReminded = fx.reminder;
  @override
  List<AuthCompany> get autoTimesheetsCompanies =>
      auth.session.value?.companies ?? const [];
}

/// What a click on automatic timesheets' reminder opens
/// (docs/automatic-timesheets.md § The evening reminder shows only when time
/// is left to review).
void main() {
  late _Services services;
  late GoRouter router;

  Future<void> pump(WidgetTester tester) async {
    final fx = AutoTimesheetsFixture.create();
    services = _Services(fx);
    router = GoRouter(
      initialLocation: '/invoices',
      routes: [
        ShellRoute(
          builder: (_, _, child) => TimesheetsReminderHost(child: child),
          routes: [
            for (final path in ['/invoices', '/tasks'])
              GoRoute(path: path, builder: (_, _) => const Placeholder()),
          ],
        ),
      ],
    );
    addTearDown(() async {
      router.dispose();
      await fx.dispose();
    });
    await tester.pumpWidget(
      Provider<Services>.value(
        value: services,
        child: MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  String at() => router.routerDelegate.currentConfiguration.uri.toString();

  void click(String payload) => services.localNotifications.clicks.add(
    LocalNotificationResponse(payload: payload),
  );

  testWidgets('a click opens the Day view on its own day, and one of another '
      'reminder is not its to open', (tester) async {
    await pump(tester);
    click('timer');
    await tester.pumpAndSettle();
    expect(at(), '/invoices');
    click('review:2027-03-15:co');
    await tester.pumpAndSettle();
    expect(at(), '/tasks?view=daily');
    expect(services.draftsReview.take(), const Date(2027, 3, 15));
  });

  testWidgets('under the lock it waits for the unlock', (tester) async {
    await pump(tester);
    services.auth.appLocked.value = true;
    click('review:2027-03-15:co');
    await tester.pumpAndSettle();
    expect(at(), '/invoices');
    expect(services.draftsReview.take(), isNull);
    services.auth.appLocked.value = false;
    await tester.pumpAndSettle();
    expect(at(), '/tasks?view=daily');
    expect(services.draftsReview.take(), const Date(2027, 3, 15));
  });

  testWidgets('a day nobody could show is asked for again once the dialog '
      'over it closes; Review from the pause opens its day', (tester) async {
    await pump(tester);
    var asked = 0;
    services.draftsReview.addListener(() => asked++);
    final navigator = router.routerDelegate.navigatorKey.currentState!;
    showDialog<void>(
      context: navigator.context,
      builder: (_) => const SizedBox(),
    ).ignore();
    await tester.pumpAndSettle();
    services.timesheetsBacklog.onReview!(const Date(2027, 3, 1));
    await tester.pumpAndSettle();
    expect(asked, 1);
    navigator.pop();
    await tester.pumpAndSettle();
    expect(asked, 2);
    expect(services.draftsReview.take(), const Date(2027, 3, 1));

    await tester.pumpWidget(const SizedBox());
    expect(services.timesheetsBacklog.onReview, isNull);
  });
}
