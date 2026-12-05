import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/ui/core/widgets/reorder_edge_auto_scroll.dart';

/// Dragging an item to the top or bottom of the visible area scrolls the
/// screen, for a reorderable list laid out inside an outer scroll view
/// (beta feedback, 2026-12-05; docs/reordering-long-lists.md).
void main() {
  group('edgeAutoScrollDelta', () {
    double delta(double y, {double top = 0, double bottom = 400}) =>
        edgeAutoScrollDelta(
          pointerY: y,
          viewportTop: top,
          viewportBottom: bottom,
          edge: 64,
          maxSpeed: 1000,
          seconds: 0.1,
        );

    test('still in the middle, down near the bottom, up near the top', () {
      expect(delta(200), 0);
      expect(delta(370), greaterThan(0));
      expect(delta(30), lessThan(0));
    });

    test('faster deeper into the zone, full speed at and past the edge', () {
      expect(delta(390), greaterThan(delta(350)));
      expect(delta(400), closeTo(100, 0.001));
      expect(delta(500), closeTo(100, 0.001));
      expect(delta(-50), closeTo(-100, 0.001));
    });

    test('a short area keeps a still middle', () {
      // A quarter of 100 is 25, under the 64 asked for.
      expect(delta(50, bottom: 100), 0);
      expect(delta(80, bottom: 100), greaterThan(0));
    });

    test('nothing for an empty area or no time', () {
      expect(delta(10, bottom: 0), 0);
      expect(
        edgeAutoScrollDelta(
          pointerY: 399,
          viewportTop: 0,
          viewportBottom: 400,
          edge: 64,
          maxSpeed: 1000,
          seconds: 0,
        ),
        0,
      );
    });
  });

  testWidgets('dragging an item to the bottom scrolls the form around the '
      'list, and dropping stops it', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final items = List.generate(40, (i) => 'Item $i');
    int? droppedAt;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 400,
            child: SingleChildScrollView(
              controller: controller,
              child: Column(
                children: [
                  const SizedBox(height: 50, child: Text('Header')),
                  ReorderEdgeAutoScroll(
                    builder: (_, scroll) => ReorderableListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      buildDefaultDragHandles: false,
                      itemCount: items.length,
                      onReorderStart: scroll.start,
                      onReorderEnd: scroll.end,
                      onReorderItem: (from, to) => droppedAt = to,
                      itemBuilder: (context, i) => SizedBox(
                        key: ValueKey(items[i]),
                        height: 48,
                        child: ReorderableDragStartListener(
                          index: i,
                          child: Text(items[i]),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    expect(controller.offset, 0);
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Item 0')),
    );
    await tester.pump();
    // Down to the bottom edge of the 400 px area.
    final bottom = tester.getBottomLeft(find.byType(SingleChildScrollView));
    await gesture.moveTo(Offset(20, bottom.dy - 5));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final scrolled = controller.offset;
    expect(scrolled, greaterThan(100));

    await gesture.up();
    await tester.pumpAndSettle();
    // The drop slot followed the rows that scrolled under the still pointer,
    // not the slot the pointer reached before the scroll.
    expect(droppedAt, greaterThan(9));
    final dropped = controller.offset;
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(controller.offset, dropped, reason: 'no scrolling after the drop');
  });

  testWidgets('an ordinary drag in the list scrolls nothing on its own', (
    tester,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 400,
            child: SingleChildScrollView(
              controller: controller,
              physics: const NeverScrollableScrollPhysics(),
              child: ReorderEdgeAutoScroll(
                builder: (_, scroll) => Column(
                  children: [
                    for (var i = 0; i < 20; i++)
                      SizedBox(height: 48, child: Text('Row $i')),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Row 1')),
    );
    await gesture.moveTo(const Offset(20, 398));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(controller.offset, 0);
    await gesture.up();
  });
}
