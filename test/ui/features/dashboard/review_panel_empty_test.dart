import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/review_inbox_controller.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/repositories/dashboard_repository.dart';
import 'package:admin/data/repositories/statics_repository.dart';
import 'package:admin/data/services/statics_service.dart';
import 'package:admin/ui/features/dashboard/view_models/dashboard_view_model.dart';

import '../../../app/_review_inbox_fixtures.dart';
import '_fake_dashboard_repo.dart';

/// Hide empty panels and Expenses to review (docs/expense-review-inbox.md
/// § The dashboard panel): empty only once the cards are worked out and the
/// check for more is done — never before.
void main() {
  late AppDatabase db;
  late FakeReviewInboxSource source;
  late ReviewInboxController controller;
  late DashboardViewModel vm;

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 60));

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    source = FakeReviewInboxSource();
    controller = ReviewInboxController(
      session: ValueNotifier(reviewSession()),
      source: source,
      dismissals: ValueNotifier(''),
      saveDismissals: (_) async {},
      today: () => reviewToday,
      debounce: Duration.zero,
    );
    vm = DashboardViewModel(
      repo: FakeDashboardRepo(db),
      companyId: reviewCo,
      navStateDao: db.navStateDao,
      statics: StaticsRepository(
        db: db,
        service: StaticsService(dummyDashboardClient),
      ),
      reviewInbox: controller,
    );
    await settle();
  });

  tearDown(() async {
    vm.dispose();
    controller.dispose();
    await db.close();
  });

  /// Waits for [done], at most two seconds: the view model's start reads
  /// the store before it watches the inbox.
  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  bool empty() => vm.emptyPanels.value.contains(DashboardKind.expensesReview);

  test('nothing to review is empty only after the check for more', () async {
    await until(() => controller.ready);
    expect(controller.watching, isTrue, reason: 'the panel shows');
    expect(controller.ready, isTrue);
    expect(controller.totalCount, 0);
    expect(empty(), isFalse, reason: 'the server not asked yet: unknown');
    await controller.ensureCoverage();
    await until(empty);
    expect(empty(), isTrue);
    source.transactions.set([line('t1')]);
    await until(() => !empty());
    expect(empty(), isFalse);
  });

  test('never empty before the cards are worked out', () async {
    source.runError = Exception('store closed');
    final c = ReviewInboxController(
      session: ValueNotifier(reviewSession()),
      source: source,
      dismissals: ValueNotifier(''),
      saveDismissals: (_) async {},
      today: () => reviewToday,
      debounce: Duration.zero,
    );
    addTearDown(c.dispose);
    final other = DashboardViewModel(
      repo: FakeDashboardRepo(db),
      companyId: reviewCo,
      navStateDao: db.navStateDao,
      statics: StaticsRepository(
        db: db,
        service: StaticsService(dummyDashboardClient),
      ),
      reviewInbox: c,
    );
    addTearDown(other.dispose);
    await until(() => c.watching);
    await c.ensureCoverage();
    await settle();
    expect(c.ready, isFalse);
    expect(
      other.emptyPanels.value,
      isNot(contains(DashboardKind.expensesReview)),
    );
  });

  test('a hidden panel lets the controller go idle', () async {
    await until(() => controller.watching);
    expect(controller.watching, isTrue);
    vm.setPanelVisible(DashboardKind.expensesReview, false);
    expect(controller.watching, isFalse);
  });
}
