import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

/// Quitting the Mac app kills drift's isolates wherever they are. Killed
/// inside a statement's close, `sqlite3` before 3.9.2 ran its native finalizer
/// on the handle it had just released, and the app crashed as it quit (Sentry
/// FLUTTER-ADMIN-Q, FLUTTER-ADMIN-14). On 3.7.1 this took down the test
/// process within twenty kills.
///
/// Every statement is prepared before the kill can come: an isolate killed
/// while it *attaches* a finalizer can crash in the Dart VM itself
/// (dart-lang/sdk#64897, `docs/upstream-workarounds.md`), which took this test
/// down about once in twenty runs while it prepared as it went.
void _closeStatements(SendPort ready) {
  final db = sqlite3.openInMemory()..execute('CREATE TABLE t(a)');
  final statements = [
    for (var i = 0; i < 4000; i++) db.prepare('SELECT a FROM t'),
  ];
  ready.send(null);
  for (final s in statements) {
    s.close();
  }
  while (true) {}
}

void main() {
  test(
    'an isolate killed while closing statements takes nothing down',
    () async {
      for (var i = 0; i < 60; i++) {
        final ready = ReceivePort();
        final exited = ReceivePort();
        final isolate = await Isolate.spawn(
          _closeStatements,
          ready.sendPort,
          onExit: exited.sendPort,
        );
        await ready.first;
        await Future<void>.delayed(
          Duration(microseconds: 100 + (i * 137) % 1500),
        );
        isolate.kill(priority: Isolate.immediate);
        await exited.first;
      }
    },
  );
}
