import 'package:material_ui/material_ui.dart';

import 'package:admin/domain/tasks/device_meetings.dart';
import 'package:admin/domain/tasks/device_meetings_prefs.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_lane.dart'
    show laneDurationLabel;
import 'package:admin/utils/formatting.dart';

/// The words the meeting screens share (docs/device-meetings.md).

/// "this iPhone", "this iPad", "this Mac", "this device": what the copy
/// says the calendar is on.
String meetingsDevice(BuildContext context) {
  final platform = Theme.of(context).platform;
  final key = switch (platform) {
    TargetPlatform.iOS =>
      MediaQuery.sizeOf(context).shortestSide >= 600
          ? 'meetings_device_ipad'
          : 'meetings_device_iphone',
    TargetPlatform.macOS => 'meetings_device_mac',
    _ => 'meetings_device_android',
  };
  return context.tr(key);
}

/// "3 people from acme.com", never names or emails; empty with no
/// attendees.
String meetingWho(BuildContext context, DeviceEvent e) {
  final a = meetingAttendees(e);
  if (a.people == 0) return '';
  if (a.domain == null) {
    return a.people == 1
        ? context.tr('meetings_one_person')
        : context.tr('meetings_people', {'count': '${a.people}'});
  }
  return a.people == 1
      ? context.tr('meetings_one_person_from', {'domain': a.domain!})
      : context.tr('meetings_people_from', {
          'count': '${a.people}',
          'domain': a.domain!,
        });
}

/// The meeting's length in minutes (at least one).
int meetingMinutes(DeviceEvent e) {
  final m = (e.end.difference(e.start).inSeconds / 60).round();
  return m < 1 ? 1 : m;
}

/// "10:00 – 11:00 AM · 1h".
String meetingRange(DeviceEvent e, {required bool military}) {
  final s = e.start.toLocal(), t = e.end.toLocal();
  final from = formatTimeOfDay(s.hour, s.minute, military: military);
  final to = formatTimeOfDay(t.hour, t.minute, military: military);
  return '$from – $to · ${laneDurationLabel(meetingMinutes(e))}';
}

/// A suggestion as a screen reader hears it: "Acme kickoff call, 10:00 –
/// 11:00 AM · 1h, 3 people from acme.com, from your calendar", "tentative"
/// for a Maybe, and the task for a logged one.
String meetingSemantics(
  BuildContext context,
  MeetingSuggestion s, {
  required bool military,
  String? loggedTo,
}) {
  final parts = [
    s.event.title,
    if (s.state == MeetingState.maybe) context.tr('meetings_tentative'),
    meetingRange(s.event, military: military),
    meetingWho(context, s.event),
    context.tr('meetings_from_your_calendar'),
    if (loggedTo != null && loggedTo.isNotEmpty)
      context.tr('meetings_semantics_logged', {'task': loggedTo}),
  ];
  return parts.where((p) => p.isNotEmpty).join(', ');
}
