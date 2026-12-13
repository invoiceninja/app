/// Tables in a notes value: found in the stored HTML, carried through the
/// editor as one block each, and written back exactly as stored.
///
/// The notes fields are HTML on the wire (`docs/rich-text-editing.md`), and
/// tables in them are made in the web app, whose editor (TipTap) has a table
/// menu, or by hand in its source view. This app's editor cannot hold a
/// table's structure: super_editor's own `TableBlockNode` is a rectangular
/// grid of one paragraph per cell, with no widths, alignment, spans or block
/// content. So a table is never folded into the document's model at all: it is
/// cut out of the value whole, kept as its stored string in a [HtmlTableNode],
/// drawn from that string, and written back from it. Nothing the user does
/// elsewhere in the field can rewrite it.
///
/// A table that cannot be cut out cleanly (inside a list item, a quote or any
/// other element; unbalanced; table parts outside a table) is not guessed at:
/// [splitTopLevelTables] returns null, and the field shows its HTML source as
/// it did before (invoiceninja/app#174).
library;

import 'package:super_editor/super_editor.dart';

import 'package:admin/utils/notes_html.dart';

/// One piece of a stored value: HTML the fold handles, or a table cut out
/// whole.
sealed class StoredValueSegment {
  const StoredValueSegment(this.html);

  final String html;
}

/// HTML around the tables, or the whole value when it has none.
final class StoredTextSegment extends StoredValueSegment {
  const StoredTextSegment(super.html);
}

/// One top-level `<table>…</table>`, exactly as stored.
final class StoredTableSegment extends StoredValueSegment {
  const StoredTableSegment(super.html);
}

/// Splits [value] at its top-level tables, in order, or returns null when
/// table markup is present that cannot be cut out cleanly.
///
/// A scanner, not a regex: it has to be quote-aware (`<td title="a>b">` is one
/// tag), nesting-aware (a table in a cell belongs to its outer table), skip
/// comments and the raw text of `<style>` / `<script>`, and know whether a
/// table sits at the top level of the fragment. The tag shapes it accepts are
/// deliberately loose — any attribute syntax, smart quotes included — since it
/// only finds where a table starts and ends and never rewrites what is inside.
///
/// "Top level" means no other element is open around the table. A `<p>` left
/// open is closed by it, as every HTML parser closes one (the server's
/// `DOMDocument` included). Anything else around a table — a list item, a
/// blockquote, a `<div>` whose attributes would be lost — returns null.
List<StoredValueSegment>? splitTopLevelTables(String value) {
  if (!value.contains('<')) return [StoredTextSegment(value)];
  // A legacy markdown note can hold a table as the text of a fenced code
  // block. That is code, not a table, and the fold keeps it as code; lifted,
  // it opened as a real table and the save moved the text after the fence
  // into a code block. Not guessed at, as before tables were lifted.
  final fences = value.contains('```')
      ? [
          for (final m in _kMarkdownFence.allMatches(value))
            (start: m.start, end: m.end),
        ]
      : const <({int start, int end})>[];
  bool inFence(int at) => fences.any((f) => at >= f.start && at < f.end);
  final segments = <StoredValueSegment>[];
  // Elements open outside any table, innermost last.
  final open = <String>[];
  var textStart = 0;
  var tableStart = -1;
  var depth = 0;
  String? lower;
  var i = 0;
  while (i < value.length) {
    final lt = value.indexOf('<', i);
    if (lt < 0) break;
    // With no `>` left nothing after here can be a tag. Without this each
    // unclosed `<` scanned to the end: quadratic on a long value of prose.
    if (value.indexOf('>', lt) < 0) break;
    if (value.startsWith('<!--', lt)) {
      final end = value.indexOf('-->', lt + 4);
      i = end < 0 ? value.length : end + 3;
      continue;
    }
    final tag = _readTag(value, lt);
    if (tag == null) {
      // Prose: `a < b`, `<3`, an e-mail in angle brackets with no name rule.
      i = lt + 1;
      continue;
    }
    i = tag.end;
    final name = tag.name;

    if (!tag.closing &&
        !tag.selfClosing &&
        (name == 'style' || name == 'script')) {
      final close = (lower ??= value.toLowerCase()).indexOf('</$name', tag.end);
      if (close < 0) return null;
      final closeTag = _readTag(value, close);
      i = closeTag?.end ?? value.length;
      continue;
    }

    if (name == 'table') {
      if (inFence(lt)) return null;
      if (tag.closing) {
        if (depth == 0) return null; // A stray `</table>`.
        depth--;
        if (depth == 0) {
          if (tableStart > textStart) {
            segments.add(
              StoredTextSegment(value.substring(textStart, tableStart)),
            );
          }
          segments.add(
            StoredTableSegment(value.substring(tableStart, tag.end)),
          );
          textStart = tag.end;
        }
      } else if (!tag.selfClosing) {
        if (depth == 0) {
          // A table closes an open paragraph; anything else around it means
          // it is not at the top level.
          if (open.isNotEmpty && open.last == 'p') open.removeLast();
          if (open.isNotEmpty) return null;
          tableStart = lt;
        }
        depth++;
      }
      continue;
    }

    if (depth > 0) continue;
    // Outside every table now.
    if (_kTableParts.contains(name)) return null;
    if (tag.selfClosing || _kVoidElements.contains(name)) continue;
    if (tag.closing) {
      final index = open.lastIndexOf(name);
      // A close with no open (`</p>` after a table closed its paragraph) is
      // ignored, as a parser ignores it.
      if (index >= 0) open.removeRange(index, open.length);
    } else {
      open.add(name);
    }
  }
  if (depth != 0) return null; // An unclosed table.
  if (segments.isEmpty) return [StoredTextSegment(value)];
  if (textStart < value.length) {
    segments.add(StoredTextSegment(value.substring(textStart)));
  }
  return segments;
}

/// Whether [value] has a table the editor can hold: at least one, and every
/// one of them at the top level.
bool hasLiftableTable(String value) =>
    splitTopLevelTables(value)?.any((s) => s is StoredTableSegment) ?? false;

/// A fenced code block in a markdown value, as the fold finds one
/// (`legacy_html_markdown.dart`'s `_kFencePattern`): up to three spaces of
/// indent, three or more backticks, the body, a closing fence at least as
/// long.
final _kMarkdownFence = RegExp(
  r'^ {0,3}(`{3,})[^`\n]*\n([\s\S]*?)\n {0,3}\1`*[ \t]*$',
  multiLine: true,
);

/// Tags that belong inside a table and nowhere else.
const _kTableParts = {
  'tr',
  'td',
  'th',
  'thead',
  'tbody',
  'tfoot',
  'caption',
  'colgroup',
  'col',
};

/// Elements with no end tag.
const _kVoidElements = {
  'area',
  'base',
  'br',
  'col',
  'embed',
  'hr',
  'img',
  'input',
  'link',
  'meta',
  'param',
  'source',
  'track',
  'wbr',
};

class _Tag {
  const _Tag(
    this.name,
    this.end, {
    required this.closing,
    required this.selfClosing,
  });

  final String name;
  final int end;
  final bool closing;
  final bool selfClosing;
}

/// The tag starting at [start] (a `<`), or null when the `<` does not open
/// one: a tag's name abuts the bracket, as `kHtmlTagPattern` requires too.
/// The tag ends at the first `>` outside a quoted attribute value.
_Tag? _readTag(String value, int start) {
  var i = start + 1;
  final closing = i < value.length && value.codeUnitAt(i) == 0x2F; // '/'
  if (closing) i++;
  final nameStart = i;
  while (i < value.length && _isNameChar(value.codeUnitAt(i), i == nameStart)) {
    i++;
  }
  if (i == nameStart) return null;
  final name = value.substring(nameStart, i).toLowerCase();
  int? quote;
  var previous = 0;
  while (i < value.length) {
    final c = value.codeUnitAt(i);
    if (quote != null) {
      if (c == quote) quote = null;
    } else if ((c == 0x22 || c == 0x27) && previous == 0x3D) {
      // A quote straight after `=` opens a value; one anywhere else is text.
      quote = c;
    } else if (c == 0x3E) {
      // `>`
      final selfClosing = previous == 0x2F;
      return _Tag(name, i + 1, closing: closing, selfClosing: selfClosing);
    }
    if (c != 0x20 && c != 0x09 && c != 0x0A && c != 0x0D) previous = c;
    i++;
  }
  return null;
}

bool _isNameChar(int c, bool first) {
  final letter = (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);
  if (first) return letter;
  return letter || (c >= 0x30 && c <= 0x39) || c == 0x2D;
}

/// A block type for [HtmlTableNode], so a stylesheet can select it.
const htmlTableAttribution = NamedAttribution('htmlTable');

/// One table in a notes document: the stored string, verbatim.
///
/// A [BlockNode], so the caret goes before or after it and it is selected
/// whole, like an image. It stays deletable, as a table in the web app is:
/// Backspace after it moves onto it, a second one removes it, and every
/// removal is offered back (`MarkdownTextField`'s table Undo).
class HtmlTableNode extends BlockNode {
  HtmlTableNode({required this.id, required this.html, super.metadata})
    : contentKey = '${html.length}:${html.hashCode}' {
    initAddToMetadata({NodeMetadata.blockType: htmlTableAttribution});
  }

  @override
  final String id;

  /// The table as stored: `<table …>…</table>`.
  final String html;

  /// Stands for [html] in the field's internal comparisons, which run on
  /// every keystroke and must not compare a 300 KB embedded image each time.
  /// Within one session only; never stored.
  final String contentKey;

  @override
  String? copyContent(dynamic selection) {
    if (selection is! UpstreamDownstreamNodeSelection ||
        selection.isCollapsed) {
      return null;
    }
    return plainTextFromHtml(html);
  }

  @override
  bool hasEquivalentContent(DocumentNode other) =>
      other is HtmlTableNode && other.html == html;

  @override
  HtmlTableNode copyWithAddedMetadata(Map<String, dynamic> newProperties) =>
      HtmlTableNode(
        id: id,
        html: html,
        metadata: {...metadata, ...newProperties},
      );

  @override
  HtmlTableNode copyAndReplaceMetadata(Map<String, dynamic> newMetadata) =>
      HtmlTableNode(id: id, html: html, metadata: newMetadata);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HtmlTableNode && other.id == id && other.html == html;

  @override
  int get hashCode => Object.hash(id, contentKey);
}

/// Writes a [HtmlTableNode] into the markdown the field compares internally
/// (`MarkdownTextField._serialize`). super_editor's serializer skips a node no
/// serializer claims, so without this a table's removal was no change at all.
/// The line is never stored: the value is written by `htmlFromEditorDocument`.
class HtmlTableMarkdownSerializer implements DocumentNodeMarkdownSerializer {
  const HtmlTableMarkdownSerializer();

  @override
  String? serialize(
    Document document,
    DocumentNode node, {
    NodeSelection? selection,
  }) => node is HtmlTableNode ? '[[in-table:${node.contentKey}]]' : null;
}
