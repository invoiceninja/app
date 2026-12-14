import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:admin/data/db/dao/expense_dao.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/repositories/expense_repository.dart';
import 'package:admin/domain/columns/column_definition.dart';
import 'package:admin/domain/columns/expense_columns.dart';
import 'package:admin/domain/entity_state.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/expenses/duplicate_expenses.dart';
import 'package:admin/ui/core/list/generic_list_view_model.dart';
import 'package:admin/ui/core/list/standard_crud_bulk_actions.dart';
import 'package:admin/ui/features/bulk_update/bulk_update_dialog.dart';

/// List ViewModel for the Expenses screen. Mirrors `ProjectListViewModel` —
/// pagination/search/sort/multiselect/columns all live on the generic base.
class ExpenseListViewModel extends GenericListViewModel<Expense> {
  ExpenseListViewModel({
    required this.repo,
    required super.companyId,
    required super.navStateDao,
    required super.userSettings,
    super.savedViews,
    super.searchDebounce,
    super.persistDebounce,
    super.now,
    this.clientId,
    this.vendorId,
    this.projectId,
    this.duplicatesKept,
    Future<String> Function()? companyCurrencyId,
    this.duplicatesDebounce = const Duration(milliseconds: 300),
  }) : _companyCurrencyId = companyCurrencyId {
    // The "Possible duplicate" flags follow the loaded rows and the pairs the
    // user kept: off without the preference (a test, an embedded host that
    // never shows them).
    if (duplicatesKept != null) {
      addListener(_onRowsMaybeChanged);
      duplicatesKept!.addListener(_scheduleDuplicates);
    }
  }

  /// How long the rows and the kept pairs must stay put before the flags are
  /// worked out again: a page load, a sync and a scroll re-emit the rows in
  /// bursts, and each run reads the store and compares every row.
  final Duration duplicatesDebounce;
  Timer? _duplicatesTimer;

  final ExpenseRepository repo;

  /// `Services.expenseDuplicatesKept`: the pairs kept though they looked
  /// alike (`recordKeptBoth`). Null turns the duplicate flags off.
  final ValueListenable<String>? duplicatesKept;

  /// The company's currency, for an expense with none of its own.
  final Future<String> Function()? _companyCurrencyId;

  /// When non-null, scopes the watch + fetch to one client.
  final String? clientId;

  /// When non-null, scopes the watch + fetch to one vendor.
  final String? vendorId;

  /// When non-null, scopes the watch + fetch to one project. Used by the
  /// embedded list inside `ProjectDetailScreen`'s Expenses tab.
  final String? projectId;

  /// The older expense each loaded row most likely duplicates
  /// (`ExpenseRepository.olderDuplicates`): the row's "Possible duplicate"
  /// chip. Worked out once the rows have stayed put for [duplicatesDebounce],
  /// in one store read for all of them, never per row as it is drawn.
  Map<String, DuplicateMatch> get possibleDuplicates => _duplicates;
  Map<String, DuplicateMatch> _duplicates = const {};

  /// The rows [_duplicates] was last worked out for.
  List<Expense>? _duplicatesFor;
  int _duplicatesRun = 0;

  void _onRowsMaybeChanged() {
    if (identical(items, _duplicatesFor)) return;
    _duplicatesFor = items;
    _scheduleDuplicates();
  }

  void _scheduleDuplicates() {
    if (isDisposed) return;
    // A run still on its way is stale now: its answer is dropped.
    _duplicatesRun++;
    _duplicatesTimer?.cancel();
    _duplicatesTimer = Timer(duplicatesDebounce, _recomputeDuplicates);
  }

  void _recomputeDuplicates() {
    final kept = duplicatesKept;
    if (kept == null || isDisposed) return;
    final rows = items;
    _duplicatesFor = rows;
    final run = ++_duplicatesRun;
    // Decoded once for the run, not once per row.
    final keptPairs = keptBothIndex(kept.value, companyId);
    final currency = _companyCurrencyId?.call() ?? Future.value('');
    unawaited(
      currency
          .then(
            (currencyId) => repo.olderDuplicates(
              companyId: companyId,
              expenses: rows,
              companyCurrencyId: currencyId,
              dismissedFor: (id) => keptPairs[id] ?? const {},
            ),
          )
          .then((next) {
            if (isDisposed || run != _duplicatesRun) return;
            if (_sameMatches(next, _duplicates)) return;
            _duplicates = next;
            notifyListeners();
          })
          .catchError((Object _) {
            // A flag is a hint: a failed read leaves the last one standing.
          }),
    );
  }

  static bool _sameMatches(
    Map<String, DuplicateMatch> a,
    Map<String, DuplicateMatch> b,
  ) {
    if (a.length != b.length) return false;
    for (final MapEntry(:key, :value) in a.entries) {
      final o = b[key];
      if (o == null || o.expense != value.expense) return false;
    }
    return true;
  }

  @override
  void dispose() {
    duplicatesKept?.removeListener(_scheduleDuplicates);
    _duplicatesTimer?.cancel();
    super.dispose();
  }

  @override
  Set<String> get lockedFilterKeyIds => {
    if (clientId != null) 'client',
    if (vendorId != null) 'vendor',
    if (projectId != null) 'project',
  };

  @override
  EntityType get entityType => EntityType.expense;

  @override
  List<ColumnDefinition<Expense>> get allColumns => kAllExpenseColumns;

  @override
  List<String> get defaultColumnIds => kDefaultExpenseColumns;

  /// Default sort is by date — newest dates land on top once the user
  /// flips to descending. The generic base starts ascending; in practice
  /// users immediately toggle the sort icon on first visit and the
  /// preference persists via the saved-view system, so we don't carry a
  /// per-entity default-descending override.
  @override
  String get defaultSortField => ExpenseFieldIds.date;

  /// Newest first: date ascending would bury every new record at the
  /// bottom of the list, off the first page.
  @override
  bool get defaultSortAscending => false;

  /// Must match the repo's page size — the Drift watch window is
  /// `pageSize * loadedPages` (see `GenericListViewModel.pageSize`).
  @override
  int get pageSize => repo.pageSize;

  @override
  bool isValidColumnId(String field) =>
      isSortableColumnId(expenseColumnsById, field) ||
      field == ExpenseFieldIds.updatedAt;

  /// A client's or vendor's tab hands the standalone list its `client:` /
  /// `vendor:` chip (`ClientFilterKey`, `ExpenseVendorFilterKey` —
  /// `vendor_ids`, not the fetch's `vendor_id`), so a row opens over that
  /// party's expenses. A project's tab hands nothing: its chip and its fetch
  /// key differ in shape too, and a project tab already reaches its rows.
  @override
  Map<String, Set<String>> get parentScopeFilters => {
    if (clientId != null) 'client_id': {clientId!},
    if (vendorId != null) 'vendor_ids': {vendorId!},
  };

  @override
  String idOf(Expense item) => item.id;

  @override
  bool isArchived(Expense item) => item.archivedAt != null;

  @override
  bool isDeleted(Expense item) => item.isDeleted;

  @override
  Stream<List<Expense>> watchPage() => repo.watchPage(
    badgeModeId: activeBadgeModeId,
    companyId: companyId,
    loadedPages: loadedPages,
    search: search.isEmpty ? null : search,
    states: states,
    sortField: sortField,
    sortAscending: sortAscending,
    clientId: clientId,
    vendorId: vendorId,
    projectId: projectId,
    extraFilters: extraFilters,
    customFilters: customFilters,
  );

  @override
  Future<bool> fetchPage({
    required int page,
    required String? search,
    required Set<EntityState> states,
    required Map<String, Set<String>> extraFilters,
    required bool ignoreCursor,
  }) {
    final filters = <String, Set<String>>{
      ...extraFilters,
      if (clientId != null) 'client_id': {clientId!},
      if (vendorId != null) 'vendor_id': {vendorId!},
      // Project scope reached only `watchPage`'s pre-LIMIT `WHERE project_id`,
      // never the fetch — so a project's embedded tab pulled the newest page
      // COMPANY-wide and filtered it locally to nothing: a permanent "No
      // records found" on a project that has records, with no pull-to-refresh
      // on an embedded list to escape it. `ExpenseFilters::project_ids` is the server's own
      // filter for this.
      if (projectId != null) 'project_ids': {projectId!},
    };
    return repo.ensurePageLoaded(
      companyId: companyId,
      page: page,
      search: search,
      states: states,
      extraFilters: filters,
      ignoreCursor: ignoreCursor,
    );
  }

  @override
  Future<void> refreshAll() => repo.refreshAll(companyId: companyId);

  @override
  Iterable<BulkAction<Expense>> get bulkActions => [
    ...standardCrudBulkActions(
      isArchived: isArchived,
      isDeleted: isDeleted,
      archive: (id) => repo.archive(companyId: companyId, id: id),
      restore: (id) => repo.restore(companyId: companyId, id: id),
      delete: (id) => repo.delete(companyId: companyId, id: id),
    ),
    // Mass-edit one whitelisted field across the selection; the prep dialog
    // supplies the `BulkUpdate`. Archived is editable; deleted isn't.
    BulkAction<Expense>(
      id: 'bulk_update',
      labelKey: 'bulk_update',
      eligible: (e) => !isDeleted(e),
      applyArg: (id, arg) async {
        final update = arg as BulkUpdate;
        // The row can leave the loaded window while the dialog is open (a
        // re-sort, a sync); read it back rather than count it done unwritten.
        final expense =
            loadedItemById(id) ??
            await repo.watch(companyId: companyId, id: id).first;
        if (expense == null) throw StateError('No local expense $id');
        await repo.bulkUpdate(
          companyId: companyId,
          expense: expense,
          column: update.column,
          newValue: update.newValue,
          projectClientId: update.projectClientId,
        );
      },
    ),
    // Change Category (React's `bulk_categorize`): the prep dialog supplies
    // the category id. Same per-row shape and eligibility as `bulk_update`.
    BulkAction<Expense>(
      id: 'bulk_categorize',
      labelKey: 'change_category',
      eligible: (e) => !isDeleted(e),
      applyArg: (id, arg) async {
        final expense =
            loadedItemById(id) ??
            await repo.watch(companyId: companyId, id: id).first;
        if (expense == null) throw StateError('No local expense $id');
        await repo.bulkCategorize(
          companyId: companyId,
          expense: expense,
          categoryId: arg as String,
        );
      },
    ),
    // Selection-level (React #3382): the list screen's `onSelection` builds
    // one invoice from the whole selection; `eligible` drives the
    // empty-selection guard and the count handed to it.
    BulkAction<Expense>(
      id: 'invoice_expense',
      labelKey: 'invoice_expense',
      // Deliberately wide: the handler (`ExpenseActions.invoiceExpenses`)
      // narrows to the billable rows itself and says how many it left out —
      // a selection-level action only ever sees the eligible rows, so a
      // narrow predicate here would skip them without a word.
      eligible: (e) => !e.isDeleted,
      apply: (_) async {},
    ),
    BulkAction<Expense>(
      id: 'add_to_invoice',
      // `action_add_to_invoice`: `add_to_invoice` is "Add to invoice :invoice"
      // and nothing here can fill the token (invoiceninja/app#35).
      labelKey: 'action_add_to_invoice',
      // Wide for the same reason; the handler needs a client too — the
      // invoice picker is client-scoped.
      eligible: (e) => !e.isDeleted,
      apply: (_) async {},
    ),
    // Selection-level: the list screen's onSelection runs one server job
    // over the whole selection (one merged PDF). Unsynced records are
    // left out — the server doesn't know their ids.
    BulkAction<Expense>(
      id: 'run_template',
      labelKey: 'run_template',
      eligible: (e) => !e.isDeleted && !e.id.startsWith('tmp_') && !e.isDirty,
      apply: (_) async {},
    ),
  ];
}
