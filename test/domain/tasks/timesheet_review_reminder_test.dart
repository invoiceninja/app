import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/tasks/auto_timesheets.dart';
import 'package:admin/domain/tasks/timesheet_review_reminder.dart';

DateTime _at(int h, [int m = 0]) => DateTime(2027, 3, 16, h, m).toUtc();

ActivityRecord _rec(
  DateTime start,
  DateTime end, {
  String companyId = '',
  List<ActivityGap> gaps = const [],
}) => ActivityRecord(
  appId: 'com.apple.TextEdit',
  appName: 'TextEdit',
  start: start,
  end: end,
  companyId: companyId,
  gaps: gaps,
);

void main() {
  test('off unless a time of day is stored', () {
    expect(reviewReminderOf(''), isNull);
    expect(reviewReminderOf('later'), isNull);
    expect(reviewReminderOf('-1'), isNull);
    expect(reviewReminderOf('1440'), isNull);
    expect(reviewReminderOf('0'), 0);
    expect(reviewReminderOf('$kReviewReminderDefault'), 17 * 60 + 30);
  });

  test('its time comes by the clock on the wall', () {
    bool past(int h, int m) =>
        reviewReminderPast(17 * 60 + 30, DateTime(2027, 3, 16, h, m));
    expect(past(9, 45), isFalse);
    expect(past(17, 29), isFalse);
    expect(past(17, 30), isTrue);
    expect(past(23, 0), isTrue);
  });

  test('what is left is what was worked, once, less what is taken or claimed, '
      'time away and pieces too short to draft', () {
    final rows = [
      _rec(
        _at(9),
        _at(11),
        gaps: [
          ActivityGap(
            start: _at(10),
            end: _at(10, 30),
            kind: ActivityGapKind.away,
          ),
        ],
      ),
      // Over the first, and claimed by a company.
      _rec(_at(9, 30), _at(10)),
      _rec(_at(12), _at(13), companyId: 'co'),
      _rec(_at(14), _at(14, 4)),
    ];
    expect(timeLeftToReview(rows, const []), const Duration(minutes: 90));
    expect(
      timeLeftToReview(rows, [(start: _at(9), end: _at(10))]),
      const Duration(minutes: 30),
    );
    // All but four minutes of it.
    expect(
      timeLeftToReview(rows, [(start: _at(9), end: _at(10, 56))]),
      Duration.zero,
    );
    expect(timeLeftToReview(const [], const []), Duration.zero);
  });
}
