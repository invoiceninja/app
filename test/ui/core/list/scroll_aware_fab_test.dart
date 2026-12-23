// The create button steps aside while its list scrolls down, so it is never
// over the amount being read, and is always there when it has to be: at the
// top, at the end, over a list that cannot scroll, for a screen reader, for
// the keyboard's focus and under a pointer.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/ui/core/list/scroll_aware_fab.dart';

void main() {
  Future<void> pump(
    WidgetTester tester, {
    int rows = 40,
    bool alwaysShown = false,
    bool accessibleNavigation = false,
    FabScrollVisibility? visibility,
    VoidCallback? onPressed,
    Widget? body,
    bool reduceMotion = false,
  }) async {
    final v = visibility ?? FabScrollVisibility();
    if (visibility == null) addTearDown(v.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            accessibleNavigation: accessibleNavigation,
            disableAnimations: reduceMotion,
          ),
          child: child!,
        ),
        home: Scaffold(
          floatingActionButton: ScrollAwareFab(
            visibility: v,
            alwaysShown: alwaysShown,
            child: FloatingActionButton(
              onPressed: onPressed ?? () {},
              child: const Icon(Icons.add),
            ),
          ),
          body: FabScrollListener(
            visibility: v,
            child:
                body ??
                ListView(
                  key: const ValueKey('page'),
                  children: [
                    for (var i = 0; i < rows; i++)
                      SizedBox(height: 60, child: Text('row $i')),
                  ],
                ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  bool shown(WidgetTester tester) =>
      find.byType(FloatingActionButton).hitTestable().evaluate().isNotEmpty;

  Future<void> scroll(WidgetTester tester, double dy, {Finder? on}) async {
    await tester.drag(on ?? find.byKey(const ValueKey('page')), Offset(0, dy));
    await tester.pumpAndSettle();
  }

  testWidgets('hides on the way down, and comes back on the first scroll up', (
    tester,
  ) async {
    var pressed = 0;
    await pump(tester, onPressed: () => pressed++);
    expect(shown(tester), isTrue);
    final spot = tester.getCenter(find.byType(FloatingActionButton));

    await scroll(tester, -300);
    expect(shown(tester), isFalse);
    // Where it was belongs to the row under it.
    await tester.tapAt(spot);
    expect(pressed, 0);

    await scroll(tester, 60);
    expect(shown(tester), isTrue);
    await tester.tapAt(spot);
    expect(pressed, 1);
  });

  testWidgets('follows a flick too quick to be a drag', (tester) async {
    // Long enough that the flick's own speed can't take it to the end, where
    // the button always shows.
    await pump(tester, rows: 1000);
    // Under the slop, past it, and up: the page moves by its speed alone, and
    // no `UserScrollNotification` is sent.
    Future<void> flick(double sign) async {
      final at = tester.getCenter(find.byKey(const ValueKey('page')));
      final pointer = TestPointer();
      Duration ms(int v) => Duration(milliseconds: v);
      await tester.sendEventToBinding(pointer.down(at));
      await tester.sendEventToBinding(
        pointer.move(at + Offset(0, 8 * sign), timeStamp: ms(8)),
      );
      await tester.sendEventToBinding(
        pointer.move(at + Offset(0, 16 * sign), timeStamp: ms(16)),
      );
      await tester.sendEventToBinding(
        pointer.move(at + Offset(0, 60 * sign), timeStamp: ms(24)),
      );
      await tester.sendEventToBinding(pointer.up(timeStamp: ms(26)));
      await tester.pumpAndSettle();
    }

    double top() => tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position
        .pixels;

    await flick(-1);
    final down = top();
    expect(down, greaterThan(0));
    expect(shown(tester), isFalse);
    await flick(-1);
    await flick(1);
    expect(top(), greaterThan(0));
    expect(shown(tester), isTrue);
  });

  testWidgets('stays when the app scrolls, not a finger', (tester) async {
    await pump(tester);
    tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position
        .jumpTo(300);
    await tester.pumpAndSettle();
    expect(shown(tester), isTrue);
  });

  testWidgets('is there at the end of the list, and stays when the drag goes '
      'on', (tester) async {
    await pump(tester);
    await scroll(tester, -300);
    expect(shown(tester), isFalse);
    await scroll(tester, -5000);
    expect(shown(tester), isTrue);
    await scroll(tester, -200);
    expect(shown(tester), isTrue);
  });

  testWidgets('is there at the top, a pull to refresh included', (
    tester,
  ) async {
    await pump(tester);
    await scroll(tester, 200);
    expect(shown(tester), isTrue);
  });

  testWidgets('comes back when the list gets too short to scroll', (
    tester,
  ) async {
    final v = FabScrollVisibility();
    addTearDown(v.dispose);
    await pump(tester, visibility: v);
    await scroll(tester, -300);
    expect(shown(tester), isFalse);
    // A filter leaves three rows: no scroll will ever bring it back.
    await pump(tester, visibility: v, rows: 3);
    expect(shown(tester), isTrue);
  });

  testWidgets('never hides for a screen reader', (tester) async {
    await pump(tester, accessibleNavigation: true);
    await scroll(tester, -300);
    expect(shown(tester), isTrue);
  });

  testWidgets('never hides with nothing under it', (tester) async {
    await pump(tester, alwaysShown: true);
    await scroll(tester, -300);
    expect(shown(tester), isTrue);
  });

  testWidgets("the keyboard's focus brings it back", (tester) async {
    await pump(tester);
    await scroll(tester, -300);
    expect(shown(tester), isFalse);
    Focus.of(
      tester.element(
        find.descendant(
          of: find.byType(FloatingActionButton),
          matching: find.byIcon(Icons.add),
        ),
      ),
    ).requestFocus();
    await tester.pumpAndSettle();
    expect(shown(tester), isTrue);
  });

  testWidgets('goes at once with reduced motion', (tester) async {
    await pump(tester, reduceMotion: true);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('page'))),
    );
    await gesture.moveBy(const Offset(0, -40));
    await gesture.moveBy(const Offset(0, -40));
    await tester.pump();
    await tester.pump();
    expect(
      tester
          .widget<ScaleTransition>(
            find.descendant(
              of: find.byType(ScrollAwareFab),
              matching: find.byType(ScaleTransition),
            ),
          )
          .scale
          .value,
      0,
    );
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('a list inside a card, or a sideways one, does not move it', (
    tester,
  ) async {
    await pump(
      tester,
      body: ListView(
        key: const ValueKey('page'),
        children: [
          SizedBox(
            height: 200,
            child: ListView(
              key: const ValueKey('inner'),
              children: [for (var i = 0; i < 20; i++) Text('inner $i')],
            ),
          ),
          SizedBox(
            height: 60,
            child: ListView(
              key: const ValueKey('sideways'),
              scrollDirection: Axis.horizontal,
              children: [
                for (var i = 0; i < 20; i++)
                  SizedBox(width: 120, child: Text('tab $i')),
              ],
            ),
          ),
          const SizedBox(height: 3000),
        ],
      ),
    );
    await scroll(tester, -100, on: find.byKey(const ValueKey('inner')));
    expect(shown(tester), isTrue);
    await tester.drag(
      find.byKey(const ValueKey('sideways')),
      const Offset(-300, 0),
    );
    await tester.pumpAndSettle();
    expect(shown(tester), isTrue);
  });

  testWidgets(
    'under a pointer it stays',
    (tester) async {
      await pump(tester);
      await scroll(tester, -300);
      expect(shown(tester), isTrue);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );
}
