import 'dart:io';

import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/ui/features/tasks/views/task_daily_screen.dart';
import 'package:admin/ui/features/tasks/views/task_weekly_screen.dart';
import 'package:admin/ui/features/tasks/widgets/narrow_period_header.dart';

import '../../../../_responsive_helper.dart';
import '../../shell/_shell_test_helpers.dart';

/// The Daily and Weekly headers kept the date and five buttons on one line, so
/// a phone showed "12/2…" at 411 px and no date at all at 360.
void main() {
  // Real metrics: the test font's square glyphs double every string.
  setUpAll(() async {
    final font = File('assets/fonts/InterTight.ttf').readAsBytesSync();
    await (FontLoader(
      kSansFontFamily,
    )..addFont(Future.value(font.buffer.asByteData()))).load();
  });

  Widget themed(Widget child) => Builder(
    builder: (_) => Theme(data: buildInTheme(InTheme.light), child: child),
  );

  /// How far the label was scaled down to fit: 1 is its full size.
  double labelScale(WidgetTester tester) {
    final box = find.descendant(
      of: find.byType(NarrowPeriodHeader),
      matching: find.byType(FittedBox),
    );
    final text = find.descendant(of: box, matching: find.byType(Text));
    return tester.getRect(text).width / tester.getSize(text).width;
  }

  for (final width in const [320.0, 360.0, 411.0]) {
    for (final scale in const [1.0, kTextScaleMax]) {
      testWidgets('the date is whole at $width px, text at $scale', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final fixture = await buildFixture(
          companies: const [FakeCompany(id: 'co1', name: 'Acme')],
        );
        addTearDown(fixture.dispose);
        for (final label in const ['24. Dez. 2026', 'Dec 20 - Dec 26']) {
          await tester.pumpWidget(
            wrapWithShell(
              fixture.services,
              themed(
                MediaQuery(
                  data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                  child: NarrowPeriodHeader(
                    label: label,
                    summary: '3:45 Total · 2:30 Billable Hours',
                    onPrevious: () {},
                    onNext: () {},
                    onToday: () {},
                    actions: [
                      for (var i = 0; i < 3; i++)
                        IconButton(
                          onPressed: () {},
                          icon: const Icon(Icons.add),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          expect(tester.takeException(), isNull);
          expect(
            labelScale(tester),
            scale == 1 ? 1.0 : greaterThan(1 / scale),
            reason: '$label is no smaller than at the default text size',
          );
        }
      });
    }
  }

  for (final (name, screen) in const [
    ('Daily', TaskDailyScreen() as Widget),
    ('Weekly', TaskWeeklyScreen()),
  ]) {
    testWidgets('$name uses it on a phone, and not on a wide pane', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final fixture = await buildFixture(
        companies: const [FakeCompany(id: 'co1', name: 'Acme')],
      );
      addTearDown(fixture.dispose);
      for (final (width, found) in const [
        (360.0, findsOneWidget),
        (1400.0, findsNothing),
      ]) {
        tester.view.physicalSize = Size(width, 800);
        await tester.pumpWidget(
          wrapWithShell(fixture.services, themed(screen)),
        );
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.byType(NarrowPeriodHeader), found);
        expect(find.byTooltip('Previous'), findsOneWidget);
      }
      // Inside the body, so the Drift watches' timers fire before the
      // binding looks for pending ones.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    });
  }
}
