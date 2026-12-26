import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A record's number is labelled through `numberLabel`, never with a `#`
/// typed before it: German writes no sign there, and a hand-written one is
/// invisible to whoever writes it in English.
void main() {
  // What is not a label: matching the `#12` a user typed in a window title,
  // and a word a receipt search looks for.
  const allowed = {
    'lib/domain/tasks/timesheet_drafts.dart',
    'lib/ui/features/expenses/view_models/expense_edit_wiring.dart',
  };
  final handWritten = RegExp(r'#\$\{?[^}\n]*[nN]umber');

  test('no # is typed before a record number', () {
    final found = <String>[];
    for (final f in Directory(
      'lib',
    ).listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart') || allowed.contains(f.path)) continue;
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (lines[i].trimLeft().startsWith('//')) continue;
        if (handWritten.hasMatch(lines[i])) found.add('${f.path}:${i + 1}');
      }
    }
    expect(found, isEmpty, reason: 'use numberLabel (utils/number_label.dart)');
  });
}
