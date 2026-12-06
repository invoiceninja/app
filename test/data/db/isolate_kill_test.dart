import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

/// Quitting the Mac app kills drift's isolates wherever they are. Killed
/// inside a statement's close, `sqlite3` before 3.9.2 ran its native finalizer
/// on the handle it had just released, and the app crashed as it quit (Sentry
/// FLUTTER-ADMIN-Q, FLUTTER-ADMIN-14). On 3.7.1 this took down the test
/// process within twenty kills.
void _closeStatementsForever(SendPort ready) {
  final db = sqlite3.openInMemory()..execute('CREATE TABLE t(a)');
  ready.send(null);
  while (true) {
    final statements = [
      for (var i = 0; i < 20; i++) db.prepare('SELECT $i, a FROM t'),
    ];
    for (final s in statements) {
      s.close();
    }
  }
}

void main() {
  test(
    'an isolate killed while closing statements takes nothing down',
    () async {
      for (var i = 0; i < 60; i++) {
        final ready = ReceivePort();
        final exited = ReceivePort();
        final isolate = await Isolate.spawn(
          _closeStatementsForever,
          ready.sendPort,
          onExit: exited.sendPort,
        );
        await ready.first;
        await Future<void>.delayed(
          Duration(microseconds: 200 + (i * 137) % 5000),
        );
        isolate.kill(priority: Isolate.immediate);
        await exited.first;
      }
    },
  );
}
