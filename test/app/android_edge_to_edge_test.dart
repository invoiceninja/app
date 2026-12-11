import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/android_edge_to_edge.dart';

/// docs/android-edge-to-edge.md: the activity turns edge to edge on before
/// the engine starts, and the framework asks for the same mode so Flutter's
/// resume refresh never undoes it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<MethodCall> calls;

  setUp(() {
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          calls.add(call);
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  test('asks for SystemUiMode.edgeToEdge on Android', () async {
    await enableAndroidEdgeToEdge(
      isWeb: false,
      platform: TargetPlatform.android,
    );
    expect(calls, hasLength(1));
    expect(calls.single.method, 'SystemChrome.setEnabledSystemUIMode');
    expect(calls.single.arguments, 'SystemUiMode.edgeToEdge');
  });

  test('does nothing on other platforms or on the web', () async {
    for (final platform in [
      TargetPlatform.iOS,
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    ]) {
      await enableAndroidEdgeToEdge(isWeb: false, platform: platform);
    }
    await enableAndroidEdgeToEdge(
      isWeb: true,
      platform: TargetPlatform.android,
    );
    expect(calls, isEmpty);
  });

  test('a failing channel is swallowed', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          throw PlatformException(code: 'unavailable');
        });
    await expectLater(
      enableAndroidEdgeToEdge(isWeb: false, platform: TargetPlatform.android),
      completes,
    );
  });

  test('boot and MainActivity both turn it on', () {
    final mainDart = File('lib/main.dart').readAsStringSync();
    expect(mainDart, contains('unawaited(enableAndroidEdgeToEdge())'));
    // A launch for the timer drain boots with no activity, so boot's request
    // reaches no PlatformPlugin: the app asks again once it is opened.
    final opened = mainDart.indexOf('Future<void> whenOpened() async {');
    expect(opened, isNonNegative);
    final again = mainDart.indexOf(
      'unawaited(enableAndroidEdgeToEdge())',
      opened,
    );
    expect(again, isNonNegative, reason: 'whenOpened must re-ask');
    expect(
      again,
      lessThan(mainDart.indexOf('runApp(app)', opened)),
      reason: 'whenOpened must re-ask for edge to edge before the app runs',
    );

    final activity = File(
      'android/app/src/main/kotlin/com/invoiceninja/admin/MainActivity.kt',
    ).readAsStringSync();
    final onCreate = activity.indexOf('override fun onCreate(');
    expect(onCreate, isNonNegative);
    final enable = activity.indexOf('enableEdgeToEdge()', onCreate);
    final superCall = activity.indexOf('super.onCreate(', onCreate);
    expect(
      enable,
      isNonNegative,
      reason: 'MainActivity.onCreate must call enableEdgeToEdge()',
    );
    expect(
      enable,
      lessThan(superCall),
      reason: 'enableEdgeToEdge() goes before super.onCreate, as androidx asks',
    );
  });
}
