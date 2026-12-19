import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/entity_links.dart' show kExpenseReviewRoute;
import 'package:admin/app/review_inbox_controller.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/domain/expenses/review_inbox.dart';
import 'package:admin/ui/features/expenses/review/review_inbox_actions.dart';
import 'package:admin/ui/features/expenses/review/review_inbox_screen.dart';

import '../../../_localization_helper.dart';
import '../../../app/_review_inbox_fixtures.dart';

class _NoActions implements ReviewInboxActions {
  @override
  Object? noSuchMethod(Invocation invocation) => null;
}

/// A visit to `/expenses/review` (docs/expense-review-inbox.md § The
/// dashboard panel): each opens on its `?kind=` chip, and Show older lasts
/// for the visit.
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

  setUp(() {
    source = FakeReviewInboxSource();
    // A pair, and a transaction that needs an expense.
    source.transactions.set([line('t1'), line('t2', amount: '99.00')]);
    source.expenses.set([expense('e1')]);
  });

  Widget host(ReviewInboxController c, Widget app) => reviewInboxProvider(
    c,
    child: Provider<ReviewInboxActions?>.value(value: _NoActions(), child: app),
  );

  Future<void> frames(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.pump(Duration.zero);
    }
  }

  bool selected(WidgetTester tester, String chip) => tester
      .widget<ChoiceChip>(find.byKey(ValueKey('review_chip_$chip')))
      .selected;

  testWidgets('a fresh visit opens on its kind, though the branch kept the '
      'last visit left on All', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final c = controller();
    final router = GoRouter(
      initialLocation: '/dashboard',
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (context, state, shell) => shell,
          branches: [
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/dashboard',
                  builder: (_, _) => const Text('dashboard'),
                ),
              ],
            ),
            StatefulShellBranch(
              routes: [
                GoRoute(path: kExpenseReviewRoute, builder: reviewInboxRoute),
              ],
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      host(
        c,
        MaterialApp.router(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          routerConfig: router,
        ),
      ),
    );
    final pairs = '$kExpenseReviewRoute?kind=${ReviewCardKind.pair.name}';
    router.go(pairs, extra: ReviewInboxVisit());
    await frames(tester);
    expect(selected(tester, 'pair'), isTrue);
    await tester.tap(find.byKey(const ValueKey('review_chip_all')));
    await frames(tester);
    expect(selected(tester, 'all'), isTrue);

    router.go('/dashboard');
    await frames(tester);
    router.go(pairs, extra: ReviewInboxVisit());
    await frames(tester);
    expect(selected(tester, 'pair'), isTrue);
  });

  testWidgets('Show older lasts for the visit: the normal window is back '
      'once the screen goes', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final c = controller();
    await tester.pumpWidget(
      host(
        c,
        MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: const ReviewInboxScreen(),
        ),
      ),
    );
    await frames(tester);
    c.setWide(true);
    await frames(tester);
    expect(c.windowDays, kReviewWideWindowDays);
    await tester.pumpWidget(const SizedBox.shrink());
    await frames(tester);
    expect(c.windowDays, kReviewWindowDays);
  });

  testWidgets('so does the account filter: the next visit is not narrowed '
      'with nothing to show for it', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final c = controller();
    await tester.pumpWidget(
      host(
        c,
        MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: const ReviewInboxScreen(),
        ),
      ),
    );
    await frames(tester);
    c.setAccountFilter('acct');
    await frames(tester);
    expect(c.accountFilter, 'acct');
    expect(find.text('Filters · Chase'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await frames(tester);
    expect(c.accountFilter, isNull);
  });
}
