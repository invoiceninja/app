import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/ui/core/widgets/in_date_field.dart';
import 'package:admin/ui/core/widgets/in_time_field.dart';
import 'package:admin/ui/features/billing_shared/email/schedule_email_picker.dart';

import '../../../../_localization_helper.dart';

/// Schedule email asks for a day, not a time: the scheduler takes `next_run`
/// as a date only (`StoreSchedulerRequest`, `date:Y-m-d`), so a picked time
/// was dropped on the way while the confirmation still showed it.
void main() {
  Future<DateTime?> pick(WidgetTester tester, {DateTime? initial}) async {
    DateTime? result;
    var done = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await showScheduleEmailPicker(
                  context,
                  formatter: null,
                  initial: initial,
                );
                done = true;
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.byType(InDateField), findsOneWidget);
    expect(find.byType(InTimeField), findsNothing);

    await tester.tap(find.text('Schedule'));
    await tester.pumpAndSettle();
    expect(done, isTrue);
    return result;
  }

  testWidgets('asks for a day only, and returns it at midnight', (
    tester,
  ) async {
    final tomorrow = DateTime.now().add(const Duration(days: 1));
    final picked = await pick(
      tester,
      initial: DateTime(tomorrow.year, tomorrow.month, tomorrow.day, 15, 30),
    );
    expect(picked, DateTime(tomorrow.year, tomorrow.month, tomorrow.day));
  });

  testWidgets('today can be picked: the server takes after_or_equal:today', (
    tester,
  ) async {
    final now = DateTime.now();
    final picked = await pick(
      tester,
      initial: DateTime(now.year, now.month, now.day),
    );
    expect(picked, DateTime(now.year, now.month, now.day));
  });
}
