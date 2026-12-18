import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/review_inbox_controller.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/domain/expenses/bank_link_claims.dart';
import 'package:admin/domain/expenses/review_dismissals.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/domain/expenses/review_inbox.dart';

import '_review_inbox_fixtures.dart';

/// The review inbox's controller (docs/expense-review-inbox.md § The inbox
/// screen and its controller): what it watches, when it runs, what it
/// drops, and who sees what.
void main() {
  late FakeReviewInboxSource source;
  late ValueNotifier<AuthSession?> session;
  late ValueNotifier<String> dismissals;

  ReviewInboxController build({
    Duration debounce = const Duration(milliseconds: 300),
  }) {
    final c = ReviewInboxController(
      session: session,
      source: source,
      dismissals: dismissals,
      saveDismissals: (json) async => dismissals.value = json,
      today: () => reviewToday,
      debounce: debounce,
    );
    addTearDown(c.dispose);
    return c;
  }

  /// A listener, which is what starts the watches.
  void listen(ReviewInboxController c) {
    void noop() {}
    c.addListener(noop);
    addTearDown(() => c.removeListener(noop));
  }

  setUp(() {
    source = FakeReviewInboxSource();
    session = ValueNotifier(reviewSession());
    dismissals = ValueNotifier('');
  });

  /// One exact pair: the receipt and the charge on the same day.
  void seedPair() {
    source.transactions.set([line('t1')]);
    source.expenses.set([expense('e1')]);
  }

  testWidgets('runs once the inputs stay put for the debounce, never before, '
      'and once for a burst', (tester) async {
    final c = build();
    listen(c);
    await tester.pump(Duration.zero);
    final first = source.runs;
    seedPair();
    await tester.pump(const Duration(milliseconds: 100));
    source.uploading.set({'x'});
    await tester.pump(const Duration(milliseconds: 100));
    source.hasCategories.set(true);
    await tester.pump(const Duration(milliseconds: 299));
    expect(source.runs, first, reason: 'still inside the debounce');
    expect(c.cards, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump(Duration.zero);
    expect(source.runs, first + 1, reason: 'the burst is one run');
    expect(c.cards.single.kind, ReviewCardKind.pair);
    expect(c.counts, {ReviewCardKind.pair: 1});
  });

  testWidgets('a run overtaken by a newer emission is dropped', (tester) async {
    final c = build();
    listen(c);
    seedPair();
    // The first run waits on its duplicates…
    final hold = Completer<void>();
    source.holdDuplicates = hold;
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(Duration.zero);
    // …while the expense leaves; the second run answers at once.
    source.holdDuplicates = null;
    source.expenses.set(const []);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(Duration.zero);
    expect(c.cards.single.kind, ReviewCardKind.transactionNeedsExpense);
    hold.complete();
    await tester.pump(Duration.zero);
    expect(
      c.cards.single.kind,
      ReviewCardKind.transactionNeedsExpense,
      reason: 'the stale run never replaces the newer answer',
    );
  });

  testWidgets('a queued claim on the transaction takes the pair away', (
    tester,
  ) async {
    final c = build(debounce: Duration.zero);
    listen(c);
    seedPair();
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    expect(c.cards.single.key, pairKey('t1', 'e1'));
    source.claims.set(
      const BankLinkClaims(transactionIds: {'t1'}, expenseIds: {'e1'}),
    );
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    expect(c.cards, isEmpty);
  });

  testWidgets('a dismissal takes the card away at once, and its Undo brings '
      'it back', (tester) async {
    final c = build(debounce: Duration.zero);
    listen(c);
    seedPair();
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    final key = pairKey('t1', 'e1');
    unawaited(c.dismiss(key));
    expect(c.cards, isEmpty, reason: 'gone before the next run');
    expect(reviewDismissalsFor(dismissals.value, reviewCo), [key]);
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    // The transaction is free again, so it asks for an expense.
    expect(c.cards.single.kind, ReviewCardKind.transactionNeedsExpense);
    await c.undismiss(key);
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    expect(c.cards.single.key, key);
    expect(reviewDismissalsFor(dismissals.value, reviewCo), isEmpty);
  });

  testWidgets('a dismissal made on a tmp_ expense holds once its create '
      'lands', (tester) async {
    dismissals.value = recordReviewDismissal(
      '',
      reviewCo,
      pairKey('t1', 'tmp_new'),
    );
    source.remap = {'tmp_new': 'e1'};
    final c = build(debounce: Duration.zero);
    listen(c);
    seedPair();
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    expect(
      c.cards.map((x) => x.key),
      isNot(contains(pairKey('t1', 'e1'))),
      reason: 'the stored tmp_ key is read as the real id',
    );
  });

  testWidgets('without the right to link, no transaction is watched and no '
      'bank card shows', (tester) async {
    session.value = reviewSession(isAdmin: false, permissions: 'view_expense');
    final c = build(debounce: Duration.zero);
    listen(c);
    seedPair();
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    expect(c.enabled, isTrue);
    expect(c.bankCards, isFalse);
    expect(source.transactionsWatched, 0);
    expect(c.cards, isEmpty);
  });

  testWidgets('nothing is watched without a listener', (tester) async {
    final c = build(debounce: Duration.zero);
    seedPair();
    await tester.pump(Duration.zero);
    expect(source.transactionsWatched, 0);
    expect(c.cards, isEmpty);
  });

  testWidgets('a run that keeps failing ends in a state the screen can '
      'show, and Retry runs again', (tester) async {
    source.runError = Exception('store closed');
    final c = build(debounce: Duration.zero);
    listen(c);
    seedPair();
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    expect(c.runFailed, isTrue);
    expect(c.checking, isFalse, reason: 'never checking for ever');
    source.runError = null;
    c.retry();
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    expect(c.runFailed, isFalse);
    expect(c.cards.single.kind, ReviewCardKind.pair);
  });

  testWidgets('a dismissal is undone in the company it was made in, whatever '
      'is open by then', (tester) async {
    final c = build(debounce: Duration.zero);
    final key = pairKey('t1', 'e1');
    await c.dismiss(key);
    session.value = reviewSession(companyId: 'co2');
    await c.undismiss(key, companyId: reviewCo);
    expect(reviewDismissalsFor(dismissals.value, reviewCo), isEmpty);
  });

  testWidgets('a dismissal whose expense is now linked is pruned', (
    tester,
  ) async {
    dismissals.value = recordReviewDismissal(
      recordReviewDismissal('', reviewCo, pairKey('t1', 'e9')),
      reviewCo,
      pairKey('t1', 'e1'),
    );
    source.extraExpenses.add(
      Expense.fromApi(expenseApi('e9', transactionId: 't_other')),
    );
    final c = build(debounce: Duration.zero);
    listen(c);
    seedPair();
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    expect(reviewDismissalsFor(dismissals.value, reviewCo), [
      pairKey('t1', 'e1'),
    ]);
    expect(c.dismissed.map((d) => d.key), [pairKey('t1', 'e1')]);
    expect(c.dismissed.single.expense?.id, 'e1');
  });

  testWidgets('the account filter shows that account\'s transactions '
      'only', (tester) async {
    source.accounts.set(const [
      (id: 'acct', name: 'Chase'),
      (id: 'amex', name: 'Amex'),
    ]);
    source.transactions.set([
      line('t1'),
      line('t2', amount: '20.00', account: 'amex'),
    ]);
    source.expenses.set([expense('e1'), expense('e2', amount: '20.00')]);
    final c = build(debounce: Duration.zero);
    listen(c);
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    expect(c.counts[ReviewCardKind.pair], 2);
    c.setAccountFilter('amex');
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    expect(c.cards.map((x) => x.key), [pairKey('t2', 'e2')]);
  });

  testWidgets('the account filter goes with a company switch, and one '
      'naming no active account is ignored', (tester) async {
    source.transactions.set([line('t1')]);
    source.expenses.set([expense('e1')]);
    final c = build(debounce: Duration.zero);
    listen(c);
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    c.setAccountFilter('gone');
    expect(c.cards, hasLength(1), reason: 'no such account: ignored');
    c.setAccountFilter('acct');
    session.value = reviewSession(companyId: 'co2');
    expect(c.accountFilter, isNull);
  });

  testWidgets('a receipt that pairs with another account\'s charge is not '
      'shown as lone under the account filter', (tester) async {
    source.accounts.set(const [
      (id: 'acct', name: 'Chase'),
      (id: 'amex', name: 'Amex'),
    ]);
    source.transactions.set([line('t2', amount: '20.00', account: 'amex')]);
    // No vendor: alone, it would need details.
    source.expenses.set([expense('e2', amount: '20.00', vendorId: '')]);
    final c = build(debounce: Duration.zero);
    listen(c);
    c.setAccountFilter('acct');
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    expect(c.cards, isEmpty);
  });

  testWidgets('Show older widens the window to 365 days, the watches and '
      'the check for more with it', (tester) async {
    final c = build(debounce: Duration.zero);
    listen(c);
    await tester.pump(Duration.zero);
    await c.ensureCoverage();
    final before = source.transactionsWatched;
    c.setWide(true);
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    expect(c.windowDays, kReviewWideWindowDays);
    expect(source.transactionsWatched, before + 1);
    expect(source.transactionFetches.last.$1, reviewToday.addDays(-365));
    // A transaction 200 days old is in the wider window.
    source.transactions.set([line('t1', date: '2026-06-01')]);
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    expect(c.cards.single.kind, ReviewCardKind.transactionNeedsExpense);
  });

  group('gates', () {
    AuthCompany company({
      bool admin = false,
      String permissions = '',
      int modules = kExpensesAndTransactions,
    }) => reviewSession(
      isAdmin: admin,
      permissions: permissions,
      modules: modules,
    ).currentCompany!;

    test('an admin with both modules sees every card', () {
      expect(reviewInboxGates(company(admin: true)), (
        enabled: true,
        bankCards: true,
      ));
    });

    test('no Expenses module or no view_expense: no inbox', () {
      expect(
        reviewInboxGates(company(admin: true, modules: 256)).enabled,
        false,
      );
      expect(
        reviewInboxGates(company(permissions: 'view_bank_transaction')).enabled,
        false,
      );
      expect(reviewInboxGates(null).enabled, false);
    });

    test('bank cards need the Transactions module, view_bank_transaction '
        'and edit_bank_transaction', () {
      expect(
        reviewInboxGates(company(admin: true, modules: 16)).bankCards,
        false,
      );
      expect(
        reviewInboxGates(
          company(permissions: 'view_expense,view_bank_transaction'),
        ).bankCards,
        false,
        reason: 'linking needs edit',
      );
      expect(
        reviewInboxGates(
          company(permissions: 'view_expense,edit_bank_transaction'),
        ).bankCards,
        true,
        reason: 'edit implies view',
      );
      expect(
        reviewInboxGates(
          company(permissions: 'view_expense,create_bank_transaction'),
        ).bankCards,
        false,
        reason: 'create may link on the server, but Undo needs edit',
      );
    });
  });

  group('coverage', () {
    testWidgets('runs once per company, and is checking until it is done', (
      tester,
    ) async {
      final c = build(debounce: Duration.zero);
      listen(c);
      await tester.pump(Duration.zero);
      await tester.pump(Duration.zero);
      expect(c.coverage, ReviewCoverage.idle);
      source.holdFetches = Completer<void>();
      unawaited(c.ensureCoverage());
      await tester.pump(Duration.zero);
      expect(c.coverage, ReviewCoverage.checking);
      expect(c.checking, isTrue);
      unawaited(c.ensureCoverage());
      await tester.pump(Duration.zero);
      expect(source.transactionFetches, hasLength(1));
      expect(source.expenseFetches, hasLength(1));
      source.holdFetches!.complete();
      await tester.pump(Duration.zero);
      await tester.pump(Duration.zero);
      expect(c.coverage, ReviewCoverage.done);
      expect(c.checking, isFalse);
      await c.ensureCoverage();
      expect(source.transactionFetches, hasLength(1), reason: 'once only');
      // The window, and the expenses' five days more.
      expect(source.transactionFetches.single, (
        reviewToday.addDays(-kReviewWindowDays),
        reviewToday,
      ));
      expect(source.expenseFetches.single, (
        reviewToday.addDays(-kReviewWindowDays - kPairDaysAfter),
        reviewToday,
      ));
    });

    testWidgets('a wipe in the same session asks again', (tester) async {
      final c = build(debounce: Duration.zero);
      await c.ensureCoverage();
      expect(c.coverage, ReviewCoverage.done);
      source.generation++;
      expect(c.coverage, ReviewCoverage.idle);
      await c.ensureCoverage();
      expect(source.expenseFetches, hasLength(2));
    });

    testWidgets('offline, nothing is fetched and the next opening asks '
        'again', (tester) async {
      final c = build(debounce: Duration.zero);
      source.online = false;
      await c.ensureCoverage();
      expect(c.coverage, ReviewCoverage.offline);
      expect(source.expenseFetches, isEmpty);
      source.online = true;
      await c.ensureCoverage();
      expect(c.coverage, ReviewCoverage.done);
      expect(source.expenseFetches, hasLength(1));
    });

    testWidgets('a failed fetch is forgotten', (tester) async {
      final c = build(debounce: Duration.zero);
      source.fetchError = Exception('500');
      await c.ensureCoverage();
      expect(c.coverage, ReviewCoverage.failed);
      source.fetchError = null;
      await c.ensureCoverage();
      expect(c.coverage, ReviewCoverage.done);
    });

    testWidgets('without bank cards only the expenses are fetched', (
      tester,
    ) async {
      session.value = reviewSession(
        isAdmin: false,
        permissions: 'view_expense',
      );
      final c = build(debounce: Duration.zero);
      await c.ensureCoverage();
      expect(source.transactionFetches, isEmpty);
      expect(source.expenseFetches, hasLength(1));
    });
  });
}
