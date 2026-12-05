# Reordering a long list

Companion to CLAUDE.md § Design system (v2). Why dragging a line item past the bottom of an editor used to go nowhere, and how `ReorderEdgeAutoScroll` scrolls the screen under a drag.

## A reorderable list inside an outer scroll view goes in `ReorderEdgeAutoScroll`

**Every `ReorderableListView` laid out inside an outer scroll view (`shrinkWrap: true`, `NeverScrollableScrollPhysics`) is wrapped in `ReorderEdgeAutoScroll` (`lib/ui/core/widgets/reorder_edge_auto_scroll.dart`), with its `onReorderStart` / `onReorderEnd` wired to the handle.** A beta user reordering a long invoice had to stop, drop, scroll and pick the line up again (2026-12-05): the list's own auto-scroll (`SliverReorderableList`'s `EdgeDraggingAutoScroller`) drives `Scrollable.of` the list, which is the list's own non-scrolling viewport, never the form around it.

- **What it scrolls**: the nearest vertical `Scrollable` above the list (`Scrollable.maybeOf(context, axis: Axis.vertical)`), so a sideways table scroller in between is skipped.
- **When**: only between `onReorderStart` and `onReorderEnd`, while the pointer is within `edge` (64 px, at most a quarter of the visible area) of the top or bottom. The speed grows with the depth into that zone up to `maxSpeed` (1000 px/s) at the edge (`edgeAutoScrollDelta`, pure and unit-tested). It is functional motion, so reduced motion does not turn it off.
- **The drop slot follows the scroll.** The list works out where an item would drop only on a pointer move, and a pointer held at the edge does not move. After each step the helper re-sends the last move unchanged (`GestureBinding.handlePointerEvent`, the event's `original`), so the gap moves to the rows now under the pointer.
- **The last move is kept even before the drag starts**: the `Listener` is an ancestor, so it sees a move before the list's drag recognizer, and the move that starts a drag arrives while no drag is on yet.
- **Where it is used**: the billing editors' desktop table and phone cards (invoice, quote, credit, recurring invoice, purchase order), payment link steps, and the settings field lists (`OverridableReorderableFieldList`). A list that scrolls itself (task statuses, the gateways screen, the sheets) already gets Flutter's own auto-scroll and is left alone.

Pinned by `test/ui/core/widgets/reorder_edge_auto_scroll_test.dart`: the speed curve, a drag to the bottom of a 400 px form that scrolls it and drops the item past where the pointer first reached, no scroll after the drop, and none for an ordinary drag.
