# Why a long invoice's line items appear in stages

Companion to CLAUDE.md § Forms. Why the billing-doc editor's desktop line-item table draws a long document's rows over several frames, what the placeholders are, and what draws every row at once. The code is `lib/ui/features/billing_shared/line_item_editor/line_item_table_desktop.dart` (`_firstRows`, `_RowState.deferred`, `_mountDeferredRows`, `_DeferredRow`); the tests are `test/ui/features/billing_shared/line_item_table_staged_mount_test.dart`.

## A long document's line-item table mounts its rows in stages, and anything that can reach a row not yet built draws them all first

**A document longer than the first frame's rows plus five draws those rows (the window's worth: 22 in a 1,000 px window) and the trailing blank row on the first frame, and the rest as placeholders of the row's own height, a faint bar in each cell, that become rows five a frame. A pointer pressed in the table, focus arriving in it, a key pressed in it, find opening, and every change to the lines draw all the remaining rows on the next frame (`_mountDeferredRows`).**

### Why

A row is a dozen editable cells (the product autocomplete, a multi-line description, the numeric cells, the tax picker, the row menu), and the table is a `ReorderableListView` with `shrinkWrap: true` inside the editor's scroll view, so it builds every row up front. A 50-line invoice built about 200 text fields on its first frame: `screens.invoice_edit_open` read ~650-700 ms on an M2 in a debug `flutter test`, and on a slow Windows laptop the editor visibly hung before it drew anything. The first screenful is all anyone sees at that moment.

### What is drawn, and when

- **The first frame draws the window's worth of rows** (`_firstRows`): as many of the shortest row (51 px: the cells, their padding, the divider) as the window's height holds, plus two, at least 10 and at most 40. The window is more than the table's share (the editor's header cards sit above it), so the first screenful is always drawn with rows to spare; the floor gives a short window a useful batch, and the cap keeps a very tall one from undoing what staging saves. It is read once, when staging starts, from the `MediaQuery` with no dependency (`getInheritedWidgetOfExactType`, which `initState` allows): a resize later changes nothing staging decided. A document of no more than that plus five lines is not staged. It was a fixed 15, which left placeholders on screen in a tall window and drew more than a short one shows.
- **Staging starts only when a document arrives whole**: the table mounting on it, or the draft landing on an empty table (`_syncRows`, from one row or none). Lines added one at a time, or by the picker into a table that already has lines, are drawn at once as before.
- **Never while focus is in the table.** A row the user is about to Tab into must exist.
- **The trailing blank row is always drawn**, wherever it is: it is where a new line is typed, and the last slot is reset to drawn on every sync.
- **A row's id is a counter (`_newRowId`), never `UniqueKey().toString()`**, which is twenty bits of a hash: two rows of a 50-line document shared one about once in 850 opens, and one of the two lines was then missing from the table, though still on the document. The performance run of 2026-12-22 met it by chance.
- **A placeholder keeps its row's key** (`ValueKey(row.id)`, and the find marker's key when the editor has a find), so when it becomes a row only the placeholder is replaced. Rows already drawn keep their elements, and a focused field is never remounted (§ A focused field never changes its place in the tree on state, `docs/form-fields.md`).
- **The deferral is a flag on the row's state, not an index.** A move, a removal or an insert carries `_RowState` with its line, so a drawn row stays drawn wherever it goes. Every change to the lines draws all rows anyway.
- **A placeholder is a faint bar in each cell** (`_DeferredRow`, `_placeholderSlots`): the list skeleton's bars (`EntityListSkeleton`, `docs/entity-lists.md`), `surfaceAlt`, 12 px, `InRadii.r1`, laid out with the drawn row's flexes and custom-field widths, at the cell's alignment (start for Item, Description, tax and custom fields, end for the numbers), so each row lands over bars already in its places. The Description cell draws a bar per line of its description (17 px apart, one text line), as many as the placeholder's height holds; the drag and menu slots stay empty. The bars are inside the placeholder's height, which is all the staging reads. Static, and out of the semantics tree (`ExcludeSemantics`): a placeholder is gone a few frames after it is drawn, and a "loading" label on each of up to forty rows would be read that many times.
- **A placeholder is the height a drawn row with as many description lines measured.** Every drawn row records its laid-out height and its description's line count (`_RowState.measured`, post-frame), and a placeholder takes the smallest height measured for its line count (`_placeholderHeights`). On the first frame nothing has been measured, so it is the row's floor (the cells, or the row menu's button where that is taller: 48 px with a padded tap target, 40 on a compact desktop) plus 17 px per line break; the second frame corrects it, below the first screenful. A description that wraps without a break is drawn shorter than it will be, also off screen. The test checks that what sits under the table moves by under a pixel from the second frame to the last. The wide editor's totals that stay in view are the sticky strip pinned at the bottom, which no row moves; the totals card is under the table.

### What draws everything at once, and why each

- **A pointer down anywhere in the table** (a `Listener` around it). That covers a click into a cell, a drag handle (the press is before the drag starts, so the drag lays out over real rows), the row menu, and a placeholder itself.
- **A press on a placeholder is not lost.** The placeholder records where it landed (`_pressedPlaceholder`), and once its row is drawn, the text cell under that point takes focus, as the press would have given it. A press on a cell that is not a text field (a tax or dropdown cell, the row menu) only draws the row; the next click opens it.
- **Nothing animates in.** A placeholder's bars are static, and it is swapped for its row in one frame, with no transition, so there is nothing for reduced motion to switch off.
- **Focus arriving in the table** (the table's own `Focus`, `canRequestFocus: false`). A focus restore or a programmatic `requestFocus` into a drawn row lands here.
- **A key pressed in the table while rows are still placeholders, or in the frame after they stopped being.** A Tab pressed before the rows are drawn would traverse past the placeholders to whatever comes after the table, so the table handles that Tab, and moves focus one stop (`nextFocus` / `previousFocus`) after the frame that draws them.
- **Find opening** (the table listens to `LineItemFindController`). The find counts lines from the draft, not the table (`docs/find-in-line-items.md`), so its count was never short; drawing the rows is for the tint and for `_reveal`, which scrolls to the current row's context.
- **Every change to the lines** (`_emit`, `_moveToEdge`): an added row is focused, a move or removal shifts rows past the drawn ones.

The `Listener` and the `Focus` are always in the tree, placeholders or not, so neither appears or disappears above a field.

### What placeholders do not change

- **Totals and validation read the draft**, which never depended on which rows are drawn. The table's own reads go through `_RowState`, which exists and is seeded for every line, drawn or not: a flush (`flushPending`, the save's `beforeSave` hook) reads a placeholder's line exactly as it was handed in, and emits nothing.
- **An edit to a line still drawn as a placeholder** (the host's, or a server echo) reseeds its controllers like any other, and shows when the row arrives.

### Tests that settle

`pumpAndSettle` draws every row: each step is a `setState` from a post-frame callback, so a frame is always scheduled until the last step. A test that pumps a fixed number of frames on a long document may find rows not drawn yet; how long depends on the test window (`debugLineItemStaging(height)`: more than 19 lines in the default 800 x 600 window, more than 27 at 1,000 px tall), and a shorter document is not staged at all. The last row the first frame draws is below the window by design, so a test that clicks it scrolls it into view first (`ensureVisible`; a scroll draws nothing).

### The phone

The phone editor's Items tab draws each line as a card of plain text, no fields, and `screens.invoice_edit_items_tab_phone` reads 4-7 ms for 50 cards and the tab's slide on the M2 Pro, a hundredth of the desktop table's mount, so it is not staged.

### Measured

`dart tools/perf/main.dart run --name invoice_edit`, M2 Pro, debug `flutter test`, reference milliseconds (November 2026, a shared machine, so each figure is the range over two runs of two passes). These were taken with the fixed first batch of 15 rows. With the window-sized first batch (22 rows in the benchmark's 1,000 px window) one run on the integrated branch, on a machine too busy for regressions to be judged, read `invoice_edit_open` 498-536 and `invoice_edit_all_lines` 752-1,101, both well inside their budgets (1,100 and 2,200):

| Benchmark | Before | After |
|---|---|---|
| `screens.invoice_edit_open` (until the first line is drawn) | 640-790 (all fifty rows on the first frame, so the all-lines figure) | 350-380 |
| `screens.invoice_edit_all_lines` (until the fiftieth line is drawn, every frame timed) | 640-790 | 725-765 |
| `screens.invoice_edit_typing` | 37-49 | 40-42 |
| `screens.invoice_edit_items_tab_phone` | 4.3-6.3 | 5.5-7.1 |

The editor is usable in about half the time; the whole mount costs about what it did, now spread over the frames after that. `invoice_edit_open` read 720-990 before as well: it is the first benchmark in its file and pays the editor's JIT warm-up, which the all-lines run after it does not. Its id is kept, measuring what it always did (until the first line's cost cell is drawn), and its budget was lowered to 1,100 ms (`since` 2026-11-30, so its history before the change is not compared with). `invoice_edit_all_lines` is new, so spreading the rows over frames cannot hide a slower total.

### Why not a lazy sliver

A `SliverReorderableList` inside the editor's scroll view would build only the rows on screen, but it disposes rows that scroll away: a focused cell scrolled off loses its field, Tab cannot traverse into a row that is not built, and find cannot reveal one. The editor's scroll view is also shared by the header, client, totals and footer cards, so it would have to become a `CustomScrollView` for all five documents. Staging keeps every row once drawn, which is what the table's focus, Tab and find rules already assume.
