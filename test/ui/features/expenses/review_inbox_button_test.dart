import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/entity_links.dart' show kExpenseReviewRoute;
import 'package:admin/app/review_inbox_controller.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/ui/features/expenses/widgets/review_inbox_button.dart';

import '../../../_localization_helper.dart';
import '../../../app/_review_inbox_fixtures.dart';

/// The Expenses list's Review button: there only while the inbox has cards,
/// and it opens `/expenses/review`.
void main() {
  late FakeReviewInboxSource source;

  ReviewInboxController controller() {
    final c = ReviewInboxController(
      session: ValueNotifier(reviewSession()),
      source: source,
      dismissals: ValueNotifier(''),
      saveDismissals: (_) async {},
      today: () => reviewToday,
      debounce: Duration.zero,
    );
    addTearDown(c.dispose);
    return c;
  }

  setUp(() => source = FakeReviewInboxSource());

  Future<GoRouter> pump(
    WidgetTester tester,
    ReviewInboxController? c, {
    bool wide = true,
  }) async {
    final router = GoRouter(
      initialLocation: '/expenses',
      routes: [
        GoRoute(
          path: '/expenses',
          builder: (_, _) => Scaffold(
            body: Center(child: ReviewInboxButton(wide: wide)),
          ),
        ),
        GoRoute(
          path: kExpenseReviewRoute,
          builder: (_, _) => const Text('the inbox'),
        ),
      ],
    );
    addTearDown(router.dispose);
    final app = MaterialApp.router(
      theme: buildInTheme(InTheme.light),
      localizationsDelegates: kTestLocalizationsDelegates,
      supportedLocales: kTestSupportedLocales,
      routerConfig: router,
    );
    await tester.pumpWidget(
      c == null ? app : reviewInboxProvider(c, child: app),
    );
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    return router;
  }

  testWidgets('no cards, no button', (tester) async {
    await pump(tester, controller());
    expect(find.byKey(ReviewInboxButton.buttonKey), findsNothing);
  });

  testWidgets('without the controller (a test, a fake) there is no button', (
    tester,
  ) async {
    await pump(tester, null);
    expect(find.byKey(ReviewInboxButton.buttonKey), findsNothing);
  });

  testWidgets('with a card it shows the count and opens the inbox', (
    tester,
  ) async {
    source.transactions.set([line('t1')]);
    source.expenses.set([expense('e1')]);
    final router = await pump(tester, controller());
    expect(find.byKey(ReviewInboxButton.buttonKey), findsOneWidget);
    expect(find.text('Review 1'), findsOneWidget);
    await tester.tap(find.byKey(ReviewInboxButton.buttonKey));
    await tester.pumpAndSettle();
    expect(
      router.routerDelegate.currentConfiguration.uri.path,
      kExpenseReviewRoute,
    );
    expect(find.text('the inbox'), findsOneWidget);
  });

  testWidgets('narrow: an icon with the count', (tester) async {
    source.transactions.set([line('t1')]);
    source.expenses.set([expense('e1')]);
    await pump(tester, controller(), wide: false);
    expect(find.byKey(ReviewInboxButton.buttonKey), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
  });

  testWidgets('through the app\'s provider, the controller stops watching '
      'once the button and the screen are gone', (tester) async {
    final c = controller();
    final show = ValueNotifier(true);
    addTearDown(show.dispose);
    await tester.pumpWidget(
      reviewInboxProvider(
        c,
        child: MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: show,
              builder: (context, on, _) => on
                  ? const ReviewInboxButton(wide: true)
                  : const SizedBox.shrink(),
            ),
          ),
        ),
      ),
    );
    await tester.pump(Duration.zero);
    expect(c.watching, isTrue, reason: 'the button listens');
    show.value = false;
    await tester.pump(Duration.zero);
    expect(c.watching, isFalse, reason: 'nothing listens now');
  });
}
