import 'dart:async';

/// A stream that may be listened to any number of times: each listener gets
/// its own run of [create].
///
/// For a stream a `State` holds on to. An `async*` generator,
/// `Stream.fromFuture` and `Stream.value` are single-subscription, so a
/// `StreamBuilder` mounted a second time over the same held stream — a branch
/// that comes and goes, a key that changes, an overlay that rebuilds — threw
/// "Bad state: Stream has already been listened to" (Sentry FLUTTER-ADMIN-1M).
/// Drift `watch` streams don't need this: they are already multi-listen.
///
/// To share one piece of work between listeners, start it outside [create]
/// (a future computed once, then `() => Stream.fromFuture(future)`).
Stream<T> relistenable<T>(Stream<T> Function() create) =>
    Stream<T>.multi((controller) {
      final sub = create().listen(
        controller.add,
        onError: controller.addError,
        onDone: controller.close,
      );
      controller
        ..onPause = sub.pause
        ..onResume = sub.resume
        ..onCancel = sub.cancel;
    });
