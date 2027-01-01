import 'dart:async';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/expense_lines_pref.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/task_lines_pref.dart';
import 'package:admin/data/db/dao/product_dao.dart';
import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/data/models/domain/billing/line_item_type.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/company_custom_fields.dart';
import 'package:admin/data/models/domain/enabled_modules.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/domain/expense_category.dart';
import 'package:admin/data/models/domain/group_setting.dart';
import 'package:admin/data/models/domain/product.dart';
import 'package:admin/data/models/domain/project.dart';
import 'package:admin/data/models/domain/tag.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/value/currency.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/repositories/product_repository.dart';
import 'package:admin/data/repositories/search_fetch.dart';
import 'package:admin/data/services/barcode_scanner.dart';
import 'package:admin/domain/billing/invoice_line_grouping.dart';
import 'package:admin/domain/date_placeholders.dart';
import 'package:admin/domain/entity_state.dart';
import 'package:admin/domain/expenses/expense_markup.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/picker_catalog.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/utils/haptics.dart';
import 'package:admin/ui/core/widgets/back_dismissible_menu_anchor.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/core/widgets/overflow_tooltip_text.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/billing_shared/add_unbilled/expense_billing.dart';
import 'package:admin/ui/features/billing_shared/add_unbilled/expense_lines_choice.dart';
import 'package:admin/ui/features/billing_shared/add_unbilled/task_lines_choice.dart';
import 'package:admin/ui/features/billing_shared/add_unbilled/unbilled_line_items.dart';
import 'package:admin/ui/features/billing_shared/line_item_editor/product_stock_label.dart';
import 'package:admin/ui/features/billing_shared/line_item_picker/line_item_picker_result.dart';
import 'package:admin/ui/features/billing_shared/line_item_picker/line_item_picker_summary.dart';
import 'package:admin/ui/features/billing_shared/line_item_picker/product_tag_strip.dart';
import 'package:admin/ui/features/billing_shared/line_item_picker/quick_product_dialog.dart';
import 'package:admin/ui/features/expenses/widgets/expense_create_dialog.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/utils/search_fold.dart';
import 'package:collection/collection.dart';
import 'package:decimal/decimal.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:admin/utils/number_label.dart';

/// The `client_status` value (server) and status-tab mode (Drift) the
/// picker's Tasks tab lists: logged and not yet invoiced.
const _kTaskPickerMode = 'uninvoiced';

/// The same pair for the Expenses tab: billable and not yet invoiced — never
/// `uninvoiced`, which also matches a non-billable overhead expense.
const _kExpensePickerMode = 'pending';

/// How many pages of products a search or a tag lists.
const _kProductPages = 4;

/// Tabbed multi-select picker body for the billing-doc edit screens.
///
/// Three tabs — Products / Tasks / Expenses — surface as available based on
/// `showTasksAndExpenses`, the company's `enabled_modules` mask, and whether
/// a client is selected on the draft. Returns the chosen [LineItem]s plus an
/// optional `projectIdHint` so the caller can inherit a picked task's project
/// when the draft has none.
///
/// Hosted by `line_item_picker_sheet.dart`'s responsive chrome
/// (showDialog ≥720 px, showModalBottomSheet below) — this widget is the
/// inner body and is chrome-agnostic.
class LineItemPickerBody extends StatefulWidget {
  const LineItemPickerBody({
    super.key,
    required this.companyId,
    required this.clientId,
    required this.showTasksAndExpenses,
    required this.invoiceInclusive,
    required this.excludedTaskIds,
    required this.excludedExpenseIds,
    required this.formatter,
    this.headedProjectIds = const {},
    this.showStockQuantity = false,
    this.linksExpenses = false,
    this.partyTaxExempt = false,
    this.vendorDoc = false,
    this.allowOptional = false,
    this.productsAsTasks = false,
    this.maxHeight,
    this.filterAtBottom = false,
  });

  final String companyId;
  final String clientId;
  final bool showTasksAndExpenses;

  /// Projects the target doc already shows a task line for — they don't get a
  /// second project header. See `InvoiceAppendContext`.
  final Set<String> headedProjectIds;

  /// The target doc's `usesInclusiveTaxes` — governs whether a picked
  /// expense bills its gross (inclusive doc extracts the tax) or net
  /// (exclusive doc adds it on top). See `expenseInvoiceLineItem`.
  final bool invoiceInclusive;
  final Set<String> excludedTaskIds;
  final Set<String> excludedExpenseIds;
  final Formatter? formatter;

  /// `docTypeIsInvoice` — gates the bracketed in-stock count (`[N]`) on each
  /// product row. ANDed with the live company's `trackInventory` below.
  final bool showStockQuantity;

  /// Saving the document marks each picked expense invoiced (an invoice,
  /// `BillingDocType.linksExpenses`): the expense lines' note says so only
  /// then.
  final bool linksExpenses;

  /// The document's client or vendor is tax exempt: a picked product's blank
  /// tax slots stay blank ([lineItemFromProduct]).
  final bool partyTaxExempt;

  /// The document buys from a vendor (a purchase order): each product is
  /// listed and filled at its cost, not its sale price ([productUnitPrice]).
  final bool vendorDoc;

  /// The document takes optional lines (a quote), so a product marked
  /// optional is added as one ([lineItemFromProduct]).
  final bool allowOptional;

  /// Opened from the Tasks tab: a picked product is an hourly line there, not a
  /// product line on the other tab (invoiceninja/app#234, as in React).
  final bool productsAsTasks;

  /// Caps the body's overall height — non-null inside a bottom sheet so the
  /// modal honors the standard 0.85·screen cap; null inside a Dialog whose
  /// outer SizedBox already enforces a height.
  final double? maxHeight;

  /// Puts the filter above the footer instead of under the header — the
  /// phone sheet's layout. The sheet is bottom-anchored and sizes to its
  /// content, so a top filter sat out of thumb reach *and* slid down the
  /// screen with every keystroke that shrank the list; at the bottom it stays
  /// put, just above the keyboard. The wide dialog keeps the desktop order.
  final bool filterAtBottom;

  @override
  State<LineItemPickerBody> createState() => _LineItemPickerBodyState();
}

class _LineItemPickerBodyState extends State<LineItemPickerBody>
    with TickerProviderStateMixin {
  // Tabs we render — derived once from props + the auth-session company.
  late final List<_TabKind> _tabs;
  late final TabController _tabCtl;

  // Shared filter input across tabs (matches admin-portal + the screenshot).
  final TextEditingController _filterCtl = TextEditingController();
  String _filter = '';
  Timer? _productDebounce;
  String _productSearch = '';

  // Data — Tasks/Expenses preload once (one client, small N); Products
  // re-issues `watchPage(search:)` on each filter change.
  bool _loadingTasksExpenses = true;
  bool _failedTasksExpenses = false;

  /// The pull failed for want of a connection, which the list says instead of
  /// calling it an error.
  bool _offlineTasksExpenses = false;
  List<Task> _tasks = const [];
  List<Expense> _expenses = const [];

  bool _loadingProducts = true;
  List<Product> _products = const [];
  StreamSubscription<List<Product>>? _productSub;

  /// The tags a product can carry, for the row beside the filter; none, no
  /// row. [_selTags] are the ones the products are narrowed to.
  List<Tag> _tags = const [];
  final Set<String> _selTags = <String>{};
  StreamSubscription<List<Tag>>? _tagSub;

  /// Whether this phone can scan a barcode (`docs/barcode-scanning.md`).
  bool _canScan = false;

  /// A scanned code still waiting for its product: ticked as soon as the
  /// search for it holds exactly one product whose key or custom field is
  /// the code. Dropped when the filter changes to anything else.
  String? _pendingScan;

  /// The column the products are listed by ([DevicePrefKeys.productPickerSort]).
  late String _productSort;

  // Selection state — keyed by entity id per tab.
  final Set<String> _selProducts = <String>{};
  final Set<String> _selTasks = <String>{};
  final Set<String> _selExpenses = <String>{};

  /// Resolved [Product]s for the current product selection, keyed by id. The
  /// Products tab uses server-side search, so `_products` is replaced wholesale
  /// on every filter change — a product selected under one search term would
  /// vanish from `_products` (and the picker result + footer count) under the
  /// next. This map retains the selection across filter changes so
  /// [_selectedLineItems] materializes every picked product, not just those in
  /// the current search window. Kept in lockstep with [_selProducts] at every
  /// mutation site (toggle / select-all / clear). Tasks/Expenses don't need
  /// this — they're preloaded once and filtered in-memory.
  final Map<String, Product> _selectedProductsById = <String, Product>{};

  /// `create_product` — gates the inline "Create «name»" row.
  bool _canCreateProducts = false;

  /// `create_expense` gates the Expenses tab's New Expense button.
  bool _canCreateExpenses = false;

  // Lookup name maps populated once at picker open via the lightweight
  // `watchActiveNames` streams (clients/projects/vendors) and the
  // `watchActive` stream (expense categories). Resolve in tens of ms for
  // typical accounts; while still loading, rows render with the
  // enrichment lines blank (no placeholder/crash).
  Map<String, String> _clientNames = const {};
  Map<String, String> _projectNames = const {};
  Map<String, String> _vendorNames = const {};
  Map<String, String> _categoryNames = const {};

  /// The names the expense lines' headings print: archived included, a blank
  /// name left blank, never an id ([loadExpenseLineNames]). The maps above
  /// are the rows' own, which fall back to an id.
  ({Map<String, String> categories, Map<String, String> vendors})
  _headingNames = (categories: const {}, vendors: const {});

  // Loaded for the task→invoice rate cascade — a picked task at rate 0
  // inherits the project / client / company `default_task_rate` instead of $0.
  Company? _company;
  Client? _client;
  GroupSetting? _group;
  Map<String, Project> _projectsById = const {};

  /// How the picked tasks become lines; remembered on the device.
  TaskLineGrouping _taskLines = TaskLineGrouping.perTask;

  /// User id → name, for "grouped by person"; loaded when first chosen.
  Map<String, String> _personNames = const {};

  /// How the picked expenses become lines; remembered on the device.
  ExpenseLineGrouping _expenseLines = ExpenseLineGrouping.perExpense;

  /// The markup the picked expenses are billed at, as typed: seeded from the
  /// default (Expense Settings) and changeable for this bill only.
  ExpenseMarkupInput _markupInput = const ExpenseMarkupInput();

  /// Whether the company has the minimum markup setting.
  bool _offersMinimum = false;

  /// Set once the markup is typed, so a default that loads late doesn't
  /// overwrite it.
  bool _markupTouched = false;

  @override
  void initState() {
    super.initState();
    final services = context.read<Services>();
    final session = services.auth.session.value;
    final modules = session?.currentCompany?.enabledModules ?? 0;
    // Tabs are gated by the caller's `showTasksAndExpenses` (PO ⇒ false) and
    // the company's enabled-modules mask. **Not** by `clientId` — a draft
    // with no client picked yet still shows Tasks / Expenses tabs, and the
    // tab content surfaces rows where `client_id` is blank (i.e., not
    // assigned to any client). When a client is set, both client-blank and
    // client-matching rows show. See the local filter in
    // `_loadTasksAndExpenses` below.
    final tasksOn =
        widget.showTasksAndExpenses &&
        isModuleEnabled(modules, EnabledModule.tasks);
    final expensesOn =
        widget.showTasksAndExpenses &&
        isModuleEnabled(modules, EnabledModule.expenses);
    _tabs = [
      _TabKind.products,
      if (tasksOn) _TabKind.tasks,
      if (expensesOn) _TabKind.expenses,
    ];
    _canCreateProducts =
        session?.currentCompany?.can('create_product') ?? false;
    _canCreateExpenses =
        session?.currentCompany?.can('create_expense') ?? false;
    _tabCtl = TabController(length: _tabs.length, vsync: this);
    _tabCtl.addListener(() => setState(() {}));
    _filterCtl.addListener(_onFilterChanged);
    _productSort =
        services.devicePrefs.read(DevicePrefKeys.productPickerSort) ??
        ProductFieldIds.productKey;
    _taskLines = TaskLinesPref.read(services);
    if (_taskLines == TaskLineGrouping.byPerson) _loadPersonNames();
    _expenseLines = ExpenseLinesPref.read(services);
    if (_tabs.contains(_TabKind.expenses)) {
      _loadExpenseDefaults(services);
    }
    _subscribeProducts(initial: true);
    unawaited(_watchTags(services).catchError((_) {}));
    context.read<BarcodeScanner?>()?.isSupported().then((ok) {
      if (ok && mounted) setState(() => _canScan = true);
    });
    _loadTasksAndExpenses();
    _loadLookupMaps();
    _loadRateContext();
  }

  /// Load the company (and the target client, if any) so the task→invoice
  /// rate cascade can fall back from `task.rate` to the client / company
  /// `default_task_rate` when a picked task's own rate is 0.
  Future<void> _loadRateContext() async {
    final services = context.read<Services>();
    final company = await services.company.get(widget.companyId);
    final client = widget.clientId.isEmpty
        ? null
        : await services.clients
              .watchByRealId(companyId: widget.companyId, id: widget.clientId)
              .first;
    // Client's group tier of the rate cascade (was skipped).
    final group = (client == null || client.groupSettingsId.isEmpty)
        ? null
        : await services.groupSettings
              .watchByRealId(
                companyId: widget.companyId,
                id: client.groupSettingsId,
              )
              .first;
    if (!mounted) return;
    setState(() {
      _company = company;
      _client = client;
      _group = group;
    });
    // Saved for a custom field the company has since dropped, or for another
    // company's: back to the item.
    if (!_productSortOptions().any((o) => o.id == _productSort)) {
      _productSort = ProductFieldIds.productKey;
      _subscribeProducts();
    }
  }

  /// What the products can be listed by: the item, its price (a purchase
  /// order's cost), and each custom field the company keeps on a product —
  /// where an article number lives (beta feedback, 2026-12-06).
  List<({String id, String label})> _productSortOptions() => [
    (id: ProductFieldIds.productKey, label: context.tr('product')),
    if (widget.vendorDoc)
      (id: ProductFieldIds.cost, label: context.tr('cost'))
    else
      (id: ProductFieldIds.price, label: context.tr('price')),
    for (final (i, id) in _kProductCustomSorts.indexed)
      if (_company?.customFieldLabel('product${i + 1}') case final label?
          when label.isNotEmpty)
        (id: id, label: label),
  ];

  void _sortProductsBy(String id) {
    if (id == _productSort) return;
    setState(() => _productSort = id);
    unawaited(
      context.read<Services>().devicePrefs.write(
        DevicePrefKeys.productPickerSort,
        id,
      ),
    );
    _subscribeProducts();
  }

  /// [rows] by the custom field being sorted on: numbers as numbers (9 before
  /// 10, whatever is around them) and products without a value last, neither
  /// of which the query's text order gives. A search keeps its best match
  /// first, and every other sort is the query's — but by name, a product with
  /// no name goes last rather than first.
  List<Product> _inSortOrder(List<Product> rows) {
    if (_productSearch.isEmpty && _productSort == ProductFieldIds.productKey) {
      bool named(Product p) => p.productKey.trim().isNotEmpty;
      if (rows.every(named)) return rows;
      return [...rows.where(named), ...rows.whereNot(named)];
    }
    final slot = _kProductCustomSorts.indexOf(_productSort);
    if (slot < 0 || _productSearch.isNotEmpty) return rows;
    String valueOf(Product p) => switch (slot) {
      0 => p.customValue1,
      1 => p.customValue2,
      2 => p.customValue3,
      _ => p.customValue4,
    }.trim().toLowerCase();
    return rows.sorted((a, b) {
      final (x, y) = (valueOf(a), valueOf(b));
      if (x.isEmpty != y.isEmpty) return x.isEmpty ? 1 : -1;
      final byValue = compareNatural(x, y);
      return byValue != 0
          ? byValue
          : compareNatural(
              a.productKey.toLowerCase(),
              b.productKey.toLowerCase(),
            );
    });
  }

  Future<void> _loadPersonNames() async {
    final names = await loadPersonNames(
      context.read<Services>(),
      widget.companyId,
    );
    if (mounted) setState(() => _personNames = names);
  }

  void _setTaskLines(TaskLineGrouping grouping) {
    setState(() => _taskLines = grouping);
    TaskLinesPref.write(context.read<Services>(), grouping);
    if (grouping == TaskLineGrouping.byPerson && _personNames.isEmpty) {
      _loadPersonNames();
    }
  }

  /// The headings' names and the default markup, its minimum in the
  /// document's currency.
  Future<void> _loadExpenseDefaults(Services services) async {
    final billing = await ExpenseBillingContext.load(
      services,
      widget.companyId,
      widget.clientId,
    );
    if (!mounted) return;
    setState(() {
      _headingNames = (
        categories: billing.categoryNames,
        vendors: billing.vendorNames,
      );
      _offersMinimum = billing.offersMinimum;
      if (_markupTouched) return;
      _markupInput = ExpenseMarkupInput.of(
        billing.defaultMarkup,
        widget.formatter,
        currencyId: billing.currencyId,
      );
    });
  }

  void _setExpenseLines(ExpenseLineGrouping grouping) {
    if (!mounted) return;
    setState(() => _expenseLines = grouping);
    ExpenseLinesPref.write(context.read<Services>(), grouping);
  }

  void _setMarkup(ExpenseMarkupInput input) {
    if (!mounted) return;
    setState(() {
      _markupInput = input;
      _markupTouched = true;
    });
  }

  /// The typed markup; null while it is no valid one, which holds Add back.
  ExpenseMarkup? get _markup => _markupInput.read(widget.formatter);

  List<Expense> get _pickedExpenses => [
    for (final e in _expenses)
      if (_selExpenses.contains(e.id)) e,
  ];

  List<Task> get _pickedTasks => [
    for (final t in _tasks)
      if (_selTasks.contains(t.id)) t,
  ];

  Future<void> _loadLookupMaps() async {
    final services = context.read<Services>();
    try {
      final results = await Future.wait<List<dynamic>>([
        services.clients.watchActiveNames(companyId: widget.companyId).first,
        services.projects.watchActiveNames(companyId: widget.companyId).first,
        services.vendors.watchActiveNames(companyId: widget.companyId).first,
        // ExpenseCategoryRepository exposes `watchActive` (full entities)
        // not `watchActiveNames` — see expense_category_repository.dart:71.
        // Slightly heavier than the id/name tuples, but the list is small
        // (categories are bundled in /refresh) so the cost is negligible.
        services.expenseCategories
            .watchActive(companyId: widget.companyId)
            .first,
      ]);
      if (!mounted) return;
      setState(() {
        _clientNames = {
          for (final r in (results[0] as List<({String id, String name})>))
            r.id: r.name,
        };
        _projectNames = {
          for (final r in (results[1] as List<({String id, String name})>))
            r.id: r.name,
          // An archived or never-browsed project, resolved by
          // [_loadTaskProjects] — `watchActiveNames` holds neither.
          for (final p in _projectsById.values) p.id: p.name,
        };
        _vendorNames = {
          for (final r in (results[2] as List<({String id, String name})>))
            r.id: r.name,
        };
        _categoryNames = {
          for (final c in (results[3] as List<ExpenseCategory>)) c.id: c.name,
        };
      });
    } catch (_) {
      // Look-up enrichment is best-effort — silently keep empty maps and
      // let rows render without the extra context. The picker still works.
    }
  }

  @override
  void dispose() {
    _productDebounce?.cancel();
    _productSub?.cancel();
    _tagSub?.cancel();
    _filterCtl.removeListener(_onFilterChanged);
    _filterCtl.dispose();
    _tabCtl.dispose();
    super.dispose();
  }

  // ── Data loading ─────────────────────────────────────────────────────

  /// Wrapper around `_loadTasksAndExpenses` that resets the failed/loading
  /// flags first so the user-visible Retry button can re-issue the same
  /// fetch path without a close-and-reopen cycle. Wired into
  /// `_FailedState.onRetry` on the Tasks / Expenses tabs.
  void _retryTasksAndExpenses() {
    if (!mounted) return;
    setState(() {
      _failedTasksExpenses = false;
      _loadingTasksExpenses = true;
    });
    _loadTasksAndExpenses();
  }

  Future<void> _loadTasksAndExpenses() async {
    if (!_tabs.contains(_TabKind.tasks) && !_tabs.contains(_TabKind.expenses)) {
      if (!mounted) return;
      setState(() => _loadingTasksExpenses = false);
      return;
    }
    final services = context.read<Services>();
    // Server pull is intentionally **not** scoped by `client_id` — the
    // picker shows rows that are either unassigned (`client_id == ''`) or
    // assigned to the active draft's client. Narrowing on the server would
    // drop the unassigned half. The local `where(...)` clause below
    // re-applies the "blank-or-match" rule.
    //
    // Tasks ask for `uninvoiced`; expenses for `pending` — billable
    // (`should_be_invoiced`) and on no invoice yet, the server's own
    // `ExpenseFilters::client_status` arm. `uninvoiced` listed company
    // overhead (a client-less, non-billable expense) on every client's
    // document; admin-portal's picker lists billable expenses only too.
    const taskFilters = <String, Set<String>>{
      'client_status': {_kTaskPickerMode},
    };
    const expenseFilters = <String, Set<String>>{
      'client_status': {_kExpensePickerMode},
    };
    // Page through the filtered result set (capped) with `ignoreCursor:true`
    // so the browsable list's keyset cursor is untouched. Cap protects the
    // picker open from a pathological company with thousands of unbilled
    // rows.
    Future<void> loadAll(
      Future<bool> Function({
        required String companyId,
        required int page,
        Set<EntityState> states,
        Map<String, Set<String>> extraFilters,
        bool ignoreCursor,
      })
      ensurePage,
      Map<String, Set<String>> filters,
    ) async {
      const maxPages = 5;
      for (var page = 1; page <= maxPages; page++) {
        final more = await ensurePage(
          companyId: widget.companyId,
          page: page,
          states: const {EntityState.active},
          extraFilters: filters,
          ignoreCursor: true,
        );
        if (!more) break;
      }
    }

    try {
      // Offline (or a refused pull) still lists what the device has, with a
      // line saying it may not be everything and Retry.
      var pullFailed = false;
      var offline = false;
      try {
        await Future.wait([
          if (_tabs.contains(_TabKind.tasks))
            loadAll(services.tasks.ensurePageLoaded, taskFilters),
          if (_tabs.contains(_TabKind.expenses))
            loadAll(services.expenses.ensurePageLoaded, expenseFilters),
        ]);
      } catch (_) {
        pullFailed = true;
        offline = !await services.connectivity.isOnline;
      }
      // 5 pages × 50 rows = 250, matching the server-side cap in `loadAll`.
      // Anything beyond that is reachable via the in-picker filter (which
      // hits the server search seam for products; for tasks/expenses the
      // 250-row window is the working set and search is local). The
      // billing predicate rides the query (`badgeModeId`, the status tab's
      // own SQL), so the window is 250 *billable* rows — filtering after the
      // LIMIT dropped every older unbilled row behind 250 newer billed ones.
      // The "blank or this client" rule rides it too, as a local `client_id`
      // membership (`''` is the no-client row): applied after the LIMIT, 250
      // unbilled rows of OTHER clients hid this one's. Local only — the
      // server pull above stays unscoped, for the reason given there.
      const watchPages = 5;
      final clientScope = <String, Set<String>>{
        'client_id': {'', if (widget.clientId.isNotEmpty) widget.clientId},
      };
      final tasks = _tabs.contains(_TabKind.tasks)
          ? (await services.tasks
                    .watchPage(
                      companyId: widget.companyId,
                      loadedPages: watchPages,
                      states: const {EntityState.active},
                      badgeModeId: _kTaskPickerMode,
                      extraFilters: clientScope,
                    )
                    .first)
                .where(
                  (t) =>
                      !t.isInvoiced &&
                      // Running tasks would bill a live-timer snapshot; React
                      // (tasks hooks.tsx:651) excludes them from the picker too.
                      !t.isRunning &&
                      !widget.excludedTaskIds.contains(t.id) &&
                      (t.clientId.isEmpty || t.clientId == widget.clientId),
                )
                .toList()
          : const <Task>[];
      final expenses = _tabs.contains(_TabKind.expenses)
          ? (await services.expenses
                    .watchPage(
                      companyId: widget.companyId,
                      loadedPages: watchPages,
                      states: const {EntityState.active},
                      badgeModeId: _kExpensePickerMode,
                      extraFilters: clientScope,
                    )
                    .first)
                .where(
                  (e) =>
                      e.isPending &&
                      !e.isDeleted &&
                      !widget.excludedExpenseIds.contains(e.id) &&
                      (e.clientId.isEmpty || e.clientId == widget.clientId),
                )
                .toList()
          : const <Expense>[];
      final synced = await _syncedExpenseIds(services);
      if (!mounted) return;
      setState(() {
        _tasks = tasks;
        _expenses = expenses;
        // One made here offline is listed by its real id once it is sent.
        for (final MapEntry(:key, :value) in synced.entries) {
          if (_selExpenses.remove(key)) _selExpenses.add(value);
        }
        _loadingTasksExpenses = false;
        _failedTasksExpenses = pullFailed;
        _offlineTasksExpenses = offline;
      });
      unawaited(_loadTaskProjects(tasks));
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingTasksExpenses = false;
        _failedTasksExpenses = true;
      });
    }
  }

  Future<Map<String, String>> _syncedExpenseIds(Services services) async {
    final made = _selExpenses.where((id) => id.startsWith('tmp_')).toList();
    if (made.isEmpty) return const {};
    return services.db.idRemapDao.resolveAllAnyType(made);
  }

  /// Set while [_onAdd] waits on a project fetch, so a second tap doesn't
  /// pop the route twice.
  bool _adding = false;

  /// Hand the picked lines back — once every picked task's project is in
  /// hand, so an Add tapped before [_loadTaskProjects] lands doesn't print the
  /// lines without it. Usually nothing is missing and this pops at once.
  Future<void> _onAdd() async {
    if (_adding) return;
    if (_selExpenses.isNotEmpty && _markup == null) return;
    _adding = true;
    try {
      final missing = {
        for (final t in _tasks)
          if (_selTasks.contains(t.id) &&
              t.projectId.isNotEmpty &&
              !_projectsById.containsKey(t.projectId))
            t.projectId,
      };
      if (missing.isNotEmpty) {
        final byId = await context.read<Services>().projects.loadByIds(
          companyId: widget.companyId,
          ids: missing,
        );
        // Dismissed while waiting: the route may still be mounted through its
        // exit animation, and a pop now would close the route beneath it.
        if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
        _projectsById = {..._projectsById, ...byId};
      }
    } catch (_) {
      // Best effort — the lines go back with the projects already in hand.
      if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    } finally {
      _adding = false;
    }
    Navigator.of(context).pop(
      LineItemPickerResult(
        lineItems: _selectedLineItems(),
        projectIdHint: _projectIdHint(),
        clientIdHint: _clientIdHint(),
        pickedTaskClientIds: _pickedTaskClientIds(),
        pickedExpenseClientIds: _pickedExpenseClientIds(),
      ),
    );
  }

  /// The listed tasks' projects, as full objects: the name goes on the line
  /// (a header or the Service column, per Task Settings) and a rate-0 task
  /// reads its project's `task_rate`. By id, fetching what the cache lacks —
  /// a cache-only read missed every project the user had not browsed, and
  /// every archived one, and the name silently fell off the invoice.
  Future<void> _loadTaskProjects(List<Task> tasks) async {
    final Map<String, Project> byId;
    try {
      byId = await context.read<Services>().projects.loadByIds(
        companyId: widget.companyId,
        ids: tasks.map((t) => t.projectId),
      );
    } catch (_) {
      return; // Best effort: [_onAdd] asks again for what it needs.
    }
    if (!mounted || byId.isEmpty) return;
    setState(() {
      _projectsById = {..._projectsById, ...byId};
      _projectNames = {
        ..._projectNames,
        for (final p in byId.values) p.id: p.name,
      };
    });
  }

  void _subscribeProducts({bool initial = false}) {
    final services = context.read<Services>();
    _productSub?.cancel();
    if (initial) {
      _loadingProducts = true;
    }
    // Best-effort server-side fetch — failures don't block; Drift's
    // existing rows (and the watch stream) keep working.
    // A multi-word search fetches page 1 per selective word — the server
    // matches `filter=` as one phrase (see `ensureSearchLoaded`).
    final products = services.products;
    final tagIds = {..._selTags};
    // A tag not yet on the server names nothing there.
    final wireTagIds = {
      for (final id in tagIds)
        if (!id.startsWith('tmp_')) id,
    };
    Future<bool> load(
      int page,
      String? term, {
      bool phrase = false,
      bool ignoreCursor = false,
    }) => products.ensurePageLoaded(
      companyId: widget.companyId,
      page: page,
      search: term,
      phraseOnWire: phrase,
      ignoreCursor: ignoreCursor,
      extraFilters: {if (wireTagIds.isNotEmpty) 'tag_ids': wireTagIds},
    );
    Future<bool> page1(String? term, {bool phrase = false}) =>
        load(1, term, phrase: phrase);
    Future<void> fetch() async {
      if (tagIds.isNotEmpty && wireTagIds.isEmpty) return;
      if (_productSearch.isEmpty) {
        // The whole catalogue, as the entity pickers do: page 1 is only the
        // 50 newest, and an A to Z list of those reads as products missing.
        final catalog = (Product, widget.companyId);
        if (wireTagIds.isEmpty && !PickerCatalog.isDone(catalog)) {
          return PickerCatalog.loadAll(
            catalog,
            (page) => load(page, null, ignoreCursor: true),
          );
        }
        // Everything with the chosen tags, up to what the list shows: they
        // are picked to browse.
        final pages = wireTagIds.isEmpty ? 1 : _kProductPages;
        for (var page = 1; page <= pages; page++) {
          final more = await load(page, null);
          if (!more || !mounted || !setEquals(tagIds, _selTags)) return;
        }
        return;
      }
      await ensureSearchLoaded(
        _productSearch,
        serverSplits: products.serverSplitsSearchWords,
        fetchPage1: page1,
      );
    }

    unawaited(fetch().catchError((_) {}));
    if (_productSearch.isNotEmpty) {
      unawaited(_fetchTagged(products, _productSearch).catchError((_) {}));
    }
    _productSub = services.products
        .watchPage(
          companyId: widget.companyId,
          search: _productSearch.isEmpty ? null : _productSearch,
          rankSearch: true,
          sortField: _productSort,
          // Every product on the device while browsing (the list is lazy);
          // a search shows its best matches. A custom field's order is made
          // here ([_inSortOrder]), so it needs the whole catalogue too.
          loadedPages:
              _productSearch.isEmpty ||
                  _kProductCustomSorts.contains(_productSort)
              ? PickerCatalog.maxPages
              : _kProductPages,
          tagIds: tagIds,
        )
        .listen((rows) {
          if (!mounted) return;
          setState(() {
            _products = _inSortOrder(rows);
            _loadingProducts = false;
            _tickScannedProduct();
          });
        });
  }

  // `async`, as [_fetchTagged] is.
  Future<void> _watchTags(Services services) async {
    _tagSub = services.tags
        .watchAll(
          companyId: widget.companyId,
          entityType: EntityType.product.name,
        )
        .listen((tags) {
          if (!mounted) return;
          setState(() => _tags = tags);
          // A chosen tag deleted meanwhile has no chip left to take it off.
          final ids = {for (final t in tags) t.id};
          if (_selTags.any((id) => !ids.contains(id))) {
            _selectTags(() => _selTags.retainAll(ids));
          }
        }, onError: (_) {});
  }

  void _selectTags(VoidCallback change) {
    setState(change);
    _subscribeProducts();
  }

  // `async`, so a fake with no such method fails the future, not the caller.
  Future<void> _fetchTagged(ProductRepository products, String search) async =>
      products.ensureTaggedLoaded(companyId: widget.companyId, search: search);

  void _onFilterChanged() {
    final next = _filterCtl.text;
    if (next == _filter) return;
    if (next.trim() != _pendingScan) _pendingScan = null;
    setState(() => _filter = next);
    // Products: 250 ms debounce → re-subscribe with server `search=`.
    // Tasks/Expenses: in-memory list filter, no debounce.
    _productDebounce?.cancel();
    _productDebounce = Timer(const Duration(milliseconds: 250), () {
      final q = next.trim();
      if (q == _productSearch) return;
      _productSearch = q;
      _subscribeProducts();
    });
  }

  // ── Filtered views ───────────────────────────────────────────────────

  // Every word in some field, in any order, accents folded — the rule the
  // Products tab's SQL search follows (`everyWordMatches`).
  List<String> get _filterWords => foldedSearchWords(_filter);

  bool _taskMatches(Task t, List<String> words) =>
      words.isEmpty ||
      containsEveryWord(foldedSearchLines([t.description, t.number]), words);

  bool _expenseMatches(Expense e, List<String> words) =>
      words.isEmpty ||
      containsEveryWord(foldedSearchLines([e.publicNotes, e.number]), words);

  List<Task> get _filteredTasks {
    final words = _filterWords;
    if (words.isEmpty) return _tasks;
    return _tasks.where((t) => _taskMatches(t, words)).toList(growable: false);
  }

  List<Expense> get _filteredExpenses {
    final words = _filterWords;
    if (words.isEmpty) return _expenses;
    return _expenses
        .where((e) => _expenseMatches(e, words))
        .toList(growable: false);
  }

  // ── Selection helpers ────────────────────────────────────────────────

  List<LineItem> _selectedLineItems() {
    final out = <LineItem>[];
    // Mirror React's product fill: sale price (converted to the client's
    // currency when the company opts in and currencies differ), quantity per
    // the `enable_product_quantity` / `default_quantity` toggles. Rate is the
    // same for every product on this doc, so resolve it once.
    final company = _company;
    final clientCurrencyId = _client?.currencyId ?? '';
    final companyCurrencyId = company?.settings.currencyId ?? '';
    final productRate =
        (company?.convertProducts ?? false) &&
            clientCurrencyId.isNotEmpty &&
            companyCurrencyId.isNotEmpty &&
            clientCurrencyId != companyCurrencyId
        ? crossCurrencyRate(
            context.read<Services>().statics.currencies,
            fromExpenseCurrencyId: companyCurrencyId,
            toInvoiceCurrencyId: clientCurrencyId,
          )
        : null;
    // Iterate the retained selection map, NOT `_products` — a product picked
    // under a previous search term is no longer in the current `_products`
    // window but must still be materialized.
    for (final p in _selectedProductsById.values) {
      out.add(
        lineItemFromProduct(
          p,
          base: widget.productsAsTasks
              ? emptyLineItem().copyWith(typeId: LineItemType.task)
              : null,
          enableProductQuantity: company?.enableProductQuantity ?? false,
          defaultQuantity: company?.defaultQuantity ?? false,
          conversionRate: productRate,
          company: company,
          partyTaxExempt: widget.partyTaxExempt,
          vendorDoc: widget.vendorDoc,
          allowOptional: widget.allowOptional,
        ),
      );
    }
    // Routed through the grouping builder, not per-task: it clusters the
    // picks by project and writes a project header onto the first line of
    // each run, which is the only way a shared invoice can say which project
    // a line belongs to (an invoice has one `project_id`, a line item none).
    out.addAll(
      tasksToLineItems(
        _pickedTasks,
        grouping: _taskLines,
        personNames: _personNames,
        noProjectLabel: context.tr('no_project'),
        unassignedLabel: context.tr('unassigned'),
        unknownPersonLabel: context.tr('task_lines_unknown_person'),
        projectsById: _projectsById,
        company: _company,
        formatter: widget.formatter,
        client: _client,
        group: _group,
        alreadyHeadedProjectIds: widget.headedProjectIds,
        hourLabel: context.tr('hour'),
        hoursLabel: context.tr('hours'),
        projectFieldLabel: context.tr('project'),
      ),
    );
    final labels = ExpenseLineLabels.of(context);
    // One line per expense whatever the grouping: a grouping only heads its
    // runs (`expensesToLineItems`). An invalid markup is previewed as none;
    // Add waits for a valid one.
    out.addAll(
      expensesToLineItems(
        _pickedExpenses,
        invoiceInclusive: widget.invoiceInclusive,
        markup: _markup,
        precision:
            widget.formatter?.precisionFor(
              clientCurrencyId: _client?.currencyId,
              groupCurrencyId: _group?.currencyId,
            ) ??
            2,
        grouping: _expenseLines,
        categoryNames: _headingNames.categories,
        vendorNames: _headingNames.vendors,
        formatter: widget.formatter,
        noCategoryLabel: labels.noCategory,
        noVendorLabel: labels.noVendor,
        unnamedCategoryLabel: labels.unnamedCategory,
        unnamedVendorLabel: labels.unnamedVendor,
        noDateLabel: labels.noDate,
      ),
    );
    return out;
  }

  /// The project to adopt onto a project-less draft — only when the picks are
  /// unanimous. An invoice carries one `project_id`, so stamping it with the
  /// first of several picked projects would label the document with one
  /// project while it carries another's lines (the project headers in the
  /// line notes are what identify those). Matches the server, which leaves
  /// `project_id` null for a multi-project invoice.
  String _projectIdHint() {
    final picked = <String>{
      for (final t in _tasks)
        if (_selTasks.contains(t.id)) t.projectId,
    };
    if (picked.length != 1) return '';
    final only = picked.first;
    return only.isEmpty ? '' : only;
  }

  /// The tasks tab's rows, clustered by project so a whole project can be
  /// added in one tap. Ordered the way `tasksToLineItems` sorts (project,
  /// then chronologically), and project-less tasks come last under their own
  /// heading — they're the odd ones out, not the headline.
  List<_TaskGroup> get _taskGroups {
    final byProject = <String, List<Task>>{};
    for (final t in _filteredTasks) {
      byProject.putIfAbsent(t.projectId, () => <Task>[]).add(t);
    }
    final withProject = byProject.keys.where((id) => id.isNotEmpty).toList()
      ..sort((a, b) {
        final an = _projectNames[a] ?? a;
        final bn = _projectNames[b] ?? b;
        return an.toLowerCase().compareTo(bn.toLowerCase());
      });
    return [
      for (final id in withProject)
        _TaskGroup(
          projectId: id,
          // Falls back to the raw id only while the names stream is still
          // loading; rows render rather than disappear.
          // Never the raw id — see `MultiEntityPicker`.
          name: _projectNames[id] ?? '—',
          tasks: byProject[id]!,
        ),
      if (byProject.containsKey(''))
        _TaskGroup(projectId: '', name: '', tasks: byProject['']!),
    ];
  }

  /// Toggle every task in one project — the "add this project's tasks to the
  /// invoice I'm editing" gesture. Selects all when any are unselected,
  /// clears when they're already all selected.
  void _toggleProject(_TaskGroup group) {
    final ids = group.tasks.map((t) => t.id).toList();
    final allSelected = ids.every(_selTasks.contains);
    setState(() {
      if (allSelected) {
        _selTasks.removeAll(ids);
      } else {
        _selTasks.addAll(ids);
      }
    });
  }

  /// First non-empty `clientId` across picked tasks then expenses.
  /// Returned as `clientIdHint` so the invoke helper can auto-set the
  /// draft's `clientId` on a client-less doc — mirrors admin-portal's
  /// `invoice_edit_vm.dart:204-212` cascade.
  String _clientIdHint() {
    for (final t in _tasks) {
      if (_selTasks.contains(t.id) && t.clientId.isNotEmpty) {
        return t.clientId;
      }
    }
    for (final e in _expenses) {
      if (_selExpenses.contains(e.id) && e.clientId.isNotEmpty) {
        return e.clientId;
      }
    }
    return '';
  }

  /// `taskId → clientId` for every picked task whose source row carries
  /// a non-blank `clientId`. Passed back through `LineItemPickerResult`
  /// so the host VM can prime its cross-client validation cache without
  /// re-fetching from Drift.
  Map<String, String> _pickedTaskClientIds() {
    return {
      for (final t in _tasks)
        if (_selTasks.contains(t.id) && t.clientId.isNotEmpty) t.id: t.clientId,
    };
  }

  Map<String, String> _pickedExpenseClientIds() {
    return {
      for (final e in _expenses)
        if (_selExpenses.contains(e.id) && e.clientId.isNotEmpty)
          e.id: e.clientId,
    };
  }

  void _selectAllOnActiveTab() {
    setState(() {
      switch (_tabs[_tabCtl.index]) {
        case _TabKind.products:
          _selProducts.addAll(_products.map((p) => p.id));
          for (final p in _products) {
            _selectedProductsById[p.id] = p;
          }
          break;
        case _TabKind.tasks:
          _selTasks.addAll(_filteredTasks.map((t) => t.id));
          break;
        case _TabKind.expenses:
          _selExpenses.addAll(_filteredExpenses.map((e) => e.id));
          break;
      }
    });
  }

  void _clearActiveTab() {
    setState(() {
      switch (_tabs[_tabCtl.index]) {
        case _TabKind.products:
          _selProducts.clear();
          _selectedProductsById.clear();
          break;
        case _TabKind.tasks:
          _selTasks.clear();
          break;
        case _TabKind.expenses:
          _selExpenses.clear();
          break;
      }
    });
  }

  // ── Build ────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final selected = _selectedLineItems();
    final count = selected.length;
    final total = selected.fold(Decimal.zero, (sum, li) => sum + li.gross);

    final maxHeight =
        widget.maxHeight ?? MediaQuery.of(context).size.height * 0.85;
    // Chrome envelope: header 56 + filter+padding ~76 + tabBar 48 +
    // dividers 3 + footer 76 ≈ 259. The tab toolbar (Select All / Clear All)
    // sits inside the active tab body and contributes another ~40. The
    // remaining slot is the list's available room — cap the ListView there
    // so it scrolls when content overflows and shrink-wraps when it doesn't.
    // The lines strips, while their records are picked, take their rows
    // from the list too (the expense strip holds a 40 px field, on a second
    // row with the minimum but on a phone, and grows with the text scale).
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final activeTab = _tabs[_tabCtl.index.clamp(0, _tabs.length - 1)];
    final showTags = activeTab == _TabKind.products && _tags.isNotEmpty;
    final chromeHeight =
        300.0 +
        (showTags ? ProductTagStrip.heightOf(context) + 8 : 0) +
        (_selTasks.isNotEmpty ? 48.0 * textScale : 0) +
        (_selExpenses.isNotEmpty
            ? (_offersMinimum && !Breakpoints.isPhone(context) ? 100.0 : 56.0) *
                  textScale
            : 0);
    final maxListHeight = (maxHeight - chromeHeight).clamp(
      120.0,
      double.infinity,
    );

    final tagStrip = Padding(
      padding: const EdgeInsets.only(top: 8),
      child: ProductTagStrip(
        tags: _tags,
        selected: _selTags,
        color: tokens.surface,
        onToggle: (id) => _selectTags(() {
          if (!_selTags.remove(id)) _selTags.add(id);
        }),
        onClear: () => _selectTags(_selTags.clear),
      ),
    );

    final filterField = Padding(
      // Above the footer, the footer's own padding supplies the gap below.
      padding: EdgeInsets.fromLTRB(
        InSpacing.lg(context),
        InSpacing.md(context),
        InSpacing.lg(context),
        widget.filterAtBottom ? 0 : InSpacing.md(context),
      ),
      child: TextField(
        controller: _filterCtl,
        // Wide-window only: dialog opens with the filter focused so
        // the user can start typing to narrow the list immediately.
        // Skipped on mobile so the on-screen keyboard doesn't pop
        // up uninvited when the sheet slides into view.
        autofocus: MediaQuery.of(context).size.width >= 720,
        // Search queries are names and numbers, not prose — iOS
        // autocorrecting "Acme" to "Acne" mid-search is the failure.
        autocorrect: false,
        enableSuggestions: false,
        textInputAction: TextInputAction.search,
        onSubmitted: (_) => _onFilterSubmitted(),
        decoration: InputDecoration(
          prefixIcon: const Icon(Icons.search, size: 20),
          hintText: context.tr('filter'),
          // `isDense: true` (was) → ~40 px tall, below the Material
          // 3 48 px touch-target. Explicit contentPadding gives a
          // ~52 px tap area without bloating the modal chrome.
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 14,
          ),
          border: const InFieldOutlineBorder(),
          suffixIcon: _filter.isEmpty && !_canScan
              ? null
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_filter.isNotEmpty)
                      IconButton(
                        icon: const Icon(Icons.close, size: 18),
                        tooltip: context.tr('clear'),
                        onPressed: () => _filterCtl.clear(),
                      ),
                    if (_canScan)
                      IconButton(
                        icon: const Icon(Icons.qr_code_scanner, size: 20),
                        tooltip: context.tr('scan_barcode'),
                        onPressed: _scanBarcode,
                      ),
                  ],
                ),
        ),
      ),
    );

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Header(onClose: () => Navigator.of(context).pop(), tokens: tokens),
          Divider(height: 1, color: tokens.border),
          if (!widget.filterAtBottom) filterField,
          if (_tabs.length > 1) ...[
            _TabsBar(
              controller: _tabCtl,
              tabs: _tabs,
              counts: _tabCounts(),
              selectionDot: _tabSelectionDots(),
              tokens: tokens,
            ),
            Divider(height: 1, color: tokens.border),
          ],
          // Manual tab switcher — only the active tab's body is built. We
          // trade the horizontal-swipe gesture and slide animation of
          // `TabBarView` for the ability to shrink-wrap each tab's content
          // (PageView's bounded-axis requirement is incompatible with
          // size-to-content here). The `_tabCtl` listener already fires
          // `setState` on tab-index change, so the swap happens
          // automatically when the user taps a tab label.
          if (showTags && !widget.filterAtBottom) tagStrip,
          _tabBody(activeTab, maxListHeight),
          Divider(height: 1, color: tokens.border),
          // Beside the filter there too, in reach of a thumb.
          if (showTags && widget.filterAtBottom) tagStrip,
          if (widget.filterAtBottom) filterField,
          if (_selTasks.isNotEmpty)
            TaskLinesStrip(
              grouping: _taskLines,
              taskCount: _pickedTasks.length,
              lineCountFor: (g) => taskLineCount(_pickedTasks, g),
              onChanged: _setTaskLines,
            ),
          if (_selExpenses.isNotEmpty)
            ExpenseLinesStrip(
              grouping: _expenseLines,
              expenseCount: _pickedExpenses.length,
              headingCountFor: (g) => expenseLineHeadingCount(
                _pickedExpenses,
                g,
                categoryNames: _headingNames.categories,
                vendorNames: _headingNames.vendors,
              ),
              onGroupingChanged: _setExpenseLines,
              markup: _markupInput,
              showMinimum: _offersMinimum,
              onMarkupChanged: _setMarkup,
              currencyId: widget.formatter?.currencyIdFor(
                clientCurrencyId: _client?.currencyId,
                groupCurrencyId: _group?.currencyId,
              ),
              formatter: widget.formatter,
              linksExpenses: widget.linksExpenses,
            ),
          _Footer(
            tokens: tokens,
            count: count,
            total: total,
            formatter: widget.formatter,
            clientCurrencyId: _client?.currencyId,
            groupCurrencyId: _group?.currencyId,
            onCancel: () => Navigator.of(context).pop(),
            onAdd: count == 0 || (_selExpenses.isNotEmpty && _markup == null)
                ? null
                : _onAdd,
          ),
        ],
      ),
    );
  }

  /// Offer "Create «filter»" on the Products tab when the typed text names
  /// no existing product (invoiceninja/ui#3384) — not only when the list is
  /// empty: a search for "Web" that matches "Web Hosting" still wants a way
  /// to make a product called "Web". Not while a tag is chosen: a product of
  /// that name may be there without the tag.
  bool get _showCreateProduct {
    final q = foldSearchText(squashWhitespace(_filter));
    if (!_canCreateProducts || q.isEmpty || _loadingProducts) return false;
    if (_selTags.isNotEmpty) return false;
    return !_products.any(
      (p) => foldSearchText(squashWhitespace(p.productKey)) == q,
    );
  }

  Future<void> _createProduct() async {
    final draft = await showQuickProductDialog(
      context,
      initialKey: _filter.trim(),
      companyId: widget.companyId,
      useCommaAsDecimalPlace:
          widget.formatter?.settings.useCommaAsDecimalPlace ?? false,
      vendorDoc: widget.vendorDoc,
    );
    if (draft == null || !mounted) return;
    final services = context.read<Services>();
    try {
      final created = (await services.products.create(
        companyId: widget.companyId,
        draft: draft,
      )).entity;
      if (!mounted) return;
      // Selected straight away — the picker is multi-select, so it stays
      // open; the row turns up checked under the same search, and the footer
      // count is the confirmation.
      setState(() {
        _selProducts.add(created.id);
        _selectedProductsById[created.id] = created;
      });
    } catch (e) {
      if (mounted) {
        Notify.error(context, context.tr('could_not_save'), error: e);
      }
    }
  }

  /// A new expense, entered without leaving the document and ticked at once
  /// (docs/invoice-task-lines.md). The sheet stays open: a job has several
  /// parts, and the markup strip below shows what the line will cost.
  Future<void> _createExpense() async {
    final services = context.read<Services>();
    final saved = await showExpenseCreateDialog(
      context,
      companyId: widget.companyId,
      clientId: widget.clientId,
      invoiceCurrencyId: [
        _client?.currencyId ?? '',
        _group?.currencyId ?? '',
        _company?.settings.currencyId ?? '',
      ].firstWhere((id) => id.isNotEmpty, orElse: () => ''),
    );
    if (saved == null || !mounted) return;
    // It is this document's client's. A draft begun before that client was
    // sent still names it by its temporary id, and the two must agree or the
    // document says the expense is another client's.
    final created = widget.clientId.isEmpty
        ? saved
        : saved.copyWith(clientId: widget.clientId);
    // A filter typed to look for it would hide it now that it exists.
    if (!_expenseMatches(created, _filterWords)) _filterCtl.clear();
    setState(() {
      _expenses = [
        created,
        for (final e in _expenses)
          if (e.id != created.id) e,
      ];
      _selExpenses.add(created.id);
    });
    // Its vendor or category may be as new as it is.
    unawaited(_loadLookupMaps());
    final names = await loadExpenseLineNames(services, widget.companyId);
    if (mounted) setState(() => _headingNames = names);
  }

  /// Scans a barcode into the filter, as a handheld scanner types one, then
  /// ticks the product it names ([_tickScannedProduct]). No match leaves the
  /// search showing, with its Create row.
  Future<void> _scanBarcode() async {
    final scanner = context.read<BarcodeScanner?>();
    if (scanner == null) return;
    final String? code;
    try {
      code = await scanner.scan(title: context.tr('scan_barcode'));
    } on BarcodeScanException catch (e) {
      if (!mounted) return;
      Notify.warning(
        context,
        context.tr(e.cameraDenied ? 'scan_camera_denied' : 'scan_failed'),
      );
      return;
    }
    if (code == null || !mounted) return;
    unawaited(InHaptics.success());
    final productsTab = _tabs.indexOf(_TabKind.products);
    if (productsTab >= 0) _tabCtl.index = productsTab;
    // The product scanned may not carry the chosen tags.
    if (_selTags.isNotEmpty) _selectTags(_selTags.clear);
    setState(() => _pendingScan = code);
    _filterCtl.text = code;
    // The same code again finds its rows already loaded.
    setState(_tickScannedProduct);
  }

  /// Ticks the one product the pending scan names. Waits while the rows are
  /// for another search, or hold none or several such products: the
  /// server's answer can still bring it, and of several the user picks.
  void _tickScannedProduct() {
    final code = _pendingScan;
    if (code == null || _productSearch != code) return;
    final wanted = code.toLowerCase();
    bool names(String value) => value.trim().toLowerCase() == wanted;
    final hits = _products
        .where(
          (p) =>
              names(p.productKey) ||
              names(p.customValue1) ||
              names(p.customValue2) ||
              names(p.customValue3) ||
              names(p.customValue4),
        )
        .toList(growable: false);
    if (hits.length != 1) return;
    final product = hits.single;
    _pendingScan = null;
    _selProducts.add(product.id);
    _selectedProductsById[product.id] = product;
  }

  /// Enter in the filter creates when the create row is the only option on
  /// the Products tab — nothing else could be what the user meant.
  void _onFilterSubmitted() {
    final onProducts = _tabs[_tabCtl.index] == _TabKind.products;
    if (onProducts && _showCreateProduct && _products.isEmpty) {
      _createProduct();
    }
  }

  Map<_TabKind, int?> _tabCounts() {
    final words = _filterWords;
    return {
      // Server-paged — total unknown without an extra count query.
      _TabKind.products: null,
      _TabKind.tasks: _tasks.where((t) => _taskMatches(t, words)).length,
      _TabKind.expenses: _expenses
          .where((e) => _expenseMatches(e, words))
          .length,
    };
  }

  Map<_TabKind, bool> _tabSelectionDots() => {
    _TabKind.products: _selProducts.isNotEmpty,
    _TabKind.tasks: _selTasks.isNotEmpty,
    _TabKind.expenses: _selExpenses.isNotEmpty,
  };

  Widget _tabBody(_TabKind kind, double maxListHeight) {
    switch (kind) {
      case _TabKind.products:
        return _ProductsTab(
          loading: _loadingProducts,
          products: _products,
          selected: _selProducts,
          filter: _filter,
          formatter: widget.formatter,
          showProductDetails: _company?.showProductDetails ?? false,
          showStock:
              widget.showStockQuantity && (_company?.trackInventory ?? false),
          vendorDoc: widget.vendorDoc,
          maxListHeight: maxListHeight,
          onToggle: (id) => setState(() {
            if (_selProducts.add(id)) {
              // Newly selected — retain the resolved Product (it's in the
              // current `_products` window, since the user just tapped it).
              for (final p in _products) {
                if (p.id == id) {
                  _selectedProductsById[id] = p;
                  break;
                }
              }
            } else {
              _selProducts.remove(id);
              _selectedProductsById.remove(id);
            }
          }),
          onSelectAll: _selectAllOnActiveTab,
          onClearAll: _clearActiveTab,
          sort: _ProductSortMenu(
            options: _productSortOptions(),
            selected: _productSort,
            onSelected: _sortProductsBy,
          ),
          onCreate: _showCreateProduct ? _createProduct : null,
        );
      case _TabKind.tasks:
        return _TasksTab(
          loading: _loadingTasksExpenses,
          failed: _failedTasksExpenses,
          offline: _offlineTasksExpenses,
          groups: _taskGroups,
          anyTasks: _filteredTasks.isNotEmpty,
          totalUnfilteredEmpty: _tasks.isEmpty,
          selected: _selTasks,
          filter: _filter,
          formatter: widget.formatter,
          maxListHeight: maxListHeight,
          clientNames: _clientNames,
          onToggle: (id) => setState(() {
            if (!_selTasks.add(id)) _selTasks.remove(id);
          }),
          onToggleProject: _toggleProject,
          onSelectAll: _selectAllOnActiveTab,
          onClearAll: _clearActiveTab,
          onRetry: _retryTasksAndExpenses,
        );
      case _TabKind.expenses:
        return _ExpensesTab(
          loading: _loadingTasksExpenses,
          failed: _failedTasksExpenses,
          offline: _offlineTasksExpenses,
          expenses: _filteredExpenses,
          totalUnfilteredEmpty: _expenses.isEmpty,
          selected: _selExpenses,
          filter: _filter,
          formatter: widget.formatter,
          maxListHeight: maxListHeight,
          vendorNames: _vendorNames,
          categoryNames: _categoryNames,
          onToggle: (id) => setState(() {
            if (!_selExpenses.add(id)) _selExpenses.remove(id);
          }),
          onSelectAll: _selectAllOnActiveTab,
          onClearAll: _clearActiveTab,
          onRetry: _retryTasksAndExpenses,
          onCreate: _canCreateExpenses ? _createExpense : null,
        );
    }
  }
}

enum _TabKind { products, tasks, expenses }

const List<String> _kProductCustomSorts = [
  ProductFieldIds.custom1,
  ProductFieldIds.custom2,
  ProductFieldIds.custom3,
  ProductFieldIds.custom4,
];

/// The Products tab's sort: the column's name, opening the list of them.
class _ProductSortMenu extends StatelessWidget {
  const _ProductSortMenu({
    required this.options,
    required this.selected,
    required this.onSelected,
  });

  final List<({String id, String label})> options;
  final String selected;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final current =
        options.firstWhereOrNull((o) => o.id == selected) ?? options.first;
    return BackDismissibleMenuAnchor(
      consumeOutsideTap: true,
      menuChildren: [
        for (final o in options)
          MenuItemButton(
            leadingIcon: Icon(
              Icons.check,
              size: 18,
              color: o.id == current.id ? null : Colors.transparent,
            ),
            onPressed: () => onSelected(o.id),
            child: Text(o.label),
          ),
      ],
      builder: (context, controller, _) => Semantics(
        label: context.tr('sort'),
        child: TextButton.icon(
          key: const Key('picker_sort'),
          icon: const Icon(Icons.sort, size: 18),
          label: Text(
            current.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          onPressed: () =>
              controller.isOpen ? controller.close() : controller.open(),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.onClose, required this.tokens});
  final VoidCallback onClose;
  final InTheme tokens;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        InSpacing.lg(context),
        InSpacing.md(context),
        InSpacing.md(context),
        0,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              context.tr('add_items'),
              style: TextStyle(
                color: tokens.ink,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          IconButton(icon: const Icon(Icons.close), onPressed: onClose),
        ],
      ),
    );
  }
}

class _TabsBar extends StatelessWidget {
  const _TabsBar({
    required this.controller,
    required this.tabs,
    required this.counts,
    required this.selectionDot,
    required this.tokens,
  });

  final TabController controller;
  final List<_TabKind> tabs;
  final Map<_TabKind, int?> counts;
  final Map<_TabKind, bool> selectionDot;
  final InTheme tokens;

  String _label(BuildContext context, _TabKind k) {
    final base = switch (k) {
      _TabKind.products => context.tr('products'),
      _TabKind.tasks => context.tr('tasks'),
      _TabKind.expenses => context.tr('expenses'),
    };
    final n = counts[k];
    return n == null ? base : '$base ($n)';
  }

  @override
  Widget build(BuildContext context) {
    // `isScrollable: false` so the (1, 2, or 3) tabs share the bar width
    // evenly instead of laying out at intrinsic width left-to-right —
    // on a narrow dialog the rightmost tab was previously clipped (no
    // visible scroll affordance). Wrap each label in `Flexible` so long
    // labels (e.g. "Expenses (123)") ellipsize within their slot rather
    // than pushing the trailing selection dot off-screen.
    return TabBar(
      controller: controller,
      isScrollable: false,
      labelColor: tokens.ink,
      unselectedLabelColor: tokens.ink3,
      tabs: [
        for (final k in tabs)
          Tab(
            // `Semantics(selected: …)` tells screen readers that the tab
            // has a pending selection (paired with the visible accent
            // dot for sighted users). The dot itself stays a plain
            // visual Container — no double-announce.
            child: Semantics(
              selected: selectionDot[k] ?? false,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      _label(context, k),
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                      softWrap: false,
                    ),
                  ),
                  if (selectionDot[k] ?? false) ...[
                    const SizedBox(width: 6),
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: tokens.accent,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _TabToolbar extends StatelessWidget {
  const _TabToolbar({
    required this.onSelectAll,
    required this.onClearAll,
    required this.canSelectAll,
    required this.canClear,
    this.leading,
  });

  /// At the start of the row: the Products tab's sort, the Expenses tab's
  /// New Expense.
  final Widget? leading;
  final VoidCallback onSelectAll;
  final VoidCallback onClearAll;
  final bool canSelectAll;
  final bool canClear;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: InSpacing.md(context),
        vertical: 4,
      ),
      child: Row(
        // Between, not end: the room the two buttons leave went in front of
        // [leading] and pushed it to the middle.
        mainAxisAlignment: leading == null
            ? MainAxisAlignment.end
            : MainAxisAlignment.spaceBetween,
        children: [
          if (leading != null)
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: leading,
              ),
            ),
          // Each gives way at a large text size rather than overflowing a
          // phone: two words each, cut short, still say what they do.
          Flexible(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: TextButton(
                    onPressed: canSelectAll ? onSelectAll : null,
                    child: Text(
                      context.tr('select_all'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                Flexible(
                  child: TextButton(
                    onPressed: canClear ? onClearAll : null,
                    child: Text(
                      context.tr('clear_all'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer({
    required this.tokens,
    required this.count,
    required this.total,
    required this.formatter,
    required this.clientCurrencyId,
    required this.groupCurrencyId,
    required this.onCancel,
    required this.onAdd,
  });

  final InTheme tokens;
  final int count;
  final Decimal total;
  final Formatter? formatter;

  /// The document's currency, so the sum isn't labelled with the company
  /// symbol when the client bills in another one. `Formatter` walks these
  /// client → group → company, the cascade `watchEffectiveClientCurrency`
  /// resolves for the edit screen's own totals strip. Both null on a purchase
  /// order — it has no client, and the vendor tier isn't threaded here
  /// (see CLAUDE.md).
  final String? clientCurrencyId;
  final String? groupCurrencyId;
  final VoidCallback onCancel;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final countText = lineItemPickerFooterText(
      count: count,
      total: total,
      formatter: formatter,
      clientCurrencyId: clientCurrencyId,
      groupCurrencyId: groupCurrencyId,
    );
    return Padding(
      padding: EdgeInsets.all(InSpacing.lg(context)),
      child: Row(
        children: [
          Expanded(
            child: Text(
              countText,
              style: TextStyle(color: tokens.ink2, fontWeight: FontWeight.w600),
            ),
          ),
          OutlinedButton(
            style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
            onPressed: onCancel,
            child: Text(context.tr('cancel')),
          ),
          SizedBox(width: InSpacing.md(context)),
          PrimaryDialogAction(
            label: context.tr('add'),
            onPressed: onAdd,
            // Search + multi-select tabs — no Enter hint.
            autofocus: false,
            showEnterHint: false,
          ),
        ],
      ),
    );
  }
}

// ── Per-tab bodies ─────────────────────────────────────────────────────

class _ProductsTab extends StatelessWidget {
  const _ProductsTab({
    required this.loading,
    required this.products,
    required this.selected,
    required this.filter,
    required this.formatter,
    required this.showProductDetails,
    required this.showStock,
    required this.vendorDoc,
    required this.maxListHeight,
    required this.onToggle,
    required this.onSelectAll,
    required this.onClearAll,
    required this.sort,
    this.onCreate,
  });

  final Widget sort;
  final bool loading;
  final List<Product> products;
  final Set<String> selected;
  final String filter;
  final Formatter? formatter;

  /// Company `show_product_details` — when false, the product description is
  /// hidden from each row (only the product key + price show).
  final bool showProductDetails;

  /// When true, render the bracketed in-stock count (`[N]`) on each row —
  /// already resolved to `company.trackInventory && docTypeIsInvoice`.
  final bool showStock;

  /// A purchase order's picker: each row's amount is the product's cost.
  final bool vendorDoc;
  final double maxListHeight;
  final void Function(String id) onToggle;
  final VoidCallback onSelectAll;
  final VoidCallback onClearAll;

  /// Non-null when the filter names no existing product and the user may
  /// create one — renders the "Create «filter»" row, pinned above the list
  /// (the bottom of the phone sheet sits under the keyboard).
  final VoidCallback? onCreate;

  Widget _createRow(BuildContext context) {
    final tokens = context.inTheme;
    return InkWell(
      key: const Key('picker_create_product'),
      onTap: onCreate,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            // `accentInk`, not `accent` — see the desktop product cell.
            Icon(Icons.add, size: 18, color: tokens.accentInk),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '${context.tr('create')} "${filter.trim()}"',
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
    );
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const _LoadingState();
    if (products.isEmpty) {
      final empty = _EmptyState(filter: filter, unfilteredEmpty: true);
      if (onCreate == null) return empty;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [_createRow(context), empty],
      );
    }
    final f = formatter;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (onCreate != null) _createRow(context),
        _TabToolbar(
          leading: sort,
          onSelectAll: onSelectAll,
          onClearAll: onClearAll,
          canSelectAll: products.isNotEmpty,
          canClear: selected.isNotEmpty,
        ),
        // ConstrainedBox + shrink-wrap: list takes its intrinsic height up
        // to `maxListHeight`, then scrolls.
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxListHeight),
          child: ListView.builder(
            addAutomaticKeepAlives: false,
            shrinkWrap: true,
            itemCount: products.length,
            itemBuilder: (context, i) {
              final p = products[i];
              // Reserved date keywords read as the dates they become, same as
              // the Products list (invoiceninja/app#93).
              final notesLine = p.notes.trim().isNotEmpty
                  ? expandDatePlaceholders(
                      p.notes.trim(),
                      formatter: formatter,
                    ).split('\n').first
                  : '';
              return InkWell(
                onTap: () => onToggle(p.id),
                child: CheckboxListTile(
                  dense: true,
                  value: selected.contains(p.id),
                  onChanged: (_) => onToggle(p.id),
                  title: _RowTitle(
                    title: p.productKey.trim().isNotEmpty
                        ? p.productKey
                        : context.tr('product'),
                    amount: f == null
                        ? ''
                        : f.money(productUnitPrice(p, vendorDoc: vendorDoc)),
                    stockQuantity: p.inStockQuantity,
                    showStock: showStock,
                    isName: true,
                    selected: selected.contains(p.id),
                  ),
                  subtitle: (!showProductDetails || notesLine.isEmpty)
                      ? null
                      : Text(
                          notesLine,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// One project's worth of pickable tasks. `projectId == ''` is the
/// no-project bucket, rendered last under its own heading.
class _TaskGroup {
  const _TaskGroup({
    required this.projectId,
    required this.name,
    required this.tasks,
  });

  final String projectId;
  final String name;
  final List<Task> tasks;
}

class _TasksTab extends StatelessWidget {
  const _TasksTab({
    required this.loading,
    required this.failed,
    required this.offline,
    required this.groups,
    required this.anyTasks,
    required this.totalUnfilteredEmpty,
    required this.selected,
    required this.filter,
    required this.formatter,
    required this.maxListHeight,
    required this.clientNames,
    required this.onToggle,
    required this.onToggleProject,
    required this.onSelectAll,
    required this.onClearAll,
    required this.onRetry,
  });

  final bool loading;
  final bool failed;
  final bool offline;

  /// Tasks clustered by project — the unit the user actually thinks in when
  /// billing a period ("add the Redesign work"), and the same clustering the
  /// generated line items use.
  final List<_TaskGroup> groups;
  final bool anyTasks;
  final bool totalUnfilteredEmpty;
  final Set<String> selected;
  final String filter;
  final Formatter? formatter;
  final double maxListHeight;
  final Map<String, String> clientNames;
  final void Function(String id) onToggle;
  final void Function(_TaskGroup group) onToggleProject;
  final VoidCallback onSelectAll;
  final VoidCallback onClearAll;
  final VoidCallback onRetry;

  String _title(BuildContext context, Task t) {
    if (t.description.trim().isNotEmpty) return t.description.trim();
    if (t.number.isNotEmpty) return numberLabel(t.number);
    return context.tr('task');
  }

  /// End-column amount: `total` when the task has a rate; bare hours
  /// (e.g., "2.5h") otherwise so the column stays populated for tasks
  /// that aren't billed by rate.
  String _right(Task t) {
    final hours = taskBillableHours(t);
    final f = formatter;
    if (f == null || t.rate == Decimal.zero) return '${hours}h';
    return f.money(hours * t.rate);
  }

  /// One subtitle line: `{client} · {hours} × {rate}`. Each part skipped when
  /// empty / unresolved. The project is no longer repeated here — the section
  /// heading above the row carries it.
  String _subtitle(Task t) {
    final f = formatter;
    final hours = taskBillableHours(t);
    final parts = <String>[
      if (t.clientId.isNotEmpty) clientNames[t.clientId] ?? '',
      if (f != null && t.rate != Decimal.zero) '$hours × ${f.money(t.rate)}',
    ].where((s) => s.isNotEmpty).toList();
    return parts.join(' · ');
  }

  /// Flattened `[heading, …rows]` so one `ListView.builder` covers every
  /// group — nested scrollables inside a bounded modal don't lay out.
  List<Object> get _rows => [
    for (final g in groups) ...[g, ...g.tasks],
  ];

  @override
  Widget build(BuildContext context) {
    if (loading) return const _LoadingState();
    if (failed && totalUnfilteredEmpty) {
      return _FailedState(offline: offline, onRetry: onRetry);
    }
    if (!anyTasks) {
      return _EmptyState(filter: filter, unfilteredEmpty: totalUnfilteredEmpty);
    }
    final rows = _rows;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _TabToolbar(
          onSelectAll: onSelectAll,
          onClearAll: onClearAll,
          canSelectAll: anyTasks,
          canClear: selected.isNotEmpty,
        ),
        if (failed) _FailedRow(offline: offline, onRetry: onRetry),
        ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: maxListHeight - (failed ? _FailedRow.height : 0),
          ),
          child: ListView.builder(
            addAutomaticKeepAlives: false,
            shrinkWrap: true,
            itemCount: rows.length,
            itemBuilder: (context, i) {
              final row = rows[i];
              if (row is _TaskGroup) {
                return _ProjectHeadingRow(
                  group: row,
                  selected: selected,
                  onToggleProject: onToggleProject,
                  // Everything above the first heading is chrome, so it needs
                  // no rule of its own.
                  isFirst: i == 0,
                );
              }
              final t = row as Task;
              final subtitle = _subtitle(t);
              // `InkWell` wrapper gives the whole row a hover/press
              // ripple on desktop and one focusable target for
              // keyboard nav. CheckboxListTile's own `onChanged` still
              // fires so `Space` toggles when the row has focus.
              return InkWell(
                onTap: () => onToggle(t.id),
                child: CheckboxListTile(
                  dense: true,
                  value: selected.contains(t.id),
                  onChanged: (_) => onToggle(t.id),
                  title: _RowTitle(
                    title: _title(context, t),
                    amount: _right(t),
                  ),
                  subtitle: subtitle.isEmpty
                      ? null
                      : Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Section heading for one project, with a tristate checkbox that adds or
/// clears that project's whole run in a tap — the direct answer to "put this
/// project's tasks on the invoice I'm editing".
class _ProjectHeadingRow extends StatelessWidget {
  const _ProjectHeadingRow({
    required this.group,
    required this.selected,
    required this.onToggleProject,
    required this.isFirst,
  });

  final _TaskGroup group;
  final Set<String> selected;
  final void Function(_TaskGroup group) onToggleProject;
  final bool isFirst;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final picked = group.tasks.where((t) => selected.contains(t.id)).length;
    final label = group.projectId.isEmpty
        ? context.tr('no_project')
        : group.name;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // A rule between runs — nothing else separates one project's tasks
        // from the next, and the type alone is too quiet to do it. Same idiom
        // as the line-item table, where dividers carry the rhythm.
        if (!isFirst) Divider(height: 1, color: tokens.border),
        // The same widget as the task rows below, with the same `dense` flag,
        // so the two checkboxes line up down the column by construction
        // instead of by a hand-tuned inset. (The hand-rolled `SizedBox(40)` it
        // replaces also clipped the checkbox on mobile, where
        // `materialTapTargetSize` is `padded` and lays it out at 48.)
        CheckboxListTile(
          dense: true,
          // Tristate reads as "some of this project is on the invoice", which
          // is exactly the state a partial pick leaves.
          tristate: true,
          value: picked == group.tasks.length
              ? true
              : (picked == 0 ? false : null),
          onChanged: (_) => onToggleProject(group),
          title: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: tokens.ink2,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${group.tasks.length}',
                style: TextStyle(color: tokens.ink3, fontSize: 12),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ExpensesTab extends StatelessWidget {
  const _ExpensesTab({
    required this.loading,
    required this.failed,
    required this.offline,
    required this.expenses,
    required this.totalUnfilteredEmpty,
    required this.selected,
    required this.filter,
    required this.formatter,
    required this.maxListHeight,
    required this.vendorNames,
    required this.categoryNames,
    required this.onToggle,
    required this.onSelectAll,
    required this.onClearAll,
    required this.onRetry,
    this.onCreate,
  });

  /// New Expense; null for a user who may not create one.
  final VoidCallback? onCreate;

  final bool loading;
  final bool failed;
  final bool offline;
  final List<Expense> expenses;
  final bool totalUnfilteredEmpty;
  final Set<String> selected;
  final String filter;
  final Formatter? formatter;
  final double maxListHeight;
  final Map<String, String> vendorNames;
  final Map<String, String> categoryNames;
  final void Function(String id) onToggle;
  final VoidCallback onSelectAll;
  final VoidCallback onClearAll;
  final VoidCallback onRetry;

  /// Title fallback chain: public notes → vendor name → `#number` →
  /// localized "expense". Adding vendor here is the key change — many
  /// expenses don't carry public notes, and "Office Depot" reads far
  /// better than "#1234" or "expense".
  String _title(BuildContext context, Expense e) {
    if (e.publicNotes.trim().isNotEmpty) return e.publicNotes.trim();
    final vendor = vendorNames[e.vendorId];
    if (vendor != null && vendor.isNotEmpty) return vendor;
    if (e.number.isNotEmpty) return numberLabel(e.number);
    return context.tr('expense');
  }

  /// One subtitle line: `{date} · {category}`. Both parts skipped when
  /// empty; whole subtitle is null if nothing's available (CheckboxListTile
  /// then collapses to a single-line row).
  String _subtitle(Expense e) {
    final f = formatter;
    final parts = <String>[
      if (e.date != null) f?.date(e.date!.toIso()) ?? '',
      if (e.categoryId.isNotEmpty) categoryNames[e.categoryId] ?? '',
    ].where((s) => s.isNotEmpty).toList();
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const _LoadingState();
    final create = onCreate == null
        ? null
        : TextButton.icon(
            key: const Key('picker_new_expense'),
            icon: const Icon(Icons.add, size: 18),
            label: Text(
              context.tr('new_expense'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            onPressed: onCreate,
          );
    if (expenses.isEmpty) {
      final empty = failed && totalUnfilteredEmpty
          ? _FailedState(offline: offline, onRetry: onRetry)
          : _EmptyState(filter: filter, unfilteredEmpty: totalUnfilteredEmpty);
      if (create == null) return empty;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: InSpacing.md(context),
              vertical: 4,
            ),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: create,
            ),
          ),
          empty,
        ],
      );
    }
    final f = formatter;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _TabToolbar(
          onSelectAll: onSelectAll,
          onClearAll: onClearAll,
          leading: create,
          canSelectAll: expenses.isNotEmpty,
          canClear: selected.isNotEmpty,
        ),
        if (failed) _FailedRow(offline: offline, onRetry: onRetry),
        ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: maxListHeight - (failed ? _FailedRow.height : 0),
          ),
          child: ListView.builder(
            addAutomaticKeepAlives: false,
            shrinkWrap: true,
            itemCount: expenses.length,
            itemBuilder: (context, i) {
              final e = expenses[i];
              final subtitle = _subtitle(e);
              return InkWell(
                onTap: () => onToggle(e.id),
                child: CheckboxListTile(
                  dense: true,
                  value: selected.contains(e.id),
                  onChanged: (_) => onToggle(e.id),
                  title: _RowTitle(
                    title: _title(context, e),
                    amount: f == null ? '' : f.money(e.amount),
                  ),
                  subtitle: subtitle.isEmpty
                      ? null
                      : Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Row title widget shared across all three tabs: identifier at the start
/// (Expanded so it ellipsizes when narrow), monospaced amount at the end
/// (tabular figures so amounts down the column align by decimal point — same
/// numeric typography as the desktop edit table at
/// `line_item_card_list_mobile.dart:223`).
///
/// The row mirrors with the `CheckboxListTile` around it, so in an RTL locale
/// the name sits at the right and the amount at the left — the RTL table
/// convention. Only the amount itself is laid out LTR, so a negative or
/// symbol-led figure keeps its sign and symbol on the side it was formatted
/// with.
class _RowTitle extends StatelessWidget {
  const _RowTitle({
    required this.title,
    required this.amount,
    this.stockQuantity,
    this.showStock = false,
    this.isName = false,
    this.selected = false,
  });
  final String title;
  final String amount;

  /// The title is a product's name, which has to be readable without opening
  /// the record: it gets two lines, a tooltip (hover, or a long press) when
  /// even those cut it off, and the whole name once the row is [selected].
  /// A task's or an expense's title is its description — free text of any
  /// length — and stays the one line it always was.
  final bool isName;
  final bool selected;

  /// In-stock count rendered as `[N]` between the title and the trailing
  /// price — products only; null / `showStock: false` on task & expense rows.
  final Decimal? stockQuantity;
  final bool showStock;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Row(
      children: [
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: isName
                    ? OverflowTooltipText(title, maxLines: selected ? null : 2)
                    : Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              if (showStock && stockQuantity != null)
                ProductStockLabel(quantity: stockQuantity!, show: true),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Text(
          amount,
          textDirection: TextDirection.ltr,
          style: moneyTextStyle(color: tokens.ink, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}

class _LoadingState extends StatelessWidget {
  const _LoadingState();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.symmetric(vertical: 48),
    child: Center(child: CircularProgressIndicator()),
  );
}

/// Over a list that couldn't be refreshed: what the device has is shown, and
/// may not be everything.
class _FailedRow extends StatelessWidget {
  const _FailedRow({required this.offline, required this.onRetry});
  final bool offline;
  final VoidCallback onRetry;

  /// What the list under it gives up.
  static const double height = 48;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(horizontal: InSpacing.lg(context)),
    child: Row(
      children: [
        Expanded(
          child: Text(
            context.tr(offline ? 'offline' : 'an_error_occurred'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: context.inTheme.ink3, fontSize: 13),
          ),
        ),
        TextButton.icon(
          onPressed: onRetry,
          icon: const Icon(Icons.refresh, size: 18),
          label: Text(context.tr('retry')),
        ),
      ],
    ),
  );
}

class _FailedState extends StatelessWidget {
  const _FailedState({this.offline = false, this.onRetry});
  final bool offline;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              context.tr(offline ? 'offline' : 'an_error_occurred'),
              style: TextStyle(color: tokens.ink3),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 16),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(64, 40),
                ),
                onPressed: onRetry,
                icon: const Icon(Icons.refresh, size: 18),
                label: Text(context.tr('retry')),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.filter, required this.unfilteredEmpty});

  /// Current shared filter text (possibly empty).
  final String filter;

  /// True when the underlying list itself is empty (vs. filter-excluded).
  final bool unfilteredEmpty;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final trimmed = filter.trim();
    final message = (!unfilteredEmpty && trimmed.isNotEmpty)
        // Param keys carry no leading colon — `lookup` prefixes one itself,
        // so `':filter'` produced `::filter` and never substituted.
        ? context.tr('no_matches_for_filter', {'filter': trimmed})
        : context.tr('no_records_found');
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
      child: Center(
        child: Text(message, style: TextStyle(color: tokens.ink3)),
      ),
    );
  }
}
