// The task form's timer stays in reach (invoiceninja/app#252, #253).
//
// * Below the two-column breakpoint the timer card comes first, above the
//   Client, Project and Description, so Start / Stop is on screen when the
//   form opens — it used to sit under the description and custom fields.
// * In both layouts, once the card has scrolled out of view a compact bar is
//   pinned at the top of the form's scroll area, with the card's own Start /
//   Resume / Stop; it goes when the whole card is back. It is an obstruction
//   to the viewport, so a field scrolled into view lands below it.
//
// Against a real `Services` graph and local database; the harness is
// `test/_support/record_screen_harness.dart`.

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/ui/features/tasks/views/task_edit_screen.dart';
import 'package:admin/ui/features/tasks/widgets/edit/task_edit_timer_card.dart';

import '../../../_support/record_screen_harness.dart';

Finder _clientField() => find.widgetWithText(TextField, 'Client');

final Finder _bar = find.byKey(const Key('task_edit_pinned_timer'));

Finder _inBar(String text) =>
    find.descendant(of: _bar, matching: find.text(text));

Finder _inCard(String text) => find.descendant(
  of: find.byType(TaskEditTimerCard),
  matching: find.text(text),
);

/// The form's own scroll view (pickers mount none until opened).
Finder get _form => find.byType(CustomScrollView).first;

/// A frame to scroll, one for the post-frame measure's `setState`, then the
/// bar's fade.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  for (final width in const [1000.0, 1300.0]) {
    final layout = width < 1100 ? 'narrow' : 'wide';

    recordScreenTest(
      'the $layout form: the timer is in view when the form opens',
      seed: (_) async {},
      size: Size(width, 760),
      screen: () => const TaskEditScreen(),
      ready: _clientField,
      body: (tester, screen) async {
        await screen.quiet();
        final start = tester.getRect(_inCard('Start'));
        expect(start.bottom, lessThanOrEqualTo(760));
        if (layout == 'narrow') {
          // invoiceninja/app#253: before the fields, not under them.
          expect(
            start.top,
            lessThan(tester.getRect(_clientField()).top),
            reason: 'the timer comes before the Client',
          );
        }
        expect(_bar, findsNothing, reason: 'the card itself is in view');
      },
    );

    recordScreenTest(
      'the $layout form pins the timer while its card is scrolled away',
      seed: (_) async {},
      size: Size(width, 760),
      screen: () => const TaskEditScreen(),
      ready: _clientField,
      body: (tester, screen) async {
        await screen.quiet();
        final card = tester.getRect(find.byType(TaskEditTimerCard));

        await tester.drag(_form, const Offset(0, -300));
        await _settle(tester);
        expect(_bar, findsOneWidget);
        // Over the card's own column: the same left and right edges.
        final bar = tester.getRect(_bar);
        expect(bar.left, card.left);
        expect(bar.right, card.right);
        expect(bar.top, greaterThanOrEqualTo(0));

        // The bar's Start is the card's: it starts the draft's timer, and
        // both then offer Stop.
        final vm = tester
            .widget<TaskEditTimerCard>(find.byType(TaskEditTimerCard))
            .vm;
        expect(vm.hasRunningEntry, isFalse);
        await tester.tap(_inBar('Start'));
        await _settle(tester);
        expect(vm.hasRunningEntry, isTrue);
        expect(_inBar('Stop'), findsOneWidget);
        expect(_inCard('Stop'), findsOneWidget);

        await tester.tap(_inBar('Stop'));
        await _settle(tester);
        expect(vm.hasRunningEntry, isFalse);
        expect(vm.draft.timeLog, hasLength(1));
        expect(_inBar('Resume'), findsOneWidget);
        expect(_inBar('Logged'), findsOneWidget);

        // A field scrolled to the top edge lands below the bar, not under it.
        final number = find.widgetWithText(TextField, 'Number');
        await Scrollable.ensureVisible(tester.element(number));
        await _settle(tester);
        expect(_bar, findsOneWidget);
        expect(
          tester.getRect(number).top,
          greaterThanOrEqualTo(tester.getRect(_bar).bottom),
        );

        // The whole card back in view: no bar.
        await tester.drag(_form, const Offset(0, 2000));
        await _settle(tester);
        expect(_bar, findsNothing);
      },
    );
  }
}
