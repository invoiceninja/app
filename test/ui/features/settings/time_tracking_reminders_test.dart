import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/services/local_notifications.dart';
import 'package:admin/domain/tasks/tracking_reminders.dart';
import 'package:admin/ui/features/settings/widgets/time_tracking_section.dart';

import '../shell/_shell_test_helpers.dart';

/// The Reminders card: off by default, each switch says what will show
/// before the system's prompt, and its choices appear only while it is on.
void main() {
  testWidgets('turning a reminder on says what will show first, and its '
      'choices appear', (tester) async {
    final fixture = await buildFixture(
      companies: [
        FakeCompany(id: 'co1', name: 'Co', isAdmin: true, isOwner: true),
      ],
      online: true,
      httpClient: MockClient((_) async => throw http.ClientException('x')),
    );
    addTearDown(fixture.dispose);
    tester.view.physicalSize = const Size(1000, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        const Scaffold(
          body: SingleChildScrollView(
            child: TrackingRemindersSection(ignoreGate: true),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Work days'), findsNothing);
    expect(find.text('Remind at'), findsNothing);

    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    // No notifications plugin under test, so not yet permitted: the line
    // before the prompt.
    expect(find.text('Reminders come as notifications'), findsOneWidget);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();

    final p = ReminderPrefs.decode(
      fixture.services.devicePrefs.read(DevicePrefKeys.trackingReminders),
    );
    expect(p.startOn, isTrue);
    expect(find.text('Work days'), findsOneWidget);
    expect(find.text('After no timer for'), findsOneWidget);
    expect(
      find.text(
        'Notifications are off for Invoice Ninja, so reminders '
        "can't show.",
      ),
      findsOneWidget,
    );

    await tester.tap(find.byType(Switch).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(find.text('Remind at'), findsOneWidget);
    expect(find.text('6 h'), findsOneWidget);
  });

  testWidgets(
    'held back: with reminders not shipping, the card shows nothing',
    (tester) async {
      final fixture = await buildFixture(
        companies: [
          FakeCompany(id: 'co1', name: 'Co', isAdmin: true, isOwner: true),
        ],
        online: true,
        httpClient: MockClient((_) async => throw http.ClientException('x')),
      );
      addTearDown(fixture.dispose);
      await tester.pumpWidget(
        wrapWithShell(
          fixture.services,
          const Scaffold(
            body: SingleChildScrollView(child: TrackingRemindersSection()),
          ),
        ),
      );
      await tester.pump();
      expect(
        find.text('Remind me to start a timer'),
        kRemindersShipped ? findsOneWidget : findsNothing,
      );
    },
  );
}
