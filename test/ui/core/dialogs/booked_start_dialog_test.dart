import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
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

  // The buttons: one row where they fit, else a stack of full-width
  // buttons, the primary on top and Cancel at the bottom
  // (docs/buttons-and-spacing.md).
  Rect box(WidgetTester tester, String label) => tester.getRect(
    find.ancestor(
      of: find.text(label),
      matching: find.bySubtype<ButtonStyleButton>(),
    ),
  );

  testWidgets('side by side where they fit: Cancel, From now, From the '
      'booking', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // A desktop: no padded tap targets, so the buttons' own heights (the
    // outlined ones shorter than the primary) show, and the row must even
    // them.
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await open(tester);
    final cancel = box(tester, 'Cancel');
    final now = box(tester, 'From now');
    final booking = box(tester, 'From the booking');
    expect(cancel.center.dy, now.center.dy);
    expect(now.center.dy, booking.center.dy);
    expect(cancel.right, lessThan(now.left));
    expect(now.right, lessThan(booking.left));
    // An even row: one height, Cancel first.
    expect(cancel.height, booking.height);
    expect(now.height, booking.height);
    expect(cancel.left, lessThan(booking.left));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('stacked full width on a phone: the primary on top, Cancel at '
      'the bottom', (tester) async {
    tester.view.physicalSize = const Size(360 * 3, 800 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await open(tester);
    final cancel = box(tester, 'Cancel');
    final now = box(tester, 'From now');
    final booking = box(tester, 'From the booking');
    // Cancel last, never first.
    expect(cancel.top, greaterThan(booking.top));
    expect(cancel.top, greaterThan(now.top));
    expect(booking.bottom, lessThanOrEqualTo(now.top));
    expect(now.bottom, lessThanOrEqualTo(cancel.top));
    // Never uneven: one width and one height for all three.
    expect(now.width, booking.width);
    expect(cancel.width, booking.width);
    expect(now.left, booking.left);
    expect(cancel.left, booking.left);
    expect(cancel.height, booking.height);
    // And each still answers.
    await tester.tap(find.text('From now'));
    await tester.pumpAndSettle();
  });
}
