import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/entity_links.dart' show kExpenseReviewRoute;
import 'package:admin/app/review_inbox_controller.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/domain/expenses/duplicate_expenses.dart';
import 'package:admin/ui/features/dashboard/widgets/list_card_skeleton.dart';
import 'package:admin/ui/features/dashboard/widgets/review_inbox_card.dart';

import '../../../../_localization_helper.dart';
import '../../../../app/_review_inbox_fixtures.dart';

/// The dashboard's Expenses to review panel (docs/expense-review-inbox.md
/// § The dashboard panel).
void main() {
  late FakeReviewInboxSource source;
  late ValueNotifier<AuthSession?> session;

  ReviewInboxController controller() {
    final c = ReviewInboxController(
      session: session,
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
    session = ValueNotifier(reviewSession());
  });

  /// A pair, a transaction that needs an expense, a receipt that needs
  /// details and a duplicate; nothing needs a receipt.
  void seed() {
    source.transactions.set([line('t1'), line('t2', amount: '99.00')]);
    source.expenses.set([
      expense('e1'),
      expense('e_details', amount: '17.25', vendorId: ''),
      expense('e_dup', amount: '412.00', date: '2026-12-03'),
    ]);
    source.duplicateMatches = {
      'e_dup': DuplicateMatch(
        expense: expense('e_old', amount: '412.00', date: '2026-12-03'),
        reason: DuplicateReason.sameDetails,
        daysApart: 0,
      ),
    };
  }

  Future<GoRouter> pump(
    WidgetTester tester,
    ReviewInboxController c, {
    double width = 600,
    double textScale = 1,
    TextDirection direction = TextDirection.ltr,
    Listenable? backOnline,
  }) async {
    await tester.binding.setSurfaceSize(Size(width, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final router = GoRouter(
      initialLocation: '/dashboard',
      routes: [
        GoRoute(
          path: '/dashboard',
          builder: (_, _) => Scaffold(
            body: SingleChildScrollView(
              child: ReviewInboxCard(controller: c, backOnline: backOnline),
            ),
          ),
        ),
        GoRoute(
          path: kExpenseReviewRoute,
          builder: (_, state) =>
              Text('inbox ${state.uri.queryParameters['kind'] ?? 'all'}'),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        routerConfig: router,
        builder: (context, inner) => Directionality(
          textDirection: direction,
          child: MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: inner!,
          ),
        ),
      ),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump(Duration.zero);
    }
    return router;
  }

  testWidgets('a row per kind with cards, its count, none for a zero', (
    tester,
  ) async {
    seed();
    final c = controller();
    await pump(tester, c);
    expect(tester.takeException(), isNull);
    expect(find.text('Receipts to pair with transactions'), findsOneWidget);
    expect(find.text('Transactions with no expense'), findsOneWidget);
    expect(find.text('Receipts that need details'), findsOneWidget);
    expect(find.text('Possible duplicates'), findsOneWidget);
    expect(find.text('Transactions that need a receipt'), findsNothing);
    expect(find.text('Review 4'), findsOneWidget);
    expect(
      source.expenseFetches,
      hasLength(1),
      reason: 'the panel may ask for the check for more when it shows',
    );
  });

  testWidgets('Review N opens the inbox; a row opens it on its kind', (
    tester,
  ) async {
    seed();
    final c = controller();
    final router = await pump(tester, c);
    await tester.tap(find.text('Review 4'));
    await tester.pumpAndSettle();
    expect(find.text('inbox all'), findsOneWidget);
    router.go('/dashboard');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Receipts that need details'));
    await tester.pumpAndSettle();
    expect(
      router.routerDelegate.currentConfiguration.uri.toString(),
      '$kExpenseReviewRoute?kind=receiptNeedsDetails',
    );
  });

  testWidgets('a skeleton until the cards are worked out, and All caught up '
      'once they are and the check for more is done', (tester) async {
    final hold = Completer<void>();
    source.holdDuplicates = hold;
    final c = controller();
    await pump(tester, c);
    expect(find.byType(ListCardSkeleton), findsOneWidget);
    expect(find.text('All caught up'), findsNothing);
    hold.complete();
    for (var i = 0; i < 4; i++) {
      await tester.pump(Duration.zero);
    }
    expect(find.byType(ListCardSkeleton), findsNothing);
    expect(find.text('All caught up'), findsOneWidget);
  });

  testWidgets('a run that failed says so with Retry, never a skeleton for '
      'ever', (tester) async {
    seed();
    source.runError = Exception('store closed');
    final c = controller();
    await pump(tester, c);
    expect(find.byType(ListCardSkeleton), findsNothing);
    expect(find.text('Retry'), findsOneWidget);
    source.runError = null;
    await tester.tap(find.text('Retry'));
    for (var i = 0; i < 4; i++) {
      await tester.pump(Duration.zero);
    }
    expect(find.text('Possible duplicates'), findsOneWidget);
  });

  testWidgets('a company switch under the mounted panel asks for the new '
      'company\'s check', (tester) async {
    final c = controller();
    await pump(tester, c);
    expect(source.expenseFetches, hasLength(1));
    session.value = reviewSession(companyId: 'co2');
    for (var i = 0; i < 4; i++) {
      await tester.pump(Duration.zero);
    }
    expect(c.companyId, 'co2');
    expect(source.expenseFetches, hasLength(2));
  });

  testWidgets('an offline check goes again when the device is back online', (
    tester,
  ) async {
    source.online = false;
    final backOnline = ValueNotifier<int>(0);
    addTearDown(backOnline.dispose);
    final c = controller();
    await pump(tester, c, backOnline: backOnline);
    expect(c.coverage, ReviewCoverage.offline);
    source.online = true;
    backOnline.value++;
    for (var i = 0; i < 4; i++) {
      await tester.pump(Duration.zero);
    }
    expect(c.coverage, ReviewCoverage.done);
    expect(find.text('All caught up'), findsOneWidget);
  });

  testWidgets('a check that failed online says so, and its Retry asks '
      'again', (tester) async {
    source.fetchError = Exception('500');
    final c = controller();
    await pump(tester, c);
    expect(c.coverage, ReviewCoverage.failed);
    expect(
      find.text(
        'Nothing to review on this device. The check for more did not finish.',
      ),
      findsOneWidget,
    );
    final asked = source.expenseFetches.length;
    source.fetchError = null;
    await tester.tap(find.text('Retry'));
    for (var i = 0; i < 4; i++) {
      await tester.pump(Duration.zero);
    }
    expect(source.expenseFetches.length, greaterThan(asked));
    expect(c.coverage, ReviewCoverage.done);
  });

  testWidgets('never All caught up while the check for more is out', (
    tester,
  ) async {
    source.online = false;
    final c = controller();
    await pump(tester, c);
    expect(find.text('All caught up'), findsNothing);
    expect(
      find.text('Nothing to review on this device. Connect to check for more.'),
      findsOneWidget,
    );
  });

  testWidgets('fits a phone at 2x text, and right to left', (tester) async {
    seed();
    final c = controller();
    await pump(tester, c, width: 320, textScale: 2);
    expect(tester.takeException(), isNull);
    await pump(
      tester,
      c,
      width: 320,
      textScale: 2,
      direction: TextDirection.rtl,
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Possible duplicates'), findsOneWidget);
  });
}
