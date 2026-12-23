import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:decimal/decimal.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:admin/ui/core/widgets/in_scrollbar.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/data/models/domain/billing/line_item_custom_fields.dart';
import 'package:admin/data/models/domain/billing/line_item_type.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/company_custom_fields.dart';
import 'package:admin/data/models/domain/custom_field_types.dart';
import 'package:admin/data/models/domain/product.dart';
import 'package:admin/data/models/domain/tax_rate.dart';
import 'package:admin/data/repositories/search_fetch.dart';
import 'package:admin/data/static/pdf_catalogs.dart';
import 'package:admin/domain/billing/totals_calculator.dart';
import 'package:admin/domain/date_placeholders.dart';
import 'package:admin/domain/product_tax_categories.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/edit/custom_field_input.dart';
import 'package:admin/ui/core/list/entity_list_constants.dart';
import 'package:admin/ui/core/widgets/back_dismissible_menu_anchor.dart';
import 'package:admin/ui/core/widgets/calculate_on_blur.dart';
import 'package:admin/ui/core/widgets/in_date_field.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/core/widgets/overflow_tooltip_text.dart';
import 'package:admin/ui/core/widgets/picker_dismissal.dart';
import 'package:admin/ui/core/widgets/scroll_edge_fades.dart';
import 'package:admin/ui/core/widgets/spell_check.dart';
import 'package:admin/ui/core/widgets/wide_picker_popover.dart';
import 'package:admin/ui/features/billing_shared/line_item_editor/edit_line_item_flow.dart';
import 'package:admin/ui/features/billing_shared/line_item_editor/line_item_column_config.dart';
import 'package:admin/ui/features/billing_shared/line_item_editor/line_item_table_columns.dart';
import 'package:admin/ui/features/billing_shared/line_item_editor/past_prices_dialog.dart';
import 'package:admin/ui/features/billing_shared/line_item_find.dart';
import 'package:admin/ui/features/billing_shared/line_item_editor/product_stock_label.dart';
import 'package:admin/ui/features/billing_shared/line_item_picker/quick_product_dialog.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/utils/search_fold.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/core/utils/session_permissions.dart';
import 'package:admin/ui/core/widgets/reorder_edge_auto_scroll.dart';

// Cell-level layout constants. These are sub-token (smaller than
// `InSpacing.sm`) and apply only inside the items-table grid; outer
// spacing still flows through `InSpacing.md/lg(context)` per CLAUDE.md.
const double _kCellPadH = 8;
const double _kRowVerticalPad = 8;
const double _kHeaderVerticalPad = 10;
const double _kTrailingColWidth = 40;
const double _kDragColWidth = 24;

// Shared minimum content height for every line-item row. Keeps the drag
// handle, item / description / numeric / tax fields, and the line total on
// one centerline (the suffix-bearing cells would otherwise inflate to the
// 48 px `kMinInteractiveDimension`). A `minHeight` rather than a fixed
// height so a row can still grow to show an inline `errorText`.
const double _kRowContentHeight = 34;

// The Description cell grows with its text up to this many lines, then
// scrolls inside the cell. It must be multi-line for two reasons: a
// `maxLines: 1` field turns Return into "done", so there is no way to type a
// break; and Flutter gives every such field `singleLineFormatter`, which
// filters the WHOLE value on each edit — a multi-line product description
// lost every break at the first keystroke. It grows rather than collapsing
// on blur so row heights stay put while tabbing.
const int _kDescriptionMaxLines = 6;

// The staged mount (docs/line-item-table-staged-mount.md). A row is a dozen
// editable cells, the dearest thing on the editor to build: a fifty-line
// invoice built every row on its first frame. Now a document of more than
// [_stageFrom] lines draws its first [_firstRows] (a screenful) and the
// trailing blank row at once, and the rest as fixed-height placeholders that
// become rows [_kRowsPerFrame] a frame — or all at once, the moment anything
// could reach one (`_mountDeferredRows`).

/// The shortest a drawn row can be — its cells, its padding and its divider —
/// what the window is divided by for the first frame's rows (see
/// [_firstRows]).
const double _kShortestRowHeight =
    _kRowContentHeight + 2 * _kRowVerticalPad + 1;

/// Rows drawn on the first frame past the ones the window holds.
const int _kFirstRowsMargin = 2;

/// The first frame's rows when the window is unknown (no `MediaQuery`), and
/// the floor and cap on a window's count: a short window still gets a useful
/// batch, and a very tall one does not undo what staging saves.
const int _kFirstRowsDefault = 15;
const int _kMinFirstRows = 10;
const int _kMaxFirstRows = 40;

/// What a description line adds to a row past its floor — 13 px text's line
/// — for a placeholder's height before a row with that many lines is drawn.
const double _kDescriptionLineHeight = 17;
const int _kRowsPerFrame = 5;

/// How many rows the first frame draws in a window [viewportHeight] tall:
/// as many of the shortest rows as the whole window holds, plus
/// [_kFirstRowsMargin]. The table starts below the editor's header cards, so
/// the window is already more than its share — the first screenful is
/// always drawn, with rows to spare.
int _firstRows(double? viewportHeight) {
  if (viewportHeight == null || !viewportHeight.isFinite) {
    return _kFirstRowsDefault;
  }
  return ((viewportHeight / _kShortestRowHeight).ceil() + _kFirstRowsMargin)
      .clamp(_kMinFirstRows, _kMaxFirstRows);
}

/// A document staged with [firstRows] has more lines than this: more than
/// one step past the first frame's, or staging saves next to nothing.
int _stageFrom(int firstRows) => firstRows + _kRowsPerFrame;

/// How many lines a document needs before the table draws them in stages,
/// and how many it draws on its first frame, in a window [viewportHeight]
/// tall — for tests.
@visibleForTesting
({int stageFrom, int firstRows, int rowsPerFrame}) debugLineItemStaging(
  double viewportHeight,
) {
  final first = _firstRows(viewportHeight);
  return (
    stageFrom: _stageFrom(first),
    firstRows: first,
    rowsPerFrame: _kRowsPerFrame,
  );
}

/// Width of a custom-field column, by the field's type.
///
/// Fixed, where every built-in column but Item / Description is one flex
/// unit: a flex-1 column is ~40 px at the 700 px gate with three taxes and
/// two custom fields, ~4 characters of text, and a dropdown or a date cannot
/// fit at all. A fixed width keeps the value readable and lets the table say
/// it is wider than its pane by scrolling (see [_minTableWidth]) rather than
/// crushing every column. Sized to the content each type holds: a checkbox
/// (and room for a one-word header over it), a short value, an option and its
/// ▾, a formatted date (`05/Mar/2026` at its longest) beside its 28 px
/// calendar button, a few words.
double _customColumnWidth(ParsedCustomField field) => switch (field.type) {
  kFieldTypeSwitch => 80,
  kFieldTypeDropdown => 120,
  kFieldTypeDate => 136,
  kFieldTypeMultiLineText => 144,
  _ => 112,
};

/// The narrowest a flex unit may get before the table scrolls instead — about
/// what a company on three item taxes already gets on an iPad in landscape.
const double _kMinFlexUnitWidth = 48;

/// Dropdown-typed custom fields with more options than this get a
/// type-to-search cell instead of a menu (CLAUDE.md § Searchable pickers).
const int _kMaxMenuOptions = 20;

/// The width below which the table scrolls sideways, or 0 for "never".
///
/// Only a company with custom fields scrolls: their fixed-width columns are
/// what can starve the flex columns, and a table without them keeps the
/// layout it has always had at every width.
double _minTableWidth(BuildContext context, LineItemColumnConfig config) {
  final columns = config.desktopColumns;
  if (!columns.any((c) => c.kind == LineItemTableColumnKind.custom)) return 0;
  var flexUnits = 0;
  var fixed = 0.0;
  for (final column in columns) {
    final custom = _customFieldOf(config, column);
    if (custom != null) {
      fixed += _customColumnWidth(custom.field);
      continue;
    }
    flexUnits += switch (column.kind) {
      // Three units each here, whatever their flex: the floor the Item and
      // Description cells were sized to before the column set moved.
      LineItemTableColumnKind.item || LineItemTableColumnKind.description => 3,
      _ => _columnFlex(config, column),
    };
  }
  return InSpacing.lg(context) * 2 +
      _kDragColWidth +
      _kTrailingColWidth +
      flexUnits * _kMinFlexUnitWidth +
      fixed;
}

/// The company's custom field behind a custom [column], or null for any
/// other column — and for a slot the company defines nothing in, which the
/// table then skips.
LineItemCustomField? _customFieldOf(
  LineItemColumnConfig config,
  LineItemTableColumn column,
) => column.kind == LineItemTableColumnKind.custom
    ? config.customFieldAt(column.slot)
    : null;

/// The flex of a flex-laid-out [column] — every column but a custom field's,
/// which is fixed width ([_customColumnWidth]). The header, the rows and the
/// drag proxy all read it, so they stay aligned.
int _columnFlex(LineItemColumnConfig config, LineItemTableColumn column) =>
    switch (column.kind) {
      LineItemTableColumnKind.item => _kItemFlex,
      LineItemTableColumnKind.description => _kDescriptionFlex,
      LineItemTableColumnKind.tax => _taxSlotFlex(config, column.slot),
      _ => 1,
    };

/// The numeric typing cell the ghost row's Tab leaves to add a row: the last
/// of Unit Cost, Quantity and Discount the table draws.
LineItemTableColumnKind? _lastTypingColumn(LineItemColumnConfig config) {
  LineItemTableColumnKind? last;
  for (final column in config.desktopColumns) {
    switch (column.kind) {
      case LineItemTableColumnKind.unitCost:
      case LineItemTableColumnKind.quantity:
      case LineItemTableColumnKind.discount:
        last = column.kind;
      default:
    }
  }
  return last;
}

/// Item against Description, in the header, the rows and the drag proxy
/// alike. Equal shares gave a product key the width of a sentence; the
/// description is the longer text and gets more of the row.
/// A line-item cell's outline: a hairline box at rest, the accent once
/// focused. Resting cells had no border at all, so a row of them read as
/// text, not as places to type, and an empty row barely showed.
OutlineInputBorder _cellBorder(InTheme tokens, {bool focused = false}) =>
    InFieldOutlineBorder(
      borderRadius: BorderRadius.circular(InRadii.r1),
      borderSide: BorderSide(
        color: focused ? tokens.accent : tokens.border,
        width: focused ? 1.5 : 1,
      ),
    );

const int _kItemFlex = 2;
const int _kDescriptionFlex = 3;

/// The flex of tax slot [slot]. While the company calculates taxes the first
/// slot holds a category name ("Physical Goods", "Reduced Tax") — or, on an
/// Override line, a rate field with the switch-back button beside it — and a
/// single unit (~52 px at a 700 px table) cut either to a few letters. The
/// header, the rows and the drag proxy all read it, so they stay aligned.
int _taxSlotFlex(LineItemColumnConfig config, int slot) =>
    config.useTaxCategories && slot == 1 ? 2 : 1;

/// Controller for [LineItemTableDesktop]. Hosted by the per-entity edit
/// layout so it can register [flushPending] as a `beforeSave` hook on
/// the VM — guarantees in-flight debounced cell edits land on the
/// draft before the save round-trips.
/// Where a line sits in the WHOLE document, for a table that shows one kind
/// of line (the Products / Tasks / Expenses tabs).
///
/// A tab's table holds only its own kind, so on its own "Move to top" /
/// "Move to bottom" could only reorder within that kind — and the merge back
/// into the document pins every other kind in place. A custom design that
/// prints the lines in their saved order (invoiceninja/app#217) needs a line
/// to go first or last in the document, past the other kinds. With these
/// hooks the two actions show whenever the line is not already first / last
/// in the document, and [move] puts it there; Move up / down stay within the
/// table.
class LineItemDocumentMoves {
  const LineItemDocumentMoves({
    required this.isFirst,
    required this.isLast,
    required this.move,
  });

  /// Whether the table's line [index] is the document's first line.
  final bool Function(int index) isFirst;

  /// Whether the table's line [index] is the document's last non-blank line.
  final bool Function(int index) isLast;

  /// The table's lines [items], already reordered so the line that was at
  /// [from] is at [index] (its first or last slot): write them back with that
  /// line first ([toEnd] false) or last in the whole document.
  final void Function(
    List<LineItem> items,
    int index, {
    required int from,
    required bool toEnd,
  })
  move;
}

class LineItemTableDesktopController {
  void Function()? _flushHandler;

  // ignore: use_setters_to_change_properties
  void _attach(void Function() handler) {
    _flushHandler = handler;
  }

  // `==`, never `identical`: each `_flushAll` tear-off is a new
  // closure, so `identical` never matched and a disposed table stayed attached
  // (Sentry FLUTTER-ADMIN-1T). Tear-offs of one method on one object are `==`.
  void _detach(void Function() handler) {
    if (_flushHandler == handler) _flushHandler = null;
  }

  /// Flush every pending debounced cell edit synchronously. Safe to call
  /// when the table isn't mounted (becomes a no-op).
  void flushPending() => _flushHandler?.call();
}

/// Every build of a table row, counted in debug builds only.
/// `line_item_table_row_reuse_test` reads it to pin that an edit rebuilds the
/// row it changed and no other — see [_RowInputs].
@visibleForTesting
int debugLineItemRowBuilds = 0;

/// Inline-editable desktop line-item table. Each cell is its own editor
/// (product autocomplete, debounced text fields, tax dropdown). Drag
/// handles + per-row overflow menu cover reorder / clone / insert /
/// remove. A synthetic trailing blank row is rendered so the user can
/// start typing without first clicking Add — unless [allowNewRows] is
/// false, when it stays in `_rows` (rows pair with items by position) but
/// is never rendered or promoted.
class LineItemTableDesktop extends StatefulWidget {
  const LineItemTableDesktop({
    super.key,
    required this.companyId,
    required this.items,
    required this.onChanged,
    required this.newItemFactory,
    required this.config,
    this.currencyId,
    this.productConversionRate,
    this.partyTaxExempt = false,
    this.controller,
    this.rowErrors,
    this.showStockQuantity = false,
    this.onCreateTaskFromLineItem,
    this.allowNewRows = true,
    this.vendorDoc = false,
    this.allowOptionalLines = false,
    this.totalsInput,
    this.documentMoves,
  });

  final String companyId;
  final List<LineItem> items;
  final ValueChanged<List<LineItem>> onChanged;
  final LineItem Function() newItemFactory;
  final LineItemColumnConfig config;

  /// Resolved display currency for line-item money (vendor currency for POs,
  /// client currency for client-billed docs). Null → company default. Threaded
  /// from [LineItemEditor] via `PartyCurrencyBuilder`.
  final String? currencyId;

  /// Company→client cross-currency rate applied to a filled product's unit
  /// price when `convert_products` is on and the client currency differs
  /// (null = no conversion). Computed by [LineItemEditor]; consumed via
  /// `lineItemFromProduct`.
  final Decimal? productConversionRate;

  /// The document's client or vendor is tax exempt: a picked product's blank
  /// tax slots stay blank ([lineItemFromProduct]).
  final bool partyTaxExempt;

  /// The document buys from a vendor (a purchase order): a picked product
  /// fills its cost, not its sale price ([productUnitPrice]).
  final bool vendorDoc;
  final LineItemTableDesktopController? controller;

  /// Per-row server validation errors keyed by line-item index. Each
  /// inner map keys API field names (`cost`, `quantity`, `product_key`,
  /// `notes`) to localized error messages.
  final Map<int, Map<String, String>>? rowErrors;

  /// Invoice host only — show the bracketed in-stock count on product rows in
  /// the typeahead. ANDed with the company's `trackInventory` at the cell.
  final bool showStockQuantity;

  /// When set, each row's menu offers "Create Task" — schedule the work this
  /// line describes as a dated task (invoiceninja/app#88). Injected by the
  /// invoice / quote layouts so `billing_shared` stays free of task imports;
  /// null everywhere else, and the menu item simply doesn't render.
  final ValueChanged<LineItem>? onCreateTaskFromLineItem;

  /// False hides the trailing blank row and every row's "Insert Below" — see
  /// `LineItemEditor.allowNewRows`. The ghost row's `_RowState` still exists,
  /// because [_LineItemTableDesktopState._commitPending] pairs rows with items
  /// by position; it is just never rendered, committed or promoted.
  final bool allowNewRows;

  /// Offer each row's Optional toggle — quotes only, see
  /// `LineItemEditor.allowOptionalLines`.
  final bool allowOptionalLines;

  /// The document's totals input. Line Total reads whether its discounts are
  /// amounts; a line's tax also depends on the document's discount and
  /// inclusive-tax setting, read only when the columns include Tax Amount or
  /// Gross Line Total. Null reads the lines alone: percentage discounts, no
  /// document discount, exclusive taxes.
  final BillingTotalsInput? totalsInput;

  /// Set by a per-kind tab, so Move to top / bottom act on the whole
  /// document — see [LineItemDocumentMoves]. Null: the table is the whole
  /// document and they act on it directly.
  final LineItemDocumentMoves? documentMoves;

  @override
  State<LineItemTableDesktop> createState() => _LineItemTableDesktopState();
}

class _LineItemTableDesktopState extends State<LineItemTableDesktop> {
  final List<_RowState> _rows = [];
  bool _suppressSync = false;

  /// The most recent list this table emitted, held until the parent's rebuild
  /// delivers it back as `widget.items`.
  ///
  /// `widget.onChanged` does not update the props within the frame, and a
  /// single gesture can emit more than once — a cell flush promotes the ghost
  /// row, and the very next statement adds a row on top of that. Reading
  /// `widget.items` in between sees the list as it was BEFORE the gesture
  /// started, which silently drops whatever the earlier emit produced: tab out
  /// of the ghost row inside the 250 ms debounce and the line you just typed
  /// was committed and then thrown away. Everything that reads "the current
  /// items" goes through [_items] instead.
  List<LineItem>? _emitted;

  /// The authoritative item list: what we last emitted while the parent has yet
  /// to catch up, else the props.
  List<LineItem> get _items => _emitted ?? widget.items;

  Formatter? _formatter;

  bool get _useComma => _formatter?.settings.useCommaAsDecimalPlace ?? false;

  @override
  void initState() {
    super.initState();
    _syncRows();
    final c = widget.controller;
    if (c != null) c._attach(_flushAll);
    // Prefer the sync cache so first-keystroke parsing already honors
    // the company's `useCommaAsDecimalPlace` setting. Fall back to the
    // async fetch if the cache hasn't been warmed yet (the post-frame
    // path also kicks the cache for next time).
    final services = context.read<Services>();
    _formatter = services.formatterIfReady(widget.companyId);
    if (_formatter == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        try {
          final fmt = await services.formatterFor(widget.companyId);
          if (!mounted) return;
          if (fmt != _formatter) setState(() => _formatter = fmt);
        } catch (_) {
          // Formatter read failed (statics not loaded yet) — keep default.
        }
      });
    }
  }

  /// A hot reload must rebuild every row with the new code, not hand back
  /// widgets — and closures — the old code built.
  @override
  void reassemble() {
    super.reassemble();
    for (final row in _rows) {
      row.built = null;
    }
  }

  @override
  void didUpdateWidget(LineItemTableDesktop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?._detach(_flushAll);
      widget.controller?._attach(_flushAll);
    }
    // Only re-point on an actual company switch — re-creating it on any other
    // rebuild is exactly the churn the cached stream exists to avoid.
    if (oldWidget.companyId != widget.companyId) {
      _companyStream = context.read<Services>().company.watchCompany(
        widget.companyId,
      );
    }
    if (_suppressSync) return;
    // The parent has delivered a list, so the in-frame override is spent —
    // clear it before the fast-path return, or a gesture that emitted and then
    // saw an identical-reference rebuild would keep reading a stale override.
    _emitted = null;
    // Fast-path: skip the full row-state reconciliation when the items
    // list reference is identical to the previous build (e.g. parent
    // rebuild from an unrelated keystroke). Saves N controller-touch
    // syncs on busy invoices.
    if (identical(widget.items, oldWidget.items)) return;
    _syncRows();
  }

  @override
  void dispose() {
    widget.controller?._detach(_flushAll);
    _find?.removeListener(_onFind);
    _tableFocus.dispose();
    for (final row in _rows) {
      row.dispose();
    }
    _rows.clear();
    super.dispose();
  }

  /// The columns menu's settings entry: the Invoice Design tab this table's
  /// columns come from. Null — no entry — until the company has resolved
  /// them, and for a user who can't change company settings.
  ///
  /// `go`, not `push`: Settings is its own branch, and the editor stays
  /// mounted in this one (`StatefulShellRoute.indexedStack`), draft and all,
  /// for Back to return to.
  VoidCallback? _openColumnsSettings(BuildContext context) {
    final section = _config.columnsSection;
    if (section == null) return null;
    final me = context.read<Services>().auth.session.value?.currentCompany;
    if (me == null || !(me.isAdmin || me.isOwner)) return null;
    return () {
      _flushAll();
      GoRouter.of(context).go('/settings/invoice_design/$section');
    };
  }

  /// Reconcile the local `_RowState` list to match `widget.items.length + 1`
  /// (the trailing slot is the synthetic ghost row). Called on every
  /// rebuild to keep controllers / focus nodes in sync with parent state.
  ///
  /// [override] is the list the caller has just emitted. `widget.onChanged`
  /// does NOT update `widget.items` within the frame (the parent rebuilds on
  /// the next one), so a post-emit sync that read the props would reconcile
  /// against the PREVIOUS list and reseed every row from stale data. Callers
  /// that mutate the list pass what they emitted; `build` / `didUpdateWidget`
  /// pass nothing and read the props, which are authoritative by then.
  void _syncRows([List<LineItem>? override]) {
    final items = override ?? widget.items;
    final desired = items.length + 1;
    // A document arriving whole — the table mounting on it, or the draft
    // landing on an empty table — is drawn in stages: see [_firstRows].
    // Never while the user is in the table: a row they are about to Tab into
    // must exist. The window is read once, here, with no dependency: this
    // can run in `initState`, and a resize later changes nothing staging
    // decided.
    final firstRows = _firstRows(
      context.getInheritedWidgetOfExactType<MediaQuery>()?.data.size.height,
    );
    final staged =
        _rows.length <= 1 &&
        items.length > _stageFrom(firstRows) &&
        !_tableFocus.hasFocus;
    while (_rows.length < desired) {
      _rows.add(_RowState());
    }
    if (staged) {
      // Every row but the first screenful and the trailing blank row, which
      // is where the user starts typing a new line.
      for (var i = firstRows; i < _rows.length - 1; i++) {
        _rows[i].deferred = true;
      }
    }
    while (_rows.length > desired) {
      _rows.removeLast().dispose();
    }
    for (var i = 0; i < items.length; i++) {
      _rows[i].syncFrom(items[i]);
    }
    // Trailing ghost row tracks a fresh empty item so its controllers
    // start blank.
    _rows.last.syncFrom(emptyLineItem());
    // Whatever moved, the trailing slot is the blank row — never a
    // placeholder.
    _rows.last.deferred = false;
  }

  /// The table's own focus node, above every row: it hears focus arrive
  /// anywhere in the table, and every key pressed in it, first.
  final FocusNode _tableFocus = FocusNode(
    debugLabel: 'line-item-table',
    canRequestFocus: false,
    skipTraversal: true,
  );

  /// A post-frame step of the staged mount is queued.
  bool _stageQueued = false;

  /// Rows have stopped being placeholders since the last frame, and that
  /// frame has not drawn them yet — the tree still holds the placeholders.
  bool _rowsArriving = false;

  /// The find controller [_onFind] listens to.
  LineItemFindController? _find;

  bool get _hasDeferredRows => _rows.any((r) => r.deferred);

  /// Draw every row still drawn as a placeholder, in the next frame.
  ///
  /// Called by anything that may reach a row that is not built yet: a pointer
  /// or focus arriving in the table, a key pressed in it, find opening, and
  /// every change to the lines. The rows already built keep their elements —
  /// only placeholders are replaced — so a focused field is never remounted.
  void _mountDeferredRows() {
    if (!_hasDeferredRows) return;
    if (!mounted) return _undeferAll();
    setState(_undeferAll);
  }

  void _undeferAll() => _undefer(_rows);

  /// Stop drawing [rows] as placeholders, from the next frame on.
  void _undefer(Iterable<_RowState> rows) {
    var changed = false;
    for (final row in rows) {
      changed |= row.deferred;
      row.deferred = false;
    }
    if (!changed || _rowsArriving) return;
    _rowsArriving = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _rowsArriving = false);
  }

  /// One step of the staged mount: the next [_kRowsPerFrame] placeholders
  /// become rows, after the frame that drew the last step.
  void _queueStage() {
    if (_stageQueued) return;
    _stageQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _stageQueued = false;
      if (!mounted) return;
      final next = _rows.where((r) => r.deferred).take(_kRowsPerFrame).toList();
      if (next.isEmpty) return;
      _measureDrawnRows();
      setState(() => _undefer(next));
    });
  }

  /// Record every drawn row's height as it is laid out now — after the frame,
  /// so the size is settled, and on every step, because a row's cells fill in
  /// over its first frames (the tax rates arrive from their own stream) and
  /// the row grows with them.
  void _measureDrawnRows() {
    final items = _items;
    for (var i = 0; i < items.length && i < _rows.length; i++) {
      final row = _rows[i];
      final size = row.drawn?.size;
      if (row.deferred || size == null) continue;
      row.measured = (lines: _noteLines(items[i].notes), height: size.height);
    }
  }

  /// How tall a placeholder for a line is: the height a drawn row with as
  /// many description lines measured (`_RowState.measured`), so the scroll
  /// extent — and the totals card under the table — stay put as the rows
  /// arrive. Before any row has been measured (the first frame), the row's
  /// floor: its cells, or the row menu's button where that is taller (48 px
  /// with a padded tap target), plus a line of description text for each
  /// break. Wrapped text is not foreseen; such a row is off screen when it
  /// arrives.
  double Function(LineItem) _placeholderHeights(BuildContext context) {
    final byLines = <int, double>{};
    for (final row in _rows) {
      final m = row.measured;
      if (row.deferred || m == null) continue;
      final known = byLines[m.lines];
      if (known == null || m.height < known) byLines[m.lines] = m.height;
    }
    final theme = Theme.of(context);
    final menuButton =
        theme.materialTapTargetSize == MaterialTapTargetSize.padded
        ? kMinInteractiveDimension
        : kMinInteractiveDimension + theme.visualDensity.baseSizeAdjustment.dy;
    final floor =
        (menuButton > _kRowContentHeight ? menuButton : _kRowContentHeight) +
        2 * _kRowVerticalPad +
        1;
    return (item) {
      final lines = _noteLines(item.notes);
      final exact = byLines[lines];
      if (exact != null) return exact;
      // The nearest measured row with fewer lines, a text line per extra.
      for (var fewer = lines - 1; fewer >= 1; fewer--) {
        final h = byLines[fewer];
        if (h != null) return h + (lines - fewer) * _kDescriptionLineHeight;
      }
      return floor + (lines - 1) * _kDescriptionLineHeight;
    };
  }

  /// The table's columns as a placeholder row lays them out — the drawn
  /// row's flexes and widths, so its bars sit under the column headers.
  List<_PlaceholderSlot> _placeholderSlots() {
    final config = _config;
    return [
      for (final column in config.desktopColumns)
        if (column.kind != LineItemTableColumnKind.custom)
          (
            flex: _columnFlex(config, column),
            width: null,
            end: switch (column.kind) {
              LineItemTableColumnKind.item ||
              LineItemTableColumnKind.description ||
              LineItemTableColumnKind.custom ||
              LineItemTableColumnKind.tax => false,
              _ => true,
            },
            description: column.kind == LineItemTableColumnKind.description,
          )
        else if (_customFieldOf(config, column) case final custom?)
          (
            flex: 0,
            width: _customColumnWidth(custom.field),
            end: false,
            description: false,
          ),
    ];
  }

  /// A press landed on [row] while it was still a placeholder. The table's
  /// own `Listener` draws every row; once [row] is drawn, the text cell
  /// under the press takes the focus the press would have given it — a
  /// click into a line that was not built yet is not lost. A press on a cell
  /// that is not a text field (a tax or a dropdown cell, the row menu) only
  /// draws the row: a second click opens it.
  void _pressedPlaceholder(_RowState row, Offset at) {
    _mountDeferredRows();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || row.deferred) return;
      for (final node in row.cellFocusNodes) {
        if (node.context == null) continue;
        if (node.rect.contains(at)) {
          node.requestFocus();
          return;
        }
      }
    });
  }

  void _onFind() {
    if (_find?.isOpen ?? false) _mountDeferredRows();
  }

  void _listenToFind(LineItemFindController? find) {
    if (identical(find, _find)) return;
    _find?.removeListener(_onFind);
    _find = find?..addListener(_onFind);
    if (find?.isOpen ?? false) _undeferAll();
  }

  /// A key pressed anywhere in the table while rows are still placeholders.
  /// Focus arriving has already asked for them; this covers a Tab pressed
  /// before that frame, which would otherwise traverse past the placeholders
  /// — so the Tab waits a frame, for the rows, then moves.
  KeyEventResult _onTableKey(FocusNode node, KeyEvent event) {
    if (_moveUpOrDown(event)) return KeyEventResult.handled;
    if (!_hasDeferredRows && !_rowsArriving) return KeyEventResult.ignored;
    _mountDeferredRows();
    if (event is KeyUpEvent || event.logicalKey != LogicalKeyboardKey.tab) {
      return KeyEventResult.ignored;
    }
    final back = HardwareKeyboard.instance.isShiftPressed;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final focus = FocusManager.instance.primaryFocus;
      if (!mounted || focus == null) return;
      back ? focus.previousFocus() : focus.nextFocus();
    });
    return KeyEventResult.handled;
  }

  /// ↑ / ↓ in a price, quantity or discount cell: the same cell on the line
  /// above or below, its value selected so typing replaces it, as in a
  /// spreadsheet (docs/keyboard.md). Only these cells: the item's arrows pick
  /// from its list, and the description and custom fields can hold several
  /// lines. With a modifier the arrow is the field's own (Shift selects).
  bool _moveUpOrDown(KeyEvent event) {
    if (event is KeyUpEvent) return false;
    final up = event.logicalKey == LogicalKeyboardKey.arrowUp;
    if (!up && event.logicalKey != LogicalKeyboardKey.arrowDown) return false;
    final keys = HardwareKeyboard.instance;
    if (keys.isShiftPressed ||
        keys.isAltPressed ||
        keys.isControlPressed ||
        keys.isMetaPressed) {
      return false;
    }
    final focused = FocusManager.instance.primaryFocus;
    if (focused == null) return false;
    for (var i = 0; i < _rows.length; i++) {
      final column = _rows[i].amountColumnOf(focused);
      if (column == null) continue;
      final to = up ? i - 1 : i + 1;
      // The ghost row is the last; past either end, nothing moves.
      if (to < 0 || to >= _rows.length) return true;
      if (to == _rows.length - 1 && !widget.allowNewRows) return true;
      final target = _rows[to];
      if (target.deferred) {
        _mountDeferredRows();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) target.focusAmount(column);
        });
      } else {
        target.focusAmount(column);
      }
      return true;
    }
    return false;
  }

  /// Flush every row's debounced text onto the parent, and return the list
  /// that is now authoritative — which is NOT `widget.items`, since the parent
  /// rebuilds on the next frame. A caller that goes on to mutate the list must
  /// build from this return value or it silently discards the flush.
  List<LineItem> _flushAll() {
    // Iterate a SNAPSHOT: a row's flush commits through `onCellCommit`, which
    // can promote the ghost row and so append to `_rows` mid-loop.
    for (final row in List<_RowState>.of(_rows)) {
      row.flush();
    }
    return _commitPending();
  }

  /// Push every row's pending typed text onto the parent items list. The
  /// trailing ghost row is materialized only if it carries any
  /// user-meaningful content.
  /// Returns the list that is authoritative afterwards — the freshly committed
  /// one, or `widget.items` when nothing changed. See [_flushAll].
  List<LineItem> _commitPending() {
    final base = _items;
    // `_rows` always carries one entry per item plus the trailing ghost. If
    // that ever breaks, the bounded loop below silently DROPS the tail items
    // and re-emits `_rows.last` twice — a truncated billing document pushed
    // upward as authoritative. Fail loudly in debug; keep the bound as the
    // release-mode floor.
    assert(
      _rows.length == base.length + 1,
      '_rows (${_rows.length}) must be items (${base.length}) + 1 ghost',
    );
    final next = <LineItem>[];
    for (var i = 0; i < base.length && i < _rows.length; i++) {
      next.add(_rows[i].buildItem(base[i], useComma: _useComma));
    }
    // The host's factory, not `emptyLineItem()`: in the Tasks tab it makes an
    // hourly (`type_id` 2) row, and a ghost committed from here as `standard`
    // would leave the tab it was typed into. A table that takes no new rows
    // never commits its (unrendered) ghost, whatever it holds.
    if (widget.allowNewRows) {
      final ghost = _rows.last.buildItem(
        widget.newItemFactory(),
        useComma: _useComma,
      );
      if (!ghost.isBlank) next.add(ghost);
    }
    if (_listsEqual(next, base)) return base;
    _emitted = next;
    _suppressSync = true;
    widget.onChanged(next);
    _suppressSync = false;
    return next;
  }

  bool _listsEqual(List<LineItem> a, List<LineItem> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Apply a single-row mutation immediately (no debounce). Used by the
  /// product autocomplete (full-row replace), tax cell, overflow menu,
  /// drag reorder.
  void _applyRow(int index, LineItem next) {
    final base = _items;
    if (index < base.length) {
      final updated = List<LineItem>.from(base);
      updated[index] = next;
      _emit(updated);
    } else {
      // Promoting the ghost row — never in a table that takes no new rows.
      if (!widget.allowNewRows) return;
      final updated = List<LineItem>.from(base)..add(next);
      _emit(updated);
    }
  }

  void _emit(List<LineItem> next) {
    _emitted = next;
    _suppressSync = true;
    widget.onChanged(next);
    _suppressSync = false;
    // Force a sync so the just-promoted ghost row gets a fresh trailing
    // ghost without waiting for the parent to rebuild. Reconcile against
    // `next`, not the props — see [_syncRows]. Any change to the lines draws
    // every placeholder too: an add focuses the new row, a move or a removal
    // shifts rows past the ones drawn.
    setState(() {
      _syncRows(next);
      _undeferAll();
    });
  }

  void _addBlankRow() {
    // From the FLUSHED list, not `widget.items`: the flush above commits the
    // ghost row the user just typed into, and `widget.onChanged` doesn't update
    // the props within the frame — so building from them discarded that row and
    // replaced it with a blank one (tab out of the last cell within the 250 ms
    // debounce and the line you just entered vanished).
    final next = List<LineItem>.from(_flushAll())..add(widget.newItemFactory());
    _emit(next);
    // Focus the new row's product cell after the frame settles.
    final newIndex = next.length - 1;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (newIndex < _rows.length) _rows[newIndex].focusProduct();
    });
  }

  /// On from the Item cell once its product or name is in: to the
  /// description while the line has none, else to the quantity — what is left
  /// to enter on a line a product just filled (invoiceninja/app#236). Only a
  /// cell the company's columns draw; another's node is in no tree to take
  /// focus.
  void _focusAfterItem(int index) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || index >= _rows.length) return;
      final row = _rows[index];
      bool draws(LineItemTableColumnKind kind) =>
          _config.desktopColumns.any((c) => c.kind == kind);
      final description = draws(LineItemTableColumnKind.description);
      if (description && row.notes.text.trim().isEmpty) {
        row.notesFocus.requestFocus();
      } else if (draws(LineItemTableColumnKind.quantity)) {
        _focusAndSelect(row.quantityFocus, row.quantity);
      } else if (description) {
        row.notesFocus.requestFocus();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Enter in a row's last typing cell: the next line's Item cell — the
  /// trailing "add an item" row after the last line. In a blank ghost row, its
  /// own; a table that takes no new rows has nowhere further to go.
  void _focusNextRow(int index) {
    _flushAll();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (index + 1 < _items.length ||
          (widget.allowNewRows && index + 1 < _rows.length)) {
        _rows[index + 1].focusProduct();
      } else if (widget.allowNewRows && index < _rows.length) {
        _rows[index].focusProduct();
      } else {
        FocusManager.instance.primaryFocus?.unfocus();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _remove(int index) {
    if (index >= _items.length) return;
    final next = List<LineItem>.from(_items)..removeAt(index);
    // Carry the positional `_RowState` with its line item — the same rule
    // `_move` documents below, and for a sharper reason here: `_syncRows`
    // refuses to reseed a FOCUSED field, so a caret parked in a row below the
    // mutation kept its old text while the data shifted under it, and
    // `_commitPending` (which pairs `_rows[i]` with `items[i]` positionally)
    // then wrote that text onto the wrong item — or, for a removal, promoted it
    // into the ghost slot and appended it as a duplicate line on Save.
    _rows.removeAt(index).dispose();
    _emit(next);
  }

  /// Hand this row to the host's "Create Task" flow.
  ///
  /// Reads the row's LIVE item, not `widget.items[index]`: text cells commit on
  /// a 250 ms debounce, so the props still hold pre-keystroke text — and the
  /// description the user just typed is the whole point of the seed. Flushing
  /// alone isn't enough either, because `widget.onChanged` doesn't update
  /// `widget.items` within the frame. (`_clone` below reads the stale props and
  /// has the same latent bug; don't copy it.)
  void _createTask(int index) {
    final handler = widget.onCreateTaskFromLineItem;
    if (handler == null || index >= _items.length) return;
    // Also pushes the pending edit onto the draft, so the document keeps it.
    final flushed = _flushAll();
    if (index >= flushed.length) return;
    handler(_rows[index].buildItem(flushed[index], useComma: _useComma));
  }

  void _clone(int index) {
    // Read the row's LIVE item like `_createTask` does, so a description the
    // user typed within the debounce window is cloned rather than the stale
    // props value. (This is the "same latent bug" `_createTask` warns about.)
    final next = List<LineItem>.from(_flushAll());
    if (index >= next.length) return;
    // A copy of a billed task / expense line is not that task or expense —
    // two lines claiming one task double-bills it. Drop the links and keep the
    // type, so an hourly copy stays hourly (admin-portal's
    // `InvoiceItemEntity.clone`). An expense line is `standard` + `expenseId`
    // (`expenseInvoiceLineItem`), so losing the link would turn its copy into
    // a product line and move it out of the Expenses tab it was cloned in;
    // type 6 keeps it there, and the server prints type 6 in the same product
    // table as its source. A task-linked row gets no such stamp: its type
    // decides the PDF table, and the copy must print where its source does.
    final source = next[index];
    next.insert(
      index + 1,
      source.copyWith(
        taskId: null,
        expenseId: null,
        typeId: (source.expenseId ?? '').isNotEmpty
            ? LineItemType.expense
            : source.typeId,
      ),
    );
    // See `_remove` for why the `_RowState` has to move too.
    _rows.insert(index + 1, _RowState());
    _emit(next);
  }

  /// Flip a row's optional flag (quotes). Reads the LIVE items like [_clone],
  /// so text typed inside the debounce window survives the toggle.
  void _toggleOptional(int index) {
    final next = List<LineItem>.from(_flushAll());
    if (index >= next.length) return;
    next[index] = next[index].copyWith(isOptional: !next[index].isOptional);
    _emit(next);
  }

  void _insertBelow(int index) {
    final next = List<LineItem>.from(_flushAll());
    if (index >= next.length) return;
    next.insert(index + 1, widget.newItemFactory());
    // See `_remove` for why the `_RowState` has to move too.
    _rows.insert(index + 1, _RowState());
    _emit(next);
  }

  void _move(int from, int to) {
    final base = _items;
    if (from >= base.length) return;
    if (to < 0 || to >= base.length) return;
    if (from == to) return;
    final next = List<LineItem>.from(base);
    final row = next.removeAt(from);
    next.insert(to, row);
    // Keep the positional _RowState (key, controllers, autocomplete overlay)
    // bound to its line item across the reorder. Without this the ValueKey
    // and GlobalKey-bearing subtree stay fixed while the data shifts,
    // tripping ReorderableListView's _retakeInactiveElement assertion.
    final rowState = _rows.removeAt(from);
    _rows.insert(to, rowState);
    _emit(next);
  }

  /// Move to top ([toEnd] false) / bottom. Within the table first, so the
  /// row's `_RowState` stays bound to its line exactly as [_move] keeps it;
  /// then, on a per-kind tab, to that edge of the whole document.
  void _moveToEdge(int index, {required bool toEnd}) {
    final moves = widget.documentMoves;
    if (moves == null) {
      _move(index, toEnd ? _items.length - 1 : 0);
      return;
    }
    final next = List<LineItem>.from(_flushAll());
    if (index >= next.length) return;
    final to = toEnd ? next.length - 1 : 0;
    if (index != to) {
      next.insert(to, next.removeAt(index));
      _rows.insert(to, _rows.removeAt(index));
    }
    // As [_emit], but the document places the line, not the merge-back.
    _emitted = next;
    _suppressSync = true;
    moves.move(next, to, from: index, toEnd: toEnd);
    _suppressSync = false;
    setState(() {
      _syncRows(next);
      _undeferAll();
    });
  }

  /// More Fields: the line's full editor — the dialog a phone's card opens —
  /// for what the table doesn't show: a custom field this device hides, a
  /// column the company's Invoice Design list leaves out (invoiceninja/app#216).
  Future<void> _editInDialog(int index) async {
    final items = _flushAll();
    if (index >= items.length) return;
    await editLineItemAt(
      context,
      companyId: widget.companyId,
      items: items,
      index: index,
      // Unnarrowed by the hidden custom fields: the dialog shows them all.
      config: widget.config,
      onChanged: (next) {
        if (!mounted) return;
        // Removed there, the rows below move up: theirs is no line to show.
        if (next.length == items.length) _rows[index].show(next[index]);
        _emit(next);
      },
      allowOptional: widget.allowOptionalLines || items[index].isOptional,
    );
  }

  Future<void> _pickPastPrice(int index) async {
    final items = _flushAll();
    if (index >= items.length) return;
    final line = items[index];
    final price = await PastPricesScope.read(
      context,
    )?.pick(context, line.productKey);
    if (price == null || !mounted) return;
    final next = List<LineItem>.from(_flushAll());
    // The same row, still that product: the lines can change behind a dialog.
    if (index >= next.length || next[index].productKey != line.productKey) {
      return;
    }
    next[index] = next[index].copyWith(cost: price);
    _rows[index].show(next[index]);
    _emit(next);
  }

  void _onReorder(int oldIndex, int newIndex) {
    // Skip reorders dragging the synthetic trailing row itself.
    if (oldIndex >= _items.length) return;
    var adjusted = newIndex;
    // Drops past the last real row land on the last real position
    // rather than no-op'ing — the visible animation otherwise snaps
    // back, which feels broken.
    if (adjusted >= _items.length) {
      adjusted = _items.length - 1;
    }
    _move(oldIndex, adjusted);
  }

  /// Static, read-only snapshot of the row at [index], used as the drag
  /// proxy instead of the live editable subtree (which carries
  /// RawAutocomplete overlays/GlobalKeys that must not be duplicated). The
  /// column layout mirrors `_RowStateW.build` so the floating proxy lines
  /// up with the table underneath.
  Widget _dragSnapshot(BuildContext context, int index, InTheme tokens) {
    final item = (index >= 0 && index < _items.length) ? _items[index] : null;

    String dec(Decimal v) {
      if (v == Decimal.zero) return '';
      final raw = v.toString();
      return _useComma ? raw.replaceAll('.', ',') : raw;
    }

    String taxLabel(String name, Decimal rate) =>
        (item == null || name.isEmpty) ? '' : '$name ${dec(rate)}%';
    // A category line's row shows its category, not rates — and so does its
    // proxy, or the row would change what it says while it is dragged.
    final categoryKey =
        item != null &&
            _config.useTaxCategories &&
            !taxCategoryKeepsManualRates(item.savedTaxCategoryId)
        ? kProductTaxCategories[item.savedTaxCategoryId]
        : null;
    String taxText(int slot) {
      if (categoryKey != null) return slot == 1 ? context.tr(categoryKey) : '';
      return taxLabel(
        item == null ? '' : _taxNameOf(item, slot),
        item == null ? Decimal.zero : _taxRateOf(item, slot),
      );
    }

    String money(Decimal? value) => value == null || value == Decimal.zero
        ? '—'
        : (_formatter?.money(
                value,
                zeroIsNull: true,
                currencyId: widget.currencyId,
              ) ??
              value.toString());
    final amounts = item == null ? null : _lineAmountsCalc()?.of(item);

    Widget cell(
      LineItemTableColumn column,
      String text, {
      AlignmentGeometry align = AlignmentDirectional.centerEnd,
      int maxLines = 1,
    }) {
      return Expanded(
        flex: _columnFlex(_config, column),
        child: Padding(
          padding: const EdgeInsetsDirectional.only(end: _kCellPadH),
          child: Align(
            alignment: align,
            child: Text(
              text,
              maxLines: maxLines,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: tokens.ink, fontSize: 13),
            ),
          ),
        ),
      );
    }

    Widget moneyCell(LineItemTableColumn column, String text) => Expanded(
      flex: _columnFlex(_config, column),
      child: Align(
        alignment: AlignmentDirectional.centerEnd,
        child: LtrText(
          text,
          style: moneyTextStyle(color: tokens.ink, fontSize: 13),
        ),
      ),
    );

    Widget? snapshotOf(LineItemTableColumn column) {
      switch (column.kind) {
        case LineItemTableColumnKind.item:
          return cell(
            column,
            item?.productKey ?? '',
            align: AlignmentDirectional.centerStart,
          );
        case LineItemTableColumnKind.description:
          // The proxy is forced to the dragged row's size, so a tall
          // description shows its lines rather than one centred line.
          return cell(
            column,
            item?.notes ?? '',
            align: AlignmentDirectional.centerStart,
            maxLines: _kDescriptionMaxLines,
          );
        case LineItemTableColumnKind.custom:
          final custom = _customFieldOf(_config, column);
          if (custom == null) return null;
          return SizedBox(
            width: _customColumnWidth(custom.field),
            child: Padding(
              padding: const EdgeInsetsDirectional.only(end: _kCellPadH),
              child: Text(
                item == null
                    ? ''
                    : displayCustomFieldValue(
                        type: custom.field.type,
                        value: lineItemCustomValue(item, custom.slot),
                        yes: context.tr('yes'),
                        no: context.tr('no'),
                        formatter: _formatter,
                      ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: tokens.ink, fontSize: 13),
              ),
            ),
          );
        case LineItemTableColumnKind.unitCost:
          return cell(column, item == null ? '' : dec(item.cost));
        case LineItemTableColumnKind.quantity:
          return cell(column, item == null ? '' : dec(item.quantity));
        case LineItemTableColumnKind.discount:
          return cell(column, item == null ? '' : dec(item.discount));
        case LineItemTableColumnKind.tax:
          return cell(column, taxText(column.slot));
        case LineItemTableColumnKind.taxAmount:
          return moneyCell(column, money(amounts?.taxAmount));
        case LineItemTableColumnKind.grossLineTotal:
          return moneyCell(column, money(amounts?.grossLineTotal));
        case LineItemTableColumnKind.lineTotal:
          return moneyCell(
            column,
            money(
              item == null
                  ? null
                  : computeLineTotal(
                      item,
                      isAmountDiscount: _isAmountDiscount,
                      precision:
                          _formatter?.precisionFor(
                            currencyId: widget.currencyId,
                          ) ??
                          2,
                    ),
            ),
          );
      }
    }

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: InSpacing.lg(context),
        vertical: _kRowVerticalPad,
      ),
      color: tokens.surface,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: _kRowContentHeight),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Icon(Icons.drag_indicator, color: tokens.ink3, size: 20),
            const SizedBox(width: _kDragColWidth - 20),
            for (final column in _config.desktopColumns) ?snapshotOf(column),
            const SizedBox(width: _kTrailingColWidth),
          ],
        ),
      ),
    );
  }

  /// Whether a line's discount is an amount rather than a percentage: the
  /// document's setting, which every Line Total is read with.
  bool get _isAmountDiscount => widget.totalsInput?.isAmountDiscount ?? false;

  /// The per-line Tax Amount / Gross Line Total, when the table draws either
  /// — null otherwise, so a table without them does none of the math.
  _LineAmountsCalc? _lineAmountsCalc() {
    final needed = _config.desktopColumns.any(
      (c) =>
          c.kind == LineItemTableColumnKind.taxAmount ||
          c.kind == LineItemTableColumnKind.grossLineTotal,
    );
    if (!needed) return null;
    final input =
        widget.totalsInput ??
        BillingTotalsInput(
          lineItems: [
            for (final item in _items)
              if (!item.isOptional) item,
          ],
          discount: Decimal.zero,
          isAmountDiscount: false,
          usesInclusiveTaxes: false,
        );
    final precision =
        _formatter?.precisionFor(currencyId: widget.currencyId) ?? 2;
    return _LineAmountsCalc(input, precision);
  }

  /// Cached, not built in `build`: `watchCompany` returns a fresh stream per
  /// call, and this table rebuilds on every VM notification — so a per-build
  /// stream restarted the Drift query each time. Same fix as
  /// `InvoiceDesignPreviewPane`, which documents the trap.
  late Stream<Company?> _companyStream = context
      .read<Services>()
      .company
      .watchCompany(widget.companyId);

  /// [LineItemTableDesktop.config] less the custom-field columns this device
  /// hides for the company's table (`LineItemHiddenColumnsController`). The
  /// table draws and lays out from this; [LineItemColumnConfig.customFields]
  /// stays whole, for the header's menu.
  LineItemColumnConfig get _config => widget.config.hidingCustomSlots(
    context.read<Services>().lineItemHiddenColumns.hiddenSlots(
      widget.companyId,
      task: widget.config.isTaskTable,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final services = context.read<Services>();
    // Always in the tree, so a toggle in the header's menu rebuilds the table
    // without re-parenting it.
    //
    // The `Listener` and the `Focus` are always there too, placeholders or
    // not: a pointer or focus arriving in the table, or a key pressed in it,
    // draws every row still a placeholder first (`_mountDeferredRows`).
    return Listener(
      onPointerDown: (_) => _mountDeferredRows(),
      child: Focus(
        focusNode: _tableFocus,
        onFocusChange: (focused) {
          if (focused) _mountDeferredRows();
        },
        onKeyEvent: _onTableKey,
        child: ListenableBuilder(
          listenable: services.lineItemHiddenColumns,
          builder: (context, _) => _buildTable(context, tokens, services),
        ),
      ),
    );
  }

  Widget _buildTable(BuildContext context, InTheme tokens, Services services) {
    return StreamBuilder<Company?>(
      stream: _companyStream,
      builder: (context, snapshot) {
        final company = snapshot.data;
        // Find in line items, on the editor (docs/find-in-line-items.md): each
        // row is wrapped in a marker that tints it while its line matches.
        // Every row, the ghost one too, whenever the editor has a find — a
        // wrapper that came and went would remount the row under its field.
        final find = LineItemFindScope.maybeOf(context);
        _listenToFind(find);
        final findRows = LineItemFindRows.of(context);
        Widget marked(_RowState row, int index, bool isGhost, Widget built) {
          if (find == null) return built;
          return LineItemFindRowMarker(
            key: ValueKey(row.id),
            controller: find,
            row: isGhost ? -1 : draftIndexFor(findRows, index),
            builder: (context, mark) => _FindRowTint(mark: mark, child: built),
          );
        }

        // The ghost row stays in `_rows` either way — `_commitPending` pairs
        // rows with items by position — but a table that takes no new rows
        // doesn't render it.
        final itemCount = widget.allowNewRows ? _rows.length : _items.length;
        // Once per build, and only when the columns include Tax Amount or
        // Gross Line Total: a line's tax reads the document's subtotal.
        final amountsCalc = _lineAmountsCalc();
        final placeholderHeight = _hasDeferredRows
            ? _placeholderHeights(context)
            : null;
        final placeholderSlots = placeholderHeight == null
            ? null
            : _placeholderSlots();
        if (placeholderHeight != null) _queueStage();
        // Flat, title-less card matching the React / old-Flutter
        // references: hairline border, no header, no shadow.
        return Container(
          decoration: BoxDecoration(
            color: tokens.surface,
            borderRadius: BorderRadius.circular(InRadii.r3),
            border: Border.all(color: tokens.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              _SidewaysScrollWhenNarrow(
                minWidth: _minTableWidth(context, _config),
                fadeColor: tokens.surface,
                child: Column(
                  children: [
                    _ColumnHeader(
                      config: _config,
                      hiddenCustomSlots: services.lineItemHiddenColumns
                          .hiddenSlots(
                            widget.companyId,
                            task: widget.config.isTaskTable,
                          ),
                      onCustomHidden: (slot, hidden) {
                        _flushAll();
                        services.lineItemHiddenColumns.setHidden(
                          widget.companyId,
                          task: widget.config.isTaskTable,
                          slot: slot,
                          hidden: hidden,
                        );
                      },
                      onOpenSettings: _openColumnsSettings(context),
                    ),
                    Divider(height: 1, color: tokens.border),
                    ReorderEdgeAutoScroll(
                      builder: (_, scroll) => ReorderableListView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        buildDefaultDragHandles: false,
                        itemCount: itemCount,
                        onReorderItem: _onReorder,
                        onReorderEnd: scroll.end,
                        onReorderStart: (index) {
                          scroll.start(index);
                          // Close any open product/tax dropdown before the drag
                          // so it doesn't float over the proxy. This is the
                          // normal supported focus-loss path (RawAutocomplete
                          // hides its overlay via its own lifecycle) — no
                          // re-entrant widget swap.
                          FocusManager.instance.primaryFocus?.unfocus();
                        },
                        proxyDecorator: (child, index, animation) {
                          // Deliberately ignore `child` (the live, autocomplete-
                          // bearing row subtree). ReorderableListView would
                          // otherwise inflate it a second time into the drag
                          // overlay while it still exists in the list, duplicating
                          // RawAutocomplete's internal Overlay/GlobalKey and
                          // tripping `_retakeInactiveElement`. A self-contained
                          // static snapshot has no overlay/GlobalKey, so no
                          // duplication is possible. (The original row renders as
                          // a SizedBox while dragging — see Flutter
                          // reorderable_list.dart _ReorderableItem.build.)
                          return AnimatedBuilder(
                            animation: animation,
                            builder: (context, _) {
                              final t = Curves.easeInOut.transform(
                                animation.value,
                              );
                              return Material(
                                elevation: lerpDouble(0, 6, t)!,
                                color: tokens.surface,
                                shadowColor: Colors.black26,
                                borderRadius: BorderRadius.circular(InRadii.r2),
                                child: _dragSnapshot(context, index, tokens),
                              );
                            },
                          );
                        },
                        itemBuilder: (context, index) {
                          // `_items`, not the props: `_emit` reconciles `_rows`
                          // (which drives `itemCount`) against the list it just
                          // emitted, and the parent's rebuild lands a frame later.
                          // Reading the props here left the two disagreeing for
                          // that frame, so a just-promoted row rendered as the
                          // ghost — wrong `current`, suppressed row errors and an
                          // off-by-one `lastRealIndex`.
                          final items = _items;
                          final isGhost = index >= items.length;
                          final row = _rows[index];
                          if (row.deferred && !isGhost) {
                            return marked(
                              row,
                              index,
                              isGhost,
                              _DeferredRow(
                                key: ValueKey(row.id),
                                height:
                                    placeholderHeight!(items[index]) -
                                    (index == itemCount - 1 ? 1 : 0),
                                isLast: index == itemCount - 1,
                                slots: placeholderSlots!,
                                index: index,
                                lines: _noteLines(items[index].notes),
                                onPressed: (at) => _pressedPlaceholder(row, at),
                              ),
                            );
                          }
                          final current = isGhost
                              ? widget.newItemFactory()
                              : items[index];
                          final errors = isGhost
                              ? null
                              : widget.rowErrors?[index];
                          // A row is rebuilt only when something it shows — or
                          // a value its callbacks below capture — has changed.
                          // Every VM notification rebuilds this table, and before
                          // this one keystroke's commit rebuilt all fifty rows of
                          // a fifty-line invoice to change one
                          // (docs/performance-tracking.md, the
                          // `screens.invoice_edit_typing` benchmark).
                          final inputs = _RowInputs(
                            index: index,
                            // The last RENDERED row: with no ghost row under it,
                            // the last item's own bottom border would double the
                            // divider below the list.
                            isLast: index == itemCount - 1,
                            isGhost: isGhost,
                            lastRealIndex: items.length - 1,
                            allowNewRows: widget.allowNewRows,
                            config: _config,
                            companyId: widget.companyId,
                            company: company,
                            showStockQuantity: widget.showStockQuantity,
                            vendorDoc: widget.vendorDoc,
                            useComma: _useComma,
                            formatter: _formatter,
                            currencyId: widget.currencyId,
                            currentItem: current,
                            errors: errors,
                            isAmountDiscount: _isAmountDiscount,
                            amounts: isGhost ? null : amountsCalc?.of(current),
                            canCreateTask:
                                !isGhost &&
                                widget.onCreateTaskFromLineItem != null &&
                                (current.taskId ?? '').isEmpty,
                            // A line already optional keeps the toggle on any
                            // document, so a flag that arrived some other way
                            // (a clone, the API) can still be cleared.
                            canToggleOptional:
                                !isGhost &&
                                (widget.allowOptionalLines ||
                                    current.isOptional),
                            // In the inputs, not derived in the row: on a
                            // per-kind tab they read the whole document, which
                            // can change while this table's lines don't.
                            canMoveTop:
                                !isGhost &&
                                (index > 0 ||
                                    !(widget.documentMoves?.isFirst(index) ??
                                        true)),
                            canMoveBottom:
                                !isGhost &&
                                (index < items.length - 1 ||
                                    !(widget.documentMoves?.isLast(index) ??
                                        true)),
                          );
                          final cached = row.built;
                          if (cached != null && cached.inputs == inputs) {
                            return marked(row, index, isGhost, cached.widget);
                          }
                          final built = _Row(
                            key: ValueKey(row.id),
                            index: index,
                            isLast: inputs.isLast,
                            isGhost: isGhost,
                            lastRealIndex: inputs.lastRealIndex,
                            allowNewRows: inputs.allowNewRows,
                            config: _config,
                            companyId: widget.companyId,
                            company: company,
                            showStockQuantity: widget.showStockQuantity,
                            vendorDoc: widget.vendorDoc,
                            useComma: _useComma,
                            formatter: _formatter,
                            currencyId: widget.currencyId,
                            row: row,
                            currentItem: current,
                            errors: errors,
                            isAmountDiscount: inputs.isAmountDiscount,
                            amounts: inputs.amounts,
                            services: services,
                            onCellCommit: (next) {
                              if (isGhost && next.isBlank) return;
                              _applyRow(index, next);
                            },
                            onProductSelected: (product) {
                              final base = isGhost
                                  ? widget.newItemFactory()
                                  : items[index];
                              final merged = (company?.fillProducts ?? false)
                                  ? _mergeProductInto(
                                      base,
                                      product,
                                      company: company,
                                      conversionRate:
                                          widget.productConversionRate,
                                      partyTaxExempt: widget.partyTaxExempt,
                                      vendorDoc: widget.vendorDoc,
                                      allowOptional: widget.allowOptionalLines,
                                    )
                                  : base.copyWith(
                                      productKey: product.productKey,
                                    );
                              _applyRow(index, merged);
                              _focusAfterItem(index);
                            },
                            onEnterFromItem: () => _focusAfterItem(index),
                            onEnterFromLastCell: () => _focusNextRow(index),
                            onCreateProduct: (query) async {
                              // The same few fields the Add-items picker asks
                              // for (beta feedback): a key-only create left a
                              // $0 line here and a priceless product in the
                              // catalog, to be fixed up on the product screen.
                              final draft = await showQuickProductDialog(
                                context,
                                initialKey: query,
                                companyId: widget.companyId,
                                useCommaAsDecimalPlace: _useComma,
                                vendorDoc: widget.vendorDoc,
                              );
                              if (!context.mounted) return;
                              if (draft == null) {
                                // Cancelled: back in the cell, text as typed.
                                if (index < _rows.length) {
                                  _rows[index].productFocus.requestFocus();
                                }
                                return;
                              }
                              try {
                                final created = (await services.products.create(
                                  companyId: widget.companyId,
                                  draft: draft,
                                )).entity;
                                if (!context.mounted) return;
                                final base = isGhost
                                    ? widget.newItemFactory()
                                    : items[index];
                                _applyRow(
                                  index,
                                  (company?.fillProducts ?? false)
                                      ? _mergeProductInto(
                                          base,
                                          created,
                                          company: company,
                                          conversionRate:
                                              widget.productConversionRate,
                                          partyTaxExempt: widget.partyTaxExempt,
                                          vendorDoc: widget.vendorDoc,
                                          allowOptional:
                                              widget.allowOptionalLines,
                                        )
                                      : base.copyWith(
                                          productKey: created.productKey,
                                        ),
                                );
                              } catch (e) {
                                if (!context.mounted) return;
                                Notify.error(
                                  context,
                                  context.tr('could_not_save'),
                                  error: e,
                                );
                              }
                            },
                            onMenuAction: (action) {
                              switch (action) {
                                case _RowAction.moreFields:
                                  unawaited(_editInDialog(index));
                                case _RowAction.pastPrices:
                                  unawaited(_pickPastPrice(index));
                                case _RowAction.createTask:
                                  _createTask(index);
                                case _RowAction.clone:
                                  _clone(index);
                                case _RowAction.toggleOptional:
                                  _toggleOptional(index);
                                case _RowAction.insertBelow:
                                  _insertBelow(index);
                                case _RowAction.moveUp:
                                  _move(index, index - 1);
                                case _RowAction.moveDown:
                                  _move(index, index + 1);
                                case _RowAction.moveTop:
                                  _moveToEdge(index, toEnd: false);
                                case _RowAction.moveBottom:
                                  _moveToEdge(index, toEnd: true);
                                case _RowAction.remove:
                                  _remove(index);
                              }
                            },
                            // A row that already IS a task can't be scheduled
                            // again. Deliberately NOT gated on `isBlank`: that
                            // reads the debounce-stale props and would hide the
                            // action from the row the user just typed into.
                            // `!isGhost` is belt-and-braces — the menu isn't
                            // rendered for the ghost row and its right-click is
                            // disabled — but `_createTask` would no-op on it, so
                            // keep the intent local rather than load-bearing at a
                            // distance.
                            canCreateTask: inputs.canCreateTask,
                            canToggleOptional: inputs.canToggleOptional,
                            canMoveTop: inputs.canMoveTop,
                            canMoveBottom: inputs.canMoveBottom,
                            onTabFromLastCell: () {
                              if (isGhost) {
                                _addBlankRow();
                              } else if (index == items.length - 1 &&
                                  items.last.isBlank == false) {
                                // Falling through into the ghost row — its
                                // first cell receives focus naturally. No-op.
                              }
                            },
                          );
                          row.built = _BuiltRow(inputs, built);
                          return marked(row, index, isGhost, built);
                        },
                      ),
                    ),
                    Divider(height: 1, color: tokens.border),
                    // The redundant "+ Add item" button was removed — the
                    // synthetic trailing ghost row promotes itself on first
                    // keystroke, Tab from the last cell adds another row,
                    // and bulk adds go through the items-section FAB →
                    // line-item picker. `_addBlankRow` survives because
                    // it's still called by `onTabFromLastCell`. Where
                    // `allowNewRows` is false (the billing-doc Expenses tab)
                    // there is no ghost row, so the picker is the only way
                    // in.
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Merge a picked product into a row's line item. Delegates to the shared
/// [lineItemFromProduct] so the inline desktop path matches the picker and
/// React: unit price = the product's sale `price`, or its cost on a
/// [vendorDoc] (converted to the client's
/// currency when [conversionRate] is set), quantity per the company's
/// `enable_product_quantity` / `default_quantity` toggles.
LineItem _mergeProductInto(
  LineItem base,
  Product product, {
  required Company? company,
  required Decimal? conversionRate,
  required bool partyTaxExempt,
  required bool vendorDoc,
  required bool allowOptional,
}) => lineItemFromProduct(
  product,
  base: base,
  enableProductQuantity: company?.enableProductQuantity ?? false,
  defaultQuantity: company?.defaultQuantity ?? false,
  conversionRate: conversionRate,
  company: company,
  partyTaxExempt: partyTaxExempt,
  vendorDoc: vendorDoc,
  allowOptional: allowOptional,
);

/// A column's slot in a placeholder row, laid out as the drawn row lays it
/// out: [flex] for a flex column (`_columnFlex`), [width] for a custom
/// field's fixed one (`_customColumnWidth`). [end] puts the bar at the
/// cell's end, as a number sits; [description] gives it a bar per line.
typedef _PlaceholderSlot = ({
  int flex,
  double? width,
  bool end,
  bool description,
});

/// A row the staged mount has not reached yet (see [_firstRows]): the
/// row's height (`_LineItemTableDesktopState._placeholderHeights`), its
/// divider, and a faint bar in each cell, where the row's values will be —
/// the list skeleton's bars (`EntityListSkeleton`): `surfaceAlt`, 12 px,
/// static. Nothing animates, so there is nothing for reduced motion to stop,
/// and no frame is asked for while it waits.
///
/// Out of the semantics tree: it is gone a few frames after it is drawn, and
/// a "loading" label on each of up to forty rows would be read out as many
/// times.
class _DeferredRow extends StatelessWidget {
  const _DeferredRow({
    super.key,
    required this.height,
    required this.isLast,
    required this.slots,
    required this.index,
    required this.lines,
    required this.onPressed,
  });

  final double height;
  final bool isLast;

  /// The table's columns, in its order (`_placeholderSlots`).
  final List<_PlaceholderSlot> slots;

  /// The row's position, which varies its bars' widths as real values vary.
  final int index;

  /// The description's lines (`_noteLines`): a bar for each that fits.
  final int lines;

  /// A press on the placeholder, where it landed — so the row drawn in its
  /// place can take the press's focus rather than drop it.
  final ValueChanged<Offset> onPressed;

  /// The bars' widths, as fractions of the cell, so neighbouring rows differ
  /// the way real names and numbers do.
  static const List<double> _widths = [0.72, 0.6, 0.66, 0.54, 0.68, 0.58];

  /// A bar's height and the gap between a description's bars: one 17 px
  /// description line each ([_kDescriptionLineHeight]).
  static const double _barHeight = 12;
  static const double _barGap = _kDescriptionLineHeight - _barHeight;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    Widget bar(double widthFactor) => FractionallySizedBox(
      widthFactor: widthFactor,
      child: Container(
        height: _barHeight,
        decoration: BoxDecoration(
          color: t.surfaceAlt,
          borderRadius: BorderRadius.circular(InRadii.r1),
        ),
      ),
    );
    // As many of the description's lines as the row's content box holds — a
    // placeholder's height is foreseen, and a bar too many would overflow it.
    final fit =
        ((height - 1 - 2 * _kRowVerticalPad + _barGap) /
                _kDescriptionLineHeight)
            .floor()
            .clamp(1, lines);
    Widget cell(int n, _PlaceholderSlot slot) {
      final w = _widths[(index + n) % _widths.length];
      final content = Padding(
        padding: const EdgeInsetsDirectional.only(end: _kCellPadH),
        child: Align(
          alignment: slot.end
              ? AlignmentDirectional.centerEnd
              : AlignmentDirectional.centerStart,
          child: slot.description && fit > 1
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var line = 0; line < fit; line++) ...[
                      if (line > 0) const SizedBox(height: _barGap),
                      bar(_widths[(index + n + line) % _widths.length]),
                    ],
                  ],
                )
              : bar(w),
        ),
      );
      final width = slot.width;
      return width == null
          ? Expanded(flex: slot.flex, child: content)
          : SizedBox(width: width, child: content);
    }

    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (event) => onPressed(event.position),
      child: ExcludeSemantics(
        // The height is the whole row's; the border's pixel and the padding
        // are inside it.
        child: Container(
          height: height,
          padding: EdgeInsets.symmetric(horizontal: InSpacing.lg(context)),
          decoration: BoxDecoration(
            border: isLast ? null : Border(bottom: BorderSide(color: t.border)),
          ),
          child: Row(
            children: [
              const SizedBox(width: _kDragColWidth),
              for (final (n, slot) in slots.indexed) cell(n, slot),
              const SizedBox(width: _kTrailingColWidth),
            ],
          ),
        ),
      ),
    );
  }
}

/// The lines a description holds by its breaks — what the cell grows to,
/// wrapping aside — capped where the cell starts to scroll.
int _noteLines(String notes) =>
    ('\n'.allMatches(notes).length + 1).clamp(1, _kDescriptionMaxLines);

/// A row's find mark: the amber fill behind a line that matches, the accent
/// fill and outline on the current one. Both boxes are always there, so a
/// mark coming or going never changes the tree above the row's fields.
class _FindRowTint extends StatelessWidget {
  const _FindRowTint({required this.mark, required this.child});

  final LineItemFindMark mark;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: lineItemFindRowFill(tokens, mark, base: tokens.surface),
      ),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: mark == LineItemFindMark.current
              ? Border.all(color: tokens.accent, width: 2)
              : null,
        ),
        child: child,
      ),
    );
  }
}

/// Lays [child] out at [minWidth] and scrolls it sideways when the pane is
/// narrower; otherwise hands it the pane's width untouched.
///
/// React's table does the same. The alternative — dropping to the phone card
/// list — would mean the cards/table gate (and the Items-tab button that
/// follows it, `lineItemEditorShowsWideTable`) learning about the company's
/// custom fields, and an iPad in landscape losing the table the moment one
/// custom field exists. The fades say there is more toward the end, which is
/// where Line Total starts on a narrow pane.
class _SidewaysScrollWhenNarrow extends StatefulWidget {
  const _SidewaysScrollWhenNarrow({
    required this.minWidth,
    required this.fadeColor,
    required this.child,
  });

  final double minWidth;
  final Color fadeColor;
  final Widget child;

  @override
  State<_SidewaysScrollWhenNarrow> createState() =>
      _SidewaysScrollWhenNarrowState();
}

class _SidewaysScrollWhenNarrowState extends State<_SidewaysScrollWhenNarrow> {
  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final scrolls = constraints.maxWidth < widget.minWidth;
        // One shape whether or not it scrolls, so crossing the threshold — a
        // window resize, a custom field arriving with the company — never
        // re-parents [child] and tears down the rows' editors, focus and
        // pending debounced edits. Only the scroll extent changes.
        return InScrollbar(
          controller: _scroll,
          thumbVisibility: scrolls ? true : null,
          // Draggable everywhere. On Android it isn't by default, and there a
          // swipe that starts on a text cell is claimed by the field's own
          // drag-to-select, which leaves the thumb as the way across.
          interactive: true,
          child: ScrollEdgeFades(
            color: widget.fadeColor,
            child: SingleChildScrollView(
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              physics: scrolls ? null : const NeverScrollableScrollPhysics(),
              child: SizedBox(
                width: scrolls ? widget.minWidth : constraints.maxWidth,
                child: widget.child,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ColumnHeader extends StatelessWidget {
  const _ColumnHeader({
    required this.config,
    required this.hiddenCustomSlots,
    required this.onCustomHidden,
    this.onOpenSettings,
  });
  final LineItemColumnConfig config;

  /// The custom-field slots this device hides on this table.
  final Set<int> hiddenCustomSlots;

  /// Hide (true) or show a custom field's column — the menu's checkboxes.
  final void Function(int slot, bool hidden) onCustomHidden;

  /// Opens the Invoice Design tab the columns come from — null offers no
  /// entry (no company yet, or a user who can't change company settings).
  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final style = TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w600,
      color: tokens.ink3,
      letterSpacing: 0.4,
    );
    // `labelKey` first: a task table reads Service / Rate / Hours, and a
    // company's Custom Label for THAT word is the one that applies.
    String label(String key) => context.tr(config.labelKey(key));
    Widget cell(
      LineItemTableColumn column,
      String label, {
      AlignmentGeometry align = AlignmentDirectional.centerEnd,
    }) => Expanded(
      flex: _columnFlex(config, column),
      child: Align(
        alignment: align,
        // Start-aligned data cells inset their text by the field's
        // `contentPadding.horizontal` (`_kCellPadH`); match it so the
        // ITEM / DESCRIPTION headers sit directly over their columns.
        // End-aligned columns are left as-is (the prominent LINE
        // TOTAL already flushes with its data; nudging it would
        // desync it from the other end-flushed labels).
        child: Padding(
          padding: EdgeInsetsDirectional.only(
            start: align == AlignmentDirectional.centerStart ? _kCellPadH : 0,
          ),
          child: Text(label.toUpperCase(), style: style),
        ),
      ),
    );

    // The company's own words, verbatim — not a translation key and not a
    // Custom Label. One line: a user label in a fixed column would otherwise
    // wrap over two or three, so the full text is a tooltip.
    Widget customCell(LineItemCustomField custom) => SizedBox(
      key: ValueKey('custom_${custom.slot}'),
      width: _customColumnWidth(custom.field),
      child: Tooltip(
        message: custom.field.label,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(
            start: _kCellPadH,
            end: _kCellPadH,
          ),
          child: Text(
            custom.field.label.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: custom.field.type == kFieldTypeSwitch
                ? TextAlign.center
                : TextAlign.start,
            style: style,
          ),
        ),
      ),
    );

    Widget? headerFor(LineItemTableColumn column) {
      switch (column.kind) {
        // `context.tr` puts the company's Custom Labels first.
        case LineItemTableColumnKind.item:
          return cell(
            column,
            label('item'),
            align: AlignmentDirectional.centerStart,
          );
        case LineItemTableColumnKind.description:
          return cell(
            column,
            label('description'),
            align: AlignmentDirectional.centerStart,
          );
        case LineItemTableColumnKind.custom:
          final custom = _customFieldOf(config, column);
          return custom == null ? null : customCell(custom);
        case LineItemTableColumnKind.unitCost:
          return cell(column, label('unit_cost'));
        case LineItemTableColumnKind.quantity:
          return cell(column, label('quantity'));
        case LineItemTableColumnKind.discount:
          return cell(column, label('discount'));
        // Slots 2 and 3 exist whenever the company enables 2 or 3 item tax
        // rates (Settings → Tax Settings). The mobile edit dialog has always
        // honoured all three; the desktop table rendered only the first, so
        // a multi-rate company could enter one tax on a phone and not on a
        // desktop — the same invoice totalling differently by viewport.
        //
        // While the company calculates taxes, slot 1 holds the line's tax
        // category (rates only on an Override line), so it is headed so.
        case LineItemTableColumnKind.tax:
          return cell(
            column,
            config.useTaxCategories && column.slot == 1
                ? context.tr('tax_category')
                : config.taxColumnCount > 1
                ? '${label('tax')} ${column.slot}'
                : label('tax'),
          );
        case LineItemTableColumnKind.taxAmount:
          return cell(column, label('tax_amount'));
        case LineItemTableColumnKind.grossLineTotal:
          return cell(column, label('gross_line_total'));
        case LineItemTableColumnKind.lineTotal:
          return cell(column, label('line_total'));
      }
    }

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: InSpacing.lg(context),
        vertical: _kHeaderVerticalPad,
      ),
      child: Row(
        children: [
          const SizedBox(width: _kDragColWidth),
          for (final column in config.desktopColumns) ?headerFor(column),
          // Over the rows' ⋮: which columns show (docs/line-item-columns.md).
          SizedBox(
            width: _kTrailingColWidth,
            child: _ColumnsMenu(
              config: config,
              hiddenCustomSlots: hiddenCustomSlots,
              onCustomHidden: onCustomHidden,
              onOpenSettings: onOpenSettings,
            ),
          ),
        ],
      ),
    );
  }
}

/// The header's Edit Columns menu: a checkbox per custom field the company
/// defines — this device's choice of which the table shows, for everyone —
/// then, for an admin or owner, the Invoice Design tab the other columns come
/// from. Nothing at all when it would be empty.
class _ColumnsMenu extends StatelessWidget {
  const _ColumnsMenu({
    required this.config,
    required this.hiddenCustomSlots,
    required this.onCustomHidden,
    required this.onOpenSettings,
  });

  final LineItemColumnConfig config;
  final Set<int> hiddenCustomSlots;
  final void Function(int slot, bool hidden) onCustomHidden;
  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final customFields = config.customFields;
    final onOpenSettings = this.onOpenSettings;
    final section = config.columnsSection;
    if (customFields.isEmpty && onOpenSettings == null) {
      return const SizedBox.shrink();
    }
    final tokens = context.inTheme;
    return BackDismissibleMenuAnchor(
      consumeOutsideTap: true,
      menuChildren: [
        if (customFields.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 12, 4),
            child: Text(
              context.tr('custom_fields'),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: tokens.ink3,
              ),
            ),
          ),
          // The company's own words, as the column header shows them.
          for (final custom in customFields)
            CheckboxMenuButton(
              key: ValueKey('line_item_column_custom_${custom.slot}'),
              value: !hiddenCustomSlots.contains(custom.slot),
              closeOnActivate: false,
              onChanged: (shown) =>
                  onCustomHidden(custom.slot, !(shown ?? false)),
              child: Text(custom.field.label),
            ),
        ],
        if (onOpenSettings != null && section != null) ...[
          if (customFields.isNotEmpty) const Divider(height: 8),
          MenuItemButton(
            key: const ValueKey('line_item_columns_settings'),
            leadingIcon: const Icon(Icons.settings_outlined, size: 18),
            onPressed: onOpenSettings,
            child: Text(
              context.tr(
                kPdfVariableSections[section]?.titleKey ?? 'invoice_design',
              ),
            ),
          ),
        ],
      ],
      builder: (context, controller, _) => IconButton(
        key: const ValueKey('line_item_edit_columns'),
        tooltip: context.tr('edit_columns'),
        onPressed: () =>
            controller.isOpen ? controller.close() : controller.open(),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(
          width: _kTrailingColWidth,
          height: 28,
        ),
        style: const ButtonStyle(
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        icon: Icon(Icons.view_column_outlined, size: 18, color: tokens.ink3),
      ),
    );
  }
}

/// The line item's tax name / rate for a 1-based slot. Keeps the three
/// flat `taxName1..3` / `taxRate1..3` fields addressable by index so the row
/// can render `config.taxColumnCount` cells in a loop.
String _taxNameOf(LineItem item, int slot) => switch (slot) {
  1 => item.taxName1,
  2 => item.taxName2,
  _ => item.taxName3,
};

Decimal _taxRateOf(LineItem item, int slot) => switch (slot) {
  1 => item.taxRate1,
  2 => item.taxRate2,
  _ => item.taxRate3,
};

/// One line's Tax Amount and Gross Line Total, as the server stores them on
/// the line (`InvoiceItemSum::calcTaxes`): the line's share of the line taxes
/// ([computeLineTaxAmount], the tiers the totals card adds up), and the line
/// total plus that tax — or the line total alone with inclusive taxes, which
/// already hold it.
typedef _LineAmounts = ({Decimal taxAmount, Decimal grossLineTotal});

class _LineAmountsCalc {
  _LineAmountsCalc(this.input, this.precision)
    : subtotal = computeSubtotal(input, precision);

  final BillingTotalsInput input;
  final int precision;
  final Decimal subtotal;

  _LineAmounts of(LineItem item) {
    final tax = computeLineTaxAmount(
      item,
      input,
      precision,
      subtotal: subtotal,
    );
    final lineTotal = computeLineTotal(
      item,
      isAmountDiscount: input.isAmountDiscount,
      precision: precision,
    );
    return (
      taxAmount: tax,
      grossLineTotal: input.usesInclusiveTaxes
          ? lineTotal
          : (lineTotal + tax).round(scale: precision),
    );
  }
}

/// What a [_Row] was built from, and the widget it was built as.
class _BuiltRow {
  _BuiltRow(this.inputs, this.widget);

  final _RowInputs inputs;
  final _Row widget;
}

/// Everything that can differ between two builds of one row: the row's own
/// props, and the values the table's callbacks capture when it builds the row
/// (`index`, `isGhost`, the item, the company). Equal inputs mean the earlier
/// widget is still right, closures included.
///
/// What is deliberately absent:
///
/// - **The closures themselves** — new each build, so comparing them would
///   never match. They read everything else through the State at call time
///   (`widget.*`, `_items`, `_rows`), which is always current.
/// - **`services`** — one instance for the app's life.
/// - **Theme, locale, media query** — a row depends on those through its
///   context, and an inherited change marks it dirty on its own, reused
///   widget or not.
/// - **The cells' own data** — the tax cell watches the tax rates itself, and
///   the text controllers live on [_RowState] and notify their fields.
///
/// A prop added to [_Row] — or a local a callback starts capturing — belongs
/// here too, or a row keeps showing the old value until something else about
/// it changes.
@immutable
class _RowInputs {
  const _RowInputs({
    required this.index,
    required this.isLast,
    required this.isGhost,
    required this.lastRealIndex,
    required this.allowNewRows,
    required this.config,
    required this.companyId,
    required this.company,
    required this.showStockQuantity,
    required this.vendorDoc,
    required this.useComma,
    required this.formatter,
    required this.currencyId,
    required this.currentItem,
    required this.errors,
    required this.isAmountDiscount,
    required this.amounts,
    required this.canCreateTask,
    required this.canToggleOptional,
    required this.canMoveTop,
    required this.canMoveBottom,
  });

  final int index;
  final bool isLast;
  final bool isGhost;
  final int lastRealIndex;
  final bool allowNewRows;
  final LineItemColumnConfig config;
  final String companyId;
  final Company? company;
  final bool showStockQuantity;
  final bool vendorDoc;
  final bool useComma;
  final Formatter? formatter;
  final String? currencyId;
  final LineItem currentItem;
  final Map<String, String>? errors;
  final bool isAmountDiscount;
  final _LineAmounts? amounts;
  final bool canCreateTask;
  final bool canToggleOptional;
  final bool canMoveTop;
  final bool canMoveBottom;

  @override
  bool operator ==(Object other) =>
      other is _RowInputs &&
      other.index == index &&
      other.isLast == isLast &&
      other.isGhost == isGhost &&
      other.lastRealIndex == lastRealIndex &&
      other.allowNewRows == allowNewRows &&
      other.config == config &&
      other.companyId == companyId &&
      // By identity: a new company row from Drift is a new object, and the
      // row reads several of its fields.
      identical(other.company, company) &&
      other.showStockQuantity == showStockQuantity &&
      other.vendorDoc == vendorDoc &&
      other.useComma == useComma &&
      identical(other.formatter, formatter) &&
      other.currencyId == currencyId &&
      other.currentItem == currentItem &&
      mapEquals(other.errors, errors) &&
      other.isAmountDiscount == isAmountDiscount &&
      other.amounts == amounts &&
      other.canCreateTask == canCreateTask &&
      other.canToggleOptional == canToggleOptional &&
      other.canMoveTop == canMoveTop &&
      other.canMoveBottom == canMoveBottom;

  @override
  int get hashCode => Object.hash(index, isGhost, currentItem);
}

/// Per-row mutable state. Survives parent rebuilds so cursor position
/// stays put while typing.
/// A row's key, from a counter: two rows with one key put a line's row in the
/// other's place. `UniqueKey().toString()` is only twenty bits of a hash, so
/// rows of one long document could share it.
String _newRowId() => 'line_row_${_rowIds++}';
int _rowIds = 0;

/// [_newRowId], for the test that no two rows ever share one.
@visibleForTesting
String debugNewLineItemRowId() => _newRowId();

class _RowState {
  _RowState();

  /// The widget this row was last built as — handed back while its
  /// [_RowInputs] are unchanged (see the table's `itemBuilder`).
  _BuiltRow? built;

  /// Drawn as a placeholder until the staged mount reaches it — see
  /// [_firstRows]. The row's controllers exist and are seeded either way, so
  /// a flush or a save reads a placeholder's line exactly as it stands.
  bool deferred = false;

  /// This row's height when it was last laid out, and its description's
  /// lines then — what a placeholder for a line like it is drawn at.
  ({int lines, double height})? measured;

  /// The drawn row's element, while one is mounted — what
  /// `_measureDrawnRows` reads its size from.
  BuildContext? drawn;

  final String id = _newRowId();
  final TextEditingController product = TextEditingController();
  final TextEditingController notes = TextEditingController();
  final TextEditingController cost = TextEditingController();
  final TextEditingController quantity = TextEditingController();
  final TextEditingController discount = TextEditingController();

  /// The text-typed custom-field cells, by slot - 1. All four exist whatever
  /// the company defines, so a field added mid-edit has one to bind to; an
  /// unbound one is never written back (see [buildItem]).
  final List<TextEditingController> custom = List.generate(
    4,
    (_) => TextEditingController(),
  );
  final List<FocusNode> customFocus = List.generate(4, (_) => FocusNode());

  final FocusNode productFocus = FocusNode();
  final FocusNode notesFocus = FocusNode();
  final FocusNode costFocus = FocusNode();
  final FocusNode quantityFocus = FocusNode();
  final FocusNode discountFocus = FocusNode();

  /// Which of the price (0), quantity (1) and discount (2) cells [node] is,
  /// or null — the columns ↑ / ↓ move between (`_moveUpOrDown`).
  int? amountColumnOf(FocusNode node) {
    if (identical(node, costFocus)) return 0;
    if (identical(node, quantityFocus)) return 1;
    if (identical(node, discountFocus)) return 2;
    return null;
  }

  /// Focuses this row's price, quantity or discount cell with its value
  /// selected, if the cell is drawn.
  void focusAmount(int column) {
    final (focus, controller) = switch (column) {
      0 => (costFocus, cost),
      1 => (quantityFocus, quantity),
      _ => (discountFocus, discount),
    };
    if (focus.context == null) return;
    _focusAndSelect(focus, controller);
  }

  /// The row's text cells' focus, in the order the row draws them.
  Iterable<FocusNode> get cellFocusNodes => [
    productFocus,
    notesFocus,
    ...customFocus,
    costFocus,
    quantityFocus,
    discountFocus,
  ];

  Timer? _debounce;
  void Function()? _pendingFlush;

  // Track the values we last wrote *into* the controllers so external
  // syncs (e.g. autocomplete autofill) only rewrite when the parent value
  // genuinely changed — avoids stomping the user's cursor mid-type.
  String _seedProduct = '';
  String _seedNotes = '';
  String _seedCost = '';
  String _seedQty = '';
  String _seedDiscount = '';
  final List<String> _seedCustom = List.filled(4, '');

  /// Re-seed controllers when the parent's LineItem content changes
  /// (e.g. the user picked a product and we filled cost / notes).
  void syncFrom(LineItem item) {
    final product = item.productKey;
    if (product != _seedProduct && !productFocus.hasFocus) {
      this.product.text = product;
      _seedProduct = product;
    }
    final notes = item.notes;
    if (notes != _seedNotes && !notesFocus.hasFocus) {
      this.notes.text = notes;
      _seedNotes = notes;
    }
    final costText = _seedFor(item.cost);
    if (costText != _seedCost && !costFocus.hasFocus) {
      cost.text = costText;
      _seedCost = costText;
    }
    final qtyText = _seedFor(item.quantity);
    if (qtyText != _seedQty && !quantityFocus.hasFocus) {
      quantity.text = qtyText;
      _seedQty = qtyText;
    }
    final discText = _seedFor(item.discount);
    if (discText != _seedDiscount && !discountFocus.hasFocus) {
      discount.text = discText;
      _seedDiscount = discText;
    }
    for (var i = 0; i < 4; i++) {
      final value = lineItemCustomValue(item, i + 1);
      if (value == _seedCustom[i]) continue;
      if (!customFocus[i].hasFocus) {
        custom[i].text = value;
        _seedCustom[i] = value;
      } else if (custom[i].text == value) {
        // The focused cell's own commit landing. Advance the seed without
        // touching the text, or [buildItem] — which writes a custom value
        // only when its text differs from the seed — would read the user
        // clearing the cell back to the old seed as "no edit" and keep the
        // value they just deleted.
        _seedCustom[i] = value;
      }
    }
  }

  /// Puts [item] in the cells whatever they hold: the user chose it in a
  /// dialog. [syncFrom] leaves a cell alone while the line is as it last set
  /// it, so a price typed over and then chosen back was shown, and saved, as
  /// the one typed.
  void show(LineItem item) {
    product.text = _seedProduct = item.productKey;
    notes.text = _seedNotes = item.notes;
    cost.text = _seedCost = _seedFor(item.cost);
    quantity.text = _seedQty = _seedFor(item.quantity);
    discount.text = _seedDiscount = _seedFor(item.discount);
    for (var i = 0; i < 4; i++) {
      custom[i].text = _seedCustom[i] = lineItemCustomValue(item, i + 1);
    }
  }

  String _seedFor(Decimal d) => d == Decimal.zero ? '' : d.toString();

  /// Build a LineItem reflecting the current controller text. Used to
  /// commit the row on save / focus-out / explicit flush. The
  /// [useComma] flag honours the company's `use_comma_as_decimal_place`
  /// setting so EU users typing `1,50` produce 1.5 rather than 0.
  ///
  /// A custom value is written back only once its text differs from what was
  /// last seeded into it — i.e. the user typed in it. A switch / date /
  /// dropdown slot has no text cell, so its controller never diverges and the
  /// value it commits on its own can't be overwritten here by stale text; and
  /// no caller has to say which slots are text-typed. Untrimmed, unlike the
  /// product key: a stored value with a trailing space would otherwise never
  /// equal the item it came from, and every flush would re-dirty the document.
  LineItem buildItem(LineItem base, {bool useComma = false}) {
    var built = base.copyWith(
      productKey: product.text.trim(),
      notes: notes.text,
      cost:
          parseDecimal(cost.text, useCommaAsDecimalPlace: useComma) ??
          Decimal.zero,
      // An hourly row's Hours cell also takes a duration (`1:30`, `90m`); a
      // colon it can't read keeps the hours the row already had.
      quantity: base.typeId == LineItemType.task
          ? parseHoursInput(quantity.text, useCommaAsDecimalPlace: useComma) ??
                base.quantity
          : parseDecimal(quantity.text, useCommaAsDecimalPlace: useComma) ??
                Decimal.one,
      discount:
          parseDecimal(discount.text, useCommaAsDecimalPlace: useComma) ??
          Decimal.zero,
    );
    for (var i = 0; i < 4; i++) {
      final text = custom[i].text;
      if (text != _seedCustom[i]) {
        built = withLineItemCustomValue(built, i + 1, text);
      }
    }
    return built;
  }

  void scheduleCommit(VoidCallback commit) {
    _pendingFlush = commit;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      _pendingFlush?.call();
      _pendingFlush = null;
    });
  }

  void flush() {
    _debounce?.cancel();
    final pending = _pendingFlush;
    _pendingFlush = null;
    pending?.call();
  }

  void focusProduct() {
    productFocus.requestFocus();
    product.selection = TextSelection(
      baseOffset: 0,
      extentOffset: product.text.length,
    );
  }

  void dispose() {
    _debounce?.cancel();
    product.dispose();
    notes.dispose();
    cost.dispose();
    quantity.dispose();
    discount.dispose();
    for (final c in custom) {
      c.dispose();
    }
    for (final f in customFocus) {
      f.dispose();
    }
    productFocus.dispose();
    notesFocus.dispose();
    costFocus.dispose();
    quantityFocus.dispose();
    discountFocus.dispose();
  }
}

enum _RowAction {
  moreFields,
  pastPrices,
  createTask,
  clone,
  toggleOptional,
  insertBelow,
  moveUp,
  moveDown,
  moveTop,
  moveBottom,
  remove,
}

class _Row extends StatefulWidget {
  const _Row({
    super.key,
    required this.index,
    required this.isLast,
    required this.isGhost,
    required this.lastRealIndex,
    required this.allowNewRows,
    required this.config,
    required this.companyId,
    required this.company,
    required this.showStockQuantity,
    required this.vendorDoc,
    required this.useComma,
    required this.formatter,
    required this.currencyId,
    required this.row,
    required this.currentItem,
    required this.errors,
    required this.isAmountDiscount,
    required this.amounts,
    required this.services,
    required this.onCellCommit,
    required this.onProductSelected,
    required this.onCreateProduct,
    required this.onMenuAction,
    required this.onTabFromLastCell,
    required this.onEnterFromItem,
    required this.onEnterFromLastCell,
    required this.canCreateTask,
    required this.canToggleOptional,
    required this.canMoveTop,
    required this.canMoveBottom,
  });

  final int index;
  final bool isLast;
  final bool isGhost;
  final int lastRealIndex;

  /// False drops "Insert Below" from both row menus — see
  /// [LineItemTableDesktop.allowNewRows].
  final bool allowNewRows;
  final LineItemColumnConfig config;
  final String companyId;
  final Company? company;
  final bool showStockQuantity;
  final bool vendorDoc;
  final bool useComma;
  final Formatter? formatter;
  final String? currencyId;
  final _RowState row;
  final LineItem currentItem;
  final Map<String, String>? errors;

  /// Whether the line's discount is an amount rather than a percentage.
  final bool isAmountDiscount;

  /// This line's Tax Amount / Gross Line Total — null on the ghost row and
  /// when the columns include neither.
  final _LineAmounts? amounts;
  final Services services;
  final ValueChanged<LineItem> onCellCommit;
  final ValueChanged<Product> onProductSelected;
  final Future<void> Function(String) onCreateProduct;
  final ValueChanged<_RowAction> onMenuAction;
  final VoidCallback onTabFromLastCell;

  /// Enter in the Item cell with no product to pick.
  final VoidCallback onEnterFromItem;

  /// Enter in the last of the row's numeric cells.
  final VoidCallback onEnterFromLastCell;

  /// Whether this row can be scheduled as a task. False when the host wired no
  /// handler, and false for a row that already *is* a task.
  final bool canCreateTask;

  /// Offer the row's Optional toggle — see `_RowInputs.canToggleOptional`.
  final bool canToggleOptional;

  /// Offer Move to top / bottom — see [LineItemDocumentMoves].
  final bool canMoveTop;
  final bool canMoveBottom;

  @override
  State<_Row> createState() => _RowStateW();
}

class _RowStateW extends State<_Row> {
  bool _hovered = false;

  @override
  void initState() {
    super.initState();
    widget.row.drawn = context;
  }

  @override
  void didUpdateWidget(_Row oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.row, widget.row)) {
      if (identical(oldWidget.row.drawn, context)) oldWidget.row.drawn = null;
      widget.row.drawn = context;
    }
  }

  @override
  void dispose() {
    if (identical(widget.row.drawn, context)) widget.row.drawn = null;
    super.dispose();
  }

  /// A category switch in the tax slot is being committed: the control that
  /// replaces the one used takes focus as it mounts, then this clears.
  bool _focusTaxSlot = false;

  /// The row's ⋮ holds keyboard focus — it shows while it does.
  bool _menuFocused = false;

  // Re-expose widget fields as terse locals so the build body reads
  // without `widget.` prefix everywhere.
  int get index => widget.index;
  bool get isLast => widget.isLast;
  bool get isGhost => widget.isGhost;
  int get lastRealIndex => widget.lastRealIndex;
  bool get allowNewRows => widget.allowNewRows;
  LineItemColumnConfig get config => widget.config;
  String get companyId => widget.companyId;
  bool get useComma => widget.useComma;
  Formatter? get formatter => widget.formatter;
  String? get currencyId => widget.currencyId;
  _RowState get row => widget.row;
  LineItem get currentItem => widget.currentItem;
  Map<String, String>? get errors => widget.errors;
  Services get services => widget.services;
  ValueChanged<LineItem> get onCellCommit => widget.onCellCommit;
  ValueChanged<Product> get onProductSelected => widget.onProductSelected;
  Future<void> Function(String) get onCreateProduct => widget.onCreateProduct;
  ValueChanged<_RowAction> get onMenuAction => widget.onMenuAction;
  VoidCallback get onTabFromLastCell => widget.onTabFromLastCell;
  bool get canCreateTask => widget.canCreateTask;
  bool get canToggleOptional => widget.canToggleOptional;
  bool get canMoveTop => widget.canMoveTop;
  bool get canMoveBottom => widget.canMoveBottom;

  /// Enter in a numeric cell: the next one the columns draw, then the next
  /// line. Past the tax cells, whose list opens on focus — a second Enter
  /// there would pick a rate.
  void _enterFrom(FocusNode from) {
    final cells = [
      for (final column in config.desktopColumns)
        ...switch (column.kind) {
          LineItemTableColumnKind.unitCost => [(row.costFocus, row.cost)],
          LineItemTableColumnKind.quantity => [
            (row.quantityFocus, row.quantity),
          ],
          LineItemTableColumnKind.discount => [
            (row.discountFocus, row.discount),
          ],
          _ => const <(FocusNode, TextEditingController)>[],
        },
    ];
    final at = cells.indexWhere((c) => identical(c.$1, from));
    if (at >= 0 && at + 1 < cells.length) {
      final (focus, controller) = cells[at + 1];
      _focusAndSelect(focus, controller);
    } else {
      widget.onEnterFromLastCell();
    }
  }

  @override
  Widget build(BuildContext context) {
    assert(() {
      debugLineItemRowBuilds++;
      return true;
    }());
    final tokens = context.inTheme;

    void commitNow() {
      onCellCommit(row.buildItem(currentItem, useComma: useComma));
    }

    void scheduleCommit() {
      row.scheduleCommit(commitNow);
    }

    // A custom value set by a switch, date or dropdown cell commits at once,
    // on the row rebuilt from its live cells — the tax cell's pattern — so
    // text still inside the 250 ms debounce rides along rather than reverting.
    void commitCustom(int slot, String value) {
      onCellCommit(
        withLineItemCustomValue(
          row.buildItem(currentItem, useComma: useComma),
          slot,
          value,
        ),
      );
    }

    // One fixed-width column per configured custom field, keyed by slot so a
    // column arriving with the company row (a frame after the table) is
    // inserted rather than re-pairing its neighbours' state by position.
    //
    // On the trailing ghost row only the text cells are live, like its
    // other text cells: a tick on a switch there would promote a line holding
    // nothing but `no`, which `isBlank` counts as content, so it would survive
    // the save-time strip and print as an empty row.
    Widget customCell(LineItemCustomField custom) {
      final slot = custom.slot;
      final field = custom.field;
      final value = lineItemCustomValue(currentItem, slot);
      final Widget cell;
      switch (field.type) {
        case kFieldTypeSwitch:
          cell = _SwitchCell(
            label: field.label,
            value: isSwitchTruthy(value),
            onChanged: isGhost
                ? null
                : (on) {
                    if (on) return commitCustom(slot, kSwitchValueYes);
                    // Off is `no`, as React and admin-portal store it — except
                    // on a row with nothing else in it, where it clears the
                    // slot: `isBlank` counts any custom value as content, so a
                    // tick and untick on an inserted blank row would otherwise
                    // keep a line the save-time strip can't drop.
                    final rest = withLineItemCustomValue(
                      row.buildItem(currentItem, useComma: useComma),
                      slot,
                      '',
                    );
                    commitCustom(slot, rest.isBlank ? '' : kSwitchValueNo);
                  },
          );
        case kFieldTypeDate:
          cell = InDateField(
            dense: true,
            clearable: true,
            enabled: !isGhost,
            semanticLabel: field.label,
            formatter: formatter,
            value: customFieldDate(value),
            onChanged: (d) =>
                commitCustom(slot, d == null ? '' : customFieldIsoDate(d)),
          );
        case kFieldTypeDropdown:
          final options = customFieldDropdownItems(field, value);
          final onChanged = isGhost
              ? null
              : (String v) => commitCustom(slot, v);
          cell = field.options.length > _kMaxMenuOptions
              ? _ChoiceSearchCell(
                  label: field.label,
                  options: options,
                  value: value,
                  onChanged: onChanged,
                )
              : _ChoiceMenuCell(
                  label: field.label,
                  options: options,
                  value: value,
                  onChanged: onChanged,
                );
        default:
          // The cell's column is its header, so the hint carries the label
          // for an empty cell and the semantics carry it for a filled one.
          cell = MergeSemantics(
            child: Semantics(
              label: field.label,
              child: _TextCell(
                controller: row.custom[slot - 1],
                focusNode: row.customFocus[slot - 1],
                onChanged: scheduleCommit,
                hintText: field.label,
                maxLines: field.type == kFieldTypeMultiLineText ? 3 : 1,
              ),
            ),
          );
      }
      return SizedBox(
        key: ValueKey('custom_$slot'),
        width: _customColumnWidth(field),
        child: Padding(
          padding: const EdgeInsetsDirectional.only(end: _kCellPadH),
          child: cell,
        ),
      );
    }

    String moneyText(Decimal value) => value == Decimal.zero
        ? '—'
        : (formatter?.money(value, zeroIsNull: true, currencyId: currencyId) ??
              value.toString());

    // The money column an optional line's "Optional" caption sits under: the
    // last of Tax Amount, Gross Line Total and Line Total the table draws —
    // Line Total, unless the company's columns leave it out.
    LineItemTableColumn? optionalCaptionColumn;
    for (final column in config.desktopColumns) {
      switch (column.kind) {
        case LineItemTableColumnKind.taxAmount:
        case LineItemTableColumnKind.grossLineTotal:
        case LineItemTableColumnKind.lineTotal:
          optionalCaptionColumn = column;
        default:
      }
    }

    Widget moneyCell(LineItemTableColumn column, String display) {
      final amount = LtrText(
        display,
        style: moneyTextStyle(
          // An optional line counts toward no total, so its figure reads as
          // an aside rather than an amount being billed.
          color: currentItem.isOptional ? tokens.ink3 : tokens.ink,
          fontSize: 13,
        ),
      );
      return Expanded(
        key: ValueKey(column.id),
        flex: _columnFlex(config, column),
        child: Align(
          alignment: AlignmentDirectional.centerEnd,
          child: currentItem.isOptional && column == optionalCaptionColumn
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    amount,
                    Text(
                      context.tr('optional'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: tokens.ink3),
                    ),
                  ],
                )
              : amount,
        ),
      );
    }

    Widget endTotalCell(LineItemTableColumn column) {
      // The line as its cells read now, its own discount off, by the rule the
      // server and the totals card use.
      final total = computeLineTotal(
        row.buildItem(currentItem, useComma: useComma),
        isAmountDiscount: widget.isAmountDiscount,
        precision: formatter?.precisionFor(currencyId: currencyId) ?? 2,
      );
      // Display via the company Formatter when available so the line
      // total honors currency, thousands separator, and decimal place
      // count (per CLAUDE.md). Falls back to a raw `Decimal.toString`
      // before the formatter resolves.
      return moneyCell(column, moneyText(total));
    }

    // Read-only, as React draws them: what the server will store on the line.
    // From the committed line, so they follow a typed figure once it commits.
    Widget lineAmountCell(LineItemTableColumn column, Decimal? value) =>
        moneyCell(column, value == null ? '—' : moneyText(value));
    // A category, not rates, while the company calculates taxes — see
    // `LineItemColumnConfig.useTaxCategories`. Committed at once on the row
    // rebuilt from its live cells, like the tax cell's pick.
    void commitTaxCategory(String id) {
      // The control the user just used is replaced by the one for the new
      // category; focus follows to it rather than falling to the page.
      _focusTaxSlot = true;
      onCellCommit(
        row
            .buildItem(currentItem, useComma: useComma)
            .copyWith(taxCategoryId: id),
      );
    }

    // A blank category reads as the one the server will save — never as
    // Override, which is the only category that keeps the line's rates.
    final category = currentItem.savedTaxCategoryId;
    final byCategory =
        config.useTaxCategories && !taxCategoryKeepsManualRates(category);
    final autofocusTax = _focusTaxSlot;
    if (autofocusTax) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _focusTaxSlot = false,
      );
    }

    // What fills one tax slot. Slot 1 is always the same `Row` — the cell and
    // the switch-back button's slot — so neither the company row landing nor
    // a category change re-parents a focused rate field (invoiceninja/app#203).
    // Only a pick in the slot itself (the category menu, the switch-back
    // button) or a product pick in the Item cell swaps the cell inside it, so
    // the field replaced is never the focused one.
    Widget taxSlot(int slot) {
      final Widget cell;
      if (byCategory) {
        // Slots 2 and 3 stay as columns — the server fills all three — but a
        // category line has nothing to enter in them.
        if (slot != 1) return const SizedBox.shrink();
        cell = _TaxCategoryCell(
          value: category,
          autofocus: autofocusTax,
          // The ghost row's cells that commit at once stay inert, as its
          // custom dropdowns do: any commit promotes it, so a pick there
          // would add an empty line.
          onChanged: isGhost ? null : commitTaxCategory,
        );
      } else {
        cell = _TaxCell(
          companyId: companyId,
          services: services,
          formatter: formatter,
          // Not on touch: focusing the rate field there raises the soft
          // keyboard over a menu pick that asked for no typing.
          autofocus: autofocusTax && slot == 1 && !Env.isTouchPrimary,
          initialName: _taxNameOf(currentItem, slot),
          initialRate: _taxRateOf(currentItem, slot),
          onSelected: (taxRate) {
            final name = taxRate?.name ?? '';
            final rate = taxRate == null
                ? Decimal.zero
                : Decimal.parse(taxRate.rate.toString());
            final base = row.buildItem(currentItem, useComma: useComma);
            onCellCommit(switch (slot) {
              1 => base.copyWith(taxName1: name, taxRate1: rate),
              2 => base.copyWith(taxName2: name, taxRate2: rate),
              _ => base.copyWith(taxName3: name, taxRate3: rate),
            });
          },
        );
      }
      if (slot != 1) return cell;
      return Row(
        children: [
          Expanded(child: cell),
          // An Override line keeps its rates, with React's way back to a
          // category beside the first — the category the server would give
          // the line, as a new one gets.
          _UseTaxCategoryButton(
            visible: config.useTaxCategories && !byCategory,
            onPressed: isGhost
                ? null
                : () => commitTaxCategory(
                    taxCategoryAsSaved(
                      '',
                      hourly: currentItem.typeId == LineItemType.task,
                    ),
                  ),
          ),
        ],
      );
    }

    // The numeric cell whose Tab, on the ghost row, adds a row: the last of
    // Unit Cost / Quantity / Discount the columns draw.
    final lastTyping = isGhost ? _lastTypingColumn(config) : null;

    Widget numericCell(
      LineItemTableColumn column,
      TextEditingController controller,
      FocusNode focusNode,
      String errorKey,
    ) => Expanded(
      key: ValueKey(column.id),
      child: Padding(
        padding: const EdgeInsetsDirectional.only(end: _kCellPadH),
        child: CalculateOnBlur(
          controller: controller,
          useCommaAsDecimalPlace:
              formatter?.settings.useCommaAsDecimalPlace ?? false,
          child: _NumericCell(
            controller: controller,
            focusNode: focusNode,
            onChanged: scheduleCommit,
            errorText: errors?[errorKey],
            onTabForward: column.kind == lastTyping ? onTabFromLastCell : null,
            onEnter: () => _enterFrom(focusNode),
          ),
        ),
      ),
    );

    Widget? cellFor(LineItemTableColumn column) {
      switch (column.kind) {
        case LineItemTableColumnKind.item:
          return Expanded(
            key: ValueKey(column.id),
            flex: _columnFlex(config, column),
            child: Padding(
              padding: const EdgeInsetsDirectional.only(end: _kCellPadH),
              child: _ProductCell(
                companyId: companyId,
                formatter: formatter,
                showProductDetails: widget.company?.showProductDetails ?? false,
                vendorDoc: widget.vendorDoc,
                showStock:
                    widget.showStockQuantity &&
                    (widget.company?.trackInventory ?? false),
                controller: row.product,
                focusNode: row.productFocus,
                hintKey: isGhost ? 'add_an_item' : config.labelKey('product'),
                onSelected: onProductSelected,
                onCreateRequested: onCreateProduct,
                onCommitText: scheduleCommit,
                onEnterPast: widget.onEnterFromItem,
              ),
            ),
          );
        case LineItemTableColumnKind.description:
          return Expanded(
            key: ValueKey(column.id),
            flex: _columnFlex(config, column),
            child: Padding(
              padding: const EdgeInsetsDirectional.only(end: _kCellPadH),
              child: _TextCell(
                controller: row.notes,
                focusNode: row.notesFocus,
                onChanged: scheduleCommit,
                hintKey: 'description',
                errorText: errors?['notes'],
                maxLines: _kDescriptionMaxLines,
                spellCheck: true,
                textCapitalization: TextCapitalization.sentences,
              ),
            ),
          );
        case LineItemTableColumnKind.custom:
          final custom = _customFieldOf(config, column);
          return custom == null ? null : customCell(custom);
        case LineItemTableColumnKind.unitCost:
          return numericCell(column, row.cost, row.costFocus, 'cost');
        case LineItemTableColumnKind.quantity:
          return numericCell(
            column,
            row.quantity,
            row.quantityFocus,
            'quantity',
          );
        case LineItemTableColumnKind.discount:
          return numericCell(
            column,
            row.discount,
            row.discountFocus,
            'discount',
          );
        // One cell per enabled slot. Only slot 1 used to be rendered, so a
        // company on 2 or 3 item tax rates could not enter the others at all
        // on desktop while the mobile dialog offered them — the same invoice
        // totalling differently by viewport.
        case LineItemTableColumnKind.tax:
          return Expanded(
            key: ValueKey(column.id),
            flex: _columnFlex(config, column),
            child: Padding(
              padding: const EdgeInsetsDirectional.only(end: _kCellPadH),
              child: taxSlot(column.slot),
            ),
          );
        case LineItemTableColumnKind.taxAmount:
          return lineAmountCell(column, widget.amounts?.taxAmount);
        case LineItemTableColumnKind.grossLineTotal:
          return lineAmountCell(column, widget.amounts?.grossLineTotal);
        case LineItemTableColumnKind.lineTotal:
          return endTotalCell(column);
      }
    }

    final body = FocusTraversalGroup(
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: InSpacing.lg(context),
          vertical: _kRowVerticalPad,
        ),
        decoration: BoxDecoration(
          color: _hovered ? tokens.surfaceAlt : null,
          border: isLast
              ? null
              : Border(bottom: BorderSide(color: tokens.border)),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: _kRowContentHeight),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              isGhost
                  ? const SizedBox(width: _kDragColWidth)
                  : MouseRegion(
                      cursor: SystemMouseCursors.grab,
                      child: ReorderableDragStartListener(
                        index: index,
                        child: Semantics(
                          label: context.tr('reorder'),
                          child: Tooltip(
                            message: context.tr('reorder'),
                            child: Icon(
                              Icons.drag_indicator,
                              color: tokens.ink3,
                              size: 20,
                            ),
                          ),
                        ),
                      ),
                    ),
              // The company's Invoice Design columns, in its order
              // (`LineItemColumnConfig.desktopColumns`). Every cell is keyed
              // on its column, on the widget the `Row` holds — a key one
              // level down could not keep a cell's state when a column is
              // inserted or moved before it (the company row landing, a
              // settings change).
              for (final column in config.desktopColumns) ?cellFor(column),
              SizedBox(
                width: _kTrailingColWidth,
                child: isGhost
                    ? const SizedBox.shrink()
                    // Hover-revealed with a pointer; at rest on touch, which
                    // has no hover to reveal it. A Tab stop on every platform
                    // — it used to sit in `ExcludeFocus`, so the row's
                    // actions (move, clone, remove) had no keyboard path at
                    // all — and showing while it holds focus, so the stop
                    // is never an invisible one.
                    : Focus(
                        canRequestFocus: false,
                        skipTraversal: true,
                        onFocusChange: (focused) {
                          if (focused != _menuFocused) {
                            setState(() => _menuFocused = focused);
                          }
                        },
                        child: AnimatedOpacity(
                          duration: InMotion.of(context)(InMotion.fast),
                          opacity:
                              _hovered || _menuFocused || Env.isTouchPrimary
                              ? 1.0
                              : 0.0,
                          child: _RowMenu(
                            item: currentItem,
                            onSelected: onMenuAction,
                            canMoveUp: index > 0,
                            canMoveDown: index < lastRealIndex,
                            canMoveTop: canMoveTop,
                            canMoveBottom: canMoveBottom,
                            canCreateTask: canCreateTask,
                            allowNewRows: allowNewRows,
                            canToggleOptional: canToggleOptional,
                            isOptional: currentItem.isOptional,
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
    // Always the Opacity, only its value changing: dropping it when the ghost
    // row is promoted (its first 250 ms commit) remounted the whole row under a
    // still-focused cell, and a remounted `EditableText` opens no input
    // connection — every key after the first was lost (invoiceninja/app#203,
    // docs/form-fields.md). 1.0 paints the child directly, with no layer.
    final wrapped = Opacity(opacity: isGhost ? 0.55 : 1.0, child: body);
    return MouseRegion(
      onEnter: (_) {
        if (!_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onSecondaryTapDown: isGhost
            ? null
            : (details) => _showContextMenu(context, details.globalPosition),
        child: wrapped,
      ),
    );
  }

  /// Right-click context menu with the same actions as the per-row
  /// overflow menu. Anchored at the cursor position.
  Future<void> _showContextMenu(BuildContext ctx, Offset position) async {
    final overlay = Overlay.of(ctx).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final action = await showMenu<_RowAction>(
      context: ctx,
      position: RelativeRect.fromRect(
        Rect.fromPoints(position, position),
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem(
          value: _RowAction.moreFields,
          child: Text(ctx.tr('more_fields')),
        ),
        ?_pastPricesMenuItem(ctx, currentItem),
        if (canCreateTask) ...[
          PopupMenuItem(
            value: _RowAction.createTask,
            child: Text(ctx.tr('create_task')),
          ),
          const PopupMenuDivider(),
        ],
        PopupMenuItem(value: _RowAction.clone, child: Text(ctx.tr('clone'))),
        if (allowNewRows)
          PopupMenuItem(
            value: _RowAction.insertBelow,
            child: Text(ctx.tr('insert_below')),
          ),
        if (canToggleOptional)
          _optionalMenuItem(ctx, isOptional: currentItem.isOptional),
        if (index > 0 || index < lastRealIndex) const PopupMenuDivider(),
        if (index > 0)
          PopupMenuItem(
            value: _RowAction.moveUp,
            child: Text(ctx.tr('move_up')),
          ),
        if (index < lastRealIndex)
          PopupMenuItem(
            value: _RowAction.moveDown,
            child: Text(ctx.tr('move_down')),
          ),
        const PopupMenuDivider(),
        PopupMenuItem(value: _RowAction.remove, child: Text(ctx.tr('remove'))),
      ],
    );
    if (action != null) onMenuAction(action);
  }
}

/// Past Prices, on a line with a product where the document has a client.
PopupMenuItem<_RowAction>? _pastPricesMenuItem(
  BuildContext context,
  LineItem item,
) => item.productKey.trim().isEmpty || PastPricesScope.read(context) == null
    ? null
    : PopupMenuItem<_RowAction>(
        value: _RowAction.pastPrices,
        child: Text(context.tr('past_prices')),
      );

/// The row menu's Optional toggle, ticked while the line is optional — one
/// item, so the overflow and right-click menus can't drift apart.
PopupMenuItem<_RowAction> _optionalMenuItem(
  BuildContext context, {
  required bool isOptional,
}) => CheckedPopupMenuItem<_RowAction>(
  value: _RowAction.toggleOptional,
  checked: isOptional,
  child: Text(context.tr('optional')),
);

/// Per-row overflow menu. Hides move actions that would be no-ops at
/// the row's current position so users don't see disabled-feeling
/// items.
class _RowMenu extends StatelessWidget {
  const _RowMenu({
    required this.item,
    required this.onSelected,
    required this.canMoveUp,
    required this.canMoveDown,
    required this.canMoveTop,
    required this.canMoveBottom,
    required this.canCreateTask,
    required this.allowNewRows,
    required this.canToggleOptional,
    required this.isOptional,
  });

  final LineItem item;
  final ValueChanged<_RowAction> onSelected;
  final bool canMoveUp;
  final bool canMoveDown;

  /// Wider than [canMoveUp] / [canMoveDown] on a per-kind tab: the line may
  /// be first / last of its kind and still not of the document.
  final bool canMoveTop;
  final bool canMoveBottom;
  final bool canCreateTask;

  /// False drops "Insert Below" — see [LineItemTableDesktop.allowNewRows].
  final bool allowNewRows;

  /// Offer the Optional toggle, ticked when [isOptional].
  final bool canToggleOptional;
  final bool isOptional;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return PopupMenuButton<_RowAction>(
      tooltip: context.tr('more'),
      icon: Icon(Icons.more_vert, size: 18, color: tokens.ink3),
      onSelected: onSelected,
      itemBuilder: (context) => [
        PopupMenuItem(
          value: _RowAction.moreFields,
          child: Text(context.tr('more_fields')),
        ),
        ?_pastPricesMenuItem(context, item),
        if (canCreateTask) ...[
          PopupMenuItem(
            value: _RowAction.createTask,
            child: Text(context.tr('create_task')),
          ),
          const PopupMenuDivider(),
        ],
        PopupMenuItem(
          value: _RowAction.clone,
          child: Text(context.tr('clone')),
        ),
        if (allowNewRows)
          PopupMenuItem(
            value: _RowAction.insertBelow,
            child: Text(context.tr('insert_below')),
          ),
        if (canToggleOptional)
          _optionalMenuItem(context, isOptional: isOptional),
        if (canMoveTop || canMoveBottom) const PopupMenuDivider(),
        if (canMoveUp)
          PopupMenuItem(
            value: _RowAction.moveUp,
            child: Text(context.tr('move_up')),
          ),
        if (canMoveDown)
          PopupMenuItem(
            value: _RowAction.moveDown,
            child: Text(context.tr('move_down')),
          ),
        if (canMoveTop)
          PopupMenuItem(
            value: _RowAction.moveTop,
            child: Text(context.tr('move_top')),
          ),
        if (canMoveBottom)
          PopupMenuItem(
            value: _RowAction.moveBottom,
            child: Text(context.tr('move_bottom')),
          ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: _RowAction.remove,
          child: Text(context.tr('remove')),
        ),
      ],
    );
  }
}

/// Inline cell: small bordered text field with no label, dense padding.
class _TextCell extends StatelessWidget {
  const _TextCell({
    required this.controller,
    required this.focusNode,
    required this.onChanged,
    this.hintKey,
    this.hintText,
    this.errorText,
    this.maxLines = 1,
    this.spellCheck = false,
    this.textCapitalization = TextCapitalization.none,
  });
  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback onChanged;

  /// A translation key for the hint.
  final String? hintKey;

  /// A hint shown as given — a company's custom-field label, which is the
  /// user's own text and must not be looked up as a translation key.
  final String? hintText;
  final String? errorText;

  /// Above 1 the cell grows with its text up to this many lines (the
  /// description, or a multi-line custom field); the row is floored with
  /// `minHeight`, so it grows with it.
  final int maxLines;

  /// Underline spelling mistakes (docs/spell-check.md) — the description
  /// only; a custom field may hold anything.
  final bool spellCheck;

  /// The description starts a sentence; a custom field may hold a code.
  final TextCapitalization textCapitalization;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return LineItemSpellCheck(
      enabled: spellCheck,
      builder: (context, config) => TextField(
        controller: controller,
        focusNode: focusNode,
        textCapitalization: textCapitalization,
        onChanged: (_) => onChanged(),
        spellCheckConfiguration: config,
        contextMenuBuilder: spellCheckContextMenuBuilder,
        minLines: 1,
        maxLines: maxLines,
        textAlignVertical: TextAlignVertical.center,
        style: const TextStyle(fontSize: 13),
        decoration: InputDecoration(
          hintText: hintText ?? (hintKey == null ? null : context.tr(hintKey!)),
          errorText: errorText,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: _kCellPadH,
            vertical: _kCellPadH,
          ),
          border: _cellBorder(tokens),
          enabledBorder: _cellBorder(tokens),
          focusedBorder: _cellBorder(tokens, focused: true),
        ),
      ),
    );
  }
}

/// Focus a cell with its value selected, so typing replaces it.
void _focusAndSelect(FocusNode focus, TextEditingController controller) {
  focus.requestFocus();
  controller.selection = TextSelection(
    baseOffset: 0,
    extentOffset: controller.text.length,
  );
}

class _NumericCell extends StatelessWidget {
  const _NumericCell({
    required this.controller,
    required this.focusNode,
    required this.onChanged,
    required this.onEnter,
    this.onTabForward,
    this.errorText,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback onChanged;
  final VoidCallback onEnter;
  final VoidCallback? onTabForward;
  final String? errorText;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final field = TextField(
      controller: controller,
      focusNode: focusNode,
      onChanged: (_) => onChanged(),
      // Not on touch, where Enter is the soft keyboard's Done.
      onEditingComplete: Env.isTouchPrimary ? null : onEnter,
      keyboardType: const TextInputType.numberWithOptions(
        decimal: true,
        signed: true,
      ),
      // An amount reads left to right in every language (`-12.5`, never
      // `12.5-`), and still sits at the column's end — the left edge in RTL.
      textDirection: TextDirection.ltr,
      textAlign: physicalTextAlign(TextAlign.end, Directionality.of(context)),
      textAlignVertical: TextAlignVertical.center,
      style: moneyTextStyle(color: tokens.ink, fontSize: 13),
      decoration: InputDecoration(
        isDense: true,
        errorText: errorText,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: _kCellPadH,
          vertical: _kCellPadH,
        ),
        border: _cellBorder(tokens),
        enabledBorder: _cellBorder(tokens),
        focusedBorder: _cellBorder(tokens, focused: true),
      ),
    );
    // Mounted whether or not there is a tab-forward, so the field keeps one
    // place in the tree: only the ghost row's last cell has one, and the row's
    // promotion would otherwise remount the focused field and deafen it — see
    // the `Opacity` in `_RowStateW.build`. A pure key interceptor, never a
    // focus or Tab stop of its own.
    final onTabForward = this.onTabForward;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (node, event) {
        if (onTabForward == null) return KeyEventResult.ignored;
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (event.logicalKey != LogicalKeyboardKey.tab) {
          return KeyEventResult.ignored;
        }
        if (HardwareKeyboard.instance.isShiftPressed) {
          return KeyEventResult.ignored;
        }
        // Last cell tab-forward — tell the host to add a new row.
        // Return `handled` so Flutter's default focus-traversal doesn't
        // also advance, which would race with the post-frame focus
        // request and produce a single-frame flicker.
        onTabForward();
        return KeyEventResult.handled;
      },
      child: field,
    );
  }
}

/// Inline product picker. Server-side searched via
/// `services.products.watchPage(search:)`, debounced 200 ms. Includes a
/// "Create '`<query>`'" tile when the typed key matches no product.
class _ProductCell extends StatefulWidget {
  const _ProductCell({
    required this.companyId,
    required this.formatter,
    required this.showProductDetails,
    required this.vendorDoc,
    required this.showStock,
    required this.controller,
    required this.focusNode,
    required this.hintKey,
    required this.onSelected,
    required this.onCreateRequested,
    required this.onCommitText,
    required this.onEnterPast,
  });

  final String companyId;

  /// Renders the price, and the description's reserved date keywords through
  /// the company's date format; null until the statics bundle resolves.
  final Formatter? formatter;

  /// Company `show_product_details` — when false, the product's price and
  /// description are hidden from the autocomplete option rows (only the
  /// product key shows).
  final bool showProductDetails;

  /// The price shown is the one a pick fills in ([productUnitPrice]): the
  /// product's cost on a vendor document.
  final bool vendorDoc;

  /// Resolved `company.trackInventory && docTypeIsInvoice` — show the
  /// bracketed in-stock count on each option row.
  final bool showStock;
  final TextEditingController controller;
  final FocusNode focusNode;
  final String hintKey;
  final ValueChanged<Product> onSelected;

  /// Creates a product from the typed key and merges it into the row.
  /// Returns a future so the cell can hold its re-entrancy guard for the
  /// whole round trip — a void callback left `_creating` latched forever.
  final Future<void> Function(String) onCreateRequested;
  final VoidCallback onCommitText;

  /// Enter with nothing to pick: the typed name is the item, on to the rest
  /// of the line.
  final VoidCallback onEnterPast;

  @override
  State<_ProductCell> createState() => _ProductCellState();
}

class _ProductCellState extends State<_ProductCell> {
  // Fixed row height in the options popover — lets keyboard navigation scroll
  // the highlighted row into view with simple arithmetic (mirrors
  // `SearchableDropdownField._optionExtent`). Tall enough for the two-line
  // product row (key + first notes line).
  static const double _optionExtent = 48.0;

  // Bumped on every keystroke; an in-flight async `optionsBuilder` aborts as
  // soon as it sees a newer value (debounce + supersede guard).
  int _searchSeq = 0;

  /// Whether the user has typed or moved the highlight since the cell took
  /// focus. The list opens on focus with its first row highlighted, so without
  /// this an Enter that only meant "next" picked a product nobody chose — the
  /// catalog's first in an empty cell, the line's own again, resetting its
  /// price, in a filled one.
  bool _engaged = false;

  /// The text a search is running for, from the keystroke until the list has
  /// its answer. Meanwhile the list on screen is the one for what was typed
  /// before.
  String? _searchingFor;

  /// Enter came while the list was behind the text: picking then took the old
  /// list's first row, a product nobody typed (invoiceninja/app#267; a barcode
  /// scanner sends its code and Enter in one go). It is kept until the answer
  /// is in, and dropped by another keystroke, Escape or leaving the cell.
  VoidCallback? _enterWhenFound;

  /// The search for [query] has its answer, which `RawAutocomplete` shows on
  /// the next frame.
  void _found(String query) {
    if (_searchingFor != query) return;
    _searchingFor = null;
    if (_enterWhenFound == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final enter = _enterWhenFound;
      _enterWhenFound = null;
      if (!mounted || enter == null || !widget.focusNode.hasFocus) return;
      _engaged = true;
      _onEnter(enter);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// The live highlight from the options overlay. Captured as the *notifier*
  /// rather than its value: `AutocompleteHighlightedOption` is an
  /// `InheritedNotifier`, so an index read during build lags a frame behind the
  /// arrow keys and a Tab/Enter in the same event batch acts on the wrong row.
  ValueNotifier<int>? _highlight;

  /// The options the popover last rendered — what is actually on screen, not
  /// whatever `optionsBuilder` returned (the SDK may discard a stale result).
  List<_ProductOption> _visibleOptions = const [];

  /// True while the options overlay is mounted.
  ///
  /// Load-bearing, and the reason is not obvious. Routing create away from
  /// `RawAutocomplete._select` also skips the guard *above* it:
  /// `_onFieldSubmitted` only selects `if (_optionsViewController.isShowing)`.
  /// Flutter's `DismissIntent` hides the overlay **without touching focus or
  /// text**, so nothing else here observes an Escape — and `_visibleOptions` and
  /// `_highlight` survive it. Without this flag, Escape-then-Enter created a
  /// product the user had just dismissed.
  bool _optionsVisible = false;

  /// Guards the create round-trip against a second trigger.
  ///
  /// `_select` used to supply this for free — it latched the selection and
  /// called `hide()`, so a second Enter or click was a no-op. Routing around it
  /// removed both, and `onCreateProduct` awaits a network create, so a
  /// double-click or Enter key-repeat would otherwise POST twice and make two
  /// products. Mirrors `ClientPickerField._handleCreate`.
  bool _creating = false;

  /// Whether the keyboard cursor is sitting on the synthetic "Create «x»" row.
  ///
  /// Enter has to test this and route around
  /// `RawAutocomplete._select`, which early-returns on an unchanged selection
  /// *before* hiding the overlay — and `_ProductCreate` has no `operator ==`,
  /// so after a cancelled create the same instance is still the latched
  /// selection and the row is dead until the user edits the text.
  bool get _highlightIsCreateRow {
    if (!_optionsVisible || _creating || !_canCreateProducts) return false;
    final i = _highlight?.value ?? 0;
    if (i < 0 || i >= _visibleOptions.length) return false;
    return _visibleOptions[i] is _ProductCreate;
  }

  bool _searching = false;
  bool _searchFailed = false;
  // Debounces the background catalog refresh fired from the local-first
  // (instant) path — without it a fast typist would hit the network once per
  // keystroke (the old 200 ms sleep that used to coalesce them is gone there).
  Timer? _bgRefreshTimer;
  final ScrollController _optionsScrollController = ScrollController();

  /// Whether this user may create products at all. Read here rather than
  /// assumed: the inline create shipped with no permission check, so a
  /// view-only user was offered a row whose only possible outcome was a 403.
  bool _canCreateProducts = false;

  @override
  void initState() {
    super.initState();
    // Warm the local cache so the dropdown resolves instantly from local rows.
    // The dropdown opens on focus/tap (RawAutocomplete reruns `optionsBuilder`
    // on the cursor-selection change, and on a fresh cell `_lastFieldText` is
    // null so the empty-query build runs) as well as on the first keystroke —
    // this warm makes both paths return without a network round-trip.
    // Best-effort: failures fall back to whatever is cached.
    unawaited(
      context
          .read<Services>()
          .products
          .ensurePageLoaded(companyId: widget.companyId, page: 1)
          .catchError((_) => false),
    );
    widget.focusNode.addListener(_onFocusChange);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _readPermission();
  }

  /// Blur closes the overlay, and nothing else tells us — the SDK hides it
  /// without calling back.
  void _onFocusChange() {
    if (!widget.focusNode.hasFocus) {
      _optionsVisible = false;
      _enterWhenFound = null;
    }
    _engaged = false;
  }

  @override
  void didUpdateWidget(_ProductCell old) {
    super.didUpdateWidget(old);
    // Permissions are per company-user, so a company switch has to re-evaluate
    // — mirrors `ClientPickerField._readPermission`.
    if (old.companyId != widget.companyId) _readPermission();
  }

  /// Admin/owner bypass and `create_all` expansion are handled inside `can`.
  void _readPermission() {
    _canCreateProducts = sessionCan(context, 'create_product');
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_onFocusChange);
    _bgRefreshTimer?.cancel();
    _optionsScrollController.dispose();
    super.dispose();
  }

  /// One-shot snapshot of the local rows for [query], assembled into options.
  /// Shared by the instant (local-first) path and the post-fetch re-read.
  Future<List<_ProductOption>> _localProducts(
    Services services,
    String query,
  ) async {
    final rows = await services.products
        .watchPage(
          companyId: widget.companyId,
          search: query.isEmpty ? null : query,
          loadedPages: 1,
          // Every word in the key first — Enter takes the top row.
          rankSearch: true,
        )
        .first;
    // An exact key leads even those: typing a whole key picks that product.
    final typedKey = foldSearchText(squashWhitespace(query));
    bool isExact(Product p) =>
        typedKey.isNotEmpty &&
        foldSearchText(squashWhitespace(p.productKey)) == typedKey;
    final ordered = [...rows.where(isExact), ...rows.where((p) => !isExact(p))];
    final options = <_ProductOption>[
      for (final p in ordered.take(20)) _ProductExisting(p),
    ];
    // Appended for EVERY user, not just those who may create — then rendered
    // as a muted "no records found" row, and inert, when they may not.
    //
    // `RawAutocomplete._canShowOptionsView` is `hasFocus && options.isNotEmpty`,
    // so an empty list means no overlay at all — and the search spinner and the
    // `couldnt_load_products` error both live *inside* `optionsViewBuilder`.
    // Gating the row out of the LIST (rather than out of the interaction) left
    // a user without `create_product` typing a name, losing the network, and
    // getting nothing whatsoever: no spinner, no error, no "no results".
    if (query.isNotEmpty && !rows.any(isExact)) {
      options.add(_ProductCreate(query));
    }
    return options;
  }

  /// Page 1 of the server's matches for [query], landed in Drift. A
  /// multi-word query fetches once per selective word ([ensureSearchLoaded]):
  /// the server matches its `filter=` as one phrase, and the one word a list
  /// search would send can fill page 1 without the wanted product.
  ///
  /// `async` on purpose: a `Future<bool>` returned as `Future<void>` would
  /// reject the background refresh's void `catchError` handler at runtime.
  Future<void> _fetchSearch(Services services, String query) async {
    final products = services.products;
    Future<bool> page1(String? term, {bool phrase = false}) =>
        products.ensurePageLoaded(
          companyId: widget.companyId,
          page: 1,
          search: term,
          phraseOnWire: phrase,
        );
    if (query.isEmpty) {
      await page1(null);
      return;
    }
    await ensureSearchLoaded(
      query,
      serverSplits: products.serverSplitsSearchWords,
      fetchPage1: page1,
    );
  }

  /// Best-effort server refresh fired from the instant path so a large
  /// catalog's extra matches land in Drift for the next keystroke. Debounced
  /// and never awaited — it must not gate the dropdown.
  void _scheduleBackgroundRefresh(Services services, String query) {
    _bgRefreshTimer?.cancel();
    _bgRefreshTimer = Timer(const Duration(milliseconds: 280), () {
      unawaited(_fetchSearch(services, query).catchError((_) {}));
    });
  }

  /// Keep the keyboard-highlighted option visible as the user arrows past the
  /// popover's visible window. Same arithmetic as
  /// `SearchableDropdownField._scrollHighlightedIntoView`, keyed off the fixed
  /// [_optionExtent].
  void _scrollHighlightedIntoView(int highlightedIndex, int optionCount) {
    if (highlightedIndex < 0 || highlightedIndex >= optionCount) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_optionsScrollController.hasClients) return;
      final position = _optionsScrollController.position;
      final target = highlightedIndex * _optionExtent;
      final viewport = position.viewportDimension;
      final current = position.pixels;
      double? newOffset;
      if (target < current) {
        newOffset = target;
      } else if (target + _optionExtent > current + viewport) {
        newOffset = target + _optionExtent - viewport;
      }
      if (newOffset != null) {
        _optionsScrollController.animateTo(
          newOffset.clamp(position.minScrollExtent, position.maxScrollExtent),
          duration: const Duration(milliseconds: 80),
          curve: Curves.easeOut,
        );
      }
    });
  }

  /// Enter. Picks the highlighted product, or starts the inline create from
  /// that row (never through `RawAutocomplete._select` — see
  /// [_highlightIsCreateRow]); with nothing the user chose, the name stays as
  /// it is and the caret moves on.
  void _onEnter(VoidCallback onFieldSubmitted) {
    if (_enterWhenFound != null ||
        (_engaged &&
            _searchingFor != null &&
            widget.controller.text.trim().isNotEmpty)) {
      _enterWhenFound = onFieldSubmitted;
      // Enter gives the focus up, and the answer is only for a cell with it.
      widget.focusNode.requestFocus();
      return;
    }
    if (_optionsVisible && _engaged) {
      if (_highlightIsCreateRow) {
        _startCreate();
      } else {
        onFieldSubmitted();
      }
      return;
    }
    // Touch: the soft keyboard's Done, which puts it away.
    if (Env.isTouchPrimary) return;
    if (widget.controller.text.trim().isEmpty) {
      widget.focusNode.requestFocus();
    } else {
      widget.onEnterPast();
    }
  }

  /// The one way in to the inline create, from every path.
  ///
  /// Reads the name off the **live controller**, never the highlighted
  /// `_ProductCreate.label`: on a miss `optionsBuilder` debounces 200 ms and
  /// then awaits the server, so that label is the query as it stood when the
  /// builder last resolved. Typing `widge`, then `t`, then Enter inside that
  /// window used to create a product called `widge` while the field read
  /// `widget` — and silently, since `_applyRow` writes the created key back.
  /// `ClientPickerField` re-derives from the controller for the same reason.
  ///
  /// Closes the popover and drops focus first: that is what `_select` used to
  /// do, and it is half of the double-fire guard.
  void _startCreate() {
    if (_creating || !_canCreateProducts) return;
    final query = widget.controller.text.trim();
    if (query.isEmpty) return;
    _creating = true;
    _optionsVisible = false;
    widget.focusNode.unfocus();
    unawaited(
      widget.onCreateRequested(query).whenComplete(() {
        if (mounted) _creating = false;
      }),
    );
  }

  InputDecoration _decoration(BuildContext context) {
    final tokens = context.inTheme;
    return InputDecoration(
      hintText: context.tr(widget.hintKey),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: _kCellPadH,
        vertical: _kCellPadH,
      ),
      border: _cellBorder(tokens),
      enabledBorder: _cellBorder(tokens),
      focusedBorder: _cellBorder(tokens, focused: true),
      suffixIcon: ExcludeSemantics(
        child: Icon(Icons.arrow_drop_down, size: 18, color: tokens.ink3),
      ),
      // Without this the suffix icon imposes the 48 px
      // `kMinInteractiveDimension` and this cell rides taller than the
      // no-suffix cells, breaking the row's centerline.
      suffixIconConstraints: const BoxConstraints(
        minWidth: _kProductCellSuffixW,
        minHeight: 28,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return RawAutocomplete<_ProductOption>(
      textEditingController: widget.controller,
      focusNode: widget.focusNode,
      displayStringForOption: (opt) =>
          opt is _ProductExisting ? opt.product.productKey : opt.label,
      // Flip above the cell when there is more room there. Left at the `.down`
      // default, a row near the bottom of a long invoice gets only the space
      // beneath it, floored at a ~48 px sliver.
      optionsViewOpenDirection: OptionsViewOpenDirection.mostSpace,
      // Async builder: RawAutocomplete awaits this and sets its visible options
      // from the result (with its own call-id guard for out-of-order returns).
      // A synchronous builder can't work here because results arrive after the
      // keystroke — so a stale list would stick (e.g. clearing the field would
      // keep showing the previous search's narrow results).
      //
      // Local-first: the warmed Drift cache renders the dropdown instantly; the
      // network is only blocked on when the cache has nothing for the query.
      // Tradeoff: when the cache holds *some* matches but the server has *more*
      // for a typed query, the extras surface on the next keystroke (after the
      // debounced background refresh upserts them) — there's no supported way
      // to re-run this builder for unchanged text.
      optionsBuilder: (TextEditingValue value) async {
        // Capture before any await — the only BuildContext read in this async
        // builder. `Services` is a long-lived singleton, so this is stable.
        final services = context.read<Services>();
        final query = value.text.trim();
        // Supersede: a newer keystroke bumps `_searchSeq`, so this in-flight
        // build bails out. A bailed-out return is harmless — RawAutocomplete
        // discards it via its own call-id check.
        final seq = ++_searchSeq;
        _searchingFor = query;
        _enterWhenFound = null;

        // Instant snapshot from the warmed cache — no debounce, no network on
        // the critical path. This is what makes the dropdown appear instantly
        // on focus/tap (RawAutocomplete reruns this on the cursor-selection
        // change) and on each keystroke.
        List<_ProductOption> local;
        try {
          local = await _localProducts(services, query);
        } catch (_) {
          local = const <_ProductOption>[];
        }
        if (!mounted || seq != _searchSeq) return const <_ProductOption>[];

        // `RawAutocomplete` runs this on every controller change, focused or
        // not — so a row reseeded under an unfocused cell (a line removed
        // ahead of it, the row turning back into the ghost) lands here too.
        // That is no search the user typed: answer from the cache and start
        // neither the debounce nor a server fetch, which would otherwise go
        // out for a cell nobody is looking at.
        if (!widget.focusNode.hasFocus) {
          // This call bumped `_searchSeq`, so a search still in flight will
          // bail without clearing its spinner — clear it here, or the bar
          // shows the next time the options open.
          if (_searching || _searchFailed) {
            setState(() {
              _searching = false;
              _searchFailed = false;
            });
          }
          _found(query);
          return local;
        }

        // Route on a real product match, not `local.isNotEmpty`: a non-empty
        // query with zero matches yields only a `_ProductCreate` row — that
        // must still hit the server in case the catalog has the product.
        if (local.any((o) => o is _ProductExisting)) {
          if (_searching || _searchFailed) {
            setState(() {
              _searching = false;
              _searchFailed = false;
            });
          }
          _scheduleBackgroundRefresh(services, query);
          _found(query);
          return local;
        }

        // Nothing cached for this query: fetch from the server (with a spinner)
        // so the full catalog is searched. Debounce so fast typing through a
        // miss doesn't fire a request per keystroke.
        setState(() {
          _searching = true;
          _searchFailed = false;
        });
        await Future<void>.delayed(const Duration(milliseconds: 200));
        if (!mounted || seq != _searchSeq) return const <_ProductOption>[];
        try {
          await _fetchSearch(services, query);
        } catch (_) {
          // ignore — fall back to the local snapshot
        }
        if (!mounted || seq != _searchSeq) return const <_ProductOption>[];
        final List<_ProductOption> afterFetch;
        try {
          // Re-read the local rows after the fetch has upserted (a builder
          // returns once — no live subscription).
          afterFetch = await _localProducts(services, query);
        } catch (_) {
          if (mounted && seq == _searchSeq) {
            setState(() {
              _searching = false;
              _searchFailed = true;
            });
          }
          if (seq == _searchSeq) _found(query);
          return const <_ProductOption>[];
        }
        if (!mounted || seq != _searchSeq) return const <_ProductOption>[];
        setState(() {
          _searching = false;
          _searchFailed = false;
        });
        _found(query);
        return afterFetch;
      },
      onSelected: (opt) {
        if (opt is _ProductExisting) {
          widget.onSelected(opt.product);
          return;
        }
        // Backstop only. The pointer path calls `_startCreate` from
        // `InkWell.onTap` and Enter intercepts below ([_onEnter]), because
        // `_select` early-returns on an unchanged selection. Handling it here
        // rather than dropping it matters: `_select` has already latched this
        // instance as its selection, so ignoring it would strand the row.
        _startCreate();
      },
      fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
        // Pure key observer (no tab stop of its own): every key goes on to the
        // field and RawAutocomplete's own shortcuts. Tab is traversal and
        // picks nothing — the typed name stays, as in React — and Enter picks
        // (invoiceninja/app#236). It used to pick too, and with the list
        // dismissed by Escape it went dead instead (invoiceninja/app#238).
        return Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: (node, event) {
            if (event is KeyUpEvent) return KeyEventResult.ignored;
            // Escape hides the overlay through `DismissIntent` without
            // touching focus or text, so this is the only place that can
            // observe it. Stay `ignored` — the SDK still needs the event.
            if (event.logicalKey == LogicalKeyboardKey.escape) {
              _optionsVisible = false;
              _searchingFor = null;
              _enterWhenFound = null;
            } else if (event.logicalKey == LogicalKeyboardKey.arrowDown ||
                event.logicalKey == LogicalKeyboardKey.arrowUp) {
              _engaged = true;
            }
            return KeyEventResult.ignored;
          },
          child: _CutOffNameTooltip(
            controller: controller,
            focusNode: focusNode,
            child: LineItemSpellCheck(
              builder: (context, config) => TextField(
                controller: controller,
                focusNode: focusNode,
                // An item's name starts with a capital, as it prints.
                textCapitalization: TextCapitalization.sentences,
                // On native touch nothing else can close the popover — see
                // `picker_dismissal.dart`. On desktop this is the SDK default.
                onTapOutside: dismissPickerOnTapOutside(focusNode),
                onChanged: (_) {
                  _engaged = true;
                  widget.onCommitText();
                },
                onSubmitted: (_) => _onEnter(onFieldSubmitted),
                spellCheckConfiguration: config,
                contextMenuBuilder: spellCheckContextMenuBuilder,
                textAlignVertical: TextAlignVertical.center,
                style: _kProductCellTextStyle,
                decoration: _decoration(context),
              ),
            ),
          ),
        );
      },
      optionsViewBuilder: (context, onSelected, options) {
        final tokens = context.inTheme;
        final highlightedIndex = AutocompleteHighlightedOption.of(context);
        // Hold the notifier, not the index — see [_highlight].
        _highlight = context
            .dependOnInheritedWidgetOfExactType<AutocompleteHighlightedOption>()
            ?.notifier;
        _visibleOptions = options.toList(growable: false);
        _optionsVisible = true;
        _scrollHighlightedIntoView(highlightedIndex, options.length);
        // No `Align` of our own: `RawAutocomplete` already wraps this in
        // `ConstrainedBox(tight) -> Align`, and a bare `Align` shrink-wraps
        // only under an infinite constraint — so ours would fill the whole
        // bounding box and leave the SDK's alignment nothing to move.
        //
        // `WidePickerPopover` lets it outgrow the narrow Item column, so the
        // create row and a product's name read in full (invoiceninja/app#215).
        return WidePickerPopover(
          child: BackDismissiblePickerOverlay(
            focusNode: widget.focusNode,
            child: Material(
              elevation: 4,
              color: tokens.surface,
              shape: RoundedRectangleBorder(
                side: BorderSide(color: tokens.border),
                borderRadius: BorderRadius.circular(InRadii.r2),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_searching) const LinearProgressIndicator(minHeight: 2),
                    if (_searchFailed)
                      Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: InSpacing.md(context),
                          vertical: InSpacing.sm,
                        ),
                        child: Text(
                          context.tr('couldnt_load_products'),
                          style: TextStyle(color: tokens.ink3, fontSize: 12),
                        ),
                      ),
                    Flexible(
                      child: ListView.builder(
                        shrinkWrap: true,
                        padding: EdgeInsets.zero,
                        controller: _optionsScrollController,
                        itemExtent: _optionExtent,
                        itemCount: options.length,
                        itemBuilder: (context, i) {
                          final opt = options.elementAt(i);
                          final isHighlighted = i == highlightedIndex;
                          if (opt is _ProductCreate) {
                            if (!_canCreateProducts) {
                              // Same row, no affordance: it exists only to keep the
                              // option list non-empty so the overlay — and with it
                              // the spinner / error above — can mount at all.
                              return Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: InSpacing.md(context),
                                ),
                                child: Align(
                                  alignment: AlignmentDirectional.centerStart,
                                  child: Text(
                                    context.tr('no_records_found'),
                                    style: TextStyle(
                                      color: tokens.ink3,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                              );
                            }
                            return Container(
                              color: isHighlighted ? tokens.accentSoft : null,
                              child: InkWell(
                                // Straight to the handler, never through
                                // `onSelected`: that is
                                // `RawAutocomplete._select`, which early-returns
                                // on an unchanged selection *before* hiding the
                                // overlay. `_ProductCreate` has no `operator ==`,
                                // so after one cancelled create the same instance
                                // is still latched and the tap was dead until the
                                // user edited the text.
                                onTap: _startCreate,
                                child: Padding(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: InSpacing.md(context),
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        Icons.add,
                                        size: 16,
                                        // `accentInk`, not `accent`: `accent`
                                        // is the same mid blue in BOTH
                                        // brightnesses and lands at ~3.2:1 on the
                                        // dark `accentSoft` highlight, under the
                                        // 4.5:1 floor. `accentInk` lightens for
                                        // dark themes and clears it either way.
                                        color: tokens.accentInk,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          '${context.tr('create')} "${opt.label}"',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: tokens.accentInk,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          }
                          final product = (opt as _ProductExisting).product;
                          // Blank until the formatter is ready, and for a
                          // currency the statics don't hold.
                          final price = widget.showProductDetails
                              ? widget.formatter?.money(
                                      productUnitPrice(
                                        product,
                                        vendorDoc: widget.vendorDoc,
                                      ),
                                    ) ??
                                    ''
                              : '';
                          return Container(
                            color: isHighlighted ? tokens.accentSoft : null,
                            child: InkWell(
                              onTap: () => onSelected(opt),
                              child: Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: Padding(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: InSpacing.md(context),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Row(
                                              children: [
                                                Flexible(
                                                  child: OverflowTooltipText(
                                                    product.productKey,
                                                    style: TextStyle(
                                                      color: tokens.ink,
                                                      fontSize: 13,
                                                      fontWeight:
                                                          FontWeight.w500,
                                                    ),
                                                  ),
                                                ),
                                                ProductStockLabel(
                                                  quantity:
                                                      product.inStockQuantity,
                                                  show: widget.showStock,
                                                ),
                                              ],
                                            ),
                                          ),
                                          // Tells products with one name
                                          // apart (invoiceninja/app#269).
                                          if (price.isNotEmpty) ...[
                                            const SizedBox(width: InSpacing.sm),
                                            LtrText(
                                              price,
                                              style: moneyTextStyle(
                                                color: tokens.ink2,
                                                fontSize: 12,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                      if (widget.showProductDetails &&
                                          product.notes.isNotEmpty)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            top: 2,
                                          ),
                                          child: Text(
                                            // The dates the keyword becomes, as
                                            // in the picker sheet and the
                                            // Products list
                                            // (invoiceninja/app#93).
                                            expandDatePlaceholders(
                                              product.notes,
                                              formatter: widget.formatter,
                                            ).split('\n').first,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: tokens.ink3,
                                              fontSize: 11,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

const _kProductCellTextStyle = TextStyle(fontSize: 13);

/// Width the Item cell's ▾ takes from its text — shared with the cut-off
/// measurement below, which otherwise missed every name the arrow covered.
const double _kProductCellSuffixW = 28;

/// The Item cell is one line wide, so a long product name is cut off at the
/// cell's edge. Hovering a cut-off name shows all of it (beta feedback) —
/// only while the cell is not being typed in, where the caret already scrolls
/// the text and a tooltip would sit over the options popover.
///
/// Hover only: `TooltipTriggerMode.manual` keeps the tooltip's long-press
/// recognizer away from the field's own long press (select a word) on touch.
class _CutOffNameTooltip extends StatefulWidget {
  const _CutOffNameTooltip({
    required this.controller,
    required this.focusNode,
    required this.child,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final Widget child;

  @override
  State<_CutOffNameTooltip> createState() => _CutOffNameTooltipState();
}

class _CutOffNameTooltipState extends State<_CutOffNameTooltip> {
  /// Holds the field's State across the tooltip coming and going. `Tooltip`
  /// with nothing to say builds its child bare, so a name crossing the cell's
  /// width — or the cell taking focus — moves the field in the tree; without
  /// the key that is a new field, and the caret and focus are gone.
  final _fieldKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final field = KeyedSubtree(key: _fieldKey, child: widget.child);
    return LayoutBuilder(
      builder: (context, constraints) => ListenableBuilder(
        listenable: Listenable.merge([widget.controller, widget.focusNode]),
        builder: (context, _) {
          final text = widget.controller.text;
          final cutOff =
              !widget.focusNode.hasFocus &&
              textOverflows(
                context,
                text: text,
                // What the field draws with: Material 3's input style under
                // the cell's own size, not the ambient text style.
                style: Theme.of(
                  context,
                ).textTheme.bodyLarge?.merge(_kProductCellTextStyle),
                maxWidth:
                    constraints.maxWidth -
                    2 * _kCellPadH -
                    _kProductCellSuffixW,
              );
          if (!cutOff) return field;
          return Tooltip(
            message: text,
            triggerMode: TooltipTriggerMode.manual,
            child: field,
          );
        },
      ),
    );
  }
}

sealed class _ProductOption {
  String get label;
}

class _ProductExisting implements _ProductOption {
  _ProductExisting(this.product);
  final Product product;
  @override
  String get label => product.productKey;
}

class _ProductCreate implements _ProductOption {
  _ProductCreate(this.label);
  @override
  final String label;
}

/// Inline tax dropdown — small list (rarely > 30 rates), so we materialize
/// the watch and feed an `Autocomplete<TaxRate>` for filterable picking.
/// A switch-typed custom field: a compact checkbox centred in its column.
///
/// The whole cell takes the tap, so the compact box (32 px, shrink-wrapped —
/// on touch the padded 48 px target would grow every row by 14 px) is not
/// the only thing to hit. Null [onChanged] disables it.
class _SwitchCell extends StatelessWidget {
  const _SwitchCell({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final onChanged = this.onChanged;
    return Tooltip(
      message: label,
      // The checkbox's `semanticLabel` already names it.
      excludeFromSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // The checkbox carries the semantics, label and toggle action both.
        excludeFromSemantics: true,
        onTap: onChanged == null ? null : () => onChanged(!value),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: _kRowContentHeight),
          child: Center(
            child: Checkbox(
              value: value,
              onChanged: onChanged == null
                  ? null
                  : (v) => onChanged(v ?? false),
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
              semanticLabel: label,
            ),
          ),
        ),
      ),
    );
  }
}

/// A dropdown-typed custom field, as a menu of its [options].
///
/// Not `SearchableDropdownField`, which the edit dialog uses: its ✕ + ▾
/// suffix alone is 72–96 px, its outlined field ~56 px tall — wider than the
/// column and taller than the row (its popover no longer is: it widens
/// through `WidePickerPopover`). A menu sizes to its options,
/// raises no keyboard on a tablet and is one Tab stop. Styled like the tax
/// cell beside it: borderless, the label as the empty cell's hint, a ▾.
///
/// [options] leads with the blank (`customFieldDropdownItems`), which clears
/// the value. Null [onChanged] disables the cell.
class _ChoiceMenuCell extends StatelessWidget {
  const _ChoiceMenuCell({
    required this.label,
    required this.options,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final List<String> options;
  final String value;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final onChanged = this.onChanged;
    return BackDismissibleMenuAnchor(
      menuChildren: [
        for (final option in options)
          MenuItemButton(
            onPressed: onChanged == null ? null : () => onChanged(option),
            leadingIcon: SizedBox(
              width: 18,
              child: option == value && option.isNotEmpty
                  ? Icon(Icons.check, size: 16, color: tokens.ink)
                  : null,
            ),
            child: Text(
              option.isEmpty ? context.tr('none') : option,
              style: TextStyle(
                fontSize: 13,
                color: option.isEmpty ? tokens.ink3 : tokens.ink,
              ),
            ),
          ),
      ],
      builder: (context, controller, _) {
        final toggle = onChanged == null
            ? null
            : () => controller.isOpen ? controller.close() : controller.open();
        // One node — "Color, Blue, button" — rather than the label and value
        // here followed by the same value again from the Text below.
        return Semantics(
          button: true,
          enabled: toggle != null,
          label: label,
          value: value,
          onTap: toggle,
          excludeSemantics: true,
          // A local Material, or the InkWell's focus / hover / press ink paints
          // on the Scaffold's — under the table's opaque surface and the row's
          // hover fill, a Tab stop nobody can see (the `Ink` rule,
          // docs/sidebar-and-shell.md).
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: toggle,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: _kRowContentHeight,
                ),
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(start: _kCellPadH),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          value.isEmpty ? label : value,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: value.isEmpty ? tokens.ink3 : tokens.ink,
                          ),
                        ),
                      ),
                      Icon(Icons.arrow_drop_down, size: 18, color: tokens.ink3),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A dropdown-typed custom field with more options than a menu should list
/// (`_kMaxMenuOptions`): typed to filter, like the tax cell.
///
/// The rules `docs/pickers.md` records for `SearchableDropdownField`, applied
/// to a cell that can't be one (its suffix and height don't fit a row):
///  * the idle list leads with the stored value and ends with the blank, so
///    the default highlight — row 0, which Enter picks — keeps the value
///    rather than clearing it, and text equal to the value is not a query;
///  * a tap re-opens the whole list, by writing the text away and back —
///    `RawAutocomplete` recomputes options only on a text change;
///  * re-picking the value already held closes the list — `_select` returns
///    early on an unchanged selection, before it hides the overlay;
///  * leaving the cell keeps a typed option's exact name and puts anything
///    else back to the stored value.
class _ChoiceSearchCell extends StatefulWidget {
  const _ChoiceSearchCell({
    required this.label,
    required this.options,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final List<String> options;
  final String value;
  final ValueChanged<String>? onChanged;

  @override
  State<_ChoiceSearchCell> createState() => _ChoiceSearchCellState();
}

class _ChoiceSearchCellState extends State<_ChoiceSearchCell> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.value,
  );
  final FocusNode _focusNode = FocusNode();

  /// `RawAutocomplete` clamps the old highlight onto a new list rather than
  /// resetting it, so a list recomputed after the user arrowed down would
  /// leave Enter on whatever row that index now holds. Held, not read once:
  /// see `SearchableDropdownField._highlight`.
  ValueNotifier<int>? _highlight;
  bool _resetHighlight = false;

  /// The text the options were last built for. `optionsBuilder` also runs on a
  /// caret move, and resetting the highlight then would undo the arrow keys.
  String? _optionsText;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChange);
  }

  @override
  void didUpdateWidget(_ChoiceSearchCell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_focusNode.hasFocus && widget.value != oldWidget.value) {
      _controller.text = widget.value;
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChange);
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  List<String> _idle() => [
    if (widget.value.isNotEmpty) widget.value,
    for (final o in widget.options)
      if (o.isNotEmpty && o != widget.value) o,
    '',
  ];

  Iterable<String> _optionsFor(TextEditingValue text) {
    if (text.text != _optionsText) {
      _optionsText = text.text;
      _resetHighlight = true;
    }
    final words = foldedSearchWords(text.text);
    if (words.isEmpty || text.text == widget.value) return _idle();
    return widget.options.where(
      (o) => o.isNotEmpty && fieldsMatchEveryWord(words, [o]),
    );
  }

  void _commit(String option) {
    if (option == widget.value) {
      _controller.text = widget.value;
      _focusNode.unfocus();
      return;
    }
    widget.onChanged?.call(option);
  }

  void _reopen() {
    // A mid-edit tap places a caret in the user's own query; leave it be.
    if (_controller.text != widget.value) return;
    if (_controller.value.isComposingRangeValid) return;
    final text = _controller.text;
    // Writing an identical value notifies nobody, so an empty field needs a
    // non-empty sentinel or the bounce does nothing.
    _controller.value = TextEditingValue(text: text.isEmpty ? ' ' : '');
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection(baseOffset: 0, extentOffset: text.length),
    );
  }

  void _onFocusChange() {
    if (_focusNode.hasFocus) return;
    final typed = _controller.text.trim().toLowerCase();
    if (typed.isNotEmpty && typed != widget.value.toLowerCase()) {
      for (final o in widget.options) {
        if (o.toLowerCase() == typed) {
          _controller.text = o;
          widget.onChanged?.call(o);
          return;
        }
      }
    }
    if (_controller.text != widget.value) _controller.text = widget.value;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final onChanged = widget.onChanged;
    return RawAutocomplete<String>(
      textEditingController: _controller,
      focusNode: _focusNode,
      displayStringForOption: (o) => o,
      optionsViewOpenDirection: OptionsViewOpenDirection.mostSpace,
      optionsBuilder: _optionsFor,
      onSelected: _commit,
      fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
        return TextField(
          controller: controller,
          focusNode: focusNode,
          enabled: onChanged != null,
          // On native touch nothing else can close the popover — see
          // `picker_dismissal.dart`. On desktop this is the SDK default.
          onTapOutside: dismissPickerOnTapOutside(focusNode),
          onTap: _reopen,
          onSubmitted: (_) => onFieldSubmitted(),
          textAlignVertical: TextAlignVertical.center,
          style: const TextStyle(fontSize: 13),
          decoration: InputDecoration(
            hintText: widget.label,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: _kCellPadH,
              vertical: _kCellPadH,
            ),
            border: _cellBorder(tokens),
            enabledBorder: _cellBorder(tokens),
            focusedBorder: _cellBorder(tokens, focused: true),
            suffixIcon: ExcludeSemantics(
              child: Icon(Icons.arrow_drop_down, size: 18, color: tokens.ink3),
            ),
            suffixIconConstraints: const BoxConstraints(
              minWidth: 28,
              minHeight: 28,
            ),
          ),
        );
      },
      optionsViewBuilder: (context, onSelected, options) {
        final highlighted = AutocompleteHighlightedOption.of(context);
        _highlight = context
            .dependOnInheritedWidgetOfExactType<AutocompleteHighlightedOption>()
            ?.notifier;
        if (_resetHighlight) {
          _resetHighlight = false;
          // Post-frame: writing the notifier mid-build would rebuild its
          // dependents mid-build.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _highlight?.value = 0;
          });
        }
        return BackDismissiblePickerOverlay(
          focusNode: _focusNode,
          child: Material(
            elevation: 4,
            color: tokens.surface,
            shape: RoundedRectangleBorder(
              side: BorderSide(color: tokens.border),
              borderRadius: BorderRadius.circular(InRadii.r2),
            ),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: ListView.builder(
                addAutomaticKeepAlives: false,
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                itemCount: options.length,
                itemBuilder: (context, i) {
                  final option = options.elementAt(i);
                  final isHighlighted = i == highlighted;
                  if (isHighlighted) {
                    // Keep the row the arrow keys moved to in view.
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (context.mounted) {
                        Scrollable.ensureVisible(context, alignment: 0.5);
                      }
                    });
                  }
                  return Material(
                    color: isHighlighted
                        ? tokens.surfaceAlt
                        : Colors.transparent,
                    child: InkWell(
                      // Not `onSelected` for the value already held — see
                      // the class doc.
                      onTap: () => option == widget.value
                          ? _commit(option)
                          : onSelected(option),
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: InSpacing.md(context),
                          vertical: 10,
                        ),
                        child: Text(
                          option.isEmpty ? context.tr('none') : option,
                          style: TextStyle(
                            color: option.isEmpty ? tokens.ink3 : tokens.ink,
                            fontSize: 13,
                            fontWeight:
                                option.isNotEmpty && option == widget.value
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A line's tax category, as a menu of [kProductTaxCategories] — shown in the
/// first tax slot while the company calculates taxes, for a line whose
/// category the server taxes by ([taxCategoryKeepsManualRates] false).
///
/// Override Tax is in the list: it is how a line gets its rate pickers back.
/// Styled like `_ChoiceMenuCell` beside it — borderless, a ▾, one Tab stop.
/// Null [onChanged] disables the cell.
class _TaxCategoryCell extends StatelessWidget {
  const _TaxCategoryCell({
    required this.value,
    required this.onChanged,
    this.autofocus = false,
  });

  final String value;
  final ValueChanged<String>? onChanged;

  /// Take focus on mount — it has just replaced the control the user used.
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final onChanged = this.onChanged;
    final label = context.tr('tax_category');
    final labelKey = kProductTaxCategories[value];
    final display = labelKey == null ? '' : context.tr(labelKey);
    return BackDismissibleMenuAnchor(
      menuChildren: [
        for (final MapEntry(key: id, value: key)
            in kProductTaxCategories.entries)
          MenuItemButton(
            onPressed: onChanged == null ? null : () => onChanged(id),
            leadingIcon: SizedBox(
              width: 18,
              child: id == value
                  ? Icon(Icons.check, size: 16, color: tokens.ink)
                  : null,
            ),
            child: Text(
              context.tr(key),
              style: TextStyle(fontSize: 13, color: tokens.ink),
            ),
          ),
      ],
      builder: (context, controller, _) {
        final toggle = onChanged == null
            ? null
            : () => controller.isOpen ? controller.close() : controller.open();
        // The full name on hover / long-press: a narrow column still cuts a
        // long one ("Tax-free intra-community delivery"). Always mounted,
        // only its message varying.
        return Tooltip(
          message: display.isEmpty ? label : display,
          excludeFromSemantics: true,
          child: Semantics(
            button: true,
            enabled: toggle != null,
            label: label,
            value: display,
            onTap: toggle,
            excludeSemantics: true,
            // A local Material for the InkWell's ink — the `Ink` rule,
            // docs/sidebar-and-shell.md.
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: toggle,
                autofocus: autofocus,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: _kRowContentHeight,
                  ),
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(
                      start: _kCellPadH,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            display.isEmpty ? label : display,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.end,
                            style: TextStyle(
                              fontSize: 13,
                              color: display.isEmpty ? tokens.ink3 : tokens.ink,
                            ),
                          ),
                        ),
                        Icon(
                          Icons.arrow_drop_down,
                          size: 18,
                          color: tokens.ink3,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The switch from an Override line's rates back to a tax category — React's
/// ⟳ beside the first tax rate (`useResolveInputField`). Sets the category
/// the server would give the line, which the menu that replaces the rates
/// then lets the user change.
///
/// Always mounted beside the first tax cell, collapsing to nothing while not
/// [visible], so the cell's place in the tree never depends on it
/// (invoiceninja/app#203). Its slot is sized from the touch branch and the
/// button pinned to it (`docs/touch-targets.md` trap 5), the way
/// `EntityActionsPopupButton` sits in `colWMoreMenu()`.
class _UseTaxCategoryButton extends StatelessWidget {
  const _UseTaxCategoryButton({required this.visible, required this.onPressed});

  final bool visible;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    if (!visible) return const SizedBox.shrink();
    final tokens = context.inTheme;
    final size = actionButtonSize();
    return SizedBox(
      width: size,
      child: IconButton(
        // Not "Tax Category" — that names the column; this is the action.
        tooltip: context.tr('use_tax_category'),
        onPressed: onPressed,
        style: IconButton.styleFrom(
          fixedSize: Size.square(size),
          minimumSize: Size.zero,
          maximumSize: Size.infinite,
          padding: EdgeInsets.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        icon: Icon(Icons.repeat, size: 16, color: tokens.ink3),
      ),
    );
  }
}

class _TaxCell extends StatefulWidget {
  const _TaxCell({
    required this.companyId,
    required this.services,
    required this.formatter,
    required this.initialName,
    required this.initialRate,
    required this.onSelected,
    this.autofocus = false,
  });

  final String companyId;
  final Services services;
  final Formatter? formatter;

  /// Take focus on mount — it has just replaced the category menu the user
  /// picked Override Tax from.
  final bool autofocus;
  final String initialName;
  final Decimal initialRate;
  final ValueChanged<TaxRate?> onSelected;

  @override
  State<_TaxCell> createState() => _TaxCellState();
}

class _TaxCellState extends State<_TaxCell> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: _displayFor(
        widget.initialName,
        widget.initialRate,
        widget.formatter,
      ),
    );
    _focusNode = FocusNode();
    _ratesStream = widget.services.taxRates.watchAll(
      companyId: widget.companyId,
    );
  }

  /// Cached, not rebuilt per frame. One of these exists per line-item row and
  /// the table rebuilds on every keystroke, so a stream opened in `build` tore
  /// down and restarted a Drift query per row per frame. Same fix as
  /// `_LineItemTableDesktopState._companyStream` above.
  late Stream<List<TaxRate>> _ratesStream;

  @override
  void didUpdateWidget(_TaxCell oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Only on an actual company switch — re-creating it on any other rebuild is
    // the churn the cached stream exists to avoid.
    if (widget.companyId != oldWidget.companyId ||
        widget.services != oldWidget.services) {
      _ratesStream = widget.services.taxRates.watchAll(
        companyId: widget.companyId,
      );
    }
    if (!_focusNode.hasFocus &&
        (widget.initialName != oldWidget.initialName ||
            widget.initialRate != oldWidget.initialRate ||
            widget.formatter != oldWidget.formatter)) {
      _controller.text = _displayFor(
        widget.initialName,
        widget.initialRate,
        widget.formatter,
      );
    }
  }

  static String _displayFor(String name, Decimal rate, Formatter? formatter) {
    if (name.isEmpty) return '';
    final pct = formatter?.percent(rate.toDouble()) ?? '$rate%';
    return '$name $pct';
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  InputDecoration _decoration(BuildContext context) {
    final tokens = context.inTheme;
    return InputDecoration(
      hintText: context.tr('tax'),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: _kCellPadH,
        vertical: _kCellPadH,
      ),
      border: _cellBorder(tokens),
      enabledBorder: _cellBorder(tokens),
      focusedBorder: _cellBorder(tokens, focused: true),
      suffixIcon: ExcludeSemantics(
        child: Icon(Icons.arrow_drop_down, size: 18, color: tokens.ink3),
      ),
      // Without this the suffix icon imposes the 48 px
      // `kMinInteractiveDimension` and this cell rides taller than the
      // no-suffix cells, breaking the row's centerline.
      suffixIconConstraints: const BoxConstraints(minWidth: 28, minHeight: 28),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return StreamBuilder<List<TaxRate>>(
      stream: _ratesStream,
      builder: (context, snapshot) {
        final rates = snapshot.data ?? const <TaxRate>[];
        return RawAutocomplete<_TaxOption>(
          textEditingController: _controller,
          focusNode: _focusNode,
          displayStringForOption: (opt) => opt.display,
          // Flip above the field when there is more room there. Left at the
          // `.down` default — as this cell alone was — a tax cell on the last
          // row of a long invoice gets only the space beneath it, floored at a
          // ~48 px sliver. The other four pickers already pass this.
          optionsViewOpenDirection: OptionsViewOpenDirection.mostSpace,
          optionsBuilder: (value) {
            final words = foldedSearchWords(value.text);
            final filtered = words.isEmpty
                ? rates
                : rates.where((r) => fieldsMatchEveryWord(words, [r.name]));
            return [
              const _TaxOption.none(),
              for (final r in filtered) _TaxOption.rate(r),
            ];
          },
          onSelected: (opt) {
            widget.onSelected(opt.rate);
          },
          fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
            return TextField(
              controller: controller,
              focusNode: focusNode,
              autofocus: widget.autofocus,
              // On native touch nothing else can close the popover — see
              // `picker_dismissal.dart`. On desktop this is the SDK default.
              onTapOutside: dismissPickerOnTapOutside(focusNode),
              onSubmitted: (_) => onFieldSubmitted(),
              textAlign: TextAlign.end,
              textAlignVertical: TextAlignVertical.center,
              readOnly: rates.isEmpty,
              style: const TextStyle(fontSize: 13),
              decoration: _decoration(context),
            );
          },
          // No `Align` of our own: `RawAutocomplete` already wraps this in
          // `ConstrainedBox(tight) -> Align`, and a bare `Align` shrink-wraps
          // only under an infinite constraint — so ours would fill the whole
          // bounding box and leave the SDK's alignment nothing to move.
          optionsViewBuilder: (context, onSelected, options) =>
              BackDismissiblePickerOverlay(
                focusNode: _focusNode,
                child: Material(
                  elevation: 4,
                  color: tokens.surface,
                  shape: RoundedRectangleBorder(
                    side: BorderSide(color: tokens.border),
                    borderRadius: BorderRadius.circular(InRadii.r2),
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxHeight: 240,
                      maxWidth: 280,
                    ),
                    child: ListView.builder(
                      addAutomaticKeepAlives: false,
                      shrinkWrap: true,
                      padding: EdgeInsets.zero,
                      itemCount: options.length,
                      itemBuilder: (context, i) {
                        final opt = options.elementAt(i);
                        return InkWell(
                          onTap: () => onSelected(opt),
                          child: Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: InSpacing.md(context),
                              vertical: 10,
                            ),
                            child: Text(
                              opt.displayLocalized(widget.formatter).isEmpty
                                  ? context.tr('none')
                                  : opt.displayLocalized(widget.formatter),
                              style: TextStyle(color: tokens.ink, fontSize: 13),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
        );
      },
    );
  }
}

class _TaxOption {
  const _TaxOption.none() : rate = null;
  const _TaxOption.rate(TaxRate this.rate);
  final TaxRate? rate;
  String get display => rate == null ? '' : '${rate!.name} ${rate!.rate}%';

  /// Display formatted with the company's decimal separator. EU users
  /// see `19,0%` instead of `19.0%`.
  String displayLocalized(Formatter? formatter) {
    if (rate == null) return '';
    final pct = formatter?.percent(rate!.rate.toDouble()) ?? '${rate!.rate}%';
    return '${rate!.name} $pct';
  }
}
