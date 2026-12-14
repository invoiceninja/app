import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/domain/tasks/budget_standing.dart';
import 'package:admin/ui/features/settings/widgets/time_tracking_section.dart';

import '../shell/_shell_test_helpers.dart';

/// The time-tracking settings follow their own writes: the store doesn't
/// notify on a write, so a card rebuilt only by the store showed the old
/// choice, and the next tap built on it and lost the first.
void main() {
  testWidgets('Budget alerts: a ticked threshold shows, and survives the '
      'next tap', (tester) async {
    final fixture = await buildFixture(
      companies: [
        FakeCompany(id: 'co1', name: 'Co', isAdmin: true, isOwner: true),
      ],
      online: true,
      httpClient: MockClient((_) async => throw http.ClientException('x')),
    );
    addTearDown(fixture.dispose);
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        const Scaffold(
          body: SingleChildScrollView(child: BudgetAlertsSection()),
        ),
      ),
    );
    await tester.pump();

    FilterChip chip(int t) => tester.widget<FilterChip>(
      find.byKey(ValueKey('budget_alert_threshold_$t')),
    );
    expect(chip(50).selected, isFalse);
    await tester.tap(find.byKey(const ValueKey('budget_alert_threshold_50')));
    await tester.pump();
    expect(chip(50).selected, isTrue);

    await tester.tap(find.byKey(const ValueKey('budget_alert_threshold_90')));
    await tester.pump();
    final stored = BudgetAlertPrefs.decode(
      fixture.services.budgetAlertsPref.value,
    );
    expect(stored.thresholds, [50, 80, 90, 100]);
  });
}
