import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';
import 'package:admin/domain/tasks/timesheet_drafts.dart';

/// Automatic timesheets' evening reminder (docs/automatic-timesheets.md § The
/// evening reminder shows only when time is left to review): when it is due,
/// and whether there is anything to remind of.

/// 5:30 PM, in minutes of the day.
const kReviewReminderDefault = 17 * 60 + 30;

/// What the notification carries, before the day it is about.
const kReviewReminderPayload = 'review:';

/// What is left of a day, a company it waits in (blank: any), and whether its
/// record is about to be deleted.
typedef TimeToReview = ({Date day, Duration time, String companyId, bool goes});

/// The reminder's time as stored: minutes of the day, or blank while off.
/// Anything else reads as off: nothing shows that nobody asked for.
int? reviewReminderOf(String stored) {
  final at = int.tryParse(stored);
  return at == null || at < 0 || at >= 24 * 60 ? null : at;
}

/// Whether the reminder's time [at] has come on [now]'s day, by the clock on
/// the wall: a new time zone moves it, as it moves the evening.
bool reviewReminderPast(int at, DateTime now) =>
    now.hour * 60 + now.minute >= at;

/// The time worked in [records] that no company has claimed and that is not
/// [taken] (logged, or dealt with), in pieces long enough to be drafted. Time
/// away is not counted: it is never sure to be work.
Duration timeLeftToReview(List<ActivityRecord> records, List<TimeSpan> taken) =>
    subtractSpans(
          unionSpans([
            for (final r in records)
              if (r.companyId.isEmpty)
                ...subtractSpans([
                  (start: r.start, end: r.end),
                ], workedGapsOf(r)),
          ]),
          taken,
        )
        .map((s) => s.end.difference(s.start))
        .where((d) => d >= kDraftMinLength)
        .fold(Duration.zero, (sum, d) => sum + d);
