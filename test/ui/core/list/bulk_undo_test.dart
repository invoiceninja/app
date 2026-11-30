import 'package:flutter_test/flutter_test.dart';

import 'package:admin/ui/core/list/bulk_undo.dart';

/// A bulk archive's Undo is the only guard on it, so a restore that fails is
/// counted for the toast that says so — it used to be swallowed.
void main() {
  test('restores every id past a failure and counts the failures', () async {
    final restored = <String>[];
    final failed = await restoreAll(['a', 'b', 'c'], (id) async {
      if (id == 'b') throw StateError('locked');
      restored.add(id);
    });

    expect(restored, ['a', 'c']);
    expect(failed, 1);
  });

  test('nothing failed is zero', () async {
    expect(await restoreAll(['a'], (_) async {}), 0);
  });
}
