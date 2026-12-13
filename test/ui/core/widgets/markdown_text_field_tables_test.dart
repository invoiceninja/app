import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:super_editor/super_editor.dart';
import 'package:super_editor/super_editor_test.dart';
// The robots super_editor's own tests drive its keyboard with: on macOS a
// Backspace arrives as a selector, which a plain key event never sends.
// ignore: depend_on_referenced_packages
import 'package:flutter_test_robots/flutter_test_robots.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/ui/core/widgets/markdown_text_field.dart';
import 'package:admin/ui/core/widgets/notes_table_block.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';
import 'package:admin/utils/html_source.dart';
import 'package:admin/utils/html_table.dart';

import '../../../_html_table_fixtures.dart';
import '../../../_localization_helper.dart';

/// A table made elsewhere opens in the notes editor as itself, one block, and
/// no edit anywhere in the field rewrites it (`docs/rich-text-editing.md`).

class _Harness {
  final toasts = ToastController();
  final emitted = <String>[];
  final flush = MarkdownFieldController();
}

Future<_Harness> _pump(
  WidgetTester tester,
  String value, {
  String? defaultValue,
  InTheme theme = InTheme.light,
  Object? externalValueKey,
  _Harness? harness,
}) async {
  final h = harness ?? _Harness();
  if (harness == null) addTearDown(h.toasts.dispose);
  await tester.pumpWidget(
    ChangeNotifierProvider<ToastController>.value(
      value: h.toasts,
      child: MaterialApp(
        theme: buildInTheme(theme),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 480,
              child: MarkdownTextField(
                label: 'Footer',
                initialValue: value,
                defaultValue: defaultValue,
                externalValueKey: externalValueKey,
                height: 120,
                controller: h.flush,
                onChanged: h.emitted.add,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return h;
}

/// Promote the reader with a tap low in the box: the paragraph the editor
/// keeps after a table that ends the document, so the caret lands after it.
Future<void> _startEditing(WidgetTester tester) async {
  final host = tester.getRect(
    find.descendant(
      of: find.byType(MarkdownTextField),
      matching: find.byType(CustomScrollView),
    ),
  );
  await tester.tapAt(host.bottomLeft + const Offset(24, -6));
  await tester.pump();
  await tester.pump();
  await tester.pump();
  expect(find.byType(SuperEditor), findsOneWidget);
}

Editor _editor(WidgetTester tester) =>
    tester.widget<SuperEditor>(find.byType(SuperEditor)).editor;

MutableDocument _document(WidgetTester tester) =>
    _editor(tester).context.find<MutableDocument>(Editor.documentKey);

void _select(WidgetTester tester, DocumentSelection selection) {
  _editor(tester).execute([
    ChangeSelectionRequest(
      selection,
      SelectionChangeType.placeCaret,
      SelectionReason.userInteraction,
    ),
  ]);
}

DocumentPosition _edge(String nodeId, {required bool downstream}) =>
    DocumentPosition(
      nodeId: nodeId,
      nodePosition: downstream
          ? const UpstreamDownstreamNodePosition.downstream()
          : const UpstreamDownstreamNodePosition.upstream(),
    );

void _placeCaret(WidgetTester tester, String nodeId, int offset) {
  _editor(tester).execute([
    ChangeSelectionRequest(
      DocumentSelection.collapsed(
        position: DocumentPosition(
          nodeId: nodeId,
          nodePosition: TextNodePosition(offset: offset),
        ),
      ),
      SelectionChangeType.placeCaret,
      SelectionReason.userInteraction,
    ),
  ]);
}

const _debounce = Duration(milliseconds: 400);

void main() {
  testWidgets('a stored table opens in the document, and opening emits '
      'nothing', (tester) async {
    final h = await _pump(tester, '<p>Thanks</p>$kTipTapTable');
    expect(find.byType(TextField), findsNothing, reason: 'not source');
    expect(find.byType(SuperReader), findsOneWidget);
    expect(find.byType(HtmlTableComponent), findsOneWidget);
    await tester.pump(_debounce);
    expect(h.emitted, isEmpty);
    // Untouched: there is nothing to flush, and the caller keeps the stored
    // value (so "Save as default" can't resolve the table's line breaks).
    expect(h.flush.flush(), isNull);
  });

  testWidgets('the footers that used to come out BLANK are shown, not '
      'emptied', (tester) async {
    // invoiceninja/app#174: a cell tag the fold refuses made the deserializer
    // delete the line, and the box looked empty. The table is cut out before
    // the fold runs now, so it is drawn as itself.
    for (final table in kBlankingTables) {
      final h = await _pump(tester, table);
      expect(find.byType(HtmlTableComponent), findsOneWidget, reason: table);
      expect(find.byType(TextField), findsNothing, reason: table);
      expect(h.emitted, isEmpty, reason: table);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('an edit after the table keeps it exactly as stored', (
    tester,
  ) async {
    final h = await _pump(tester, kTinyMceTable);
    await _startEditing(tester);
    await tester.typeImeText('Kind regards');
    await tester.pump(_debounce);

    expect(h.emitted, isNotEmpty);
    final saved = h.emitted.last;
    expect(saved, '${wireHtmlFromSource(kTinyMceTable)}<p>Kind regards</p>');
    expect(saved, isNot(contains('\n')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tap on the table shows the source, with the way back open', (
    tester,
  ) async {
    final h = await _pump(tester, kTipTapTable);
    await tester.tap(find.byType(HtmlTableComponent));
    await tester.pump();
    await tester.pump();
    expect(find.byType(TextField), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      kTipTapTable,
    );
    // Not forced: the document holds it, so the strip offers rich text.
    expect(find.text('Rich text'), findsOneWidget);
    expect(h.emitted, isEmpty, reason: 'a look changes nothing');
  });

  testWidgets('Backspace after a table moves onto it, a second removes it, '
      'and Undo puts it back', (tester) async {
    final h = await _pump(tester, '$kTipTapTable<p>After</p>');
    await _startEditing(tester);
    final after = _document(
      tester,
    ).firstWhere((n) => n is ParagraphNode && n.text.toPlainText() == 'After');
    _placeCaret(tester, after.id, 0);
    await tester.pump();

    // As in the web app: the first press selects the table, nothing is lost.
    await tester.pressBackspace();
    await tester.pump();
    expect(_document(tester).whereType<HtmlTableNode>(), hasLength(1));
    expect(
      _document(
        tester,
      ).whereType<ParagraphNode>().map((n) => n.text.toPlainText()),
      contains('After'),
    );

    await tester.pressBackspace();
    await tester.pump();
    expect(_document(tester).whereType<HtmlTableNode>(), isEmpty);
    expect(h.toasts.toasts.last.message, 'Table deleted');
    await tester.pump(_debounce);
    expect(h.emitted.last, isNot(contains('<table')));

    h.toasts.toasts.last.action!.onPressed();
    await tester.pump();
    await tester.pump(_debounce);
    expect(_document(tester).whereType<HtmlTableNode>(), hasLength(1));
    // In its place, with no blank line left where it was.
    expect(h.emitted.last, '$kTipTapTable<p>After</p>');
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('one Undo brings back every table a range deletion took, in '
      'order and in place', (tester) async {
    const a = '<table><tr><td>A</td></tr></table>';
    const b = '<table><tr><td>B</td></tr></table>';
    final h = await _pump(tester, '<p>One</p>$a<p>Mid</p>$b<p>End</p>');
    await _startEditing(tester);
    final paragraphs = {
      for (final n in _document(tester).whereType<ParagraphNode>())
        n.text.toPlainText(): n.id,
    };
    _editor(tester).execute([
      ChangeSelectionRequest(
        DocumentSelection(
          base: DocumentPosition(
            nodeId: paragraphs['One']!,
            nodePosition: const TextNodePosition(offset: 1),
          ),
          extent: DocumentPosition(
            nodeId: paragraphs['End']!,
            nodePosition: const TextNodePosition(offset: 0),
          ),
        ),
        SelectionChangeType.placeCaret,
        SelectionReason.userInteraction,
      ),
    ]);
    await tester.pump();
    await tester.pressBackspace();
    await tester.pump();
    expect(_document(tester).whereType<HtmlTableNode>(), isEmpty);
    // One toast for the one change, whose Undo is a real one (not merged).
    expect(h.toasts.toasts, hasLength(1));
    expect(h.toasts.toasts.single.action!.undo, isTrue);

    h.toasts.toasts.single.action!.onPressed();
    await tester.pump();
    await tester.pump(_debounce);
    final saved = h.emitted.last;
    expect(saved.indexOf(a), lessThan(saved.indexOf(b)));
    expect(saved.indexOf('<p>OEnd</p>'), lessThan(saved.indexOf(a)));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('Undo brings a table back after the default has come back', (
    tester,
  ) async {
    final h = await _pump(tester, kTipTapTable, defaultValue: '<p>Default</p>');
    await _startEditing(tester);
    final table = _document(tester).whereType<HtmlTableNode>().single;
    _editor(tester).execute([
      ChangeSelectionRequest(
        DocumentSelection.collapsed(
          position: DocumentPosition(
            nodeId: table.id,
            nodePosition: const UpstreamDownstreamNodePosition.downstream(),
          ),
        ),
        SelectionChangeType.placeCaret,
        SelectionReason.userInteraction,
      ),
    ]);
    await tester.pump();
    await tester.pressBackspace();
    await tester.pump(_debounce);
    expect(h.emitted.last, '');
    // The blur brings the default back.
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.pump();
    expect(find.byType(HtmlTableComponent), findsNothing);

    h.toasts.toasts.last.action!.onPressed();
    await tester.pump();
    await tester.pump();
    expect(h.emitted.last, kTipTapTable);
    expect(find.byType(HtmlTableComponent), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('a soft keyboard\'s delete offers the table back too', (
    tester,
  ) async {
    // super_editor's IME path replaces the block with a paragraph under the
    // table's own id and reports a change, not a removal.
    final h = await _pump(tester, '$kTipTapTable<p>After</p>');
    await _startEditing(tester);
    final after = _document(
      tester,
    ).firstWhere((n) => n is ParagraphNode && n.text.toPlainText() == 'After');
    _placeCaret(tester, after.id, 0);
    await tester.pump();
    await tester.ime.backspace(getter: imeClientGetter);
    await tester.pump();
    await tester.ime.backspace(getter: imeClientGetter);
    await tester.pump(_debounce);
    expect(_document(tester).whereType<HtmlTableNode>(), isEmpty);
    expect(h.emitted.last, isNot(contains('<table')));
    expect(h.toasts.toasts.last.message, 'Table deleted');

    h.toasts.toasts.last.action!.onPressed();
    await tester.pump();
    await tester.pump(_debounce);
    expect(h.emitted.last, '$kTipTapTable<p>After</p>');
  });

  testWidgets('typing over a selected table offers it back', (tester) async {
    final h = await _pump(tester, '<p>One</p>$kTipTapTable<p>Two</p>');
    await _startEditing(tester);
    final table = _document(tester).whereType<HtmlTableNode>().single;
    _select(
      tester,
      DocumentSelection(
        base: _edge(table.id, downstream: false),
        extent: _edge(table.id, downstream: true),
      ),
    );
    await tester.pump();
    await tester.typeImeText('X');
    await tester.pump();
    expect(_document(tester).whereType<HtmlTableNode>(), isEmpty);
    expect(h.toasts.toasts.last.message, 'Table deleted');
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('⌘Z in the editor brings back the table it just lost', (
    tester,
  ) async {
    // super_editor's own undo takes ⌘Z, and its history is off here.
    final h = await _pump(tester, '$kTipTapTable<p>After</p>');
    await _startEditing(tester);
    final table = _document(tester).whereType<HtmlTableNode>().single;
    _select(
      tester,
      DocumentSelection.collapsed(position: _edge(table.id, downstream: true)),
    );
    await tester.pump();
    await tester.pressBackspace();
    await tester.pump(_debounce);
    expect(_document(tester).whereType<HtmlTableNode>(), isEmpty);
    expect(h.emitted.last, isNot(contains('<table')));

    await tester.pressCmdZ(tester);
    await tester.pump();
    await tester.pump(_debounce);
    expect(_document(tester).whereType<HtmlTableNode>(), hasLength(1));
    expect(h.emitted.last, '$kTipTapTable<p>After</p>');
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('the toast and its ⌘Z go when the field does', (tester) async {
    final h = await _pump(tester, '$kTipTapTable<p>After</p>');
    await _startEditing(tester);
    final table = _document(tester).whereType<HtmlTableNode>().single;
    _select(
      tester,
      DocumentSelection.collapsed(position: _edge(table.id, downstream: true)),
    );
    await tester.pump();
    await tester.pressBackspace();
    await tester.pump();
    expect(h.toasts.toasts, isNotEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    expect(h.toasts.toasts, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('a tap on a table selects its markup in the source', (
    tester,
  ) async {
    await _pump(tester, '<p>Intro</p>$kTipTapTable<p>Outro</p>');
    await tester.tap(find.byType(HtmlTableComponent));
    await tester.pump();
    await tester.pump();
    final box = tester.widget<TextField>(find.byType(TextField)).controller!;
    expect(box.selection.textInside(box.text), kTipTapTable);
  });

  testWidgets('a table the web app never resized is as wide as the field', (
    tester,
  ) async {
    // TipTap writes `min-width: 75px` on it, which `HtmlWidget` laid out as
    // the width: one letter a line.
    await _pump(tester, kTipTapTable);
    final paper = tester.getSize(find.byType(NotesTablePaper));
    expect(paper.width, greaterThan(400));
    expect(paper.height, lessThan(120));
  });

  testWidgets('a key bump carrying the stored value keeps what is typed', (
    tester,
  ) async {
    // A TinyMCE table's canonical form drops its line breaks, so the stored
    // string is not what the field last emitted; it is still not new.
    final h = await _pump(tester, kTinyMceTable, externalValueKey: 1);
    await _startEditing(tester);
    await tester.typeImeText('Hello');
    await _pump(tester, kTinyMceTable, externalValueKey: 2, harness: h);
    await tester.pump(_debounce);
    expect(h.emitted.last, contains('Hello'));
  });

  testWidgets('a default holding a table is shown as a table too', (
    tester,
  ) async {
    final h = await _pump(tester, '', defaultValue: kTipTapTable);
    expect(find.byType(HtmlTableComponent), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await tester.pump(_debounce);
    expect(h.emitted, isEmpty);
  });

  testWidgets('a table in a list item still opens as source', (tester) async {
    await _pump(tester, kTableInAList);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.byType(HtmlTableComponent), findsNothing);
  });

  testWidgets('a table draws on paper in dark mode, without an error', (
    tester,
  ) async {
    await _pump(tester, kStoredTableCorpus['merged']!, theme: InTheme.dark);
    expect(find.byType(HtmlTableComponent), findsOneWidget);
    expect(tester.takeException(), isNull);
    final paper = tester.widget<DecoratedBox>(
      find
          .descendant(
            of: find.byType(NotesTablePaper),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );
    expect((paper.decoration as BoxDecoration).color, Colors.white);
  });

  testWidgets('every stored shape draws without an error', (tester) async {
    for (final MapEntry(key: name, value: stored)
        in kStoredTableCorpus.entries) {
      await _pump(tester, stored);
      expect(tester.takeException(), isNull, reason: name);
      expect(find.byType(HtmlTableComponent), findsWidgets, reason: name);
      await tester.pumpWidget(const SizedBox());
    }
  });

  test('the table node is compared by its content key', () {
    final a = HtmlTableNode(id: 't', html: kTipTapTable);
    expect(a.contentKey, HtmlTableNode(id: 'u', html: kTipTapTable).contentKey);
    expect(
      a.hasEquivalentContent(HtmlTableNode(id: 'u', html: kTipTapTable)),
      isTrue,
    );
    expect(
      a.hasEquivalentContent(HtmlTableNode(id: 'u', html: kTinyMceTable)),
      isFalse,
    );
  });
}
