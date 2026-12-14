import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/domain/tasks/tracking_reminders.dart';
import 'package:admin/ui/features/tasks/widgets/reminder_host.dart';

import '../shell/_shell_test_helpers.dart';

/// The reminder host mounts with a reminder already on: starting the
/// notifications reads localized strings, which initState may not (it used to,
/// and a debug build's shell became an error widget).
void main() {
  testWidgets('mounts with a reminder on, and hears a reminder turned on', (
    tester,
  ) async {
    final fixture = await buildFixture(
      companies: [
        FakeCompany(id: 'co1', name: 'Co', isAdmin: true, isOwner: true),
      ],
      online: true,
      httpClient: MockClient((_) async => throw http.ClientException('x')),
    );
    addTearDown(fixture.dispose);
    await fixture.services.trackingRemindersPref.set(
      const ReminderPrefs(startOn: true).encode(),
    );
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        const ReminderHost(child: SizedBox.shrink()),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);

    await fixture.services.trackingRemindersPref.set(
      const ReminderPrefs(startOn: true, logOn: true).encode(),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });
}
