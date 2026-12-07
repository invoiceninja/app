import 'package:admin/data/models/value/date.dart';

/// The dates of a draft written some days ago, moved to the day it is sent.
typedef DraftDates = ({Date date, Date? dueDate, Date? partialDueDate});

/// The dates of a draft dated [date], moved to [today]; null when it is dated
/// today or later, or not at all. A due date keeps its distance from the date,
/// so Net 30 is still 30 days.
DraftDates? draftDatesFrom(
  Date today, {
  required Date? date,
  Date? dueDate,
  Date? partialDueDate,
}) {
  if (date == null) return null;
  final days = today.differenceInDays(date);
  if (days <= 0) return null;
  return (
    date: today,
    dueDate: dueDate?.addDays(days),
    partialDueDate: partialDueDate?.addDays(days),
  );
}
