import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';

import 'package:admin/domain/tasks/device_meetings.dart';

final _log = Logger('DeviceCalendar');

/// The device's own calendar, read for meetings to log (Tasks Release 3b,
/// docs/device-meetings.md).
///
/// One channel, `invoice_ninja/device_calendar`: EventKit on iOS and macOS,
/// CalendarContract `Instances` on Android. Read only, never written; events
/// for the days shown, into memory, never Drift. Windows, Linux and web have
/// none. Until the native readers ship, the channel has no handler, which
/// reads as [DeviceCalendarAccess.unavailable].
abstract class DeviceCalendarSource {
  /// Whether this platform has a device calendar to read at all.
  bool get isAvailable;

  /// Where access stands, without asking.
  Future<DeviceCalendarAccess> access();

  /// Asks for access (the system prompt), after the app's own explanation.
  /// Answers at once, without a prompt, when it was decided before.
  Future<DeviceCalendarAccess> request();

  /// The calendars the user may choose from.
  Future<List<DeviceCalendar>> calendars();

  /// The events overlapping [from]..[to] on [calendarIds], one per
  /// occurrence.
  Future<List<DeviceEvent>> events({
    required DateTime from,
    required DateTime to,
    required Set<String> calendarIds,
  });
}

enum DeviceCalendarAccess {
  /// Never asked: the teaser offers Show meetings.
  notAsked,
  granted,

  /// Refused, or (iOS 17+) only write access, which reads nothing: a one-line
  /// pointer to Settings, never asked again.
  denied,

  /// Blocked by a profile (iOS Screen Time, a managed device): nothing to
  /// offer.
  restricted,

  /// No device calendar here, or no reader in this build.
  unavailable,
}

DeviceCalendarAccess parseDeviceCalendarAccess(Object? raw) => switch (raw) {
  'notAsked' => DeviceCalendarAccess.notAsked,
  'granted' => DeviceCalendarAccess.granted,
  'denied' || 'writeOnly' => DeviceCalendarAccess.denied,
  'restricted' => DeviceCalendarAccess.restricted,
  _ => DeviceCalendarAccess.unavailable,
};

/// The calendars as the native side lists them: `{id, name, account, color,
/// type, owner, readOnly}`, classified by [classifyDeviceCalendar]. A
/// malformed entry is skipped; nothing here throws.
List<DeviceCalendar> decodeDeviceCalendars(Object? raw) {
  if (raw is! List) return const [];
  final out = <DeviceCalendar>[];
  for (final c in raw) {
    if (c is! Map) continue;
    final id = c['id'];
    if (id is! String || id.isEmpty) continue;
    final color = c['color'];
    out.add(
      DeviceCalendar(
        id: id,
        name: _string(c['name']),
        account: _string(c['account']),
        color: color is int ? color : null,
        kind: classifyDeviceCalendar(
          type: _string(c['type']),
          name: _string(c['name']),
          account: _string(c['account']),
          owner: _string(c['owner']),
          readOnly: c['readOnly'] == true,
        ),
      ),
    );
  }
  return out;
}

/// The events as the native side lists them: `{id, calendarId, calendarName,
/// title, location, start, end (epoch ms), allDay, free, cancelled, response,
/// attendees}`. An entry with no id, calendar or usable times is skipped.
/// Attendee emails are lowercased, and the user's own never arrives.
List<DeviceEvent> decodeDeviceEvents(Object? raw) {
  if (raw is! List) return const [];
  final out = <DeviceEvent>[];
  for (final e in raw) {
    if (e is! Map) continue;
    final id = e['id'];
    final calendar = e['calendarId'];
    final start = _instant(e['start']);
    final end = _instant(e['end']);
    if (id is! String || id.isEmpty) continue;
    if (calendar is! String || calendar.isEmpty) continue;
    if (start == null || end == null) continue;
    final attendees = e['attendees'];
    out.add(
      DeviceEvent(
        externalId: id,
        calendarId: calendar,
        calendarName: _string(e['calendarName']),
        title: _string(e['title']),
        location: _string(e['location']),
        start: start,
        end: end,
        allDay: e['allDay'] == true,
        free: e['free'] == true,
        cancelled: e['cancelled'] == true,
        response: switch (e['response']) {
          'accepted' => MeetingResponse.accepted,
          'tentative' => MeetingResponse.tentative,
          'declined' => MeetingResponse.declined,
          _ => MeetingResponse.none,
        },
        attendeeEmails: [
          if (attendees is List)
            for (final a in attendees)
              if (a is String && a.contains('@')) a.trim().toLowerCase(),
        ],
      ),
    );
  }
  return out;
}

String _string(Object? v) => v is String ? v : '';

DateTime? _instant(Object? v) {
  if (v is! num || !v.isFinite || v.abs() > 8640000000000000) return null;
  return DateTime.fromMillisecondsSinceEpoch(v.toInt(), isUtc: true);
}

/// Whether [platform] (this one by default) has a device calendar reader:
/// iOS, macOS and Android; never Windows, Linux or the web.
bool deviceCalendarPlatform([TargetPlatform? platform]) {
  if (kIsWeb) return false;
  return switch (platform ?? defaultTargetPlatform) {
    TargetPlatform.iOS ||
    TargetPlatform.macOS ||
    TargetPlatform.android => true,
    _ => false,
  };
}

class ChannelDeviceCalendar implements DeviceCalendarSource {
  ChannelDeviceCalendar({MethodChannel? channel, TargetPlatform? platform})
    : _channel = channel ?? const MethodChannel(kChannel),
      _platform = platform;

  /// Same name as the native readers'.
  static const String kChannel = 'invoice_ninja/device_calendar';

  final MethodChannel _channel;
  final TargetPlatform? _platform;

  @override
  bool get isAvailable => deviceCalendarPlatform(_platform);

  /// [method]'s answer, or null when there is no reader (this build has
  /// none yet, or the platform never will) or it failed.
  Future<Object?> _call(String method, [Object? arguments]) async {
    if (!isAvailable) return null;
    try {
      return await _channel.invokeMethod<Object?>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      _log.warning('Device calendar $method failed: ${e.code}');
      return null;
    }
  }

  @override
  Future<DeviceCalendarAccess> access() async =>
      parseDeviceCalendarAccess(await _call('access'));

  @override
  Future<DeviceCalendarAccess> request() async =>
      parseDeviceCalendarAccess(await _call('request'));

  @override
  Future<List<DeviceCalendar>> calendars() async =>
      decodeDeviceCalendars(await _call('calendars'));

  @override
  Future<List<DeviceEvent>> events({
    required DateTime from,
    required DateTime to,
    required Set<String> calendarIds,
  }) async {
    if (calendarIds.isEmpty || !to.isAfter(from)) return const [];
    return decodeDeviceEvents(
      await _call('events', {
        'from': from.millisecondsSinceEpoch,
        'to': to.millisecondsSinceEpoch,
        'calendarIds': calendarIds.toList()..sort(),
      }),
    );
  }
}
