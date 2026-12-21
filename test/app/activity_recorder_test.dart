import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/activity_recorder.dart';
import 'package:admin/data/services/activity_recorder_bridge.dart';
import 'package:admin/domain/tasks/activity_recording.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';

/// Automatic timesheets' recorder, the Dart side
/// (docs/automatic-timesheets.md § The Mac recorder).
class _FakeBridge implements ActivityRecorderBridge {
  final calls = <String>[];
  List<Object?> pending = const [];
  List<Object?> open = const [];
  bool? titles = true;
  void Function(List<Object?> spans, bool? titles)? push;

  /// Holds a stop until completed: the runner answering late.
  Completer<void>? stopGate;

  @override
  Future<List<Object?>> start({
    required bool titles,
    required String owner,
  }) async {
    calls.add('start titles=$titles owner=$owner');
    final p = pending;
    pending = const [];
    return p;
  }

  @override
  Future<List<Object?>> stop() async {
    calls.add('stop');
    await stopGate?.future;
    final o = open;
    open = const [];
    return o;
  }

  @override
  Future<void> discardPending() async => calls.add('discard');

  @override
  Future<bool?> titlesReadable() async => titles;

  @override
  Future<bool> requestScreenRecording() async {
    calls.add('request');
    return false;
  }

  @override
  void listen(void Function(List<Object?> spans, bool? titles) onSpans) =>
      push = onSpans;
}

final _t0 = DateTime.utc(2027, 3, 16, 12);
int _ms(int minutes) =>
    _t0.add(Duration(minutes: minutes)).millisecondsSinceEpoch;

Map<String, Object?> _span(
  int from,
  int to, {
  String app = 'com.figma.Desktop',
  String? title = 'Logo variations',
  List<Map<String, Object?>> gaps = const [],
}) => {
  'appId': app,
  'appName': 'Figma',
  'title': ?title,
  'start': _ms(from),
  'end': _ms(to),
  'gaps': gaps,
};

Map<String, Object?> _gap(int from, int to, {String kind = 'idle'}) => {
  's': _ms(from),
  'e': _ms(to),
  'k': kind,
};

void main() {
  late _FakeBridge bridge;
  late List<ActivityRecord> written;
  late ValueNotifier<bool> tracking;
  late ValueNotifier<String> pausedUntil;
  late ValueNotifier<Object?> session;
  late DateTime now;
  late ActivityRecorder recorder;

  ActivityRecorder build({bool shipped = true, bool supported = true}) =>
      ActivityRecorder(
        bridge: bridge,
        write: (records) async => written.addAll(records),
        tracking: tracking,
        pausedUntil: pausedUntil,
        setPausedUntil: (v) async => pausedUntil.value = v,
        session: session,
        owner: () => 'u1',
        supported: supported,
        shipped: shipped,
        now: () => now,
      );

  Future<void> settle() async {
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  setUp(() {
    bridge = _FakeBridge();
    written = [];
    tracking = ValueNotifier(false);
    pausedUntil = ValueNotifier('');
    session = ValueNotifier('signed in');
    now = _t0.add(const Duration(minutes: 30));
    recorder = build();
  });

  tearDown(() => recorder.dispose());

  test('off by default: nothing starts, nothing shows', () async {
    recorder.attach();
    await settle();
    expect(bridge.calls, isEmpty);
    expect(recorder.value, RecordingStatus.off);
  });

  test('turned on, it records, unclaimed, from this Mac', () async {
    recorder.attach();
    tracking.value = true;
    await settle();
    expect(bridge.calls, ['start titles=true owner=u1']);
    expect(recorder.value.mode, RecordingMode.recording);
    expect(recorder.value.since, now);

    bridge.push!([_span(0, 20)], true);
    await settle();
    expect(written, hasLength(1));
    expect(written.single.companyId, '', reason: "'' until a draft claims it");
    expect(written.single.device, kMacRecorderDevice);
    expect(written.single.title, 'Logo variations');
    expect(written.single.active, const Duration(minutes: 20));

    tracking.value = false;
    await settle();
    expect(bridge.calls.last, 'stop');
    expect(recorder.value, RecordingStatus.off);
  });

  test('nothing records until the build ships it, on a platform with a '
      'recorder, signed in', () async {
    for (final r in [build(shipped: false), build(supported: false)]) {
      tracking.value = true;
      r.attach();
      await settle();
      expect(bridge.calls, isEmpty);
      expect(r.value.isOn, isFalse);
      r.dispose();
    }
    session.value = null;
    recorder.attach();
    await settle();
    expect(
      bridge.calls,
      ['discard'],
      reason:
          'signed out: no start, and '
          "a quit's span is forgotten",
    );
  });

  test('a browser title is never stored, whatever the Mac sends', () async {
    tracking.value = true;
    recorder.attach();
    await settle();
    bridge.push!([
      _span(0, 10, app: 'com.google.Chrome.app.abc', title: 'My bank'),
      _span(10, 20, app: 'com.apple.Safari', title: 'Secret'),
      _span(20, 30, app: 'org.mozilla.firefox', title: 'Private'),
    ], true);
    await settle();
    expect(written, hasLength(3));
    expect(written.map((r) => r.title), everyElement(isNull));
  });

  test('a pause stops the recorder, stores what came before it and nothing '
      'after, and resume starts again', () async {
    tracking.value = true;
    recorder.attach();
    await settle();
    bridge.open = [_span(20, 31)];
    await recorder.pause(RecordingPause.minutes15);
    await settle();
    expect(bridge.calls, ['start titles=true owner=u1', 'stop']);
    expect(recorder.value.mode, RecordingMode.paused);
    expect(
      recorder.value.pausedUntil!.isAtSameMomentAs(
        now.add(const Duration(minutes: 15)),
      ),
      isTrue,
    );
    expect(written.single.end, now, reason: 'cut at the pause');

    // Handed over after the stop: dropped.
    bridge.push!([_span(25, 40), _span(32, 40)], true);
    await settle();
    expect(written, hasLength(1));

    await recorder.resume();
    await settle();
    expect(bridge.calls.last, 'start titles=true owner=u1');
    expect(recorder.value.mode, RecordingMode.recording);
  });

  test('a pause that has ended is no pause', () async {
    pausedUntil.value = now
        .subtract(const Duration(minutes: 1))
        .millisecondsSinceEpoch
        .toString();
    tracking.value = true;
    recorder.attach();
    await settle();
    expect(recorder.value.mode, RecordingMode.recording);
  });

  test('pause until tomorrow ends at the next local midnight', () {
    final at = DateTime(2027, 3, 16, 17, 40);
    expect(RecordingPause.tomorrow.until(at), DateTime(2027, 3, 17));
    expect(RecordingPause.fromMinutes(0), RecordingPause.tomorrow);
    expect(RecordingPause.fromMinutes(7), isNull);
  });

  test('idle is never stored as work: an all-idle span is not written, and '
      'a long away is kept for the Away group', () async {
    tracking.value = true;
    recorder.attach();
    await settle();
    bridge.push!([
      _span(0, 5, gaps: [_gap(0, 5)]),
      _span(5, 30, gaps: [_gap(5, 30, kind: 'away')]),
      _span(30, 60, gaps: [_gap(40, 50)]),
    ], true);
    await settle();
    expect(written, hasLength(2));
    expect(written.first.active, Duration.zero);
    expect(written.first.gaps.single.kind, ActivityGapKind.away);
    expect(written.last.active, const Duration(minutes: 20));
  });

  test('titles off shows, and coming back shows again', () async {
    bridge.titles = false;
    tracking.value = true;
    recorder.attach();
    await settle();
    expect(recorder.value.mode, RecordingMode.titlesOff);
    bridge.push!([], true);
    await settle();
    expect(recorder.value.mode, RecordingMode.recording);
  });

  test(
    'what a quit was in the middle of is stored at the next start',
    () async {
      bridge.pending = [_span(0, 12)];
      tracking.value = true;
      recorder.attach();
      await settle();
      expect(written.single.end, _t0.add(const Duration(minutes: 12)));
    },
  );

  test('a sign-out stores nothing more, even what arrives late', () async {
    tracking.value = true;
    recorder.attach();
    await settle();
    bridge.open = [_span(0, 10)];
    session.value = null;
    await settle();
    expect(bridge.calls.sublist(1), ['stop', 'discard']);
    bridge.push!([_span(0, 10)], true);
    await settle();
    expect(written, isEmpty);
    expect(recorder.value, RecordingStatus.off);
  });

  test('spans in flight while a sign-out or a wipe stops the recorder are '
      'never written, and the quit\'s span is forgotten', () async {
    for (final stop in <Future<void> Function()>[
      () async => session.value = null,
      () => recorder.stopForWipe(),
    ]) {
      session.value = 'signed in';
      tracking.value = true;
      recorder.attach();
      await settle();
      bridge.calls.clear();
      bridge.stopGate = Completer();
      unawaited(stop());
      await settle();
      bridge.push!([_span(0, 10)], true);
      bridge.stopGate!.complete();
      await settle();
      expect(written, isEmpty);
      expect(bridge.calls, ['stop', 'discard']);
      bridge.stopGate = null;
      tracking.value = false;
      await settle();
    }
  });

  test('the Mac and Dart skip the same browsers', () {
    final swift = File(
      'macos/Runner/NinjaActivityCore.swift',
    ).readAsStringSync();
    final list = swift.substring(
      swift.indexOf('browserBundleIds: [String] = ['),
      swift.indexOf(']', swift.indexOf('browserBundleIds: [String] = [') + 32),
    );
    final ids = RegExp(r'"([^"]+)"').allMatches(list).map((m) => m[1]).toList();
    expect(ids, kBrowserBundleIds);
  });
}
