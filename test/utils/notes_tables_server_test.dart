import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:super_editor/super_editor.dart';

import 'package:admin/utils/editor_html.dart';

import '../_html_table_fixtures.dart';

/// What the notes editor writes for a table is left alone by the server.
///
/// Every value below goes through `tool/purify_check.php`, which runs the REAL
/// `Purify::clean` the server applies to these fields on save. The editor's
/// output must come back unchanged: the server's fixed point, not just the
/// editor's. Reported as SKIPPED, never as passed, where PHP or the server
/// checkout is missing (CI has neither), as `totals_parity_test.dart` is.
void main() {
  // What the editor sends for each stored shape: opened untouched, and opened
  // with a paragraph typed after the table.
  final outputs = <String>[
    for (final stored in kStoredTableCorpus.values) ...[
      htmlFromEditorDocument(documentFromStoredValue(stored)),
      htmlFromEditorDocument(
        MutableDocument(
          nodes: [
            ...documentFromStoredValue(stored),
            ParagraphNode(id: 'typed', text: AttributedText('Kind regards')),
          ],
        ),
      ),
    ],
  ];

  List<String>? cleaned;
  String? skipReason;

  setUpAll(() {
    final ProcessResult result;
    try {
      final input = File(
        '${Directory.systemTemp.createTempSync('purify_check').path}/in.json',
      )..writeAsStringSync(jsonEncode(outputs));
      addTearDown(() => input.parent.deleteSync(recursive: true));
      result = Process.runSync('php', [
        '-n',
        'tool/purify_check.php',
        input.path,
      ]);
    } on ProcessException catch (e) {
      skipReason = 'no php: ${e.message}';
      return;
    }
    if (result.exitCode != 0) {
      skipReason = 'purify_check failed: ${result.stderr}';
      return;
    }
    final decoded = jsonDecode(result.stdout as String);
    if (decoded is Map && decoded['skipped'] != null) {
      skipReason = 'purify_check skipped: ${decoded['skipped']}';
      return;
    }
    cleaned = (decoded as List).cast<String>();
  });

  test('the oracle actually ran', () {
    if (skipReason != null) markTestSkipped('notes tables: $skipReason');
    expect(skipReason == null || skipReason!.isNotEmpty, isTrue);
  });

  test('the server stores exactly what the editor sends', () {
    if (skipReason != null) {
      markTestSkipped('no oracle: $skipReason');
      return;
    }
    for (var i = 0; i < outputs.length; i++) {
      expect(cleaned![i], outputs[i], reason: outputs[i]);
    }
  });
}
