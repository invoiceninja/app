import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

/// Pumps frames until [future] completes, the way the app's own frames carry
/// a screenshot hook through on a device (each hook awaits a frame or two,
/// and a widget test draws one only when pumped).
Future<T> drive<T>(WidgetTester tester, Future<T> future) async {
  var done = false;
  late T value;
  Object? error;
  StackTrace? stack;
  unawaited(
    future.then(
      (v) {
        value = v;
        done = true;
      },
      onError: (Object e, StackTrace s) {
        error = e;
        stack = s;
        done = true;
      },
    ),
  );
  for (var i = 0; i < 3000 && !done; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
  if (error != null) Error.throwWithStackTrace(error!, stack!);
  expect(done, isTrue, reason: 'the hook never finished');
  return value;
}
