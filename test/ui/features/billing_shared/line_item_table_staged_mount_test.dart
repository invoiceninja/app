// A long document's line-item table draws its rows in stages
// (docs/line-item-table-staged-mount.md): the first screenful and the trailing
// blank row on the first frame, placeholders of the rows' own height for the
// rest, which become rows a few a frame — or all at once the moment anything
// could reach one.
//
// What is pinned: the first frame builds the window's worth of rows (a
// screenful and a margin, more in a taller window); settling builds every
// row; a placeholder is a faint bar in each cell, kept out of the semantics
// tree; the placeholders hold the rows' height, so nothing under the table
// moves as they arrive; a Tab from the last row drawn reaches the next,
// whether it is pressed after focus arrived or in the same frame; typing while
// rows are still arriving keeps the field and its input connection; a drag
// started while rows are placeholders reorders; opening find draws them all;
// and a flush with placeholders on screen changes no line.

import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/ui/features/billing_shared/line_item_editor/line_item_column_config.dart';
import 'package:admin/ui/features/billing_shared/line_item_editor/line_item_table_desktop.dart';
import 'package:admin/ui/features/billing_shared/line_item_find.dart';

import '../shell/_shell_test_helpers.dart';

const _count = 50;

/// The test window's height, unless a test says otherwise.
const _height = 1000.0;

/// The staging a window [height] tall gets.
final _staging = debugLineItemStaging(_height);

LineItem _line(int i) => emptyLineItem().copyWith(
  productKey: 'P$i',
  // Every fifth line's description breaks once, so the placeholders' height
  // is checked against rows of more than one line too.
  notes: i % 5 == 0 ? 'Line $i\nsecond line' : 'Line $i',
  cost: Decimal.fromInt(10 + i),
  quantity: Decimal.one,
);

class _Host extends StatefulWidget {
  const _Host({
    super.key,
    required this.initial,
    required this.onChanged,
    required this.controller,
  });

  final List<LineItem> initial;
  final ValueChanged<List<LineItem>> onChanged;
  final LineItemTableDesktopController controller;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  late List<LineItem> items = widget.initial;

  void update(List<LineItem> next) => setState(() => items = next);

  @override
  Widget build(BuildContext context) => LineItemTableDesktop(
    companyId: 'co1',
    items: items,
    controller: widget.controller,
    onChanged: (next) {
      widget.onChanged(next);
      setState(() => items = next);
    },
    newItemFactory: emptyLineItem,
    config: const LineItemColumnConfig(),
  );
}

/// The text field showing [text].
Finder _field(String text) => find.byWidgetPredicate(
  (w) => w is TextField && w.controller?.text == text,
  skipOffstage: false,
);

FocusNode _focusOf(WidgetTester tester, String text) =>
    tester.widget<TextField>(_field(text)).focusNode!;

void main() {
  // The rows' keys. Two alike put one line's row in the other's place; as
  // `UniqueKey().toString()`, twenty bits of a hash, a 50-line invoice met a
  // pair about once in 850 opens.
  test('no two rows share an id', () {
    final ids = [for (var i = 0; i < 20000; i++) debugNewLineItemRowId()];
    expect(ids.toSet().length, ids.length);
  });

  final host = GlobalKey<_HostState>();
  final below = GlobalKey();
  late List<List<LineItem>> emitted;
  late ShellFixture fixture;
  late LineItemTableDesktopController controller;

  /// Mounts the table on [_count] lines and pumps its first frame only.
  Future<void> mountFirstFrame(
    WidgetTester tester, {
    LineItemFindController? findController,
    bool empty = false,
    double height = _height,
  }) async {
    emitted = [];
    controller = LineItemTableDesktopController();
    tester.view.physicalSize = Size(1600, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    fixture = await buildFixture(
      companies: [const FakeCompany(id: 'co1', name: 'Co')],
    );
    addTearDown(fixture.dispose);
    Widget table = _Host(
      key: host,
      initial: empty ? const [] : [for (var i = 0; i < _count; i++) _line(i)],
      onChanged: emitted.add,
      controller: controller,
    );
    if (findController != null) {
      table = LineItemFindScope(controller: findController, child: table);
    }
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        SingleChildScrollView(
          child: Column(
            children: [
              table,
              // What sits under the table on the editor: the totals.
              SizedBox(key: below, height: 40),
            ],
          ),
        ),
      ),
    );
  }

  /// Every frame until the staged mount is done, and nothing else.
  Future<void> pumpStages(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump();
    }
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  }

  int builtRows() => [
    for (var i = 0; i < _count; i++)
      if (_field('P$i').evaluate().isNotEmpty) i,
  ].length;

  /// The placeholder rows, in the table's order.
  final placeholders = find.byWidgetPredicate(
    (w) => w.runtimeType.toString() == '_DeferredRow',
  );

  testWidgets(
    'the first frame draws a screenful, and settling draws the rest',
    (tester) async {
      final staging = _staging;
      expect(_count, greaterThan(staging.stageFrom));
      final before = debugLineItemRowBuilds;
      await mountFirstFrame(tester);

      expect(
        debugLineItemRowBuilds - before,
        staging.firstRows + 1,
        reason: 'the first screenful and the trailing blank row',
      );
      expect(builtRows(), staging.firstRows);
      expect(_field('P${staging.firstRows - 1}'), findsOneWidget);
      expect(_field('P${staging.firstRows}'), findsNothing);

      // One step a frame.
      await tester.pump();
      expect(builtRows(), staging.firstRows + staging.rowsPerFrame);

      await tester.pumpAndSettle();
      expect(builtRows(), _count);
      expect(tester.takeException(), isNull);
      await unmount(tester);
    },
  );

  testWidgets('the first frame draws the window\'s worth of rows', (
    tester,
  ) async {
    for (final height in [700.0, 1600.0]) {
      final staging = debugLineItemStaging(height);
      await mountFirstFrame(tester, height: height);
      expect(builtRows(), staging.firstRows, reason: 'a window $height tall');
      // The table starts at the window's top here, the most rows it can show:
      // the rows drawn still reach past the window's bottom.
      expect(
        tester.getBottomRight(_field('P${staging.firstRows - 1}')).dy,
        greaterThan(height),
        reason: 'a window $height tall is filled on the first frame',
      );
      await unmount(tester);
    }
    expect(
      debugLineItemStaging(1600).firstRows,
      greaterThan(debugLineItemStaging(700).firstRows),
    );
    // A short window still gets a useful batch, and a very tall one does not
    // undo what staging saves.
    expect(debugLineItemStaging(100).firstRows, 10);
    expect(debugLineItemStaging(10000).firstRows, 40);
  });

  testWidgets('a placeholder is a faint bar in each cell, and is not read', (
    tester,
  ) async {
    await mountFirstFrame(tester);
    expect(placeholders, findsWidgets);
    final columns = const LineItemColumnConfig().desktopColumns.length;
    Finder barsOf(Finder row) =>
        find.descendant(of: row, matching: find.byType(FractionallySizedBox));
    // The first placeholder is a one-line row; every fifth line's description
    // breaks once, and its placeholder draws a bar per line.
    final first = _staging.firstRows;
    expect(first % 5, isNot(0));
    expect(barsOf(placeholders.first), findsNWidgets(columns));
    final twoLines = placeholders.at(5 - first % 5);
    expect(barsOf(twoLines), findsNWidgets(columns + 1));

    // Painted with the list skeleton's fill, and nothing moves.
    final surfaceAlt = tester.element(placeholders.first).inTheme.surfaceAlt;
    final fills = tester
        .widgetList<Container>(
          find.descendant(
            of: barsOf(placeholders.first),
            matching: find.byType(Container),
          ),
        )
        .map((c) => (c.decoration! as BoxDecoration).color)
        .toSet();
    expect(fills, {surfaceAlt});
    expect(
      find.descendant(
        of: placeholders.first,
        matching: find.byWidgetPredicate(
          (w) => w is ImplicitlyAnimatedWidget || w is AnimatedWidget,
        ),
      ),
      findsNothing,
    );
    // Out of the semantics tree: it is gone a few frames after it is drawn.
    expect(
      find.descendant(
        of: placeholders.first,
        matching: find.byType(ExcludeSemantics),
      ),
      findsOneWidget,
    );
    await unmount(tester);
  });

  testWidgets('a placeholder holds its row\'s height: nothing below moves', (
    tester,
  ) async {
    // The company row first, which can change every row's columns — and so
    // their height — whenever it lands; then the draft, the way an editor's
    // record lands on its table.
    await mountFirstFrame(tester, empty: true);
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    host.currentState!.update([for (var i = 0; i < _count; i++) _line(i)]);
    await tester.pump();
    expect(builtRows(), _staging.firstRows);
    // Where the totals sit, frame by frame, until every row is drawn and its
    // cells have filled in. The first frame's placeholders are the row's floor
    // plus a text line per break; from the second on they are measured from
    // the rows drawn by then.
    double totalsAt() => tester.getTopLeft(find.byKey(below)).dy;
    final ys = [totalsAt()];
    for (var i = 0; i < 12; i++) {
      await tester.pump();
      ys.add(totalsAt());
    }
    expect(builtRows(), _count);
    final settled = ys.last;
    final arriving = ys.sublist(2, 8);
    expect(
      arriving.every((y) => (y - settled).abs() < 1),
      isTrue,
      reason:
          'the totals under the table, frame by frame: $ys — they moved while '
          'the rows arrived',
    );
    await unmount(tester);
  });

  testWidgets('a Tab from the last row drawn reaches the next row', (
    tester,
  ) async {
    final last = _staging.firstRows - 1;
    await mountFirstFrame(tester);
    // A click into the last drawn row: the placeholders become rows. It is
    // below the window — the first frame draws a margin past it — and a
    // scroll draws nothing.
    await tester.ensureVisible(_field('P$last'));
    await tester.pump();
    expect(builtRows(), lessThan(_count));
    await tester.tap(_field('P$last'));
    await tester.pump();
    expect(builtRows(), _count);

    final next = _focusOf(tester, 'P${last + 1}');
    for (var i = 0; i < 12 && !next.hasFocus; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(next.hasFocus, isTrue, reason: 'Tab walked into row ${last + 1}');
    await unmount(tester);
  });

  testWidgets(
    'a Tab pressed before the placeholders are drawn waits for them',
    (tester) async {
      final last = _staging.firstRows - 1;
      await mountFirstFrame(tester);
      // Focus given with no frame in between: the Tab lands while the rows
      // below are still placeholders.
      _focusOf(tester, 'Line $last').requestFocus();
      await Future<void>.microtask(() {});
      expect(builtRows(), lessThan(_count));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(builtRows(), _count);
      expect(
        _focusOf(tester, '${10 + last}').hasFocus,
        isTrue,
        reason: 'the Tab moved one stop, Description to Unit Cost',
      );
      await unmount(tester);
    },
  );

  testWidgets('typing while rows arrive keeps the field and its connection', (
    tester,
  ) async {
    await mountFirstFrame(tester);
    await tester.enterText(_field('Line 2'), 'Line 2, revised');
    final state = tester.state<EditableTextState>(
      find.descendant(
        of: _field('Line 2, revised'),
        matching: find.byType(EditableText),
      ),
    );
    await pumpStages(tester);
    expect(builtRows(), _count);
    expect(
      tester.state<EditableTextState>(
        find.descendant(
          of: _field('Line 2, revised'),
          matching: find.byType(EditableText),
        ),
      ),
      same(state),
      reason: 'the focused field was never remounted',
    );
    expect(state.widget.focusNode.hasFocus, isTrue);
    // The next keystroke reaches the field: its input connection is live.
    tester.testTextInput.enterText('Line 2, revised again');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(emitted.last[2].notes, 'Line 2, revised again');
    expect(emitted.last, hasLength(_count));
    await unmount(tester);
  });

  testWidgets('a drag started while rows are placeholders reorders', (
    tester,
  ) async {
    await mountFirstFrame(tester);
    final handle = find.byIcon(Icons.drag_indicator).first;
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await tester.pump();
    expect(builtRows(), _count, reason: 'the press drew every row first');
    for (var i = 0; i < 6; i++) {
      await gesture.moveBy(const Offset(0, 30));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(emitted, isNotEmpty);
    expect(emitted.last.first.productKey, isNot('P0'));
    expect(emitted.last, hasLength(_count));
    expect(emitted.last.map((l) => l.productKey).toSet(), {
      for (var i = 0; i < _count; i++) 'P$i',
    });
    await unmount(tester);
  });

  testWidgets('a click on a row not drawn yet lands in the cell under it', (
    tester,
  ) async {
    await mountFirstFrame(tester);
    // The first frame draws past the window's bottom, so the window grows
    // until the first placeholders are on screen.
    tester.view.physicalSize = const Size(1600, 2400);
    await tester.pump(); // one step: the placeholders are measured rows now
    expect(placeholders, findsWidgets);
    final first = _staging.firstRows + _staging.rowsPerFrame;
    expect(tester.getTopLeft(placeholders.first).dy, lessThan(2400));
    // The Description column, on the first row still a placeholder.
    final at = Offset(
      tester.getCenter(_field('Line 1')).dx,
      tester.getCenter(placeholders.first).dy,
    );
    await tester.tapAt(at);
    await tester.pump();
    expect(builtRows(), _count);
    expect(
      _focusOf(tester, _line(first).notes).hasFocus,
      isTrue,
      reason: 'the press focused the description it landed on',
    );
    await unmount(tester);
  });

  testWidgets('opening find draws every row', (tester) async {
    final findController = LineItemFindController(oneHitPerLine: true);
    addTearDown(findController.dispose);
    await mountFirstFrame(tester, findController: findController);
    expect(builtRows(), _staging.firstRows);
    findController.open();
    await tester.pump();
    expect(builtRows(), _count);
    await unmount(tester);
  });

  testWidgets('a flush with placeholders on screen changes no line', (
    tester,
  ) async {
    await mountFirstFrame(tester);
    expect(builtRows(), lessThan(_count));
    controller.flushPending();
    expect(emitted, isEmpty, reason: 'every line is as it was handed in');

    // An edit the host makes to a line still drawn as a placeholder shows
    // when the row arrives.
    final items = [...host.currentState!.items];
    items[40] = items[40].copyWith(notes: 'Changed while waiting');
    host.currentState!.update(items);
    await pumpStages(tester);
    expect(_field('Changed while waiting'), findsOneWidget);
    await unmount(tester);
  });
}
