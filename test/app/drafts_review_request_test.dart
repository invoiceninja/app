import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/drafts_review_request.dart';
import 'package:admin/data/models/value/date.dart';

void main() {
  const day = Date(2027, 3, 16);

  test('taken once, by whoever is told', () {
    final request = DraftsReviewRequest();
    final got = <Date?>[];
    request.addListener(() => got.add(request.take()));
    request.ask(day);
    expect(got, [day]);
    expect(request.take(), isNull);
  });

  test('not taken within a minute, it moves no Day view opened later', () {
    var now = DateTime(2027, 3, 16, 17, 30);
    final request = DraftsReviewRequest(now: () => now)..ask(day);
    now = now.add(const Duration(seconds: 59));
    expect(request.take(), day);
    request.ask(day);
    now = now.add(const Duration(minutes: 1));
    expect(request.take(), isNull);
  });
}
