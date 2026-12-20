/// Folds the HTML that reaches note fields from the other Invoice Ninja
/// clients into equivalent markdown.
///
/// The React client edits `public_notes` / `private_notes` / `terms` /
/// `footer` with TinyMCE and the pre-v5 apps used Quill, so **HTML is a
/// permanent inbound shape** for these fields even though this app serializes
/// markdown (which the server renders when `company.markdown_enabled` is on).
///
/// Handing that HTML straight to super_editor's markdown deserializer is
/// destructive, in two different ways:
///
/// * A **block-level** tag makes `markdown`'s `HtmlBlockSyntax` treat the line
///   as a raw HTML block running to the next blank line, and super_editor's
///   block visitor drops raw text nodes — so a `<ul>` took the whole list, and
///   everything after it, out of the document (invoiceninja/app#107).
/// * An **inline** tag survives as literal text. `InlineHtmlSyntax` is not in
///   `markdown`'s default inline syntaxes, and super_editor's
///   `defaultInlineHtmlSyntaxes` run only on `md.Element`s (which come from
///   `**bold**` / `[link](url)`, never from literal HTML), so `<strong>` is
///   painted to the user verbatim.
///
/// Either way the loss is **persisted**: `MarkdownTextField._seedDocument`
/// baselines against the round-tripped value, so the first keystroke writes
/// the mangled document back over the user's data.
///
/// So every tag is mapped onto its markdown equivalent, or — where there
/// isn't one — onto a newline that at least keeps the text.
///
/// Code is taken out before anything else runs ([_protectCode]): a `<pre>`
/// becomes a fenced code block holding its decoded text, and a fence already
/// in the input keeps its body (its info string is dropped and its length
/// recomputed), so nothing in code is ever rewritten as markup. A `<pre>`
/// inside a blockquote or a heading comes out as a code block without its
/// wrapper; the text survives.
///
/// Known lossy edge, preferred over deleting the text: table cells flatten to
/// paragraphs. **A table is no longer
/// expected to arrive here at all** — `MarkdownTextField` cuts a top-level one
/// out whole before folding (`documentFromStoredValue`) and shows any other as
/// HTML source (invoiceninja/app#174), because flattening is the *good*
/// outcome: a cell tag written in a shape
/// [kHtmlTagPattern] refuses (`<td nowrap>`) is left raw, and the deserializer
/// then deletes its text. [foldLeftRawHtmlBlock] is how a caller finds that
/// out before it happens. A GFM table would not help: it has no cell widths,
/// alignment, `colspan` or block content, so the footer would still be
/// rewritten.
///
/// HTML **entities** are deliberately not touched: `markdown` resolves them
/// downstream via `DecodeHtmlSyntax`, which is in its default inline syntax
/// set and backed by the full WHATWG table. Decoding them here would only
/// double up.
///
/// The output is **idempotent** — running it over its own result is a no-op —
/// which matters because that result is what super_editor serializes back and
/// what the next edit persists.
library;

import 'package:admin/l10n/transifex_php_parser.dart' show decodeHtmlEntities;

/// The attribute list of an HTML tag — `\s+name="value"`, repeated.
///
/// Requiring `=` **and** a value is what keeps this from matching prose.
/// A permissive tail (`[^<>]*`) turns any `<` followed by a block-tag word
/// into a tag: `'qty < table rate > 10'` and `'mail <form@x.com> now'` both
/// lose everything between the brackets, silently and permanently. Valueless
/// attributes (`<td nowrap>`) are legal but neither TinyMCE nor Quill emits
/// them, so the trade is worth it. Quoted values may contain `<` and `>`.
const kHtmlAttrs = r'''(?:\s+[^\s>/=<]+\s*=\s*(?:"[^"]*"|'[^']*'|[^\s><]+))*''';

/// One HTML tag: `<p>`, `</p>`, `<p/>`, `<br />`, `<li dir="ltr">`, …
///
/// Note there is no `\s*` after `<` — no HTML producer emits `< p>`, and
/// requiring the name to abut the bracket is half of what makes prose safe.
final kHtmlTagPattern = RegExp(
  '<(/?)([a-zA-Z][a-zA-Z0-9]*)$kHtmlAttrs'
  r'\s*/?>',
);

/// `<a href="…">text</a>`, non-greedy (anchors can't nest) and `dotAll` so a
/// link label may wrap across lines.
final _kAnchorPattern = RegExp(
  '<a\\b($kHtmlAttrs)\\s*>(.*?)</a\\s*>',
  caseSensitive: false,
  dotAll: true,
);

/// `<img src="…" alt="…">`. Self-closed or not, like every other void tag.
final _kImagePattern = RegExp(
  '<img\\b($kHtmlAttrs)\\s*/?>',
  caseSensitive: false,
);

/// Inline tags that map onto a symmetric markdown fence.
const _kInlineFences = <String, String>{
  'strong': '**',
  'b': '**',
  'em': '*',
  'i': '*',
  // super_editor's own `UnderlineSyntax` — markdown has no underline.
  'u': '¬',
  's': '~~',
  'strike': '~~',
  'del': '~~',
  'code': '`',
};

final _kInlineFencePattern = RegExp(
  '</?(${_kInlineFences.keys.join('|')})$kHtmlAttrs'
  r'\s*/?>',
  caseSensitive: false,
);

/// Block-level tags that `markdown`'s `HtmlBlockSyntax` would treat as the
/// start of a raw HTML block (CommonMark condition 6, mirrored from
/// `markdown/lib/src/patterns.dart`), minus the list tags handled separately
/// below, plus `br` and `pre`.
///
/// `script`, `style` and `textarea` are intentionally absent, which makes
/// them unmapped inline tags: the tag is dropped and its content is kept as
/// text. (This comment used to say the deserializer drops the whole element.
/// That stopped being true when unmapped inline tags began to be removed
/// rather than left in place — a `<style>` block's CSS now reaches the editor
/// as a paragraph. Known, and outside what #174 changed.) `pre` is listed so
/// that a raw one is still caught by [foldLeftRawHtmlBlock]; a well-formed
/// one never reaches the tag loop as itself ([_protectCode]).
const _kBlockTags = <String>{
  'address',
  'article',
  'aside',
  'base',
  'basefont',
  'blockquote',
  'body',
  'br',
  'caption',
  'center',
  'col',
  'colgroup',
  'dd',
  'details',
  'dialog',
  'dir',
  'div',
  'dl',
  'dt',
  'fieldset',
  'figcaption',
  'figure',
  'footer',
  'form',
  'frame',
  'frameset',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'head',
  'header',
  'hr',
  'html',
  'iframe',
  'legend',
  'link',
  'main',
  'menu',
  'menuitem',
  'nav',
  'noframes',
  'optgroup',
  'option',
  'p',
  'param',
  'pre',
  'section',
  'source',
  'summary',
  'table',
  'tbody',
  'td',
  'tfoot',
  'th',
  'thead',
  'title',
  'tr',
  'track',
};

final _kHeadingPattern = RegExp(r'^h([1-6])$');

/// Whether [name] (lower-case, no brackets) is a tag this file treats as
/// block-level — a paragraph boundary, a list part, or a `<br>`. Everything
/// else is inline, including a tag it has never heard of.
bool isHtmlBlockTag(String name) =>
    _kBlockTags.contains(name) || name == 'ul' || name == 'ol' || name == 'li';

/// A line that still opens with a block-level tag after the fold has run:
/// CommonMark's HTML-block start condition 6 — the name, then whitespace, `>`,
/// `/>` or the end of the line — at up to three spaces of indent.
///
/// Mirrors that condition rather than "any `<`" on purpose. `<john@x.com>` and
/// `<https://example.com>` at the start of a line are not HTML blocks to the
/// parser and nothing deletes them, so they must not be reported.
final _kRawBlockLine = RegExp(
  '^ {0,3}</?(?:${[..._kBlockTags, 'ul', 'ol', 'li'].join('|')})'
  r'(?:[ \t]|/?>|$)',
  multiLine: true,
  caseSensitive: false,
);

/// Whether [markdown] — the **output** of [markdownFromLegacyHtml] — still
/// has a raw block-level tag at the start of a line.
///
/// The fold removes every tag it recognises, so one that is left is one
/// [kHtmlTagPattern] refused: a valueless attribute (`<td nowrap>`), an
/// unquoted value with a space in it (`style=width:33%; text-align:left`), a
/// smart quote. `markdown`'s `HtmlBlockSyntax` takes that line and everything
/// up to the next blank one as a raw HTML block, and super_editor's block
/// visitor drops raw text — so the words on it are about to be **deleted**,
/// and the first edit persists the deletion.
///
/// That is the whole of "the footer appears empty" in invoiceninja/app#174:
/// React's source-code view stores pasted HTML exactly as typed, so a
/// hand-written three-column table whose every cell opened with such a tag
/// reached the editor as a blank document. The pattern stays strict — loosening
/// it is what eats prose — so the caller asks this instead and shows the value
/// as source.
///
/// Fenced code is skipped: its lines are literal text to the parser, so a
/// `<div>` written as code is not a block that is about to be deleted.
bool foldLeftRawHtmlBlock(String markdown) =>
    markdown.contains('<') &&
    _kRawBlockLine.hasMatch(
      _mayHoldFence(markdown)
          ? markdown.replaceAll(_kFencePattern, '')
          : markdown,
    );

/// Rewrites legacy HTML in [input] into markdown super_editor can parse.
///
/// Safe to call on content that is already markdown (or plain text): the
/// user's own blank lines are copied through verbatim. Only the breaks this
/// function *introduces* are merged, and they are merged as they are emitted
/// rather than by a regex sweep at the end — a sweep can't tell a run it
/// created from one the user typed, and super_editor preserves every blank
/// line as an empty paragraph node, so the difference is visible.
String markdownFromLegacyHtml(String input) {
  if (!input.contains('<')) return input.trim();

  // Code comes out first, before any rule below can rewrite what is in it.
  final code = <String>[];
  var text = _protectCode(input, code);
  // Only a note holding inline code pays for the slot search, a walk of
  // every character (docs/performance-tracking.md § The notes fold scanned
  // every line for code it did not hold).
  final slots = _kInlineCodePattern.hasMatch(text)
      ? _inlineCodeSlotsFor(text)
      : null;
  if (slots != null) text = _protectInlineCode(text, slots);

  text = text.replaceAllMapped(_kAnchorPattern, (match) {
    final href = _hrefOf(match.group(1) ?? '');
    final label = match.group(2) ?? '';
    return href.isEmpty ? label : '[$label]($href)';
  });
  // `<img>` has a markdown equivalent, and without this rule it would fall
  // through the tag loop as an unmapped inline tag and be painted to the user
  // as raw markup. Reachable both ways: the editor's own
  // `ImageUrlConversionReaction` creates images, and the other clients store
  // them.
  text = text.replaceAllMapped(_kImagePattern, (match) {
    final attrs = match.group(1) ?? '';
    final src = _attributeOf(attrs, 'src');
    if (src.isEmpty) return '';
    return '![${_attributeOf(attrs, 'alt')}]($src)';
  });
  text = text.replaceAllMapped(
    _kInlineFencePattern,
    (match) => _kInlineFences[match.group(1)!.toLowerCase()]!,
  );

  final out = _MarkdownWriter();
  // One entry per open <ul>/<ol>; true == ordered. Drives the marker an <li>
  // emits and how far it is indented.
  final listStack = <bool>[];
  var cursor = 0;
  // True between a `<p>` and its `</p>` while no text has been written — the
  // shape a deliberately blank line takes in every HTML editor.
  var openParagraphIsEmpty = false;

  for (final match in kHtmlTagPattern.allMatches(text)) {
    final tag = match.group(2)!.toLowerCase();
    final isList = tag == 'ul' || tag == 'ol';
    final isUnmappedInline =
        !isList && tag != 'li' && !_kBlockTags.contains(tag);

    // Whitespace between two block tags is HTML source formatting, not
    // content: TinyMCE pretty-prints `</p>\n<p>`, and copying that newline
    // through would add an empty paragraph on top of the break below.
    final between = text.substring(cursor, match.start);
    if (between.trim().isNotEmpty) {
      out.writeText(between);
      openParagraphIsEmpty = false;
    }
    cursor = match.end;
    final isClosing = match.group(1) == '/';

    // An inline tag with no markdown equivalent (`<span style=…>`, `<font>`,
    // `<mark>`): drop the tag, keep the text between its ends. It used to be
    // left in place, which round-tripped only by accident — the literal tag
    // went back to the server and the browser re-parsed it — while the user
    // saw raw markup in the editor the whole time. Now that this app writes
    // HTML, leaving it would be worse still: the writer escapes text, so the
    // tag would reach the web app as a visible `&lt;span …&gt;`. The span's
    // own colour or size is the price; the words are what matter, and the
    // pattern above is conservative enough that only a real tag is dropped.
    if (isUnmappedInline) continue;

    if (isList) {
      final bool topLevel;
      if (isClosing) {
        if (listStack.isNotEmpty) listStack.removeLast();
        topLevel = listStack.isEmpty;
      } else {
        topLevel = listStack.isEmpty;
        listStack.add(tag == 'ol');
      }
      // A top-level list needs a blank line separating it from the surrounding
      // paragraphs. A nested one asks for nothing: the `<li>` that follows
      // brings its own line break, and a blank line here would make the list
      // loose and detach the sub-list from its parent item.
      if (topLevel) out.requestBreak(2);
      continue;
    }

    if (tag == 'li') {
      // `</li>` asks for nothing — the next `<li>` opens its own line. It does
      // have to release the hold, though: an item that closed with no text in it
      // would otherwise go on suppressing breaks for the whole rest of the
      // document. See [_MarkdownWriter.releaseBreaks].
      if (isClosing) {
        out.releaseBreaks();
        continue;
      }
      final ordered = listStack.isNotEmpty && listStack.last;
      out
        ..requestBreak(1)
        ..writeText(' ' * _ancestorIndent(listStack))
        ..writeText(ordered ? '1. ' : '- ')
        ..holdBreaks();
      continue;
    }

    final heading = _kHeadingPattern.firstMatch(tag);
    if (heading != null) {
      // Release before the request, not after: `requestBreak` is a no-op while
      // held, so an empty `<h2></h2>` would otherwise swallow its own closing
      // break along with every one after it.
      if (isClosing) out.releaseBreaks();
      out.requestBreak(2);
      if (!isClosing) {
        out
          ..writeText('${'#' * int.parse(heading.group(1)!)} ')
          ..holdBreaks();
      }
      continue;
    }

    if (tag == 'blockquote') {
      // Markdown's `>` marker, laid out exactly like a heading's `#`: request
      // the paragraph break first, then hold breaks so the `<p>` TinyMCE nests
      // inside can't strand the marker on a line of its own. Without this the
      // quote silently degraded to a plain paragraph on the next edit.
      //
      // Release before the request for the same reason the heading arm does: an
      // empty `<blockquote></blockquote>` would otherwise hold its own closing
      // break and every one that followed.
      if (isClosing) out.releaseBreaks();
      out.requestBreak(2);
      if (!isClosing) {
        out
          ..writeText('> ')
          ..holdBreaks();
      }
      continue;
    }

    if (tag == 'p' && listStack.isEmpty) {
      if (isClosing) {
        // A `<p></p>` holding nothing is how an HTML editor stores a
        // deliberately blank line, and dropping it would quietly close up a
        // gap the user typed. Four newlines is exactly one empty
        // `ParagraphNode` to super_editor's `_EmptyLinePreservingParagraphSyntax`
        // — two blank lines, not one. A leading or trailing run still emits
        // nothing: the writer suppresses a break before any text, and a
        // pending break with no text after it is never flushed.
        out.requestBreak(openParagraphIsEmpty ? 4 : 2);
        openParagraphIsEmpty = false;
      } else {
        openParagraphIsEmpty = true;
        out.requestBreak(2);
      }
      continue;
    }

    if (tag == 'hr') {
      out
        ..requestBreak(2)
        ..writeText('---')
        ..requestBreak(2);
      continue;
    }

    // A code block [_protectCode] took out. Fenced at the top level, where
    // markdown has a code block; inside a list item a fence would end the
    // list, so there it keeps only its words, as every `<pre>` used to.
    if (tag == 'pre') {
      final body = _codeAt(match.group(0)!, code);
      if (body != null) {
        if (body.trim().isEmpty) {
          // An empty block shows nothing; a fence would make it a box. Inside
          // a list a paragraph break would end the list, so there it is one
          // line, as any block is.
          out.requestBreak(listStack.isEmpty ? 2 : 1);
        } else if (listStack.isEmpty) {
          out
            ..releaseBreaks()
            ..requestBreak(2)
            ..writeText(_fenced(body))
            ..requestBreak(2);
        } else {
          out
            ..requestBreak(1)
            ..writeText(_escapeCodeText(body).replaceAll(RegExp(r'\n+'), '\n'))
            // The block ends its line: text after it in the item is not
            // joined onto the code's last word.
            ..requestBreak(1);
        }
        continue;
      }
    }

    // `<br>` is a line break the author typed inside a paragraph, so it
    // *accumulates* — see [_MarkdownWriter.requestHardBreak], and note that a
    // closing `</br>` is legacy data for the same thing (`one</br>two`).
    //
    // `inList` is not optional: the clamp the block arm below applies inside a
    // list has to apply here too, or a double break inside an item splits the
    // list in half. It is passed rather than inferred because the writer has no
    // idea where in the document it is.
    if (tag == 'br') {
      out.requestHardBreak(inList: listStack.isNotEmpty);
      continue;
    }
    // Every other block tag is a paragraph boundary and needs the blank line
    // that separates two markdown paragraphs — except inside a list, where
    // TinyMCE's `<li><p>…</p></li>` would otherwise put a blank line between
    // every item and make the whole list loose. A single break there is a lazy
    // continuation of the item.
    out.requestBreak(listStack.isNotEmpty ? 1 : 2);
  }
  final tail = text.substring(cursor);
  if (tail.trim().isNotEmpty) out.writeText(tail);

  final folded = out.toString().trim();
  return slots == null || slots.code.isEmpty
      ? folded
      : folded.replaceAllMapped(
          slots.pattern,
          (match) => _codeSpan(slots.code[int.parse(match.group(1)!)]),
        );
}

/// Accumulates markdown while merging the line breaks the rewriter asks for.
///
/// Breaks are *requested*, not written: the largest request wins, it is
/// resolved against the newlines already at the end of the buffer, and it is
/// flushed only when real text arrives. That is what keeps `</p><p>` from
/// stacking two breaks into an empty paragraph, keeps a leading break from
/// ever being emitted, and lets a marker sit flush against the text that
/// follows it.
class _MarkdownWriter {
  final _buffer = StringBuffer();

  /// Newlines currently at the end of [_buffer].
  int _trailing = 0;

  /// Largest **block-boundary** break requested since the last write, in
  /// newlines. Merged rather than summed, because `</p><p>` asks twice for the
  /// one boundary it describes.
  int _pending = 0;

  /// How many consecutive **author-typed** `<br>`s have arrived since the last
  /// write. Counted separately from [_pending] and resolved against it as a max,
  /// so two `<br>`s are two newlines while a `<br>` that merely decorates a
  /// block boundary (`</p><br>`) adds nothing to it.
  int _pendingBreaks = 0;

  /// True between a list/heading marker and the text that belongs to it, while
  /// break requests are ignored. TinyMCE writes `<li><p>One</p></li>`, and
  /// honouring that `<p>` would strand the marker on a line of its own — which
  /// CommonMark reads as an empty list item plus an unrelated paragraph.
  bool _holding = false;

  bool _wroteAnything = false;

  void requestBreak(int newlines) {
    if (_holding) return;
    if (newlines > _pending) _pending = newlines;
  }

  /// A break the **author typed** (`<br>`), which *adds* to any pending break
  /// instead of being merged into it.
  ///
  /// [requestBreak] takes the larger of the two because `</p><p>` asks twice for
  /// the one paragraph boundary it describes. Consecutive `<br>`s are the
  /// opposite: each one is a separate break the author put there, and taking the
  /// max silently collapsed `a<br><br>b` to `a\nb` — the same markdown
  /// `a<br>b` folds to, so the blank line was gone by the next save.
  ///
  /// That was not an edge case. Every server default email body is
  /// `'<p>$client<br><br>' . <message> . '</p>…'`
  /// (`EmailTemplateDefaults.php`), so editing one word of any template dropped
  /// the blank line after the greeting from every mail that company then sent.
  ///
  /// Counted separately from [requestBreak] and resolved against it as a max, so
  /// a `<br>` that merely decorates a boundary the block tags already asked for
  /// (`</p><br><p>`) does not push it a line wider.
  ///
  /// [inList] clamps the whole run to **one** newline, which is the same lazy
  /// continuation the block arm uses inside a list and is not an approximation:
  /// a blank line closes the item's paragraph, and the text after it is not
  /// indented to the item's content column, so CommonMark ends the list there.
  /// `<ol><li>a<br><br>b</li><li>c</li></ol>` would otherwise re-emit as
  /// `<ol><li>a</li></ol><p>b</p><ol><li>c</li></ol>` — **`c` numbered 1 again**
  /// in the rendered PDF. TinyMCE writes that shape for two Shift+Enters in an
  /// item, and `editor_html.dart` writes it for a `ListItemNode` holding
  /// `a\n\nb`, so the app feeds itself the trigger.
  ///
  /// Outside a list the run resolves to one of the values the encoding actually
  /// defines — 1 (a soft break inside a paragraph), 2 (a paragraph boundary) or
  /// 4 (a paragraph plus one deliberately blank one, see the `</p>` arm). **3 is
  /// skipped deliberately**: super_editor reads two blank lines followed by text
  /// as a single paragraph whose text begins with a newline, which re-emits as
  /// `<p>a</p><p><br>b</p>` and folds back to 2 — so three author breaks would
  /// survive one save and lose one on the next.
  void requestHardBreak({required bool inList}) {
    if (_holding) return;
    final cap = inList ? 1 : 4;
    if (_pendingBreaks >= cap) return;
    _pendingBreaks++;
    if (_pendingBreaks == 3) _pendingBreaks = 4;
  }

  /// Suppress break requests until the next text arrives.
  void holdBreaks() => _holding = true;

  /// Stop suppressing break requests: the construct that called [holdBreaks]
  /// has closed, so what follows is no longer its content.
  ///
  /// [writeText] also clears the flag, which covers every marker construct that
  /// contains text. One that contains **none** had nothing to clear it, and
  /// because [requestBreak] is a no-op while held, the flag then suppressed
  /// every break for the rest of the document: `<ul><li></li></ul><p>Next</p>`
  /// folded to `- Next`, turning the paragraph after the list into a bullet, and
  /// a blank bullet between two items pulled the next one into a nested list.
  /// `<li><p></p></li>` is exactly what TinyMCE writes for an emptied item, and
  /// `editor_html.dart` writes `<li></li>` for one too, so the app fed itself the
  /// trigger.
  void releaseBreaks() => _holding = false;

  void writeText(String text) {
    if (text.isEmpty) return;
    final wanted = _pending > _pendingBreaks ? _pending : _pendingBreaks;
    final needed = wanted - _trailing;
    if (_wroteAnything && needed > 0) {
      _buffer.write('\n' * needed);
      _trailing += needed;
    }
    _pending = 0;
    _pendingBreaks = 0;
    _buffer.write(text);
    _wroteAnything = true;
    if (text.trim().isNotEmpty) _holding = false;

    var run = 0;
    while (run < text.length &&
        text.codeUnitAt(text.length - 1 - run) == 0x0A) {
      run++;
    }
    _trailing = run == text.length ? _trailing + run : run;
  }

  @override
  String toString() => _buffer.toString();
}

/// Total width of the markers of every list enclosing the innermost one, so a
/// nested item lines up with its parent's content column — 2 for `- `, 3 for
/// `1. `. Indent too little and the sub-list flattens into its parent.
int _ancestorIndent(List<bool> listStack) {
  var indent = 0;
  for (var i = 0; i < listStack.length - 1; i++) {
    indent += listStack[i] ? 3 : 2;
  }
  return indent;
}

final _kAttributePatterns = <String, RegExp>{};

String _hrefOf(String attributes) => _attributeOf(attributes, 'href');

/// The value of [name] in an HTML attribute list, quoted or bare; `''` when
/// absent.
///
/// Entities are resolved here even though the rest of this file deliberately
/// leaves them to `markdown`'s `DecodeHtmlSyntax` downstream: a URL is data,
/// not markup, and nothing downstream decodes inside a markdown link
/// destination — so `?a=1&amp;b=2` would otherwise come back with the `&amp;`
/// still in it, one more entity on every round trip.
String _attributeOf(String attributes, String name) {
  final pattern = _kAttributePatterns.putIfAbsent(
    name,
    () => RegExp(
      '''\\b$name\\s*=\\s*(?:"([^"]*)"|'([^']*)'|([^\\s><]+))''',
      caseSensitive: false,
    ),
  );
  final match = pattern.firstMatch(attributes);
  if (match == null) return '';
  final raw = match.group(1) ?? match.group(2) ?? match.group(3) ?? '';
  return decodeHtmlEntities(raw);
}

/// `<pre …>…</pre>`: non-greedy, since a `<pre>` cannot nest, and `dotAll`.
final _kPrePattern = RegExp(
  '<pre\\b$kHtmlAttrs\\s*>(.*?)</pre\\s*>',
  caseSensitive: false,
  dotAll: true,
);

/// A fenced code block already in the input: CommonMark's up to three spaces
/// of indent, three or more backticks and an info string, then the body up to
/// a closing fence at least as long. The input is markdown here when the
/// value is a legacy markdown note, or this fold's own output on its next run.
/// Whether [text] can hold a fence at all: every fence has three backticks
/// in a row, and a `contains` is far cheaper than [_kFencePattern]'s scan.
bool _mayHoldFence(String text) => text.contains('```');

final _kFencePattern = RegExp(
  r'^ {0,3}(`{3,})[^`\n]*\n([\s\S]*?)\n {0,3}\1`*[ \t]*$',
  multiLine: true,
);

/// The tag a protected code block is replaced with until the tag loop reaches
/// it. Self-closing, and carrying an `=value` attribute, so [kHtmlTagPattern]
/// matches it like any other tag.
final _kCodeSlot = RegExp(r'data-in-code="(\d+)"');

/// Takes every `<pre>` block and every markdown fence out of [input], in
/// document order, into [code], leaving a placeholder `<pre>` tag in each
/// one's place.
///
/// Code is the one place where text that looks like markup is *content*. Left
/// in, every rule of the fold would rewrite it: `<code>` would become a
/// backtick, a `<div>` in the code a paragraph break, and the monospace block
/// itself plain paragraphs. That last one used to happen to every `<pre>`, the
/// app's own output included: the editor writes a code block as
/// `<pre><code>a<br>b</code></pre>`, so Preformatted came back as plain text
/// on the next edit.
///
/// A fence is protected as well as a `<pre>`, and whichever comes first wins,
/// because this fold's own output is fenced code holding *decoded* text: on
/// the next run `<pre>x</pre>` written as code would otherwise be read as a
/// tag, and the fold would stop being idempotent.
String _protectCode(String input, List<String> code) {
  final out = StringBuffer();
  var cursor = 0;
  // Each pattern's next match, searched again only once the cursor has passed
  // its start: the first match from an earlier cursor that starts at or after
  // this one is still the first from here, and no match from an earlier
  // cursor means none at all. Searching both from every cursor read the rest
  // of the note again for every block taken out. A note with no three
  // backticks holds no fence, and the fence pattern's multi-line `^` is the
  // dearest scan here, so it is not run at all (docs/performance-tracking.md
  // § The notes fold scanned every line for code it did not hold).
  Match? pre;
  Match? fence;
  var morePre = true;
  var moreFence = _mayHoldFence(input);
  while (cursor < input.length) {
    // Searched from the cursor within the whole input, not a substring, so a
    // fence's `^` still means the start of a line.
    if (morePre && (pre == null || pre.start < cursor)) {
      pre = _kPrePattern.allMatches(input, cursor).firstOrNull;
      morePre = pre != null;
    }
    if (moreFence && (fence == null || fence.start < cursor)) {
      fence = _kFencePattern.allMatches(input, cursor).firstOrNull;
      moreFence = fence != null;
    }
    if (pre == null && fence == null) break;
    final usePre = fence == null || (pre != null && pre.start < fence.start);
    final match = usePre ? pre : fence;
    if (usePre && _kPreKeepsMarkup.hasMatch(match!.group(1)!)) {
      out.write(input.substring(cursor, match.end));
      cursor = match.end;
      continue;
    }
    out.write(input.substring(cursor, match!.start));
    code.add(usePre ? _preText(match.group(1)!) : match.group(2)!);
    out.write('<pre data-in-code="${code.length - 1}"/>');
    cursor = match.end;
  }
  out.write(input.substring(cursor));
  return out.toString();
}

/// The text a `<pre>` shows: `<br>`s are its line breaks (the editor writes
/// them; TipTap writes literal newlines), its other tags (`<code>`, a
/// highlighter's `<span>`s) are dropped, and its entities decoded, since a
/// fenced code block is literal and nothing downstream decodes inside one.
/// Without the decoding `&lt;` would gain an `&amp;` on every save.
String _preText(String inner) {
  var text = inner
      .replaceAll('\r\n', '\n')
      // An HTML parser drops one *literal* newline straight after `<pre>`
      // (and so after its `<code>`). Only that one: a `<br>` there is a blank
      // first line the user typed (Enter at the start of a code block), and
      // stripping after the conversion below lost it on every open.
      .replaceFirstMapped(
        RegExp(r'^(<code\b[^>]*>)?\n', caseSensitive: false),
        (match) => match.group(1) ?? '',
      )
      .replaceAll(RegExp(r'<br\s*/?>|</br\s*>', caseSensitive: false), '\n')
      // Pasted code can wrap each line in a block; the line ends with it.
      .replaceAll(RegExp(r'</(?:p|div|li)\s*>', caseSensitive: false), '\n')
      .replaceAll(_kTagInPre, '');
  text = decodeHtmlEntities(text);
  // A trailing break is padding: the editor's code block never ends in one.
  return text.replaceAll(RegExp(r'\n+$'), '');
}

/// Any tag inside a `<pre>`, valueless attributes included (`<span nowrap>`).
///
/// [kHtmlTagPattern] is strict so that prose is never eaten, but a `<pre>`'s
/// inner HTML has its brackets as entities, so a `<` before a letter there is
/// a tag to a browser too; with the strict pattern `<span nowrap>` was kept
/// as code text. An attribute can't hold a bare `<`, which ends a near miss
/// at the next bracket rather than the end of the input, and the
/// alternatives start with different characters, so nothing backtracks far.
final _kTagInPre = RegExp(
  r'''</?[a-zA-Z][a-zA-Z0-9-]*(?:\s(?:[^<>"']|"[^"]*"|'[^']*')*)?/?>''',
);

/// A `<pre>` holding an image or a link is not left to [_protectCode]: code
/// keeps only text, and the picture or the address would be gone without the
/// field ever being shown as source. The tag loop folds it as it always did.
final _kPreKeepsMarkup = RegExp(r'<(?:img|a)\b', caseSensitive: false);

/// The code a placeholder tag from [_protectCode] stands for, or null when
/// [tag] is not one of them.
String? _codeAt(String tag, List<String> code) {
  final match = _kCodeSlot.firstMatch(tag);
  if (match == null) return null;
  final index = int.parse(match.group(1)!);
  return index < code.length ? code[index] : null;
}

/// [body] as a fenced code block, with a fence longer than any run of
/// backticks inside it so the code can't close it early.
String _fenced(String body) {
  var longest = 0;
  for (final run in RegExp('`+').allMatches(body)) {
    if (run.group(0)!.length > longest) longest = run.group(0)!.length;
  }
  final fence = '`' * (longest >= 3 ? longest + 1 : 3);
  return '$fence\n$body\n$fence';
}

/// Code written into a list item's text instead of a fence: the brackets and
/// ampersands are entities again, so the deserializer shows them as text
/// rather than reading them as HTML.
String _escapeCodeText(String code) => code
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;');

/// A style mark that may sit inside inline `<code>`: the old writer opened
/// `<code>` outside the marks, so 5.1.44 stored bold code as
/// `<code><strong>…</strong></code>`, and other editors can write it too.
const _kMarkInCode =
    '</?(?:strong|b|em|i|u|s|strike|del|span)\\b$kHtmlAttrs\\s*/?>';

/// Inline `<code>` on one line, holding text and style marks. The two
/// alternatives start with different characters, so a near miss is one pass,
/// not a backtracking blow-up.
final _kInlineCodePattern = RegExp(
  '<code\\b$kHtmlAttrs\\s*>((?:[^<\\n]|$_kMarkInCode)*)</code\\s*>',
  caseSensitive: false,
);

final _kMarkInCodePattern = RegExp(_kMarkInCode, caseSensitive: false);

/// What [_protectInlineCode] leaves in a code span's place: two private-use
/// characters the input does not hold, around the span's index. No rule of
/// the fold reads them as markup and, being text, they keep the whitespace
/// around them.
class _InlineCodeSlots {
  _InlineCodeSlots(this.open, this.close)
    : pattern = RegExp('$open(\\d+)$close');

  final String open;
  final String close;
  final RegExp pattern;
  final code = <String>[];

  String add(String text) {
    code.add(text);
    return '$open${code.length - 1}$close';
  }
}

/// Slots made of two private-use characters [input] does not contain, or
/// null in the absurd case that it holds every one of them. A fixed pair
/// switched the protection off for a note that happened to hold it, and each
/// save then added an `&amp;`.
_InlineCodeSlots? _inlineCodeSlotsFor(String input) {
  final used = {
    for (final rune in input.runes)
      if (rune >= 0xE000 && rune <= 0xF8FF) rune,
  };
  final free = <int>[];
  for (var rune = 0xE000; rune <= 0xF8FF && free.length < 2; rune++) {
    if (!used.contains(rune)) free.add(rune);
  }
  if (free.length < 2) return null;
  return _InlineCodeSlots(
    String.fromCharCode(free[0]),
    String.fromCharCode(free[1]),
  );
}

/// Takes inline code holding an entity or a style mark out of [input] into
/// [slots], decoded, until the fold has run ([markdownFromLegacyHtml] puts
/// each back as a code span).
///
/// A code span is literal to markdown, so nothing downstream decodes inside
/// one: left to the inline-fence rule, `<code>&lt;b&gt;</code>` opened as the
/// four characters `&lt;`, and the writer stored them as `&amp;lt;`, one more
/// `&amp;` on every save. Decoded in place, its `<b>` would be read as a tag
/// by the rules below, hence the slot. A mark inside the code stays a tag
/// *between* slots (`<code>a<strong>b</strong></code>` folds to
/// `` `a`**`b`** ``): inside the span its `**` would be the code's text.
/// Code with neither keeps the inline-fence rule.
///
/// Backticks already in the input are left to the rules as they were: in
/// HTML they are text, and pairing them up would take the prose between two
/// spans (`` `x` and <strong>bold</strong> and `y` ``) for code.
String _protectInlineCode(String input, _InlineCodeSlots slots) =>
    input.replaceAllMapped(
      _kInlineCodePattern,
      (match) => _slotHtmlCode(match, slots),
    );

/// One HTML `<code>` matched by [_kInlineCodePattern], as slots with its marks
/// between them, or as it was when it holds neither an entity nor a mark.
String _slotHtmlCode(Match match, _InlineCodeSlots slots) {
  final inner = match.group(1)!;
  if (!inner.contains('&') && !inner.contains('<')) return match.group(0)!;
  final words = decodeHtmlEntities(inner.replaceAll(_kMarkInCodePattern, ''));
  if (words.trim().isEmpty) return match.group(0)!;
  final out = StringBuffer();
  var cursor = 0;
  void writeText(String raw) {
    if (raw.isEmpty) return;
    // Spaces alone between two marks stay plain text: a code span of only
    // spaces does not come back as written.
    final decoded = decodeHtmlEntities(raw);
    out.write(decoded.trim().isEmpty ? raw : slots.add(decoded));
  }

  for (final mark in _kMarkInCodePattern.allMatches(inner)) {
    writeText(inner.substring(cursor, mark.start));
    out.write(mark.group(0));
    cursor = mark.end;
  }
  writeText(inner.substring(cursor));
  return out.toString();
}

/// [text] as a markdown code span: fenced by a backtick run longer than any
/// inside it, and padded with a space where CommonMark strips one (a leading
/// or trailing backtick, or a space at both ends).
String _codeSpan(String text) {
  var longest = 0;
  for (final run in RegExp('`+').allMatches(text)) {
    if (run.group(0)!.length > longest) longest = run.group(0)!.length;
  }
  final fence = '`' * (longest + 1);
  final pad =
      text.startsWith('`') ||
      text.endsWith('`') ||
      (text.startsWith(' ') && text.endsWith(' '));
  return pad ? '$fence $text $fence' : '$fence$text$fence';
}
