import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show BuildContext;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:admin/app/entity_links.dart';
import 'package:admin/app/entity_modules.dart';
import 'package:admin/app/router.dart' show buildRouter, companySafeLocation;
import 'package:admin/domain/entity_registry.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/ui/features/expenses/review/review_inbox_screen.dart';

/// `/expenses/review` (docs/expense-review-inbox.md): a page under the
/// Expenses list, routed before `/expenses/:id`, which a link may name and
/// a company switch keeps.
void main() {
  EntityRegistry registry() => EntityRegistry({
    for (final m in [...kWiredEntityModules, ...kDisabledEntityModules])
      m.type: m.toHandlers(DisabledEntityDispatcher(m.type)),
  }, branchOrder: kBranchOrder);

  test('the route is the review inbox, never an expense whose id is '
      '"review"', () {
    final router = buildRouter(
      isAuthenticated: () => true,
      postLoginRoute: () => '/clients',
      refreshListenable: ValueNotifier<int>(0),
      registry: registry(),
    );
    addTearDown(router.dispose);
    final match = router.configuration.findMatch(
      Uri.parse(kExpenseReviewRoute),
    );
    expect(match.isError, isFalse);
    final route = match.last.route;
    expect(route.path, kExpenseReviewRoute);
    expect(
      route.builder!(_FakeContext(), _FakeState()),
      isA<ReviewInboxScreen>(),
    );
    // A record still opens as one.
    final record = router.configuration.findMatch(Uri.parse('/expenses/Ab12'));
    expect(record.last.route.path, '/expenses/:id');
  });

  test('the Expenses branch still opens on its list', () {
    final handlers = registry()[EntityType.expense]!;
    expect(handlers.listPageRoutes, isNotEmpty);
    final router = buildRouter(
      isAuthenticated: () => true,
      postLoginRoute: () => '/clients',
      refreshListenable: ValueNotifier<int>(0),
      registry: registry(),
    );
    addTearDown(router.dispose);
    final shell = router.configuration.routes
        .whereType<StatefulShellRoute>()
        .single;
    final branch = shell.branches.firstWhere(
      (b) => b.routes.any((r) => r is GoRoute && r.path == kExpenseReviewRoute),
    );
    expect(branch.initialLocation, '/expenses');
  });

  test('a link may name it, with or without a company', () {
    final r = registry();
    for (final link in [
      'invoiceninja://app/expenses/review',
      'invoiceninja://app/expenses/review?company=co1',
      'https://invoicing.co/app/expenses/review?company=co1',
    ]) {
      final target = parseAppDeepLink(Uri.parse(link), r);
      expect(target?.path, kExpenseReviewRoute, reason: link);
    }
    expect(
      parseAppDeepLink(
        Uri.parse('invoiceninja://app/expenses/review?company=co1'),
        r,
      )?.companyId,
      'co1',
    );
    // Nothing under it is a page.
    expect(
      parseAppDeepLink(Uri.parse('invoiceninja://app/expenses/review/x/y'), r),
      isNull,
    );
  });

  test('a company switch keeps it: it follows the active company', () {
    expect(
      companySafeLocation(kExpenseReviewRoute, const ['/expenses']),
      kExpenseReviewRoute,
    );
    expect(
      companySafeLocation('/expenses/Ab12', const ['/expenses']),
      '/expenses',
    );
  });
}

class _FakeContext extends Fake implements BuildContext {}

class _FakeState extends Fake implements GoRouterState {
  @override
  Uri get uri => Uri.parse(kExpenseReviewRoute);

  @override
  Object? get extra => null;
}
