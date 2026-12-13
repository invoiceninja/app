import 'package:flutter_test/flutter_test.dart';
import 'package:super_editor/super_editor.dart';

import 'package:admin/utils/editor_html.dart';
import 'package:admin/utils/html_source.dart';
import 'package:admin/utils/html_table.dart';

import '../_html_table_fixtures.dart';

/// A table made elsewhere is never rewritten by the notes editor: it is cut
/// out of the stored value whole, carried as one block, and written back as
/// stored, its line breaks aside (`docs/rich-text-editing.md`). Proven over
/// the shapes the server actually stores (`kStoredTableCorpus`, from the real
/// `Purify::clean`).

/// One open-and-save of a stored value through the notes editor's path.
String _cycle(String stored) =>
    htmlFromEditorDocument(documentFromStoredValue(stored));

/// The stored value's tables, each as the editor writes it back untouched.
List<String> _tablesOf(String stored) => [
  for (final segment in splitTopLevelTables(stored)!)
    if (segment is StoredTableSegment) wireHtmlFromSource(segment.html),
];

/// Every one of [tables] appears in [html], in order.
void _expectTablesIn(String html, List<String> tables, String reason) {
  var from = 0;
  for (final table in tables) {
    final at = html.indexOf(table, from);
    expect(at, isNot(-1), reason: '$reason: $table missing from $html');
    from = at + table.length;
  }
}

void main() {
  group('a stored table survives the editor', () {
    for (final MapEntry(key: name, value: stored)
        in kStoredTableCorpus.entries) {
      group(name, () {
        test('opens in the document, as one block per table', () {
          expect(richEditorCannotHold(stored), isFalse);
          final document = documentFromStoredValue(stored);
          expect(
            document.whereType<HtmlTableNode>().length,
            _tablesOf(stored).length,
          );
        });

        test('is written back as stored when nothing changed', () {
          final out = _cycle(stored);
          _expectTablesIn(out, _tablesOf(stored), name);
          expect(out, isNot(contains('\n')));
        });

        test('is written back as stored after an edit around it', () {
          final document = documentFromStoredValue(stored);
          final edited = MutableDocument(
            nodes: [
              ParagraphNode(id: 'first', text: AttributedText('Before')),
              ...document,
              ParagraphNode(id: 'last', text: AttributedText('After')),
            ],
          );
          final out = htmlFromEditorDocument(edited);
          _expectTablesIn(out, _tablesOf(stored), name);
          expect(out, startsWith('<p>Before</p>'));
          expect(out, endsWith('<p>After</p>'));
          expect(out, isNot(contains('\n')));
        });

        test('open-and-save is a fixed point', () {
          final once = _cycle(stored);
          expect(_cycle(once), once);
        });

        test('what it writes opens as the same tables (a draft restore)', () {
          final once = _cycle(stored);
          expect(_tablesOf(once), _tablesOf(stored));
        });
      });
    }
  });

  test('a value that is only a table comes back exactly', () {
    final table = kStoredTableCorpus['merged']!;
    expect(_cycle(table), table);
  });

  test('the paragraph kept between two tables is not written', () {
    // It is the editor's, so there is somewhere to put the caret.
    final document = documentFromStoredValue(
      '${kStoredTableCorpus['nested']!}${kStoredTableCorpus['merged']!}',
    );
    expect(document.map((n) => n.runtimeType).toList(), [
      ParagraphNode,
      HtmlTableNode,
      ParagraphNode,
      HtmlTableNode,
      ParagraphNode,
    ]);
    expect(
      _cycle(kStoredTableCorpus['adjacent_tables']!),
      isNot(contains('<p></p>')),
    );
  });

  test('a blank line stored between two tables is the user\'s, and stays', () {
    // The web app keeps two tables apart with an empty paragraph.
    const one = '<table><tr><td>One</td></tr></table>';
    const two = '<table><tr><td>Two</td></tr></table>';
    for (final between in ['<p></p>', '<br>']) {
      final document = documentFromStoredValue('$one$between$two');
      final edited = MutableDocument(
        nodes: [
          ...document,
          ParagraphNode(id: 'typed', text: AttributedText('After')),
        ],
      );
      expect(
        htmlFromEditorDocument(edited),
        '$one<p></p>$two<p>After</p>',
        reason: between,
      );
    }
  });

  test('a value with no table opens exactly as it always did', () {
    // An unclosed <script> or <style> made the splitter give up, which used
    // to send these to source.
    for (final value in [
      'Use <script> here',
      'x <style and later <b>bold</b>',
      '<script src="x"/>hello',
      '<style/>hello',
    ]) {
      expect(richEditorCannotHold(value), isFalse, reason: value);
    }
  });

  test('a long value of unclosed brackets is split in linear time', () {
    final value = 'a<b ' * 20000;
    final watch = Stopwatch()..start();
    splitTopLevelTables('$value$kTipTapTable');
    expect(watch.elapsedMilliseconds, lessThan(500));
  });

  test('a TinyMCE table loses only the line breaks between its tags', () {
    // Approved (decision 4 in the plan): the server deletes them for the web
    // app, and the PDF's `nl2br` printed each as a blank line above the table.
    final out = _cycle(kTinyMceTable);
    expect(out, wireHtmlFromSource(kTinyMceTable));
    expect(
      out.replaceAll(RegExp(r'\s'), ''),
      kTinyMceTable.replaceAll(RegExp(r'\s'), ''),
    );
  });

  test('a table that cannot be cut out cleanly still goes to source', () {
    expect(richEditorCannotHold(kTableInAList), isTrue);
  });
}
