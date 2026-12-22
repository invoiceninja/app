import 'package:flutter/widgets.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/timeline_lane.dart';
import 'package:admin/domain/tasks/timesheet_drafts.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/timesheet_drafts_model.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/lane_draft.dart';

/// What a draft mostly is: its document or meeting, else its apps.
String draftSubject(DraftRow r) {
  final e = r.draft.evidence;
  if (e.isEmpty) return '';
  final main = e.first;
  if (main.eventTitle.isNotEmpty) return main.eventTitle;
  if (main.title.isNotEmpty) return main.title;
  return draftApps(r);
}

String draftApps(DraftRow r) => {
  for (final e in r.draft.evidence)
    if (e.appName.isNotEmpty) e.appName,
}.take(3).join(', ');

/// The day's drafts and time away as the timeline draws them.
List<LaneDraft> laneDraftsOf(BuildContext context, TimesheetDraftsModel model) {
  final day = model.day;
  if (day == null || !model.loaded) return const [];
  final lit = model.lit.value;
  int minute(DateTime t) => laneMinuteOf(t, day).clamp(0, kLaneMinutes);
  // The first whole minute at or after [t].
  int after(DateTime t) => minute(t.add(const Duration(seconds: 59)));
  return [
    for (final (i, a) in model.away.indexed)
      LaneDraft(
        // No draft's: they are times, or below a start.
        key: -i - 1,
        day: day,
        startMinute: minute(a.start),
        endMinute: minute(a.end),
        title: context.tr('drafts_away'),
        detail: a.event?.title ?? '',
        kind: LaneDraftKind.away,
        lengthOf: (_, _) => a.length.inMinutes,
      ),
    for (final r in model.rows)
      if (model.roomOf(r) case final room)
        _laneDraft(
          context,
          model,
          r,
          day: day,
          startMinute: minute(r.spans.first.start),
          endMinute: minute(r.spans.last.end),
          earliest: after(room.start),
          latest: minute(room.end),
          lit: lit.key == r.key || (lit.sure && r.sure),
        ),
  ];
}

LaneDraft _laneDraft(
  BuildContext context,
  TimesheetDraftsModel model,
  DraftRow r, {
  required Date day,
  required int startMinute,
  required int endMinute,
  required int earliest,
  required int latest,
  required bool lit,
}) {
  final to = r.destination;
  final kind = to == null
      ? LaneDraftKind.unassigned
      : r.chosen || r.draft.confidence == DraftConfidence.sure
      ? LaneDraftKind.sure
      : LaneDraftKind.check;
  final subject = draftSubject(r);
  final apps = draftApps(r);
  final String title;
  final List<String> detail;
  switch (kind) {
    case LaneDraftKind.sure:
      final place = model.placeOf(to!);
      title = place.name.isEmpty ? subject : place.name;
      detail = [place.client, place.project];
    case LaneDraftKind.check:
      title = subject;
      detail = [context.tr('drafts_check'), if (apps != subject) apps];
    case _:
      title = context.tr('unassigned');
      detail = [subject, if (apps != subject) apps];
  }
  // An end not moved keeps its seconds.
  DateTime at(int m, int was, DateTime exact) =>
      m == was ? exact : laneInstant(day, m);
  return LaneDraft(
    key: r.key,
    day: day,
    startMinute: startMinute,
    endMinute: endMinute,
    earliest: earliest,
    latest: latest,
    lastStart: laneMinuteOf(r.draft.end.subtract(kDraftMinLength), day),
    firstEnd: laneMinuteOf(r.draft.start.add(kDraftMinLength), day),
    title: title,
    detail: detail.where((s) => s.isNotEmpty).join(' · '),
    kind: kind,
    lit: lit,
    open: model.opened == r.key,
    lengthOf: (from, until) => model.lengthWith(r, (
      start: at(from, startMinute, r.spans.first.start),
      end: at(until, endMinute, r.spans.last.end),
    )).inMinutes,
    onOpen: () => model.open(r.key, reveal: true),
    onResize: ({start, end}) => model.resize(
      r,
      start: start == null ? null : laneInstant(day, start),
      end: end == null ? null : laneInstant(day, end),
    ),
  );
}
