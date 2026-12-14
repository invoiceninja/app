import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/ui/features/tasks/timer_panel/timer_panel.dart';

import '_timer_panel_harness.dart';

/// The timer card's budget lines: the task's estimate and its project's
/// budget, each leading with what is left, the project's hours and money on
/// one line.
void main() {
  final now = DateTime.now();
  DateTime ago(Duration d) => now.subtract(d);

  Future<void> open(WidgetTester tester) async {
    unawaited(showTimerPanel(panelHostContext));
    await settle(tester);
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('a running timer on a project with a budget shows what is left '
      'of it, this session included', (tester) async {
    phoneView(tester);
    final f = await panelFixture(tester);
    await tester.runAsync(() async {
      await seedProject(
        f,
        'p1',
        'Q1 relaunch',
        budgetedHours: 10,
        budgetedAmount: '1000',
        taskRate: '100',
      );
      await seedTask(
        f,
        id: 't1',
        name: 'Website redesign',
        start: ago(const Duration(hours: 2)),
        project: 'p1',
        estimate: 3 * 3600,
      );
    });
    await tester.pumpWidget(panelHost(f.services));
    await open(tester);

    final line = find.byKey(const Key('timer_project_budget'));
    expect(line, findsOneWidget);
    final text = find.descendant(of: line, matching: find.byType(Text));
    final words = tester.widget<Text>(text.first).textSpan!.toPlainText();
    // Two of ten hours used, $200 of $1,000: 8h and $800 left.
    expect(words, startsWith('Project 8h'));
    expect(words, contains('left of 10h'));
    // A few seconds of the session at $100 an hour.
    expect(words, matches(RegExp(r'(799\.\d\d|800\.00) left of 10h')));
    expect(find.textContaining('1h left of 3h'), findsOneWidget);
    await unmountPanel(tester, f);
  });

  testWidgets('no project budget, no project line', (tester) async {
    phoneView(tester);
    final f = await panelFixture(tester);
    await tester.runAsync(() async {
      await seedProject(f, 'p1', 'Q1 relaunch');
      await seedTask(
        f,
        id: 't1',
        name: 'Website redesign',
        start: ago(const Duration(hours: 2)),
        project: 'p1',
      );
    });
    await tester.pumpWidget(panelHost(f.services));
    await open(tester);
    expect(find.byKey(const Key('timer_project_budget')), findsNothing);
    await unmountPanel(tester, f);
  });
}
