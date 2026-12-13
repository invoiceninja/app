import 'package:flutter_test/flutter_test.dart';

import 'package:admin/utils/html_table.dart';

import '../_html_table_fixtures.dart';

/// Where a notes value's tables start and end. The splitter only finds them;
/// it never rewrites what it finds, so every test is about boundaries.

String _shape(List<StoredValueSegment>? segments) => segments == null
    ? 'null'
    : segments.map((s) => s is StoredTableSegment ? 'T' : 't').join();

void main() {
  group('splitTopLevelTables', () {
    test('a value with no table is one text segment', () {
      expect(_shape(splitTopLevelTables('')), 't');
      expect(_shape(splitTopLevelTables('<p>Hi</p>')), 't');
      expect(_shape(splitTopLevelTables('qty < table rate > 10')), 't');
    });

    test('a table written as code in a markdown fence is not lifted', () {
      // A legacy markdown note: the table is the code's text. Lifted, it
      // opened as a real table, and the save put the text after the fence
      // inside a code block.
      const value =
          'Example:\n\n```\n<table><tr><td>x</td></tr></table>\n```\n\nafter';
      expect(splitTopLevelTables(value), isNull);
      expect(hasLiftableTable(value), isFalse);
      // A fence elsewhere in the value leaves a table outside it alone.
      expect(
        _shape(splitTopLevelTables('```\ncode\n```\n$kTipTapTable')),
        'tT',
      );
    });

    test('a table is cut out exactly, text around it kept', () {
      final segments = splitTopLevelTables('<p>a</p>$kTipTapTable<p>b</p>')!;
      expect(_shape(segments), 'tTt');
      expect(segments[0].html, '<p>a</p>');
      expect(segments[1].html, kTipTapTable);
      expect(segments[2].html, '<p>b</p>');
    });

    test('every stored shape is one table, as written', () {
      for (final table in [
        kTipTapTable,
        kTinyMceTable,
        kIndentedTable,
        ...kBlankingTables,
      ]) {
        final segments = splitTopLevelTables(table)!;
        expect(_shape(segments), 'T', reason: table);
        expect(segments.single.html, table);
      }
    });

    test('two tables in a row, and upper-case tags', () {
      expect(
        _shape(
          splitTopLevelTables(
            '<TABLE><TR><TD>a</TD></TR></TABLE>$kTipTapTable',
          ),
        ),
        'TT',
      );
    });

    test('a table in a cell belongs to its outer table', () {
      const nested =
          '<table><tr><td>a</td><td><table><tr><td>b</td></tr></table>'
          '</td></tr></table>';
      final segments = splitTopLevelTables('$nested<p>x</p>')!;
      expect(_shape(segments), 'Tt');
      expect(segments.first.html, nested);
    });

    test('a ">" in a quoted attribute does not end the tag', () {
      const table = '<table title="a > b"><tr><td>x</td></tr></table>';
      expect(splitTopLevelTables(table)!.single.html, table);
    });

    test('a table in a comment or a style block is not a table', () {
      expect(_shape(splitTopLevelTables('<!-- <table> --><p>x</p>')), 't');
      expect(
        _shape(
          splitTopLevelTables('<style>.t td { color: red } </style><p>x</p>'),
        ),
        't',
      );
    });

    test('a table closes an open paragraph, as a parser does', () {
      expect(_shape(splitTopLevelTables('<p>Intro$kTipTapTable</p>')), 'tTt');
    });

    test('a table inside anything else is not cut out', () {
      for (final value in [
        kTableInAList,
        '<blockquote>$kTipTapTable</blockquote>',
        '<div>$kTipTapTable</div>',
        '<strong>$kTipTapTable</strong>',
      ]) {
        expect(splitTopLevelTables(value), isNull, reason: value);
      }
    });

    test('unbalanced table markup is not guessed at', () {
      for (final value in [
        '<table><tr><td>never closed',
        '$kTipTapTable</table>',
        '<td>a cell with no table</td>',
        '<p>a</p><tr><td>b</td></tr>',
      ]) {
        expect(splitTopLevelTables(value), isNull, reason: value);
      }
    });

    test('a block-level wrapper closed before the table is fine', () {
      expect(
        _shape(
          splitTopLevelTables('<div>a</div>$kTipTapTable<ul><li>b</li></ul>'),
        ),
        'tTt',
      );
    });
  });
}
