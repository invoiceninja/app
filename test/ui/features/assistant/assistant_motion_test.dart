import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/ui/features/assistant/assistant_motion.dart';

Widget _app(Widget child, {bool reduced = false}) => MaterialApp(
  theme: buildInTheme(InTheme.light),
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: reduced),
    child: Scaffold(body: Center(child: child)),
  ),
);

void main() {
  group('the typing dots run only while the app is resumed', () {
    void setLifecycle(WidgetTester tester, AppLifecycleState state) =>
        tester.binding.handleAppLifecycleStateChanged(state);

    testWidgets('they stop drawing frames when the app is not in front', (
      tester,
    ) async {
      addTearDown(() => setLifecycle(tester, AppLifecycleState.resumed));
      await tester.pumpWidget(_app(const AssistantTypingDots()));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.binding.hasScheduledFrame, isTrue);

      setLifecycle(tester, AppLifecycleState.inactive);
      await tester.pump();
      expect(tester.binding.hasScheduledFrame, isFalse);

      setLifecycle(tester, AppLifecycleState.resumed);
      await tester.pump();
      expect(tester.binding.hasScheduledFrame, isTrue);
    });

    testWidgets('with reduced motion they never move', (tester) async {
      await tester.pumpWidget(_app(const AssistantTypingDots(), reduced: true));
      await tester.pump();
      expect(tester.binding.hasScheduledFrame, isFalse);
    });
  });

  testWidgets('a new item appears once: rebuilt, it stays still', (
    tester,
  ) async {
    var seen = false;
    Widget item() => _app(
      AssistantAppear(
        seen: seen,
        onShown: () => seen = true,
        child: const Text('hello'),
      ),
    );

    await tester.pumpWidget(item());
    expect(seen, isTrue);
    expect(find.byType(FadeTransition), findsWidgets);
    await tester.pumpAndSettle();

    // Scrolled away and back: mounted again, already seen.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(item());
    expect(
      find.descendant(
        of: find.byType(AssistantAppear),
        matching: find.byType(FadeTransition),
      ),
      findsNothing,
    );
  });
}
