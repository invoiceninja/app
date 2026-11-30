import 'dart:async';

import 'package:flutter/foundation.dart';

/// [source], paused at its root while [onStage] reads false.
///
/// The point is Drift. A paused listener of a Drift watch is skipped when the
/// table changes — the query is not re-run for it — and on resume Drift runs
/// the query **once**, and only if a write invalidated it while paused (an
/// untouched result is not re-sent). So a list in a hidden navigation branch
/// costs nothing per write and catches up with one query when it is shown.
/// docs/offstage-watches.md.
///
/// Pausing reaches Drift only through operators that forward a pause:
/// `map`, `where`, `distinct` (and so `distinctRows`), `combineLatest2` from
/// `lib/utils/combine_latest.dart`. `asyncMap` / `asyncExpand` on a broadcast
/// stream — every Drift watch is one — do not: the events buffer here while
/// the query keeps running, and arrive together on resume.
///
/// A downstream pause (the consumer's own `pause()`) is forwarded as well, so
/// the result behaves like any single-subscription stream.
Stream<T> pauseWhileOffstage<T>(
  Stream<T> source,
  ValueListenable<bool> onStage,
) {
  late final StreamController<T> controller;
  StreamSubscription<T>? sub;
  var listening = false;
  var downstreamPaused = false;
  var paused = false;

  void sync() {
    if (!listening) return;
    final want = downstreamPaused || !onStage.value;
    final s = sub;
    if (s == null) {
      // Listened to while offstage: the source is not subscribed until the
      // first time it is shown, so a list re-armed in a hidden branch (a
      // load-more landing, a re-sync) runs no query there at all.
      if (want) return;
      sub = source.listen(
        controller.add,
        onError: controller.addError,
        onDone: controller.close,
      );
      return;
    }
    if (want == paused) return;
    paused = want;
    if (want) {
      s.pause();
    } else {
      s.resume();
    }
  }

  controller = StreamController<T>(
    sync: true,
    onListen: () {
      listening = true;
      onStage.addListener(sync);
      sync();
    },
    onPause: () {
      downstreamPaused = true;
      sync();
    },
    onResume: () {
      downstreamPaused = false;
      sync();
    },
    onCancel: () {
      listening = false;
      onStage.removeListener(sync);
      final s = sub;
      sub = null;
      return s?.cancel();
    },
  );
  return controller.stream;
}

/// One owner's on-stage switch and the gate every one of its watches goes
/// through — for a view model that holds Drift subscriptions of its own. The
/// widget that owns it sets [onStage] from `TickerMode.valuesOf(context)` in
/// `didChangeDependencies`, which a branch flip calls again.
class OnStageGate {
  final ValueNotifier<bool> _onStage = ValueNotifier(true);

  bool get onStage => _onStage.value;
  set onStage(bool value) => _onStage.value = value;

  /// [stream], paused while [onStage] is false ([pauseWhileOffstage]).
  Stream<T> call<T>(Stream<T> stream) => pauseWhileOffstage(stream, _onStage);

  /// After every gated subscription is cancelled.
  void dispose() => _onStage.dispose();
}
