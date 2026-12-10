import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';

/// Reads a barcode with the phone's camera (`docs/barcode-scanning.md`).
///
/// One channel, `invoice_ninja/barcode_scanner`: VisionKit's live scanner in
/// the iOS runner, and Google's code scanner in `packages/store_services`'
/// Android plugin. The F-Droid build swaps that package for its FOSS twin,
/// which has no plugin, so it ends in a `MissingPluginException` and is
/// latched as "unsupported" — the scan button hides itself.
abstract class BarcodeScanner {
  /// Whether this device can scan at all. Cached after the first answer.
  Future<bool> isSupported();

  /// Opens the scanner and answers the code it read, or null when the user
  /// backed out. [title] heads the scanner where the platform shows one.
  /// Throws [BarcodeScanException] when it could not scan.
  Future<String?> scan({required String title});
}

/// Why a scan didn't happen: `no_camera` (access off, or no camera), `busy`
/// (one already open) or `failed`.
class BarcodeScanException implements Exception {
  const BarcodeScanException(this.code);

  final String code;

  bool get cameraDenied => code == 'no_camera';

  @override
  String toString() => 'BarcodeScanException($code)';
}

class ChannelBarcodeScanner implements BarcodeScanner {
  ChannelBarcodeScanner({
    MethodChannel channel = kChannel,
    TargetPlatform? platform,
    bool isWeb = kIsWeb,
  }) : _channel = channel,
       _platform = platform,
       _isWeb = isWeb;

  /// Same name as the native handlers (`AppDelegate.swift`,
  /// `BarcodeScannerPlugin.kt`).
  static const kChannel = MethodChannel('invoice_ninja/barcode_scanner');

  final MethodChannel _channel;
  final TargetPlatform? _platform;
  final bool _isWeb;
  final _log = Logger('BarcodeScanner');
  Future<bool>? _supported;

  @override
  Future<bool> isSupported() => _supported ??= _ask();

  Future<bool> _ask() async {
    // Only the phones' runners answer; skip the round trip elsewhere.
    final platform = _platform ?? defaultTargetPlatform;
    if (_isWeb ||
        (platform != TargetPlatform.iOS &&
            platform != TargetPlatform.android)) {
      return false;
    }
    try {
      return await _channel.invokeMethod<bool>('isAvailable') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (e) {
      _log.info('Barcode scanning unavailable: ${e.code}');
      return false;
    }
  }

  @override
  Future<String?> scan({required String title}) async {
    if (!await isSupported()) throw const BarcodeScanException('failed');
    try {
      final code = await _channel.invokeMethod<String>('scan', {
        'title': title,
      });
      final trimmed = code?.trim();
      return trimmed == null || trimmed.isEmpty ? null : trimmed;
    } on MissingPluginException {
      _supported = Future.value(false);
      throw const BarcodeScanException('failed');
    } on PlatformException catch (e) {
      // The code only: what was scanned is the user's data.
      _log.info('Barcode scan failed: ${e.code}');
      throw BarcodeScanException(e.code);
    }
  }
}
