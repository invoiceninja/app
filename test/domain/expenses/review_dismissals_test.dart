import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/expenses/review_dismissals.dart';
import 'package:admin/domain/expenses/review_inbox.dart';

/// The review inbox's dismissals as the device stores them
/// (docs/expense-review-inbox.md § The inbox screen and its controller).
void main() {
  test('kept per company, oldest first; a key dismissed again is the '
      'newest', () {
    var json = '';
    json = recordReviewDismissal(json, 'co', 'pair:t1|e1');
    json = recordReviewDismissal(json, 'co', 'receipt:t2');
    json = recordReviewDismissal(json, 'other', 'receipt:t9');
    json = recordReviewDismissal(json, 'co', 'pair:t1|e1');
    expect(reviewDismissalsFor(json, 'co'), ['receipt:t2', 'pair:t1|e1']);
    expect(reviewDismissalsFor(json, 'other'), ['receipt:t9']);
  });

  test('capped at 500 per company, the oldest dropped first', () {
    var json = '';
    for (var i = 0; i <= kReviewDismissalCap; i++) {
      json = recordReviewDismissal(json, 'co', needsReceiptKey('t$i'));
    }
    final kept = reviewDismissalsFor(json, 'co');
    expect(kept, hasLength(kReviewDismissalCap));
    expect(kept.first, needsReceiptKey('t1'), reason: 't0 was the oldest');
    expect(kept.last, needsReceiptKey('t$kReviewDismissalCap'));
  });

  test('an Undo forgets one key', () {
    var json = recordReviewDismissal('', 'co', 'pair:t1|e1');
    json = recordReviewDismissal(json, 'co', 'receipt:t2');
    json = forgetReviewDismissal(json, 'co', 'pair:t1|e1');
    expect(reviewDismissalsFor(json, 'co'), ['receipt:t2']);
    expect(forgetReviewDismissal(json, 'co', 'nope'), json);
  });

  test('a tmp_ id reads as the real id its create got', () {
    final json = recordReviewDismissal(
      recordReviewDismissal('', 'co', pairKey('t1', 'tmp_a')),
      'co',
      needsReceiptKey('t2'),
    );
    expect(reviewDismissalTempIds(json, 'co'), {'tmp_a'});
    expect(reviewDismissalsRemapped(json, 'co', {'tmp_a': 'e1'}), {
      pairKey('t1', 'e1'),
      needsReceiptKey('t2'),
    });
    expect(reviewDismissalsRemapped(json, 'co', const {}), {
      pairKey('t1', 'tmp_a'),
      needsReceiptKey('t2'),
    });
  });

  test('garbage reads as nothing dismissed', () {
    expect(reviewDismissalsFor('not json', 'co'), isEmpty);
    expect(reviewDismissalsFor('{"co": 3}', 'co'), isEmpty);
    expect(
      recordReviewDismissal('[]', 'co', 'receipt:t'),
      '{"co":["receipt:t"]}',
    );
  });

  test('a dismissal is pruned once its records are deleted or, for a pair, '
      'linked; one naming a record the device does not hold stays', () {
    final stored = [
      pairKey('t1', 'e1'),
      pairKey('t2', 'e2'),
      pairKey('t3', 'tmp_e3'),
      needsReceiptKey('t4'),
      needsReceiptKey('t5'),
      pairKey('t6', 'e6'),
    ];
    expect(
      reviewDismissalsToPrune(
        stored,
        remap: const {'tmp_e3': 'e3'},
        deleted: (transactions: const {'t4'}, expenses: const {'e2'}),
        linked: (transactions: const {'t5'}, expenses: const {'e1', 'e3'}),
      ),
      {
        pairKey('t1', 'e1'),
        pairKey('t2', 'e2'),
        pairKey('t3', 'tmp_e3'),
        needsReceiptKey('t4'),
      },
      reason: 'a converted transaction is what "needs a receipt" is about',
    );
    expect(
      forgetReviewDismissals(
        recordReviewDismissal(
          recordReviewDismissal('', 'co', 'a:1'),
          'co',
          'b:2',
        ),
        'co',
        {'a:1'},
      ),
      '{"co":["b:2"]}',
    );
  });

  test('an id is read against its own table: a transaction and an expense '
      'may share one', () {
    // Expense #7 and transaction #7 have the same hashed id.
    final stored = [
      pairKey('h7', 'e1'),
      needsReceiptKey('h7'),
      pairKey('t2', 'h7'),
    ];
    expect(
      reviewDismissalsToPrune(
        stored,
        remap: const {},
        deleted: (transactions: const {}, expenses: const {'h7'}),
        linked: (transactions: const {}, expenses: const {}),
      ),
      {pairKey('t2', 'h7')},
      reason: 'only the key naming h7 as its expense',
    );
    expect(
      reviewDismissalsToPrune(
        stored,
        remap: const {},
        deleted: (transactions: const {}, expenses: const {}),
        linked: (transactions: const {}, expenses: const {'h7'}),
      ),
      {pairKey('t2', 'h7')},
    );
  });
}
