import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/ui/features/dashboard/widgets/dashboard_attention_slot.dart';

import '../../../../_localization_helper.dart';

/// The wide body's failed-saves alert, pinned to the top of the page now that
/// the band it rides in on a phone sits under the chart.
void main() {
  Future<void> pumpSlot(
    WidgetTester tester,
    Stream<int> failedSaves, {
    VoidCallback? onReview,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        theme: buildInTheme(InTheme.light),
        home: Scaffold(
          body: ListView(
            children: [
              FailedSavesAlertSlot(
                failedSaves: failedSaves,
                gap: 24,
                onReview: onReview,
              ),
              const Text('next'),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('draws the counted line and opens the review', (tester) async {
    var reviews = 0;
    await pumpSlot(tester, Stream<int>.value(2), onReview: () => reviews++);

    expect(find.text('2 changes could not be saved'), findsOneWidget);
    await tester.tap(find.text('Review'));
    expect(reviews, 1);
  });

  testWidgets('none draws nothing, and costs no gap', (tester) async {
    await pumpSlot(tester, Stream<int>.value(0));

    expect(find.textContaining('could not be saved'), findsNothing);
    // What follows starts at the very top: no card, no gap.
    expect(tester.getTopLeft(find.text('next')).dy, 0);
  });
}
