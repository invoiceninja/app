import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/domain/tasks/task_schedule.dart' show TaskClaimFrom;
import 'package:admin/ui/core/dialogs/booked_start_dialog.dart';

import '../../../_localization_helper.dart';

/// The phone's booking question for a booking under way: the same two
/// answers the watch offers (docs/task-scheduling.md § A live booking starts
/// from the booking or from now). Cancel, like a barrier tap, writes nothing.
void main() {
  Future<TaskClaimFrom? Function()> open(WidgetTester tester) async {
    TaskClaimFrom? result;
    var done = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                result = await showBookedStartDialog(
                  context,
                  bookedAt: '8:00 AM',
                  bookedUntil: '10:00 AM',
                  nowAt: '8:12 AM',
                  subject: 'Service call: 14 Elm St',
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
    return () {
      expect(done, isTrue, reason: 'the dialog closed');
      return result;
    };
  }

  testWidgets('says the booking and what each answer bills', (tester) async {
    await open(tester);
    expect(find.text('Booked 8:00 AM – 10:00 AM'), findsOneWidget);
    expect(find.textContaining('Bills from 8:00 AM'), findsOneWidget);
    expect(find.textContaining('Starts at 8:12 AM'), findsOneWidget);
    expect(find.text('Service call: 14 Elm St'), findsOneWidget);
  });

  testWidgets('From the booking', (tester) async {
    final read = await open(tester);
    await tester.tap(find.text('From the booking'));
    await tester.pumpAndSettle();
    expect(read(), TaskClaimFrom.booking);
  });

  testWidgets('From now', (tester) async {
    final read = await open(tester);
    await tester.tap(find.text('From now'));
    await tester.pumpAndSettle();
    expect(read(), TaskClaimFrom.now);
  });

  testWidgets('Cancel answers nothing', (tester) async {
    final read = await open(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(read(), isNull);
  });
}
