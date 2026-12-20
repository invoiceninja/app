import 'package:admin/data/services/device_calendar.dart';
import 'package:admin/domain/tasks/device_meetings.dart';

/// A device calendar for tests: [access] until [request] answers with
/// [grant], [calendarList], and [eventList] filtered by range and calendar.
class FakeDeviceCalendar implements DeviceCalendarSource {
  FakeDeviceCalendar({
    this.available = true,
    this.state = DeviceCalendarAccess.notAsked,
    this.grant = DeviceCalendarAccess.granted,
    this.calendarList = const [],
    this.eventList = const [],
  });

  final bool available;
  DeviceCalendarAccess state;
  DeviceCalendarAccess grant;
  List<DeviceCalendar> calendarList;
  List<DeviceEvent> eventList;
  int requests = 0;
  final List<({DateTime from, DateTime to, Set<String> ids})> reads = [];

  @override
  bool get isAvailable => available;

  @override
  Future<DeviceCalendarAccess> access() async => state;

  @override
  Future<DeviceCalendarAccess> request() async {
    requests++;
    state = grant;
    return state;
  }

  @override
  Future<List<DeviceCalendar>> calendars() async => calendarList;

  @override
  Future<List<DeviceEvent>> events({
    required DateTime from,
    required DateTime to,
    required Set<String> calendarIds,
  }) async {
    reads.add((from: from, to: to, ids: calendarIds));
    return [
      for (final e in eventList)
        if (calendarIds.contains(e.calendarId) &&
            e.end.isAfter(from) &&
            e.start.isBefore(to))
          e,
    ];
  }
}
