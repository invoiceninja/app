import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/services/barcode_scanner.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = ChannelBarcodeScanner.kChannel;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  void answer(Object? Function(MethodCall call) handler) {
    messenger.setMockMethodCallHandler(channel, (call) async => handler(call));
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }

  test('only the phones are asked', () async {
    var asked = false;
    answer((_) {
      asked = true;
      return true;
    });
    for (final platform in [
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    ]) {
      expect(
        await ChannelBarcodeScanner(platform: platform).isSupported(),
        isFalse,
      );
    }
    expect(
      await ChannelBarcodeScanner(
        platform: TargetPlatform.iOS,
        isWeb: true,
      ).isSupported(),
      isFalse,
    );
    expect(asked, isFalse);
  });

  test('no plugin (the F-Droid build) is no scanner', () async {
    expect(
      await ChannelBarcodeScanner(
        platform: TargetPlatform.android,
      ).isSupported(),
      isFalse,
    );
  });

  test('a scan answers the code, trimmed, and null for a cancel', () async {
    String? next = ' 4006381333931\n';
    answer((call) => call.method == 'isAvailable' ? true : next);
    final scanner = ChannelBarcodeScanner(platform: TargetPlatform.android);
    expect(await scanner.isSupported(), isTrue);
    expect(await scanner.scan(title: 'Scan'), '4006381333931');
    next = null;
    expect(await scanner.scan(title: 'Scan'), isNull);
    next = '  ';
    expect(await scanner.scan(title: 'Scan'), isNull);
  });

  test('a refused camera is told apart from a failure', () async {
    var code = 'no_camera';
    answer((call) {
      if (call.method == 'isAvailable') return true;
      throw PlatformException(code: code);
    });
    final scanner = ChannelBarcodeScanner(platform: TargetPlatform.iOS);
    await expectLater(
      scanner.scan(title: 'Scan'),
      throwsA(
        isA<BarcodeScanException>().having(
          (e) => e.cameraDenied,
          'cameraDenied',
          isTrue,
        ),
      ),
    );
    code = 'failed';
    await expectLater(
      scanner.scan(title: 'Scan'),
      throwsA(
        isA<BarcodeScanException>().having(
          (e) => e.cameraDenied,
          'cameraDenied',
          isFalse,
        ),
      ),
    );
  });
}
