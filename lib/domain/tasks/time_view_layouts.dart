/// The Day view's **List | Timeline** and the Calendar's **Month | Week**
/// (docs/timeline-lane.md), kept in `DevicePrefKeys.timeViewLayouts` as
/// `daily:timeline;calendar:week`.
///
/// Null is never chosen: the Day view then opens on Timeline in a pane
/// [kTimelineDefaultWidth] wide and on List narrower (a phone), and the
/// Calendar on Month.
class TimeViewLayouts {
  const TimeViewLayouts({this.dailyTimeline, this.calendarWeek});

  final bool? dailyTimeline;
  final bool? calendarWeek;

  static TimeViewLayouts parse(String? raw) {
    bool? daily, calendar;
    for (final part in (raw ?? '').split(';')) {
      final i = part.indexOf(':');
      if (i < 0) continue;
      final value = part.substring(i + 1).trim();
      switch (part.substring(0, i).trim()) {
        case 'daily':
          daily = switch (value) {
            'timeline' => true,
            'list' => false,
            _ => null,
          };
        case 'calendar':
          calendar = switch (value) {
            'week' => true,
            'month' => false,
            _ => null,
          };
      }
    }
    return TimeViewLayouts(dailyTimeline: daily, calendarWeek: calendar);
  }

  String encode() => [
    if (dailyTimeline != null) 'daily:${dailyTimeline! ? 'timeline' : 'list'}',
    if (calendarWeek != null) 'calendar:${calendarWeek! ? 'week' : 'month'}',
  ].join(';');

  TimeViewLayouts withDaily(bool timeline) =>
      TimeViewLayouts(dailyTimeline: timeline, calendarWeek: calendarWeek);

  TimeViewLayouts withCalendar(bool week) =>
      TimeViewLayouts(dailyTimeline: dailyTimeline, calendarWeek: week);

  /// Whether the Day view draws the timeline in a pane [paneWidth] wide.
  bool showsTimeline(double paneWidth) =>
      dailyTimeline ?? paneWidth >= kTimelineDefaultWidth;

  bool get showsWeek => calendarWeek ?? false;
}

/// The pane width from which the Day view opens on Timeline by default.
const double kTimelineDefaultWidth = 900;
