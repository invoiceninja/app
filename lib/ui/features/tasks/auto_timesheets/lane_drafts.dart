import 'dart:math' as math;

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

/// The day's drafts and time away as the timeline draws them. [onOpened]: one
/// was opened there, where no column shows it.
List<LaneDraft> laneDraftsOf(
  BuildContext context,
  TimesheetDraftsModel model, {
  VoidCallback? onOpened,
}) {
  final day = model.day;
  if (day == null || !model.loaded) return const [];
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
      _laneDraft(
        context,
        model,
        r,
        onOpened: onOpened,
        day: day,
        startMinute: minute(r.spans.first.start),
        endMinute: minute(r.spans.last.end),
        // Only the open one's ends move.
        room: model.opened == r.key
            ? switch (model.roomOf(r)) {
                (:final start, :final end) => (after(start), minute(end)),
              }
            : (0, kLaneMinutes),
      ),
  ];
}

LaneDraft _laneDraft(
  BuildContext context,
  TimesheetDraftsModel model,
  DraftRow r, {
  required VoidCallback? onOpened,
  required Date day,
  required int startMinute,
  required int endMinute,
  required (int, int) room,
}) {
  final to = r.destination;
  final kind = to == null
      ? LaneDraftKind.unassigned
      : r.settled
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
  // Null for an end not moved, which keeps its seconds.
  DateTime? at(int m, int was) => m == was ? null : laneInstant(day, m);
  return LaneDraft(
    key: r.key,
    day: day,
    startMinute: startMinute,
    endMinute: endMinute,
    earliest: room.$1,
    latest: room.$2,
    // Neither past what is recorded, nor past the other end.
    lastStart: math.min(
      laneMinuteOf(r.draft.end.subtract(kDraftMinLength), day),
      endMinute - kDraftMinLength.inMinutes,
    ),
    firstEnd: math.max(
      laneMinuteOf(r.draft.start.add(kDraftMinLength), day),
      startMinute + kDraftMinLength.inMinutes,
    ),
    title: title,
    detail: detail.where((s) => s.isNotEmpty).join(' · '),
    kind: kind,
    litBy: model.lit,
    isLit: () =>
        model.isTicked(r) ||
        model.lit.value.key == r.key ||
        (model.lit.value.sure && r.sure),
    open: model.opened == r.key,
    lengthOf: (from, until) => model
        .lengthWith(r, start: at(from, startMinute), end: at(until, endMinute))
        .inMinutes,
    onOpen: () {
      model.open(r.key, reveal: true);
      onOpened?.call();
    },
    // Back to the column, where there is one.
    onGone: onOpened == null ? () => model.refocus(r.key) : null,
    onNudge: (by) => model.nudgeEnd(r, by),
    onResize: ({start, end}) => model.resize(
      r,
      start: start == null ? null : laneInstant(day, start),
      end: end == null ? null : laneInstant(day, end),
    ),
  );
}
