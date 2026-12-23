import 'package:decimal/decimal.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/domain/tasks/idle_time.dart';
import 'package:admin/ui/features/tasks/timer_panel/timer_panel_controller.dart';
import 'package:admin/ui/features/tasks/widgets/idle_host.dart';

import '../shell/_shell_test_helpers.dart';

/// "You were away": the four answers in one order whatever the default,
/// Enter on the default, keys 1 to 4, and keys ignored in the first second
/// so the keystroke that ended the time away can't answer it.
final _since = DateTime.utc(2026, 3, 9, 13);

PanelTimer _timer({
  bool activeCompany = true,
  bool inForm = false,
  bool canStop = true,
  bool startedHere = true,
}) => PanelTimer(
  companyId: 'co1',
  companyName: 'Co',
  activeCompany: activeCompany,
  inForm: inForm,
  task: Task(
    id: 't1',
    number: '1',
    description: 'Homepage redesign',
    rate: Decimal.zero,
    invoiceId: '',
    clientId: '',
    projectId: '',
    statusId: '',
    statusOrder: 0,
    assignedUserId: '',
    timeLog: [TimeEntry(start: _since, stop: null)],
    customValue1: '',
    customValue2: '',
    customValue3: '',
    customValue4: '',
    updatedAt: _since,
    createdAt: _since,
    archivedAt: null,
    isDeleted: false,
  ),
  since: _since,
  workedBefore: Duration.zero,
  canStop: canStop,
  startedHere: startedHere,
);

void main() {
  group('awayStepFor', () {
    final away = AwayPeriod(
      from: _since.add(const Duration(hours: 1)),
      to: _since.add(const Duration(hours: 2)),
    );
    test('a timer open in its form, or in another company, keeps the '
        'stretch for later rather than leaving it billed unasked', () {
      expect(awayStepFor(away, [_timer(inForm: true)]), AwayStep.wait);
      expect(awayStepFor(away, [_timer(activeCompany: false)]), AwayStep.wait);
      expect(awayStepFor(away, [_timer()]), AwayStep.ask);
    });
    test('a timer started on another device is not asked about: away from '
        'this computer is not away from the phone it runs on', () {
      final phone = _timer(startedHere: false);
      expect(awayStepFor(away, [phone]), AwayStep.drop);
      expect(awayStepFor(away, [phone, _timer()]), AwayStep.ask);
      expect(awayStepFor(away, [phone, _timer(inForm: true)]), AwayStep.wait);
    });
    test('dropped once no timer that ran through it is left', () {
      expect(awayStepFor(away, const []), AwayStep.drop);
      expect(awayStepFor(away, [_timer(canStop: false)]), AwayStep.drop);
      final later = AwayPeriod(
        from: _since.subtract(const Duration(hours: 1)),
        to: _since,
      );
      expect(awayStepFor(later, [_timer()]), AwayStep.drop);
    });
  });

  Future<IdleDecision?> Function() pump(WidgetTester tester, AwayPeriod away) {
    IdleDecision? result;
    var done = false;
    return () async {
      final fixture = await buildFixture(
        companies: [
          FakeCompany(id: 'co1', name: 'Co', isAdmin: true, isOwner: true),
        ],
        online: true,
        httpClient: MockClient((_) async => throw http.ClientException('x')),
      );
      addTearDown(fixture.dispose);
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        wrapWithShell(
          fixture.services,
          Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showDialog<IdleDecision>(
                  context: context,
                  builder: (_) =>
                      IdlePromptDialog(away: away, timers: [_timer()]),
                );
                done = true;
              },
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return done ? result : null;
    };
  }

  final short = AwayPeriod(
    from: DateTime.utc(2026, 3, 9, 14, 41),
    to: DateTime.utc(2026, 3, 9, 15, 4),
  );

  testWidgets('the four answers in their fixed order; the first key a second '
      'after opening answers', (tester) async {
    await pump(tester, short)();
    expect(find.text('You were away for 23 min'), findsOneWidget);
    final order = [
      'away_choice_discardAndContinue',
      'away_choice_stopAt',
      'away_choice_keep',
      'away_choice_newEntry',
    ];
    final tops = [
      for (final k in order) tester.getTopLeft(find.byKey(Key(k))).dy,
    ];
    expect([...tops]..sort(), tops);

    // The guard runs from when the prompt opened, so a key in its first
    // second does nothing and the first key after it works (it used to
    // start at the first key, swallowing it however late it came).
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1100)),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    await tester.pumpAndSettle();
    expect(find.byType(IdlePromptDialog), findsNothing);
  });

  testWidgets('a long time away defaults to Stop at; the order stays', (
    tester,
  ) async {
    final night = AwayPeriod(
      from: DateTime.utc(2026, 3, 9, 1),
      to: DateTime.utc(2026, 3, 9, 8),
      slept: true,
    );
    await pump(tester, night)();
    final stop = find.byKey(const Key('away_choice_stopAt'));
    expect(
      find.descendant(of: stop, matching: find.text('Enter')),
      findsOneWidget,
    );
    expect(
      tester
          .getTopLeft(find.byKey(const Key('away_choice_discardAndContinue')))
          .dy,
      lessThan(tester.getTopLeft(stop).dy),
    );
  });

  testWidgets('a new entry is a second step, with Back', (tester) async {
    await pump(tester, short)();
    await tester.tap(find.byKey(const Key('away_choice_newEntry')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('away_task')), findsOneWidget);
    expect(find.text('Log 23 min'), findsOneWidget);
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('away_choice_keep')), findsOneWidget);
  });

  testWidgets('a key in the first second does nothing; Later and Esc in the '
      'second step', (tester) async {
    await pump(tester, short)();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(find.byType(IdlePromptDialog), findsOneWidget);

    await tester.tap(find.byKey(const Key('away_choice_newEntry')));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('away_choice_keep')), findsOneWidget);

    await tester.tap(find.byKey(const Key('away_later')));
    await tester.pumpAndSettle();
    expect(find.byType(IdlePromptDialog), findsNothing);
  });
}
