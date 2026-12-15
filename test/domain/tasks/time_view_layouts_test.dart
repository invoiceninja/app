import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/tasks/time_view_layouts.dart';

void main() {
  test('unset: Timeline from 900 px, List narrower; Month', () {
    final none = TimeViewLayouts.parse(null);
    expect(none.showsTimeline(900), isTrue);
    expect(none.showsTimeline(899), isFalse);
    expect(none.showsWeek, isFalse);
    expect(none.encode(), '');
  });

  test('a choice wins at any width and round-trips', () {
    final chosen = TimeViewLayouts.parse(
      null,
    ).withDaily(false).withCalendar(true);
    expect(chosen.encode(), 'daily:list;calendar:week');
    final back = TimeViewLayouts.parse(chosen.encode());
    expect(back.showsTimeline(2000), isFalse);
    expect(back.showsWeek, isTrue);
    expect(TimeViewLayouts.parse('daily:timeline').showsTimeline(360), isTrue);
  });

  test('an unknown value is unset, not a choice', () {
    final odd = TimeViewLayouts.parse('daily:grid;calendar:year;x');
    expect(odd.dailyTimeline, isNull);
    expect(odd.calendarWeek, isNull);
  });
}
