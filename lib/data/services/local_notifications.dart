import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

/// Whether the time-tracking reminders ship: the Reminders card, the
/// reminder host, and every local notification (a budget alert's, the away
/// prompt's) are off when false. On since 5.1.52, once a reminder's buttons
/// were tried on Android (docs/tracking-reminders.md).
const bool kRemindersShipped = true;

/// A button on a notification.
class LocalNotificationAction {
  const LocalNotificationAction(this.id, this.label);
  final String id;
  final String label;
}

/// What the user can switch off on its own in Android's settings.
enum LocalNotificationChannel { timeTracking, moneyBrief }

/// What the user did with a notification: [actionId] null for a tap on it.
class LocalNotificationResponse {
  const LocalNotificationResponse({required this.payload, this.actionId});
  final String payload;
  final String? actionId;
}

/// The app's local notifications (the time-tracking reminders and budget
/// alerts), over `flutter_local_notifications` (docs/tracking-reminders.md).
///
/// - **Scheduled ahead** where the platform can (Android, iOS, macOS,
///   Windows), at an absolute instant (`TZDateTime` in UTC, so a time worked
///   out in local wall-clock terms survives a DST change in between); Android
///   inexactly, so no exact-alarm permission is asked for.
/// - **Held in a timer while the app runs** where it can't (Linux, web): a
///   reminder there fires only while the app is open, which the settings say.
/// - **Every button opens the app**, which applies it: a background isolate
///   would have no store to write the choice to.
/// - **Permission is asked only when the user turns a reminder on**
///   ([requestPermission]), never at launch.
class LocalNotifications {
  LocalNotifications({FlutterLocalNotificationsPlugin? plugin})
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;

  /// The money brief's message on Android (`MoneyBriefMessages`): the plugin
  /// can't tag it for the watch, and the Wear OS app lets only that one of the
  /// phone's notifications through (docs/watch-apps.md). Its tap is a link to
  /// the brief, not a [responses] entry.
  @visibleForTesting
  static const briefChannel = MethodChannel('invoice_ninja/money_brief');

  static bool _nativeBrief(LocalNotificationChannel channel) =>
      channel == LocalNotificationChannel.moneyBrief && _isAndroid;

  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  final _responses = StreamController<LocalNotificationResponse>.broadcast();
  final Map<int, Timer> _held = {};
  bool _ready = false;
  Future<void>? _starting;

  /// Started, and the platform accepted it.
  bool get isReady => _ready;

  /// Taps and buttons, including the one that launched the app.
  Stream<LocalNotificationResponse> get responses => _responses.stream;

  /// Whether the platform keeps a scheduled notification while the app is
  /// closed.
  static bool get schedulesWhileClosed =>
      !kIsWeb && defaultTargetPlatform != TargetPlatform.linux;

  /// Reminders are offered where a notification can be shown without a
  /// user's gesture to ask first: every platform but the web.
  static bool get offered => kRemindersShipped && !kIsWeb;

  static const _channelId = 'time_tracking';
  static const _briefChannelId = 'money_brief';

  /// Darwin categories, one per set of buttons: their ids are the
  /// notification's [category].
  static const startCategory = 'start_reminder';
  static const logCategory = 'log_reminder';

  Future<void> start({
    required String channelName,
    required String channelDescription,
    required Map<String, List<LocalNotificationAction>> categories,
    String briefChannelName = '',
  }) => _starting ??= _start(
    briefChannelName: briefChannelName,
    channelName: channelName,
    channelDescription: channelDescription,
    categories: categories,
  );

  late String _briefChannelName;
  late String _channelName;
  late String _channelDescription;
  Map<String, List<LocalNotificationAction>> _categories = const {};

  Future<void> _start({
    required String briefChannelName,
    required String channelName,
    required String channelDescription,
    required Map<String, List<LocalNotificationAction>> categories,
  }) async {
    _briefChannelName = briefChannelName;
    _channelName = channelName;
    _channelDescription = channelDescription;
    _categories = categories;
    final darwin = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
      notificationCategories: [
        for (final MapEntry(key: id, value: actions) in categories.entries)
          DarwinNotificationCategory(
            id,
            actions: [
              for (final a in actions)
                DarwinNotificationAction.plain(
                  a.id,
                  a.label,
                  options: {DarwinNotificationActionOption.foreground},
                ),
            ],
          ),
      ],
    );
    try {
      final ok = await _plugin.initialize(
        settings: InitializationSettings(
          android: const AndroidInitializationSettings('ic_stat_ninja'),
          iOS: darwin,
          macOS: darwin,
          linux: const LinuxInitializationSettings(defaultActionName: 'Open'),
          windows: const WindowsInitializationSettings(
            appName: 'Invoice Ninja',
            appUserModelId: 'InvoiceNinja.AdminPortal',
            guid: '5f3a2c8e-6b1d-4e7a-9c40-2d8b1f6e9a35',
          ),
        ),
        onDidReceiveNotificationResponse: _onResponse,
      );
      // False where the platform refused (Windows' registration, say). On iOS
      // and macOS it is the permission asked for with the start, and none is:
      // they always say false, and are ready.
      _ready =
          (ok ?? true) ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS;
      if (!_ready) return;
      final launch = await _plugin.getNotificationAppLaunchDetails();
      final response = launch?.notificationResponse;
      if ((launch?.didNotificationLaunchApp ?? false) && response != null) {
        _onResponse(response);
      }
    } catch (e) {
      // A platform without notifications (a test, an odd desktop): the
      // reminders simply don't fire.
      debugPrint('Local notifications unavailable: $e');
    }
  }

  void _onResponse(NotificationResponse r) => _responses.add(
    LocalNotificationResponse(payload: r.payload ?? '', actionId: r.actionId),
  );

  /// Whether notifications may show. True where the platform asks nothing.
  Future<bool> permitted() async {
    if (!_ready) return false;
    if (kIsWeb) return true;
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return await _plugin
                .resolvePlatformSpecificImplementation<
                  AndroidFlutterLocalNotificationsPlugin
                >()
                ?.areNotificationsEnabled() ??
            false;
      case TargetPlatform.iOS:
        final o = await _plugin
            .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin
            >()
            ?.checkPermissions();
        return o?.isEnabled ?? false;
      case TargetPlatform.macOS:
        final o = await _plugin
            .resolvePlatformSpecificImplementation<
              MacOSFlutterLocalNotificationsPlugin
            >()
            ?.checkPermissions();
        return o?.isEnabled ?? false;
      default:
        return true;
    }
  }

  /// Raises the system's prompt; true when allowed.
  Future<bool> requestPermission() async {
    if (!_ready) return false;
    if (kIsWeb) return true;
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return await _plugin
                .resolvePlatformSpecificImplementation<
                  AndroidFlutterLocalNotificationsPlugin
                >()
                ?.requestNotificationsPermission() ??
            false;
      case TargetPlatform.iOS:
        return await _plugin
                .resolvePlatformSpecificImplementation<
                  IOSFlutterLocalNotificationsPlugin
                >()
                ?.requestPermissions(alert: true, sound: true) ??
            false;
      case TargetPlatform.macOS:
        return await _plugin
                .resolvePlatformSpecificImplementation<
                  MacOSFlutterLocalNotificationsPlugin
                >()
                ?.requestPermissions(alert: true, sound: true) ??
            false;
      default:
        return true;
    }
  }

  NotificationDetails _details(
    String? category,
    LocalNotificationChannel channel,
  ) {
    final actions = _categories[category] ?? const [];
    final isBrief = channel == LocalNotificationChannel.moneyBrief;
    return NotificationDetails(
      android: AndroidNotificationDetails(
        isBrief ? _briefChannelId : _channelId,
        isBrief ? _briefChannelName : _channelName,
        channelDescription: isBrief ? null : _channelDescription,
        actions: [
          for (final a in actions)
            AndroidNotificationAction(a.id, a.label, showsUserInterface: true),
        ],
      ),
      iOS: DarwinNotificationDetails(categoryIdentifier: category),
      macOS: DarwinNotificationDetails(categoryIdentifier: category),
      linux: LinuxNotificationDetails(
        actions: [
          for (final a in actions)
            LinuxNotificationAction(key: a.id, label: a.label),
        ],
      ),
      windows: WindowsNotificationDetails(
        actions: [
          for (final a in actions)
            WindowsAction(content: a.label, arguments: a.id),
        ],
      ),
    );
  }

  /// Shows now. False when the platform would not.
  Future<bool> show({
    required int id,
    required String title,
    required String body,
    required String payload,
    String? category,
    LocalNotificationChannel channel = LocalNotificationChannel.timeTracking,
  }) async {
    if (!_ready) return false;
    try {
      await _plugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: _details(category, channel),
        payload: payload,
      );
      return true;
    } catch (e) {
      // Refused by the platform (permission withdrawn, a bus not allowed):
      // nothing to show, and nothing to crash over.
      debugPrint('Notification not shown: $e');
      return false;
    }
  }

  /// Shows at [at], replacing whatever [id] had scheduled.
  Future<void> schedule({
    required int id,
    required DateTime at,
    required String title,
    required String body,
    required String payload,
    String? category,
    LocalNotificationChannel channel = LocalNotificationChannel.timeTracking,
  }) async {
    await cancel(id);
    if (!_ready) return;
    if (_nativeBrief(channel)) {
      try {
        await briefChannel.invokeMethod<void>('schedule', {
          'id': id,
          'at': at.millisecondsSinceEpoch,
          'title': title,
          'body': body,
          'company': payload.substring(payload.indexOf(':') + 1),
          'channelName': _briefChannelName,
        });
      } catch (e) {
        debugPrint('Notification not scheduled: $e');
      }
      return;
    }
    if (!schedulesWhileClosed) {
      _held.remove(id)?.cancel();
      final wait = at.difference(DateTime.now());
      _held[id] = Timer(wait.isNegative ? Duration.zero : wait, () {
        _held.remove(id);
        unawaited(
          show(
            id: id,
            title: title,
            body: body,
            payload: payload,
            category: category,
            channel: channel,
          ),
        );
      });
      return;
    }
    try {
      await _plugin.zonedSchedule(
        id: id,
        scheduledDate: tz.TZDateTime.from(at.toUtc(), tz.UTC),
        notificationDetails: _details(category, channel),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        title: title,
        body: body,
        payload: payload,
      );
    } catch (e) {
      debugPrint('Notification not scheduled: $e');
    }
  }

  Future<void> cancel(int id) async {
    _held.remove(id)?.cancel();
    if (_isAndroid) {
      try {
        await briefChannel.invokeMethod<void>('cancel', {'id': id});
      } catch (_) {
        // No native side (a test).
      }
    }
    // Before the start as well: what an earlier run scheduled is still there.
    try {
      await _plugin.cancel(id: id);
    } catch (_) {
      // Windows without package identity can't cancel; the next schedule
      // simply supersedes it.
    }
  }

  void dispose() {
    for (final t in _held.values) {
      t.cancel();
    }
    _responses.close();
  }
}
