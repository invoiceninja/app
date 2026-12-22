import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/services/local_notifications.dart';

/// Answers the start as the Mac and iPhone do when no permission is asked for
/// with it: false.
class _Plugin extends Fake implements FlutterLocalNotificationsPlugin {
  bool refuses = false;
  int shown = 0;

  @override
  dynamic noSuchMethod(Invocation i) => switch (i.memberName) {
    #initialize => Future<bool?>.value(false),
    #getNotificationAppLaunchDetails =>
      Future<NotificationAppLaunchDetails?>.value(),
    #show =>
      refuses
          ? Future<void>.error(StateError('refused'))
          : Future<void>.sync(() => shown++),
    _ => super.noSuchMethod(i),
  };
}

void main() {
  Future<LocalNotifications> start(_Plugin plugin) async {
    final n = LocalNotifications(plugin: plugin);
    await n.start(
      channelName: 'c',
      channelDescription: 'd',
      categories: const {},
    );
    return n;
  }

  Future<bool> show(LocalNotifications n) =>
      n.show(id: 1, title: 't', body: 'b', payload: 'p');

  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('false from the start is no refusal on the Mac and iPhone, or nothing '
      'could ever be asked or shown; on Windows it is', () async {
    for (final (platform, ready) in [
      (TargetPlatform.macOS, true),
      (TargetPlatform.iOS, true),
      (TargetPlatform.windows, false),
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      final plugin = _Plugin();
      final n = await start(plugin);
      expect(n.isReady, ready, reason: '$platform');
      expect(await show(n), ready, reason: '$platform');
      expect(plugin.shown, ready ? 1 : 0, reason: '$platform');
      n.dispose();
    }
  });

  test('one the system refused is not said to have shown', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final n = await start(_Plugin()..refuses = true);
    expect(await show(n), isFalse);
    n.dispose();
  });
}
