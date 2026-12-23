import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:admin/app/activity_recorder.dart';
import 'package:admin/data/services/activity_recorder_bridge.dart';
import 'package:admin/domain/tasks/activity_recording.dart';
import 'package:admin/domain/tasks/auto_timesheets.dart';
import 'package:admin/domain/tasks/auto_timesheets_privacy.dart';

/// Automatic timesheets' recorder, the Dart side
/// (docs/automatic-timesheets.md § The Mac recorder).
class _FakeBridge implements ActivityRecorderBridge {
  final calls = <String>[];
  List<Object?> pending = const [];
  List<Object?> open = const [];
  bool? titles = true;
  List<String> lastExcluded = const [];
  void Function(List<Object?> spans, bool? titles)? push;

  /// Holds a stop until completed: the runner answering late.
  Completer<void>? stopGate;

  /// The runner refuses to start.
  bool refuses = false;

  @override
  Future<List<Object?>> start({
    required bool titles,
    required List<String> excluded,
    required String owner,
  }) async {
    lastExcluded = excluded;
    calls.add('start titles=$titles owner=$owner');
    if (refuses) throw PlatformException(code: 'recorder');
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
  Future<List<Object?>> runningApps() async => const [];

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
  late ValueNotifier<String> consent;
  late ValueNotifier<String> pausedUntil;
  late ValueNotifier<Object?> session;
  late DateTime now;
  late ActivityRecorder recorder;
  var reviews = 0;
  var toReview = true;

  ActivityRecorder build({bool shipped = true, bool supported = true}) =>
      ActivityRecorder(
        bridge: bridge,
        write: (records) async => written.addAll(records),
        tracking: tracking,
        consent: consent,
        pausedUntil: pausedUntil,
        setPausedUntil: (v) async => pausedUntil.value = v,
        review: () async {
          reviews++;
          return !toReview;
        },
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
    consent = ValueNotifier(
      AutoTimesheetsConsent(
        version: kAutoTimesheetsConsentVersion,
        at: _t0,
      ).encode(),
    );
    pausedUntil = ValueNotifier('');
    session = ValueNotifier('signed in');
    now = _t0.add(const Duration(minutes: 30));
    recorder = build();
  });

  tearDown(() => recorder.dispose());

  test('paused for review it records nothing, and Resume opens the day '
      'instead, while there is one', () async {
    recorder.attach();
    tracking.value = true;
    await settle();
    pausedUntil.value = 'review::2027-03-01';
    await settle();
    expect(bridge.calls.last, 'stop');
    expect(
      recorder.value,
      const RecordingStatus(RecordingMode.paused, forReview: true),
    );
    bridge.push!([_span(0, 20)], true);
    await settle();
    expect(written, isEmpty);

    reviews = 0;
    await recorder.resume();
    expect((reviews, recorder.value.forReview), (1, true));
    // None left: nothing else could lift it.
    toReview = false;
    await recorder.resume();
    await settle();
    expect(recorder.value.isRecording, isTrue);
    // Any other pause asks nothing.
    await recorder.pause(RecordingPause.hour);
    await recorder.resume();
    expect((reviews, recorder.value.isRecording), (2, true));

    // One chosen goes on under the one for review.
    await recorder.pause(RecordingPause.hour);
    final chosen = pausedUntil.value;
    pausedUntil.value = 'review:$chosen:2027-03-01';
    await recorder.resume();
    expect(pausedUntil.value, chosen);
    expect(recorder.value.mode, RecordingMode.paused);
  });

  test('off by default: nothing starts, nothing shows', () async {
    recorder.attach();
    await settle();
    expect(bridge.calls, [
      'discard',
    ], reason: 'a span an earlier quit kept is forgotten while off');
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
    expect(written.single.device, 'mac');
    expect(written.single.title, 'Logo variations');
    expect(written.single.active, const Duration(minutes: 20));

    tracking.value = false;
    await settle();
    expect(bridge.calls.last, 'stop');
    expect(recorder.value, RecordingStatus.off);
  });

  test('a runner that could not start is not said to record, and the next '
      'change tries again', () async {
    bridge.refuses = true;
    recorder.attach();
    tracking.value = true;
    await settle();
    expect(recorder.value, RecordingStatus.off);
    bridge
      ..refuses = false
      ..calls.clear();
    tracking.value = false;
    await settle();
    tracking.value = true;
    await settle();
    expect(bridge.calls.where((c) => c.startsWith('start')), hasLength(1));
    expect(recorder.value.mode, RecordingMode.recording);
  });

  test('on Linux a quit stores the open span first: its runner keeps '
      'nothing', () async {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    recorder.attach();
    tracking.value = true;
    await settle();
    bridge.open = [_span(-20, 0)];
    now = _t0.add(const Duration(minutes: 1));
    expect(await binding.handleRequestAppExit(), AppExitResponse.exit);
    expect(bridge.calls.last, 'stop');
    expect(written, hasLength(1));
    expect(written.single.device, 'linux');
  });

  test('nothing records until the build ships it, on a platform with a '
      'recorder, signed in', () async {
    for (final r in [build(shipped: false), build(supported: false)]) {
      tracking.value = true;
      r.attach();
      await settle();
      expect(bridge.calls, isEmpty);
      expect(r.value.isOn, isFalse);
      // Nor does a wiping sign-out ask the runner anything.
      await r.stopForWipe();
      await r.forgetOpenSpan();
      expect(bridge.calls, isEmpty);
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

  test('no consent record, no recording: tracking alone starts nothing '
      '(docs/automatic-timesheets.md § Recording starts only after '
      'consent)', () async {
    for (final raw in [
      '',
      'junk',
      // A consent to an older version of the screen is no consent.
      AutoTimesheetsConsent(
        version: kAutoTimesheetsConsentVersion - 1,
        at: _t0,
      ).encode(),
    ]) {
      consent.value = raw;
      tracking.value = true;
      final r = build();
      r.attach();
      await settle();
      // A span a quit kept is forgotten, and nothing starts.
      expect(bridge.calls.toSet(), {'discard'}, reason: raw);
      bridge.calls.clear();
      expect(r.value.isOn, isFalse, reason: raw);
      r.dispose();
    }
    consent.value = AutoTimesheetsConsent(
      version: kAutoTimesheetsConsentVersion,
      at: _t0,
    ).encode();
    recorder.attach();
    await settle();
    expect(bridge.calls, ['start titles=true owner=u1']);
    // Withdrawn (a sign-out forgets it): recording stops.
    consent.value = '';
    await settle();
    expect(bridge.calls.last, 'stop');
    expect(recorder.value, RecordingStatus.off);
  });

  test('an excluded app reaches the runner, and is never stored: by its id, '
      'an id under it, or the marker the runner sends for it', () async {
    final excluded = ValueNotifier('[{"id":"com.apple.MobileSMS"}]');
    final titles = ValueNotifier(true);
    final r = ActivityRecorder(
      bridge: bridge,
      write: (records) async => written.addAll(records),
      tracking: tracking,
      consent: consent,
      titlesWanted: titles,
      excludedApps: excluded,
      pausedUntil: pausedUntil,
      setPausedUntil: (v) async => pausedUntil.value = v,
      session: session,
      owner: () => 'u1',
      supported: true,
      shipped: true,
      now: () => now,
    );
    addTearDown(r.dispose);
    tracking.value = true;
    r.attach();
    await settle();
    expect(bridge.lastExcluded, ['com.apple.MobileSMS']);
    bridge.push!([
      _span(0, 10, app: 'com.apple.MobileSMS', title: 'Mum'),
      _span(10, 20, app: 'com.apple.MobileSMS.helper'),
      _span(20, 30, app: kExcludedAppMarker, title: null),
      _span(30, 40),
    ], true);
    await settle();
    expect(written.map((w) => w.appId), ['com.figma.Desktop']);

    // A change while recording goes to the runner without a stop.
    excluded.value = '';
    titles.value = false;
    await settle();
    expect(bridge.calls, [
      'start titles=true owner=u1',
      'start titles=false owner=u1',
    ]);
    expect(bridge.lastExcluded, [for (final a in kDefaultExcludedApps) a.id]);
    expect(r.value.mode, RecordingMode.titlesOff);
  });

  test(
    'Delete everything recorded drops the open span and starts afresh',
    () async {
      tracking.value = true;
      recorder.attach();
      await settle();
      bridge.open = [_span(0, 20)];
      await recorder.forgetOpenSpan();
      await settle();
      expect(written, isEmpty, reason: 'the open span held what was deleted');
      expect(bridge.calls, [
        'start titles=true owner=u1',
        'stop',
        'discard',
        'start titles=true owner=u1',
      ]);
      expect(recorder.value.isRecording, isTrue);
    },
  );

  test('what retention says is due goes at attach and at each start, recording '
      'or not, and never in a build without the feature', () async {
    var pruned = 0;
    ActivityRecorder make({bool shipped = true}) => ActivityRecorder(
      bridge: bridge,
      write: (records) async => written.addAll(records),
      tracking: tracking,
      consent: consent,
      prune: () async => pruned++,
      pausedUntil: pausedUntil,
      setPausedUntil: (v) async => pausedUntil.value = v,
      session: session,
      owner: () => 'u1',
      supported: true,
      shipped: shipped,
      now: () => now,
    );
    final hidden = make(shipped: false)..attach();
    addTearDown(hidden.dispose);
    await settle();
    expect(pruned, 0);
    final r = make()..attach();
    addTearDown(r.dispose);
    await settle();
    expect(pruned, 1, reason: 'attached, tracking off');
    tracking.value = true;
    await settle();
    expect(pruned, 2, reason: 'started');
  });

  test("a quit's span outlives a launch whose preferences are not read yet: "
      'off may only mean not read', () async {
    var read = false;
    ActivityRecorder make() => ActivityRecorder(
      bridge: bridge,
      write: (records) async => written.addAll(records),
      tracking: tracking,
      consent: consent,
      prefsRead: () => read,
      pausedUntil: pausedUntil,
      setPausedUntil: (v) async => pausedUntil.value = v,
      session: session,
      owner: () => 'u1',
      supported: true,
      shipped: true,
      now: () => now,
    );
    final early = make()..attach();
    addTearDown(early.dispose);
    await settle();
    expect(bridge.calls, isEmpty);
    read = true;
    final later = make()..attach();
    addTearDown(later.dispose);
    await settle();
    expect(bridge.calls, ['discard']);
  });

  test('a write that fails logs no window title', () async {
    final messages = <String>[];
    final sub = Logger.root.onRecord.listen(
      (r) => messages.add('${r.message} ${r.error}'),
    );
    addTearDown(sub.cancel);
    final r = ActivityRecorder(
      bridge: bridge,
      write: (records) async =>
          throw StateError('INSERT failed, parameters: ${records.first.title}'),
      tracking: tracking,
      consent: consent,
      pausedUntil: pausedUntil,
      setPausedUntil: (v) async => pausedUntil.value = v,
      session: session,
      owner: () => 'u1',
      supported: true,
      shipped: true,
      now: () => now,
    );
    addTearDown(r.dispose);
    tracking.value = true;
    r.attach();
    await settle();
    bridge.push!([_span(0, 10, title: 'Secret plan')], true);
    await settle();
    expect(messages.join(), contains('StateError'));
    expect(messages.join(), isNot(contains('Secret plan')));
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
