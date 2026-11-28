import 'dart:async';

import 'package:admin/utils/relistenable_stream.dart';
import 'package:flutter_test/flutter_test.dart';

/// Sentry FLUTTER-ADMIN-1M: a State held a single-subscription stream and a
/// remounted StreamBuilder listened to it again.
void main() {
  test('a held Stream.fromFuture can be listened to again', () async {
    var runs = 0;
    final future = Future<int>(() => ++runs);
    final held = relistenable(() => Stream.fromFuture(future));
    expect(await held.first, 1);
    expect(await held.first, 1);
    expect(runs, 1, reason: 'the work started outside create is shared');
  });

  test('each listener gets its own run of create', () async {
    var created = 0;
    Stream<int> gen() async* {
      created++;
      yield 7;
    }

    final held = relistenable(gen);
    expect(await held.toList(), [7]);
    expect(await held.toList(), [7]);
    expect(created, 2);
  });

  test('errors and done pass through; cancel reaches the source', () async {
    final source = StreamController<int>();
    final held = relistenable(() => source.stream);
    final got = <Object>[];
    final done = Completer<void>();
    final sub = held.listen(got.add, onError: got.add, onDone: done.complete);
    source
      ..add(1)
      ..addError(StateError('x'));
    await source.close();
    await done.future;
    expect(got.first, 1);
    expect(got.last, isStateError);
    await sub.cancel();

    final cancelled = Completer<void>();
    final live = StreamController<int>(onCancel: cancelled.complete);
    final sub2 = relistenable(() => live.stream).listen((_) {});
    await Future<void>.delayed(Duration.zero);
    await sub2.cancel();
    await cancelled.future.timeout(const Duration(seconds: 1));
  });
}
