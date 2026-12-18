import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/review_inbox_controller.dart';

import '_review_inbox_fixtures.dart';

/// Expenses' `review` sidebar badge (docs/expense-review-inbox.md § The
/// badge): the review inbox's cards, a listener only while subscribed, and
/// never a fetch.
void main() {
  late FakeReviewInboxSource source;

  ReviewInboxController build() {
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

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 20));

  test('counts the cards once they are worked out, never asks the '
      'server, and lets the controller go idle when it is gone', () async {
    source.transactions.set([line('t1'), line('t2', amount: '99.00')]);
    source.expenses.set([expense('e1')]);
    final c = build();
    expect(c.watching, isFalse);
    final counts = <int>[];
    final sub = reviewInboxCount(c, reviewCo).listen(counts.add);
    expect(c.watching, isTrue, reason: 'a showing badge is a listener');
    expect(counts, isEmpty, reason: 'unknown is not zero');
    await settle();
    // A pair and a transaction that needs an expense.
    expect(counts, [2]);
    expect(source.transactionFetches, isEmpty);
    expect(source.expenseFetches, isEmpty);
    await sub.cancel();
    expect(c.watching, isFalse);
  });

  test('another company\'s count is not this one\'s', () async {
    source.transactions.set([line('t1')]);
    source.expenses.set([expense('e1')]);
    final c = build();
    final counts = <int>[];
    final sub = reviewInboxCount(c, 'other').listen(counts.add);
    await settle();
    expect(counts, isEmpty);
    await sub.cancel();
  });
}
