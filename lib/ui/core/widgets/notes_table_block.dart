import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart'
    show HtmlWidget;
// ignore: depend_on_referenced_packages
import 'package:html/dom.dart' as dom;
import 'package:material_ui/material_ui.dart';
import 'package:super_editor/super_editor.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/html_inline_svg.dart';
import 'package:admin/utils/html_table.dart';
import 'package:admin/utils/notes_html.dart';

/// Draws each [HtmlTableNode] in a notes document: the stored table, on paper.
///
/// **On white in either theme**, as the source Preview is and as the PDF and
/// the e-mail print it. A stored table carries its own colours (a cell
/// background, a text colour picked in the web app) and those are chosen for
/// paper; on a dark surface they can be unreadable.
///
/// **Drawn from the stored string by `HtmlWidget`**, which lays out
/// `colspan` / `rowspan`, borders, `text-align` and block content in cells. It
/// does not read a `<colgroup>`, and gives a header cell no fill; both are
/// supplied here ([_cellStyles]), from the same rules the web app's editor
/// draws a table with (`TipTapEditor.tsx`: a 1 px grid and a filled header,
/// none of it for `role="presentation"`).
///
/// **Pointers pass through to the editor.** The block is selected whole, like
/// an image; a tap on it is the field's to handle, and a link inside a table
/// does not open from the editor.
class HtmlTableComponentBuilder implements ComponentBuilder {
  const HtmlTableComponentBuilder();

  @override
  SingleColumnLayoutComponentViewModel? createViewModel(
    Document document,
    DocumentNode node,
  ) {
    if (node is! HtmlTableNode) return null;
    return HtmlTableViewModel(
      nodeId: node.id,
      createdAt: node.metadata[NodeMetadata.createdAt] as DateTime?,
      html: node.html,
      contentKey: node.contentKey,
      caretColor: const Color(0x00000000),
    );
  }

  @override
  Widget? createComponent(
    SingleColumnDocumentComponentContext componentContext,
    SingleColumnLayoutComponentViewModel componentViewModel,
  ) {
    if (componentViewModel is! HtmlTableViewModel) return null;
    return HtmlTableComponent(
      componentKey: componentContext.componentKey,
      html: componentViewModel.html,
      selection:
          componentViewModel.selection?.nodeSelection
              as UpstreamDownstreamNodeSelection?,
      selectionColor: componentViewModel.selectionColor,
      opacity: componentViewModel.opacity,
    );
  }
}

/// The view model for one [HtmlTableNode]. Compared by
/// [HtmlTableNode.contentKey], not by the string: the layout compares view
/// models on every keystroke, and a table can carry an embedded image hundreds
/// of kilobytes long.
class HtmlTableViewModel extends SingleColumnLayoutComponentViewModel
    with SelectionAwareViewModelMixin {
  HtmlTableViewModel({
    required super.nodeId,
    super.createdAt,
    super.maxWidth,
    super.padding = EdgeInsets.zero,
    super.opacity = 1.0,
    required this.html,
    required this.contentKey,
    DocumentNodeSelection? selection,
    Color selectionColor = const Color(0x00000000),
    this.caret,
    required this.caretColor,
  }) {
    super.selection = selection;
    super.selectionColor = selectionColor;
  }

  final String html;
  final String contentKey;
  UpstreamDownstreamNodePosition? caret;
  Color caretColor;

  @override
  HtmlTableViewModel copy() => HtmlTableViewModel(
    nodeId: nodeId,
    createdAt: createdAt,
    maxWidth: maxWidth,
    padding: padding,
    opacity: opacity,
    html: html,
    contentKey: contentKey,
    selection: selection,
    selectionColor: selectionColor,
    caret: caret,
    caretColor: caretColor,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      super == other &&
          other is HtmlTableViewModel &&
          nodeId == other.nodeId &&
          createdAt == other.createdAt &&
          contentKey == other.contentKey &&
          selection == other.selection &&
          selectionColor == other.selectionColor &&
          caret == other.caret &&
          caretColor == other.caretColor;

  @override
  int get hashCode => Object.hash(
    super.hashCode,
    nodeId,
    createdAt,
    contentKey,
    selection,
    selectionColor,
    caret,
    caretColor,
  );
}

/// One table in the document, selected whole.
class HtmlTableComponent extends StatelessWidget {
  const HtmlTableComponent({
    super.key,
    required this.componentKey,
    required this.html,
    this.selection,
    required this.selectionColor,
    this.opacity = 1.0,
  });

  final GlobalKey componentKey;
  final String html;
  final UpstreamDownstreamNodeSelection? selection;
  final Color selectionColor;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    // Selected whole (the first Backspace after a table does this, as in the
    // web app) or with the caret beside it: an accent ring, since a selection
    // tint over white paper, and a caret at its edge, are both close to
    // invisible, and the second Backspace removes what is selected.
    final sel = selection;
    final ring = sel == null
        ? null
        : sel.isCollapsed
        ? Border.all(color: t.accent)
        : Border.all(color: t.accent, width: 2);
    final words = plainTextFromHtml(html, singleLine: true);
    return IgnorePointer(
      child: BoxComponent(
        key: componentKey,
        opacity: opacity,
        child: Semantics(
          // What a screen reader can do with a table it can't enter: say what
          // it is and read its words, in order. A fresh table has none.
          label: words.isEmpty
              ? context.tr('notes_table')
              : '${context.tr('notes_table')}: $words',
          selected: sel != null && !sel.isCollapsed,
          child: ExcludeSemantics(
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                border: ring,
                borderRadius: BorderRadius.circular(InRadii.r1),
              ),
              child: NotesTablePaper(html: html),
            ),
          ),
        ),
      ),
    );
  }
}

/// A stored table drawn on paper, at most as wide as the field: a block in a
/// document cannot scroll sideways. A table sized wider than that (in px)
/// is laid out to the field's width, its text wrapping, which on a phone
/// reads better than the table scaled down; only one whose content cannot
/// wrap that far is scaled down to fit.
///
/// The table keeps the direction it was written in (`dir` aside, the web
/// app's left-to-right), as the PDF prints it.
// rtl: physical a stored table is laid out as the PDF prints it.
class NotesTablePaper extends StatelessWidget {
  const NotesTablePaper({super.key, required this.html});

  final String html;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    return DecoratedBox(
      // Paper, as the source Preview: the colours in stored HTML are chosen
      // for it. Rounded like every surface, with a hairline so the sheet
      // has an edge against a dark field.
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(InRadii.r1),
        border: Border.all(color: t.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: LayoutBuilder(
            builder: (context, constraints) => FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.topStart,
              child: ConstrainedBox(
                // A ceiling, so `%` widths resolve against the field's width;
                // no floor, so a table sized in px (TipTap's resized columns)
                // keeps its size.
                constraints: BoxConstraints(maxWidth: constraints.maxWidth),
                child: HtmlWidget(
                  html,
                  // Synchronously: past 10 000 characters (any embedded
                  // image) it builds in the background and first lays out as
                  // a "Loading" box, which the caret reveal and taps then
                  // measure against.
                  buildAsync: false,
                  textStyle: const TextStyle(color: Colors.black, fontSize: 13),
                  customStylesBuilder: _cellStyles,
                  customWidgetBuilder: htmlInlineSvgBuilder,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What `HtmlWidget` leaves out of a stored table: the web app editor's
/// `width: 100%` for a table that sets no width of its own, its grid and
/// header fill, and the widths a `<colgroup>` gives its columns. A cell's
/// own `style` still wins where it sets the same property, since these are
/// only what the stored HTML did not say.
Map<String, String>? _cellStyles(dom.Element element) {
  final tag = element.localName;
  // TipTap writes `min-width: 75px` (25 px a column) on every table nobody
  // resized, and `HtmlWidget` lays that out as the width: one letter a line.
  // The web app's editor draws such a table at `width: 100%`.
  if (tag == 'table') {
    final own = element.attributes['style'] ?? '';
    final sized =
        element.attributes.containsKey('width') ||
        RegExp(r'(^|;)\s*width\s*:', caseSensitive: false).hasMatch(own);
    return sized ? null : const {'width': '100%'};
  }
  // TipTap wraps every cell's text in a `<p>`; with a paragraph's default
  // margin each row is three lines tall.
  if (tag == 'p' && _inCell(element)) {
    final own = (element.attributes['style'] ?? '').toLowerCase();
    return own.contains('margin') ? null : const {'margin': '0'};
  }
  if (tag != 'td' && tag != 'th') return null;
  final table = _tableOf(element);
  if (table == null) return null;
  final own = (element.attributes['style'] ?? '').toLowerCase();
  final presentation = table.attributes['role'] == 'presentation';
  final hasBorderAttribute = (table.attributes['border'] ?? '0') != '0';
  final styles = <String, String>{};
  if (!presentation && !hasBorderAttribute && !own.contains('border')) {
    styles['border'] = '1px solid #d6cfbf';
  }
  if (!presentation && !own.contains('padding')) {
    styles['padding'] = '8px 12px';
  }
  if (tag == 'th' && !own.contains('background')) {
    styles['background-color'] = '#f1eee6';
  }
  final width = _columnWidth(element, table);
  if (width != null && !own.contains('width')) styles['width'] = width;
  return styles;
}

/// Whether [element] sits directly in a table cell.
bool _inCell(dom.Element element) {
  final parent = element.parent?.localName;
  return parent == 'td' || parent == 'th';
}

/// The innermost `<table>` around [cell].
dom.Element? _tableOf(dom.Element cell) {
  var node = cell.parent;
  while (node != null && node.localName != 'table') {
    node = node.parent;
  }
  return node;
}

/// The width a `<colgroup>` gives [cell]'s column, for a cell in the table's
/// first row only (that row sets the columns), or null.
String? _columnWidth(dom.Element cell, dom.Element table) {
  final row = cell.parent;
  if (row == null || row.localName != 'tr') return null;
  final firstRow = table.getElementsByTagName('tr').firstOrNull;
  if (!identical(firstRow, row)) return null;
  final cols = [
    for (final group in table.children.where((c) => c.localName == 'colgroup'))
      ...group.children.where((c) => c.localName == 'col'),
  ];
  if (cols.isEmpty) return null;
  var column = 0;
  for (final sibling in row.children) {
    if (identical(sibling, cell)) break;
    column += int.tryParse(sibling.attributes['colspan'] ?? '') ?? 1;
  }
  if (column >= cols.length) return null;
  final style = cols[column].attributes['style'] ?? '';
  final match = RegExp(
    r'(?:^|;)\s*width\s*:\s*([^;]+)',
    caseSensitive: false,
  ).firstMatch(style);
  return match?.group(1)?.trim() ?? cols[column].attributes['width'];
}
