import 'package:flutter/services.dart';

import 'package:admin/domain/tasks/recording_platform.dart';

/// Automatic timesheets' recorder in the runner (docs/automatic-timesheets.md
/// § The Mac recorder), over the `invoice_ninja/activity` channel the idle
/// reading already uses. The Mac, Windows and Linux answer
/// it.
abstract class ActivityRecorderBridge {
  /// Starts recording for [owner] (the user id); returns the spans the last
  /// quit kept, only when [owner] recorded them. While it records, a second
  /// start only changes what it reads: titles, and the apps it never looks
  /// at ([excluded], each id and every id under it), whose stretches come
  /// back as `kExcludedAppMarker` with no name or title.
  Future<List<Object?>> start({
    required bool titles,
    required List<String> excluded,
    required String owner,
  });

  /// Forgets the spans a quit kept: a sign-out, a wipe.
  Future<void> discardPending();

  /// Stops recording; returns the span that was still open.
  Future<List<Object?>> stop();

  /// Whether window titles can be read now (Screen Recording), or null when
  /// the recorder can't say.
  Future<bool?> titlesReadable();

  /// Asks macOS for Screen Recording: only ever from a button the user
  /// pressed (the consent's second step, the Window titles row), never on
  /// its own. True when granted now.
  Future<bool> requestScreenRecording();

  /// The apps open now, as `{id, name}`, without this one: what Never
  /// recorded's Add app offers beside the recorded ones.
  Future<List<Object?>> runningApps();

  /// Spans as they finish, with whether titles came back.
  void listen(void Function(List<Object?> spans, bool? titles) onSpans);
}

class ChannelActivityRecorderBridge implements ActivityRecorderBridge {
  ChannelActivityRecorderBridge({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('invoice_ninja/activity');

  final MethodChannel _channel;

  @override
  Future<List<Object?>> start({
    required bool titles,
    required List<String> excluded,
    required String owner,
  }) async =>
      await _channel.invokeMethod<List<Object?>>('recorderStart', {
        'titles': titles,
        'excluded': excluded,
        // Windows and Linux: the Mac has the same list of its own.
        'browsers': platformBrowsers,
        'owner': owner,
      }) ??
      const [];

  @override
  Future<void> discardPending() =>
      _channel.invokeMethod<void>('recorderDiscard');

  @override
  Future<List<Object?>> stop() async =>
      await _channel.invokeMethod<List<Object?>>('recorderStop') ?? const [];

  @override
  Future<bool?> titlesReadable() async {
    final status = await _channel.invokeMethod<Map<Object?, Object?>>(
      'recorderStatus',
    );
    final titles = status?['titles'];
    return titles is bool ? titles : null;
  }

  @override
  Future<bool> requestScreenRecording() async =>
      await _channel.invokeMethod<bool>('requestScreenRecording') ?? false;

  @override
  Future<List<Object?>> runningApps() async =>
      await _channel.invokeMethod<List<Object?>>('runningApps') ?? const [];

  @override
  void listen(void Function(List<Object?> spans, bool? titles) onSpans) {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'recorderSpans') return null;
      final args = call.arguments;
      if (args is! Map) return null;
      final spans = args['spans'];
      final titles = args['titles'];
      onSpans(spans is List ? spans : const [], titles is bool ? titles : null);
      return null;
    });
  }
}
