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
}
