import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value, BooleanExpressionOperators;

import 'package:admin/data/db/dao/base_entity_dao.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/db/dao/billing_extra_filters.dart';
import 'package:admin/data/db/dao/expense_dao.dart';
import 'package:admin/data/models/api/document_api_model.dart';
import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/domain/bank_transaction.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/repositories/_repository_helpers.dart';
import 'package:admin/data/repositories/ensure_loaded_outcome.dart';
import 'package:admin/data/repositories/tag_denormalization.dart';
import 'package:admin/data/repositories/base_entity_repository.dart';
import 'package:admin/data/repositories/embedded_documents_owner.dart';
import 'package:admin/data/repositories/entity_comment_mutations.dart';
import 'package:admin/data/repositories/document_bearing_repository.dart';
import 'package:admin/data/services/expenses_api.dart';
import 'package:admin/domain/entity_state.dart';
import 'package:admin/domain/expenses/bank_link_claims.dart';
import 'package:admin/domain/expenses/duplicate_expenses.dart';
import 'package:admin/domain/expenses/expense_defaults.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/domain/sync/mutation.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/models/value/money.dart';
import 'package:admin/data/models/value/parsing.dart';
import 'package:admin/domain/bulk_update_columns.dart';
import 'package:admin/utils/document_preview.dart';
import 'package:admin/domain/sidebar_badge_modes.dart';

/// Source of truth for Expense data. The UI watches Drift via [watchPage]
/// and [watch]; the network only writes. Every mutation goes through the
/// outbox.
///
/// Page size is fixed at [pageSize]. Subsequent pages are fetched only on
/// demand — list screens call [ensurePageLoaded] near the scroll edge.
///
/// Mirrors `ProjectRepository`: document-bearing, password-gated
/// purge/documentDelete, full apply-response triple + _fromRow
/// overlay.
class ExpenseRepository extends BaseEntityRepository<Expense, ExpenseApi>
    with EntityCommentMutations<Expense, ExpenseApi>
    implements PendingUploadsRepository, EmbeddedDocumentsOwner {
  ExpenseRepository({
    required super.db,
    required this.api,
    super.uuid,
    super.now,
    super.onEnqueued,
    this.pageSize = 50,
  }) : super(
         entityType: EntityType.expense,
         requiresPasswordFor: const {
           MutationKind.purge,
           MutationKind.documentDelete,
         },
       );

  final ExpensesApi api;
  final int pageSize;

  @override
  String get entityTypeName => 'expense';

  /// Watch the first [loadedPages] pages worth of rows. [loadedPages] is
  /// 1-based — 1 means "show page 1," 2 means "show pages 1+2," etc.
  Stream<List<Expense>> watchPage({
    required String companyId,
    int loadedPages = 1,
    String? search,
    Set<EntityState> states = const {EntityState.active},
    String sortField = ExpenseFieldIds.date,
    bool sortAscending = false,
    String? clientId,
    String? vendorId,
    String? projectId,
    Map<String, Set<String>> extraFilters = const {},
    Map<int, Set<String>> customFilters = const {},
    // Status-tab filter — see `list_status_tabs.dart`.
    String? badgeModeId,
    // False keeps the expenses of a deleted client, which the list hides
    // (the server's `without_deleted_clients`) and a report must count.
    bool excludeDeletedClients = true,
  }) {
    assert(
      loadedPages >= 1,
      'loadedPages is 1-based; pass 1 for the first page',
    );
    final date = parseComparableDateFilter(extraFilters, 'date', now: now());
    final dateRange = parseDateRangeFilter(extraFilters, now: now());
    return db.expenseDao
        .watchPage(
          badgeModeId: badgeModeId,
          companyId: companyId,
          offset: 0,
          limit: pageSize * loadedPages,
          search: search,
          states: states,
          sortField: sortField,
          sortAscending: sortAscending,
          clientId: clientId,
          vendorId: vendorId,
          projectId: projectId,
          clientIds: parseClientIdFilter(extraFilters),
          categoryIds: parseExpenseCategoryFilter(extraFilters),
          projectIds: parseCsvFilter(extraFilters, 'project_ids'),
          vendorIds: parseCsvFilter(extraFilters, 'vendor_ids'),
          statuses: parseExpenseStatusFilter(extraFilters),
          customValues1: customFilters[1] ?? const {},
          customValues2: customFilters[2] ?? const {},
          customValues3: customFilters[3] ?? const {},
          customValues4: customFilters[4] ?? const {},
          dateOp: date.op,
          dateValue: date.value,
          dateStart: dateRange.start,
          dateEnd: dateRange.end,
          excludeDeletedClients: excludeDeletedClients,
          unlinkedOnly:
              extraFilters['match_transactions']?.contains('true') ?? false,
        )
        .map((rows) {
          final items = rows.map(_fromRow);
          // `tag_ids` lives only in the payload — post-decode predicate.
          final tagIds = extraFilters['tag_ids'] ?? const <String>{};
          if (tagIds.isEmpty) return items.toList(growable: false);
          return items
              .where((e) => matchesTagIdFilter(e.tagIds, tagIds))
              .toList(growable: false);
        });
  }

  Stream<int> watchCount({required String companyId}) =>
      db.expenseDao.watchCount(companyId: companyId);

  /// Live count behind this entity's sidebar counter badge. [modeId] is one of
  /// the entity's `SidebarBadgeMode` ids; [currentUserId] is read only by the
  /// `assigned_to_me` mode.
  Stream<int> watchBadgeCount({
    required String companyId,
    String modeId = kBadgeModeTotal,
    String currentUserId = '',
  }) => db.expenseDao.watchBadgeCount(
    companyId: companyId,
    modeId: modeId,
    currentUserId: currentUserId,
  );

  /// [activeClientsOnly]: see `ExpenseDao.watchForVendor`.
  /// The review inbox's expenses: live ones dated on or after [fromIso]
  /// (`ExpenseDao.watchReviewWindow`).
  Stream<List<Expense>> watchReviewWindow({
    required String companyId,
    required String fromIso,
  }) => db.expenseDao
      .watchReviewWindow(companyId: companyId, fromIso: fromIso)
      .map((rows) => rows.map(_fromRow).toList(growable: false));

  /// [ids] as the device holds them, whatever their state or date.
  Future<List<Expense>> byIds({
    required String companyId,
    required Set<String> ids,
  }) async => [
    for (final row in await db.expenseDao.getByIds(
      companyId: companyId,
      ids: ids,
    ))
      _fromRow(row),
  ];

  /// [ids], whatever their state or date (`ExpenseDao.watchByIds`).
  Stream<List<Expense>> watchByIds({
    required String companyId,
    required Set<String> ids,
  }) => db.expenseDao
      .watchByIds(companyId: companyId, ids: ids)
      .map((rows) => rows.map(_fromRow).toList(growable: false));

  Stream<List<Expense>> watchForVendor({
    required String companyId,
    required String vendorId,
    bool activeClientsOnly = false,
  }) {
    if (vendorId.isEmpty) {
      return Stream<List<Expense>>.value(const <Expense>[]);
    }
    return db.expenseDao
        .watchForVendor(
          companyId: companyId,
          vendorId: vendorId,
          activeClientsOnly: activeClientsOnly,
        )
        .map((rows) => rows.map(_fromRow).toList(growable: false));
  }

  /// The stored expenses [candidate] may duplicate, most likely first
  /// (`findDuplicateExpenses`, docs/expense-duplicates.md). Read from the
  /// device only: a prompt that waited on the network would arrive after the
  /// user had saved.
  ///
  /// [fingerprintOwners] is what this device recorded
  /// (`receiptFingerprintOwners`); an owner still named by its `tmp_` id is
  /// looked up under the id its create landed as.
  Future<List<DuplicateMatch>> possibleDuplicates({
    required String companyId,
    required Expense candidate,
    required String companyCurrencyId,
    List<DuplicateFileProbe> files = const [],
    Map<String, String> fingerprintOwners = const {},
    Set<String> dismissed = const {},
  }) async {
    final fingerprints = {
      for (final f in files)
        if (f.fingerprint != null) f.fingerprint!,
    };
    var owners = {
      for (final e in fingerprintOwners.entries)
        if (fingerprints.contains(e.key)) e.key: e.value,
    };
    final remapped = await db.idRemapDao.resolveAllAnyType(owners.values);
    if (remapped.isNotEmpty) {
      owners = owners.map((k, v) => MapEntry(k, remapped[v] ?? v));
    }
    final rows = await db.expenseDao.duplicateCandidates(
      companyId: companyId,
      vendorId: canMatchDetails(candidate) ? candidate.vendorId : '',
      date: candidate.date,
      dayWindow: kDuplicateDayWindow,
      ids: owners.values.toSet(),
      fileNames: {
        for (final f in files)
          if (f.size > 0) f.name,
      },
    );
    return findDuplicateExpenses(
      candidate: candidate,
      others: rows.map(_fromRow),
      companyCurrencyId: companyCurrencyId,
      files: files,
      fingerprintOwners: owners,
      dismissed: dismissed,
    );
  }

  /// For each of [expenses] (a list's loaded rows, or one record), the older
  /// stored expense it most likely duplicates (`olderDuplicateOf`), keyed by
  /// its id; an expense with none is absent. One store read for the whole
  /// batch (`ExpenseDao.duplicateCandidatesForMany`), so a list flags every
  /// row without a query per row. [dismissedFor] gives the ids the user kept
  /// both with, per expense.
  Future<Map<String, DuplicateMatch>> olderDuplicates({
    required String companyId,
    required List<Expense> expenses,
    required String companyCurrencyId,
    Set<String> Function(String expenseId)? dismissedFor,
    // The stored kept-both pairs (`DevicePrefKeys.expenseDuplicatesKept`),
    // read here so a pair kept on New Expense before its create landed
    // still names the expense once its `tmp_` id is a real one.
    String keptBothJson = '',
  }) async {
    final probes = expenses.where(canHaveDuplicate).toList();
    if (probes.isEmpty) return const {};
    if (keptBothJson.isNotEmpty) {
      final temps = keptBothTempIds(keptBothJson, companyId);
      final kept = keptBothIndexRemapped(
        keptBothJson,
        companyId,
        temps.isEmpty ? const {} : await db.idRemapDao.resolveAllAnyType(temps),
      );
      final also = dismissedFor;
      dismissedFor = (id) => {...?kept[id], ...?also?.call(id)};
    }
    // Each vendor's dates, each widened by the window, overlapping ones
    // merged: a page of one vendor's daily expenses is one range, not fifty.
    final dates = <String, List<Date>>{};
    final fileNames = <String>{};
    for (final e in probes) {
      if (canMatchDetails(e)) {
        (dates[e.vendorId] ??= []).add(e.date!);
      }
      for (final f in fileProbesOf(e)) {
        if (f.size > 0 && f.name.isNotEmpty) fileNames.add(f.name);
      }
    }
    final windows = <String, List<(Date, Date)>>{};
    for (final MapEntry(key: vendorId, value: list) in dates.entries) {
      list.sort();
      final merged = <(Date, Date)>[];
      for (final d in list) {
        final from = d.addDays(-kDuplicateDayWindow);
        final to = d.addDays(kDuplicateDayWindow);
        if (merged.isNotEmpty && from.compareTo(merged.last.$2) <= 0) {
          merged.last = (merged.last.$1, to);
        } else {
          merged.add((from, to));
        }
      }
      windows[vendorId] = merged;
    }
    final rows = await db.expenseDao.duplicateCandidatesForMany(
      companyId: companyId,
      vendorWindows: windows,
      fileNames: fileNames,
    );
    return olderDuplicatesAmong(
      probes: probes,
      candidates: rows.map(_fromRow).toList(growable: false),
      companyCurrencyId: companyCurrencyId,
      dismissedFor: dismissedFor,
    );
  }

  /// "Move receipt" on a duplicate (`docs/expense-duplicates.md`): fetches
  /// each of [from]'s receipts that the expense [toId] does not already hold
  /// ([receiptsToMove]) with [download], then queues them as uploads to it
  /// and [from]'s delete behind them, in one transaction. Nothing is queued
  /// unless every file arrived, so a failed fetch leaves both expenses as
  /// they were; when [toId] holds every receipt already, only the delete is
  /// queued.
  ///
  /// The uploads and the delete are one batch (`docs/sync.md` § A change
  /// queued in a batch waits for the batch's earlier rows): the delete goes
  /// only once every upload has landed, and never if one fails. The delete is
  /// otherwise the ordinary one, and restorable.
  ///
  /// Throws [DuplicateGoneException] when [toId] is no longer on the device
  /// or is deleted — the match the user saw is stale — and
  /// [ExpenseLinkedException] when [from] has been invoiced or linked to a
  /// transaction since, or a queued bank link names it: deleting it would
  /// undo that. Both are checked again inside the write. Returns the files
  /// it queued.
  Future<List<BytesUploadSource>> moveReceiptsAndDelete({
    required String companyId,
    required Expense from,
    required String toId,
    required Future<Uint8List> Function(String documentId) download,
  }) async {
    Future<Expense> target() async {
      final rows = await db.expenseDao.getByIds(
        companyId: companyId,
        ids: [toId],
      );
      final to = rows.isEmpty ? null : _fromRow(rows.first);
      if (to == null || to.isDeleted) throw const DuplicateGoneException();
      return to;
    }

    Future<void> stillFree() async {
      final rows = await db.expenseDao.getByIds(
        companyId: companyId,
        ids: [from.id],
      );
      final now = rows.isEmpty ? from : _fromRow(rows.first);
      final claims = bankLinkClaimsOf([
        for (final r in await db.outboxDao.activeRowsFor(
          companyId: companyId,
          entityType: kBankTransactionEntityType,
        ))
          (
            mutationKind: r.mutationKind,
            entityId: r.entityId,
            payload: r.payload,
          ),
      ]);
      if (now.transactionId.isNotEmpty ||
          now.invoiceId.isNotEmpty ||
          claims.expenseIds.contains(from.id)) {
        throw const ExpenseLinkedException();
      }
    }

    if (receiptDocumentsOf(from).isEmpty) return const [];
    await stillFree();
    final files = <BytesUploadSource>[];
    for (final d in receiptsToMove(from, await target())) {
      final bytes = await download(d.id);
      // The server streams before it reads the file, so one missing from
      // storage arrives as an empty 200.
      if (bytes.isEmpty) throw EmptyDocumentException(d.name);
      files.add(BytesUploadSource(bytes, documentFileName(d.name, d.type)));
    }
    await db.transaction(() async {
      // Again, now that nothing can change under the write: the downloads
      // took a while.
      await target();
      await stillFree();
      final batchId = files.isEmpty ? null : 'move_${uuid.v4()}';
      for (final f in files) {
        await enqueueMutation(
          companyId: companyId,
          entityId: toId,
          kind: MutationKind.documentUpload,
          payload: {'entity_id': toId, ...f.toPayload()},
          batchId: batchId,
        );
      }
      // [delete], in the batch.
      await db.expenseDao.markDeletedDirty(companyId: companyId, id: from.id);
      await enqueueMutation(
        companyId: companyId,
        entityId: from.id,
        kind: MutationKind.delete,
        payload: {'id': from.id},
        batchId: batchId,
      );
    });
    return files;
  }

  /// The vendor's recent expenses ([recentExpensesForVendor]): what New
  /// Expense predicts its category from (`docs/expense-value-sources.md`).
  /// Device only, so the form predicts at once;
  /// [fetchedExpenseHistoryForVendor] is what asks the server.
  Future<List<Expense>> expenseHistoryForVendor({
    required String companyId,
    required String vendorId,
  }) => recentExpensesForVendor(companyId: companyId, vendorId: vendorId);

  /// [expenseHistoryForVendor] for a client: what New Expense predicts
  /// Should be invoiced from.
  Future<List<Expense>> expenseHistoryForClient({
    required String companyId,
    required String clientId,
  }) => recentExpensesForClient(companyId: companyId, clientId: clientId);

  /// The vendor's history read again after fetching their newest page from
  /// the server, at most once per vendor per session, whatever the device
  /// already holds: a large account's device may hold only a few of the
  /// vendor's expenses. Null when nothing was fetched: a vendor not yet on
  /// the server (`tmp_`), or a fetch that failed (offline, say), where the
  /// device's answer stands.
  Future<List<Expense>?> fetchedExpenseHistoryForVendor({
    required String companyId,
    required String vendorId,
  }) => _fetchedHistoryFor(
    companyId: companyId,
    filter: 'vendor_id',
    id: vendorId,
    read: () =>
        expenseHistoryForVendor(companyId: companyId, vendorId: vendorId),
  );

  /// [fetchedExpenseHistoryForVendor] for a client.
  Future<List<Expense>?> fetchedExpenseHistoryForClient({
    required String companyId,
    required String clientId,
  }) => _fetchedHistoryFor(
    companyId: companyId,
    filter: 'client_id',
    id: clientId,
    read: () =>
        expenseHistoryForClient(companyId: companyId, clientId: clientId),
  );

  Future<List<Expense>?> _fetchedHistoryFor({
    required String companyId,
    required String filter,
    required String id,
    required Future<List<Expense>> Function() read,
  }) async {
    if (id.isEmpty || id.startsWith('tmp_')) return null;
    // A wipe (a sign-out, then a sign-in in the same run) took the rows the
    // fetches vouch for: ask again.
    if (_historyGeneration != db.dataGeneration) {
      _historyGeneration = db.dataGeneration;
      _historyFetches.clear();
    }
    final key = '$companyId|$filter|$id';
    // A pick of the same vendor or client while its fetch is out waits for
    // that fetch.
    var fetch = _historyFetches[key];
    if (fetch == null) {
      final started = fetch = _fetchHistoryPage(
        companyId: companyId,
        filter: filter,
        id: id,
      );
      _historyFetches[key] = started;
      // A failed fetch is forgotten, so the next pick asks again; only this
      // very one, never a later generation's.
      unawaited(
        started.then((ok) {
          if (!ok && identical(_historyFetches[key], started)) {
            _historyFetches.remove(key);
          }
        }),
      );
    }
    if (!await fetch) return null;
    return read();
  }

  /// Fetch the newest page of a vendor's or client's expenses, in the states
  /// the device's history counts (active and archived); false when it failed.
  Future<bool> _fetchHistoryPage({
    required String companyId,
    required String filter,
    required String id,
  }) async {
    try {
      await ensurePageLoaded(
        companyId: companyId,
        page: 1,
        states: const {EntityState.active, EntityState.archived},
        extraFilters: {
          filter: {id},
          'sort': {'date|desc'},
        },
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  /// `companyId|filter|id` → its fetch, in flight or done: at most one per
  /// vendor or client per session, for the data generation
  /// [_historyGeneration] (`AppDatabase.dataGeneration`).
  final Map<String, Future<bool>> _historyFetches = {};
  int? _historyGeneration;

  /// The category of the vendor's newest expense that has one still in use,
  /// over all time (null for none). Device only: what New Expense falls back
  /// to when the past year holds no category for the vendor.
  Future<String?> lastCategoryForVendor({
    required String companyId,
    required String vendorId,
  }) async {
    if (vendorId.isEmpty) return null;
    return db.expenseDao.latestCategoryForVendor(
      companyId: companyId,
      vendorId: vendorId,
    );
  }

  /// The vendor's expenses in the history window ending [today] (default:
  /// today), newest first, at most [limit]; not deleted. What
  /// `predictExpenseCategory` reads (`lib/domain/expenses/expense_defaults.dart`).
  /// Device only: [fetchedExpenseHistoryForVendor] is what fetches a vendor's page.
  Future<List<Expense>> recentExpensesForVendor({
    required String companyId,
    required String vendorId,
    Date? today,
    int limit = kExpenseHistoryLimit,
  }) async {
    final rows = await db.expenseDao.recentForVendor(
      companyId: companyId,
      vendorId: vendorId,
      since: expenseHistorySince(today ?? Date.today()),
      limit: limit,
    );
    return rows.map(_fromRow).toList(growable: false);
  }

  /// [recentExpensesForVendor] for a client: what `predictBillable` reads.
  Future<List<Expense>> recentExpensesForClient({
    required String companyId,
    required String clientId,
    Date? today,
    int limit = kExpenseHistoryLimit,
  }) async {
    final rows = await db.expenseDao.recentForClient(
      companyId: companyId,
      clientId: clientId,
      since: expenseHistorySince(today ?? Date.today()),
      limit: limit,
    );
    return rows.map(_fromRow).toList(growable: false);
  }

  Stream<List<Expense>> watchForClient({
    required String companyId,
    required String clientId,
  }) {
    if (clientId.isEmpty) {
      return Stream<List<Expense>>.value(const <Expense>[]);
    }
    return db.expenseDao
        .watchForClient(companyId: companyId, clientId: clientId)
        .map((rows) => rows.map(_fromRow).toList(growable: false));
  }

  /// [includeArchived] adds the archived expenses (never the deleted), as
  /// the server's project invoice reads them (`ProjectRepository::invoice`).
  Stream<List<Expense>> watchForProject({
    required String companyId,
    required String projectId,
    bool includeArchived = false,
  }) {
    if (projectId.isEmpty) {
      return Stream<List<Expense>>.value(const <Expense>[]);
    }
    return db.expenseDao
        .watchForProject(
          companyId: companyId,
          projectId: projectId,
          states: includeArchived
              ? const {EntityState.active, EntityState.archived}
              : const {EntityState.active},
        )
        .map((rows) => rows.map(_fromRow).toList(growable: false));
  }

  Stream<List<Expense>> watchForCategory({
    required String companyId,
    required String categoryId,
  }) {
    if (categoryId.isEmpty) {
      return Stream<List<Expense>>.value(const <Expense>[]);
    }
    return db.expenseDao
        .watchForCategory(companyId: companyId, categoryId: categoryId)
        .map((rows) => rows.map(_fromRow).toList(growable: false));
  }

  @override
  Stream<Expense?> watchByRealId({
    required String companyId,
    required String id,
  }) => db.expenseDao
      .watchById(companyId: companyId, id: id)
      .map((row) => row == null ? null : _fromRow(row));

  /// Fetch one page from the server and upsert into Drift.
  Future<bool> ensurePageLoaded({
    required String companyId,
    required int page,
    String? search,
    Set<EntityState> states = const {EntityState.active},
    Map<String, Set<String>> extraFilters = const {},
    bool ignoreCursor = false,
    // False for the Expense Tax report's sweep: it keeps the expenses of an
    // archived client, as the server's expense report does (`ExpenseExport`
    // reads no client state), where the list's `without_deleted_clients`
    // drops them.
    bool excludeDeletedClients = true,
  }) => ensurePageLoadedTemplate(
    companyId: companyId,
    page: page,
    pageSize: pageSize,
    search: search,
    states: states,
    // `ExpenseFilters` has no `date()` comparison, only the base window —
    // see `singleDatesAsServerWindows`.
    extraFilters: singleDatesAsServerWindows(extraFilters, const {
      'date': 'date_range',
    }, now: now()),
    ignoreCursor: ignoreCursor,
    excludeDeletedClients: excludeDeletedClients,
    // `?include=documents` — same rationale as Project/Client.
    staticFilters: const {'include': 'documents'},
    listCall: api.list,
    itemsOf: (l) => l.data,
    idOf: (a) => a.id,
    toCompanion: (a) => _apiToCompanion(a, companyId),
    upsert: (byId) => db.expenseDao.upsertAllPreservingDirty(
      companyId: companyId,
      byId: byId,
    ),
  );

  Future<void> refreshAll({required String companyId, bool full = false}) =>
      refreshAllTemplate(
        companyId: companyId,
        full: full,
        fetchPage: ensurePageLoaded,
      );

  /// Create a new expense offline. Returns the expense with its tmp id so
  /// the UI can navigate to the detail screen immediately.
  ///
  /// [batchId] and [notBefore] queue it as the first row of a batch, parked
  /// (the review inbox's Create expense, which queues its link behind it).
  /// [leaveOut] names wire fields the body leaves out, so the server keeps
  /// its own value: the inbox's create sends no `payment_date` or
  /// `transaction_reference` — a create with a vendor and a payment date
  /// emails the vendor, and the link sets both without one.
  Future<SaveResult<Expense>> create({
    required String companyId,
    required Expense draft,
    String? existingTempId,
    String? batchId,
    Duration? notBefore,
    Set<String> leaveOut = const {},
  }) async {
    final tmpId = existingTempId ?? mintTempId();
    final stored = draft.copyWith(id: tmpId);
    final companion = _domainToCompanion(stored, companyId, isDirty: true);

    var rowId = 0;
    await db.transaction(() async {
      await db.expenseDao.upsert(companion);
      await dedupPendingMutations(
        companyId: companyId,
        entityId: tmpId,
        kind: MutationKind.create,
      );
      rowId = await enqueueMutation(
        companyId: companyId,
        entityId: tmpId,
        kind: MutationKind.create,
        payload: {
          for (final MapEntry(:key, :value)
              in stored.toApiJson(forWire: true).entries)
            if (!leaveOut.contains(key)) key: value,
        },
        batchId: batchId,
        notBefore: notBefore,
      );
    });
    return SaveResult(entity: stored, outboxRowId: rowId);
  }

  /// Creates [parts], the expenses one new expense was split into
  /// (`splitExpense`), each with [files] attached: all of them or none, in one
  /// transaction. The rows are not a batch: a part the server refuses holds no
  /// other back.
  Future<List<Expense>> createSplit({
    required String companyId,
    required List<Expense> parts,
    List<UploadSource> files = const [],
  }) => db.transaction(() async {
    final made = <Expense>[];
    for (final part in parts) {
      final saved = await create(companyId: companyId, draft: part);
      for (final file in files) {
        await uploadDocument(
          companyId: companyId,
          entityId: saved.entity.id,
          source: file,
        );
      }
      made.add(saved.entity);
    }
    return made;
  });

  /// Save an edit of [expense]. [batchId] queues it in a batch, behind the
  /// batch's earlier rows — the review inbox's amount change waits for its
  /// link, and is discarded if the link is refused. A save with no [batchId]
  /// while such a row still waits takes that row's place, in its batch, as
  /// `TaskRepository` does: a new row would leave the batch and go before the
  /// link (docs/expense-review-inbox.md).
  ///
  /// [linkPrediction] names the fields of [expense] built as what its link
  /// will set (`payment_date`, `transaction_reference`), with their values;
  /// "Confirm, use bank amount" adds `amount` and `foreign_amount`. It
  /// rides the row under [kLinkPredictionPayloadKey], never sent, so a
  /// refused link can take them out of a save it holds
  /// (docs/expense-review-inbox.md § Confirm, use bank amount).
  ///
  /// [original] is the record the edit form opened on, if a form made this
  /// save: a form opened before a link landed (or an unlink) holds the old
  /// payment date and reference, and saving them would wipe what the link
  /// set or send another date, which emails the vendor. So when [expense]'s
  /// link is not the one the device holds, those two fields go only if the
  /// user changed them from [original] — never without one
  /// (docs/expense-review-inbox.md § A form opened before its link landed
  /// sends none of the link's fields).
  Future<SaveResult<Expense>> save({
    required String companyId,
    required Expense expense,
    String? batchId,
    Map<String, Object?>? linkPrediction,
    Expense? original,
  }) async {
    var rowId = 0;
    await db.transaction(() async {
      // If this entity's offline create already drained while the edit
      // form was open, id_remap now points the tmp id at the real row (the
      // tmp row was deleted). Saving under the stale tmp id would resurrect
      // it as a ghost duplicate — and deleting that ghost would delete the
      // real entity via the remap. Rebind to the real id first — in the
      // transaction: the landing commits its remap in one, so it cannot
      // land between this read and the write.
      final resolvedId = await resolveId(expense.id);
      if (resolvedId != expense.id) {
        // The create landed while the form was open: keep the number it
        // got (docs/after-saving.md).
        expense = expense.copyWith(
          id: resolvedId,
          number: await numberKeptOnRebind(
            draftNumber: expense.number,
            storedNumber: () async => (await db.expenseDao.getByIds(
              companyId: companyId,
              ids: [resolvedId],
            )).firstOrNull?.number,
          ),
        );
      }

      // A save never changes the link (its body leaves `transaction_id`
      // out), so the device keeps the one it holds — a form opened before a
      // link landed would otherwise write it back as none.
      final stored = (await db.expenseDao.getByIds(
        companyId: companyId,
        ids: [expense.id],
      )).firstOrNull;
      final storedExpense = stored == null ? null : _fromRow(stored);
      // Read before the stored link is copied on: a form whose link is not
      // the device's was opened before a link landed, or an unlink.
      final leftToServer = batchId == null && storedExpense != null
          ? _staleLinkFields(expense, stored: storedExpense, original: original)
          : const <String>{};
      if (storedExpense != null) {
        expense = expense.copyWith(
          transactionId: storedExpense.transactionId,
          // The device keeps the server's values of what is not sent, so a
          // form opened next does not take the stale ones for the record's.
          paymentDate: leftToServer.contains('payment_date')
              ? storedExpense.paymentDate
              : expense.paymentDate,
          transactionReference: leftToServer.contains('transaction_reference')
              ? storedExpense.transactionReference
              : expense.transactionReference,
        );
      }
      final companion = _domainToCompanion(expense, companyId, isDirty: true);
      await db.expenseDao.upsert(companion);
      final body = <String, dynamic>{
        ...expense.toApiJson(preserveTempId: true, forWire: true),
        if (linkPrediction != null && linkPrediction.isNotEmpty)
          kLinkPredictionPayloadKey: linkPrediction,
      }..removeWhere((key, _) => leftToServer.contains(key));
      if (batchId == null) {
        final batched = (await db.outboxDao.pendingRowsForEntity(
          companyId: companyId,
          entityType: entityTypeName,
          entityId: expense.id,
          mutationKind: MutationKind.update.wireName,
        )).where((r) => r.batchId != null).lastOrNull;
        if (batched != null &&
            await db.outboxDao.updatePayload(
              id: batched.id,
              payload: jsonEncode({
                ..._keepingLinkFields(body, batched.payload),
                kMergedSavePayloadKey: true,
              }),
            )) {
          rowId = batched.id;
          return;
        }
      }
      // A batched save replaces nothing outside its batch: an edit queued
      // before it (offline, say) is the user's and goes first, as queued.
      if (batchId == null) {
        await _leaveLinkFieldsToLink(
          companyId: companyId,
          body: body,
          expenseId: expense.id,
          stored: stored == null ? null : _fromRow(stored),
        );
        await dedupPendingMutations(
          companyId: companyId,
          entityId: expense.id,
          kind: MutationKind.update,
        );
      }
      rowId = await enqueueMutation(
        companyId: companyId,
        entityId: expense.id,
        kind: MutationKind.update,
        payload: body,
        batchId: batchId,
      );
    });
    return SaveResult(entity: expense, outboxRowId: rowId);
  }

  /// Writes [expense] back as the device held it, unless a change of it is
  /// still queued: an Undo that took back an amount change before it was
  /// sent (the review inbox's "Confirm, use bank amount"), so the device does
  /// not show the bank's amount until the next read.
  Future<void> putBackLocal({
    required String companyId,
    required Expense expense,
  }) => db.transaction(() async {
    if (await db.outboxDao.hasActiveRowsForEntity(
      companyId: companyId,
      entityType: entityTypeName,
      entityId: expense.id,
    )) {
      return;
    }
    await db.expenseDao.upsert(
      _domainToCompanion(expense, companyId, isDirty: expense.isDirty),
    );
  });

  /// A link of [server] queued as row [afterRowId] of [batchId] was refused:
  /// on the device, each field the batch's update predicted
  /// ([kLinkPredictionPayloadKey]) that still holds the predicted value goes
  /// back to the server's. A dirty row skips the guard's apply, so without
  /// this the form would show — and its next save send — a payment date the
  /// link never set, which emails the vendor (docs/expense-review-inbox.md
  /// § Confirm, use bank amount).
  Future<void> revertLinkPrediction({
    required String companyId,
    required String batchId,
    required int afterRowId,
    required ExpenseApi server,
  }) => db.transaction(() async {
    final rows = await db.outboxDao.batchRowsAfter(
      companyId: companyId,
      batchId: batchId,
      afterId: afterRowId,
    );
    final predicted = <String, Object?>{};
    for (final r in rows) {
      if (r.entityType != entityTypeName || r.entityId != server.id) continue;
      final Object? decoded;
      try {
        decoded = jsonDecode(r.payload);
      } catch (_) {
        continue;
      }
      if (decoded is! Map) continue;
      if (decoded[kLinkPredictionPayloadKey]
          case final Map<Object?, Object?> p) {
        for (final MapEntry(:key, :value) in p.entries) {
          predicted['$key'] = value;
        }
      }
    }
    if (predicted.isEmpty) return;
    final stored = (await db.expenseDao.getByIds(
      companyId: companyId,
      ids: [server.id],
    )).firstOrNull;
    if (stored == null) return;
    var local = _fromRow(stored);
    final fresh = Expense.fromApi(server);
    if (predicted.containsKey('payment_date') &&
        (local.paymentDate?.toIso() ?? '') == '${predicted['payment_date']}') {
      local = local.copyWith(paymentDate: fresh.paymentDate);
    }
    if (predicted.containsKey('transaction_reference') &&
        local.transactionReference == '${predicted['transaction_reference']}') {
      local = local.copyWith(transactionReference: fresh.transactionReference);
    }
    // "Use bank amount": the amounts it set, by value, as the save holding
    // them is stripped (`withoutLinkPrediction`).
    if (predicted.containsKey('amount') &&
        local.amount.toString() == '${predicted['amount']}') {
      local = local.copyWith(amount: fresh.amount);
    }
    if (predicted.containsKey('foreign_amount') &&
        local.foreignAmount.toString() == '${predicted['foreign_amount']}') {
      local = local.copyWith(foreignAmount: fresh.foreignAmount);
    }
    await db.expenseDao.upsert(
      _domainToCompanion(local, companyId, isDirty: stored.isDirty),
    );
  });

  /// The link fields a save of [expense] leaves to the server: none while
  /// its link is the one the device holds ([stored]); otherwise each of
  /// [_linkSetFields] the user did not change from [original], and both
  /// when there is no [original] to tell.
  static Set<String> _staleLinkFields(
    Expense expense, {
    required Expense stored,
    required Expense? original,
  }) {
    if (expense.transactionId == stored.transactionId) return const {};
    if (original == null) return {..._linkSetFields};
    final now = expense.toApiJson(preserveTempId: true, forWire: true);
    final was = original.toApiJson(preserveTempId: true, forWire: true);
    return {
      for (final key in _linkSetFields)
        if ('${now[key] ?? ''}' == '${was[key] ?? ''}') key,
    };
  }

  /// A link of [line] to [expenseIds] landed: the device writes on each
  /// expense what the server's `linkExpense` set — the link, the payment
  /// date, and the reference when it had none — even over a dirty row,
  /// whose refresh the landing skips. They are the server's facts, and a
  /// form opened next must not read the old ones as the record's
  /// (docs/expense-review-inbox.md § A form opened before its link landed
  /// sends none of the link's fields). Nothing else is touched.
  Future<void> applyLinkLanded({
    required String companyId,
    required BankTransaction line,
    required List<String> expenseIds,
  }) => db.transaction(() async {
    for (final raw in expenseIds) {
      final id = await resolveId(raw);
      final stored = (await db.expenseDao.getByIds(
        companyId: companyId,
        ids: [id],
      )).firstOrNull;
      if (stored == null) continue;
      final local = _fromRow(stored);
      await db.expenseDao.upsert(
        _domainToCompanion(
          local.copyWith(
            transactionId: line.id,
            paymentDate: line.date ?? local.paymentDate,
            transactionReference: local.transactionReference.isEmpty
                ? line.description
                : local.transactionReference,
          ),
          companyId,
          isDirty: stored.isDirty,
        ),
      );
    }
  });

  /// The fields a queued link sets on its expense (`MatchBankTransactions::
  /// linkExpense`): the payment date always, the reference when it has none.
  static const List<String> _linkSetFields = [
    'payment_date',
    'transaction_reference',
  ];

  /// An unbatched save of expense [expenseId] while a queued link names it
  /// (docs/expense-review-inbox.md § A save while its link waits leaves the
  /// link's fields alone): the link lands first and sets [_linkSetFields],
  /// so a save that carried the form's copy of them would then wipe them, or
  /// send a different payment date, which emails the vendor. Each is left
  /// out of [body] — an absent key leaves the server's value — unless the
  /// user changed it: its value differs from the device's [stored] copy, or
  /// a pending update this save replaces carried a change of it. A replaced
  /// row queued after the link carries the field only when the user changed
  /// it (this rule); one queued before it went first, so only a reference
  /// it sets survives the link (which sets one only when there is none),
  /// and that is kept. The device's copy is the form's, unchanged.
  Future<void> _leaveLinkFieldsToLink({
    required String companyId,
    required Map<String, dynamic> body,
    required String expenseId,
    required Expense? stored,
  }) async {
    int? linkRowId;
    for (final r in await db.outboxDao.activeRowsFor(
      companyId: companyId,
      entityType: kBankTransactionEntityType,
    )) {
      final named = bankLinkClaimsOf([
        (
          mutationKind: r.mutationKind,
          entityId: r.entityId,
          payload: r.payload,
        ),
      ], kinds: kTransactionConversionKinds).expenseIds;
      var claims = named.contains(expenseId);
      // A `tmp_` id the link was queued with follows the create's remap.
      for (final id in named) {
        if (claims) break;
        if (id.startsWith('tmp_') && await resolveId(id) == expenseId) {
          claims = true;
        }
      }
      if (claims && (linkRowId == null || r.id < linkRowId)) linkRowId = r.id;
    }
    if (linkRowId == null) return;
    final storedJson = stored?.toApiJson(preserveTempId: true, forWire: true);
    // Exactly the rows the save's dedup replaces: the pending updates and
    // the failed (dead) ones — a payment date changed in a save that failed
    // is still the user's.
    final replaced = [
      for (final r in await updateRowsReplacedBySave(
        companyId: companyId,
        entityId: expenseId,
      ))
        if (_decodedMap(r.payload) case final p?) (id: r.id, payload: p),
    ];
    for (final key in _linkSetFields) {
      final value = '${body[key] ?? ''}';
      var keep = storedJson == null || value != '${storedJson[key] ?? ''}';
      for (final r in replaced) {
        if (keep) break;
        if (!r.payload.containsKey(key)) continue;
        keep = r.id > linkRowId
            ? true
            : key == 'transaction_reference' &&
                  '${r.payload[key] ?? ''}'.isNotEmpty;
      }
      if (!keep) body.remove(key);
    }
  }

  static Map<String, dynamic>? _decodedMap(String raw) {
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } catch (_) {
      return null;
    }
  }

  /// [body] for a batched update row whose [queued] body was built as the
  /// record after its link (the review inbox's amount change): a payment date
  /// or reference the link sets and [body] leaves blank is kept. Sent blank,
  /// it would wipe what the link set; sent different and non-blank, it would
  /// email the vendor "paid" (docs/expense-review-inbox.md).
  static Map<String, dynamic> _keepingLinkFields(
    Map<String, dynamic> body,
    String queued,
  ) {
    Object? old;
    try {
      old = jsonDecode(queued);
    } catch (_) {
      return body;
    }
    if (old is! Map) return body;
    return {
      ...body,
      for (final key in const ['payment_date', 'transaction_reference'])
        if ('${body[key] ?? ''}'.isEmpty && '${old[key] ?? ''}'.isNotEmpty)
          key: old[key],
      // What the queued row predicted stays named: a refused link takes
      // those fields out of the merged save it holds.
      if (old[kLinkPredictionPayloadKey] case final Map<Object?, Object?> p)
        kLinkPredictionPayloadKey: p,
    };
  }

  /// Mass-update one whitelisted column on [expense] — the `bulk_update` bulk
  /// action, fired once per selected expense by the list view model. Writes
  /// the patched row to Drift (`is_dirty=true`) so the change shows at once,
  /// then queues a per-id `MutationKind.bulkUpdate` row. See
  /// `ClientRepository.bulkUpdate`, which this mirrors. [projectClientId] is
  /// the picked project's client, which the server moves the expense onto.
  Future<void> bulkUpdate({
    required String companyId,
    required Expense expense,
    required String column,
    required String newValue,
    String? projectClientId,
  }) async {
    final patched = expenseWithBulkUpdate(
      expense,
      column,
      newValue,
      projectClientId: projectClientId,
    );
    await db.transaction(() async {
      await db.expenseDao.upsert(
        _domainToCompanion(patched, companyId, isDirty: true),
      );
      await enqueueMutation(
        companyId: companyId,
        entityId: expense.id,
        kind: MutationKind.bulkUpdate,
        payload: {'id': expense.id, 'column': column, 'new_value': newValue},
      );
    });
  }

  /// Set [categoryId] on [expense] — the list's Change Category bulk action
  /// (`POST /expenses/bulk action:bulk_categorize`), fired once per selected
  /// expense like [bulkUpdate]: the patched row lands in Drift dirty so the
  /// change shows at once and offline, then one `bulkCategorize` outbox row
  /// per expense keeps every per-record rule (an `unconfirmed` row holds back
  /// that record's later edits; a discard clears that record's dirty flag).
  /// The server needs a real category (`ExpenseRepository::categorize` takes
  /// an `int`), so an empty id is refused here rather than 500ing on drain.
  Future<void> bulkCategorize({
    required String companyId,
    required Expense expense,
    required String categoryId,
  }) async {
    if (categoryId.isEmpty) {
      throw ArgumentError.value(categoryId, 'categoryId', 'must not be empty');
    }
    await db.transaction(() async {
      final resolvedId = await resolveId(expense.id);
      final patched = expense.copyWith(id: resolvedId, categoryId: categoryId);
      await db.expenseDao.upsert(
        _domainToCompanion(patched, companyId, isDirty: true),
      );
      await enqueueMutation(
        companyId: companyId,
        entityId: resolvedId,
        kind: MutationKind.bulkCategorize,
        payload: {'id': resolvedId, 'category_id': categoryId},
      );
    });
  }

  /// Queue a document upload. Mirrors `ProjectRepository.uploadDocument` —
  /// the dispatcher's `MutationKind.documentUpload` handler streams the
  /// local file via multipart upload.
  @override
  Future<void> uploadDocument({
    required String companyId,
    required String entityId,
    required UploadSource source,
    String? batchId,
    Duration? notBefore,
  }) {
    return enqueueMutation(
      companyId: companyId,
      entityId: entityId,
      kind: MutationKind.documentUpload,
      payload: {'entity_id': entityId, ...source.toPayload()},
      batchId: batchId,
      notBefore: notBefore,
    );
  }

  @override
  Future<void> deleteDocument({
    required String companyId,
    required String entityId,
    required String documentId,
  }) {
    return enqueueMutation(
      companyId: companyId,
      entityId: entityId,
      kind: MutationKind.documentDelete,
      payload: {'entity_id': entityId, 'document_id': documentId},
    );
  }

  @override
  Future<void> setDocumentVisibility({
    required String companyId,
    required String entityId,
    required String documentId,
    required bool isPublic,
  }) {
    return enqueueMutation(
      companyId: companyId,
      entityId: entityId,
      kind: MutationKind.documentVisibility,
      payload: {
        'entity_id': entityId,
        'document_id': documentId,
        'is_public': isPublic,
      },
    );
  }

  @override
  Future<void> deleteLocalById({
    required String companyId,
    required String id,
  }) => db.expenseDao.deleteById(companyId: companyId, id: id);

  @override
  BaseEntityDao<dynamic, dynamic> get localDao => db.expenseDao;

  @override
  Future<void> applyCreateResponse({
    required String companyId,
    required String tempId,
    required ExpenseApi serverResponse,
  }) => applyCreateResponseTemplate(
    companyId: companyId,
    tempId: tempId,
    realId: serverResponse.id,
    companion: _apiToCompanion(serverResponse, companyId),
    upsert: db.expenseDao.upsert,
    deleteById: (id) => db.expenseDao.deleteById(companyId: companyId, id: id),
  );

  @override
  Future<void> applyUpdateResponse({
    required String companyId,
    required ExpenseApi serverResponse,
  }) async {
    await applyEchoTemplate(
      companyId: companyId,
      id: serverResponse.id,
      write: () =>
          db.expenseDao.upsert(_apiToCompanion(serverResponse, companyId)),
    );
  }

  /// Lazily hydrate a single expense into Drift on a cache miss — backs
  /// `ExpenseNameLabel` (e.g. the expense a bank transaction matched, which
  /// isn't on the prefetched first page). Deduped / negative-cached in the
  /// template; safe to call unconditionally per rebuild.
  Future<EnsureLoadedOutcome> ensureLoaded({
    required String companyId,
    required String id,
  }) => ensureLoadedTemplate(
    companyId: companyId,
    id: id,
    fetch: (id) async => (await api.get(id)).data,
    idOf: (a) => a.id,
    toCompanion: (a) => _apiToCompanion(a, companyId),
    upsert: (byId) => db.expenseDao.upsertAllPreservingDirty(
      companyId: companyId,
      byId: byId,
    ),
  );

  /// Force-refetch expenses by id (e.g. after an invoice billed/un-billed them,
  /// or a PO/bank-transaction created one). See [refreshByIdsTemplate].
  @override
  Future<void> refreshByIds({
    required String companyId,
    required Iterable<String> ids,
  }) async {
    await refreshByIdsTemplate<ExpenseApi, ExpensesCompanion>(
      companyId: companyId,
      ids: ids,
      fetch: (id) async => (await api.get(id)).data,
      idOf: (a) => a.id,
      toCompanion: (a) => _apiToCompanion(a, companyId),
      upsert: (byId) => db.expenseDao.upsertAllPreservingDirty(
        companyId: companyId,
        byId: byId,
      ),
    );
  }

  @override
  Future<void> applyDeleteResponse({
    required String companyId,
    required String id,
  }) async {
    final existing = await db.expenseDao
        .watchById(companyId: companyId, id: id)
        .first;
    if (existing == null) return;
    await db.expenseDao.upsert(
      existing
          .toCompanion(true)
          .copyWith(isDeleted: const Value(true), isDirty: const Value(false)),
    );
  }

  /// Drop a document from the expense's local `documents` JSON column.
  /// Mirror of `ProjectRepository.applyDocumentDeleted`.
  @override
  Future<void> applyDocumentDeleted({
    required String companyId,
    required String entityId,
    required String documentId,
  }) => applyDocumentDeletedTemplate(
    documentId: documentId,
    readDocuments: () => _readDocuments(companyId, entityId),
    writeDocuments: (json) => _writeDocuments(companyId, entityId, json),
  );

  /// Replace (or insert) one document in the expense's local `documents`
  /// JSON column. Mirror of `ProjectRepository.applyDocumentChanged`.
  @override
  Future<void> applyDocumentChanged({
    required String companyId,
    required String entityId,
    required DocumentApi document,
  }) => applyDocumentChangedTemplate(
    document: document,
    readDocuments: () => _readDocuments(companyId, entityId),
    writeDocuments: (json) => _writeDocuments(companyId, entityId, json),
  );

  // -------------------- conversions --------------------

  /// Apply this entity's slice of a `/refresh` DELTA envelope.
  ///
  /// A top-up, not a bundle: expenses still load page-by-page through
  /// `BaseEntityApi`. Upsert-only and dirty-preserving, the cursor is never
  /// marked full, and a row older than the one already stored is dropped —
  /// see `BaseEntityRepository.applyRefreshDeltaTemplate` and `docs/sync.md`
  /// § The refresh delta tops up the browsable tables.
  Future<void> applyRefreshDelta({
    required String companyId,
    required List<ExpenseApi> bundle,
  }) => applyRefreshDeltaTemplate<ExpenseApi, ExpensesCompanion>(
    companyId: companyId,
    bundle: bundle,
    idOf: (a) => a.id,
    updatedAtOf: (a) => a.updatedAt,
    toCompanion: (a) => _apiToCompanion(a, companyId),
    upsert: (byId) => db.expenseDao.upsertAllPreservingDirty(
      companyId: companyId,
      byId: byId,
    ),
    storedUpdatedAt: db.expenseDao.updatedAtAmong,
  );
  ExpensesCompanion _apiToCompanion(ExpenseApi a, String companyId) {
    // Server-aligned paid flag (`payment_date` / `transaction_reference` only)
    // so the local status filter matches `ExpenseFilters::clientStatus`.
    final isPaid =
        a.paymentDate.isNotEmpty || a.transactionReference.isNotEmpty;
    return ExpensesCompanion.insert(
      id: a.id,
      companyId: companyId,
      number: Value(a.number),
      date: Value(a.date),
      paymentDate: Value(a.paymentDate),
      amount: Value(moneyString(a.amount)),
      vendorId: Value(a.vendorId),
      clientId: Value(a.clientId),
      projectId: Value(a.projectId),
      categoryId: Value(a.categoryId),
      invoiceId: Value(a.invoiceId),
      currencyId: Value(a.currencyId),
      isPaid: Value(isPaid),
      shouldBeInvoiced: Value(a.shouldBeInvoiced),
      updatedAt: a.updatedAt,
      createdAt: Value(a.createdAt),
      archivedAt: a.archivedAt > 0 ? Value(a.archivedAt) : const Value(null),
      customValue1: Value(a.customValue1),
      customValue2: Value(a.customValue2),
      customValue3: Value(a.customValue3),
      customValue4: Value(a.customValue4),
      isDirty: const Value(false),
      isDeleted: Value(a.isDeleted),
      documents: a.documents == null
          ? const Value.absent()
          : Value(jsonEncode(a.documents!.map((d) => d.toJson()).toList())),
      payload: jsonEncode(a.toJson()),
    );
  }

  ExpensesCompanion _domainToCompanion(
    Expense e,
    String companyId, {
    required bool isDirty,
  }) {
    // Server-aligned paid flag — see `_apiToCompanion`.
    final isPaid = (e.paymentDate != null) || e.transactionReference.isNotEmpty;
    return ExpensesCompanion.insert(
      id: e.id,
      companyId: companyId,
      number: Value(e.number),
      date: Value(e.date?.toIso() ?? ''),
      paymentDate: Value(e.paymentDate?.toIso() ?? ''),
      amount: Value(e.amount.toString()),
      vendorId: Value(e.vendorId),
      clientId: Value(e.clientId),
      projectId: Value(e.projectId),
      categoryId: Value(e.categoryId),
      invoiceId: Value(e.invoiceId),
      currencyId: Value(e.currencyId),
      isPaid: Value(isPaid),
      shouldBeInvoiced: Value(e.shouldBeInvoiced),
      updatedAt: dateToEpochSeconds(e.updatedAt),
      createdAt: Value(dateToEpochSeconds(e.createdAt)),
      archivedAt: e.archivedAt == null
          ? const Value.absent()
          : Value(dateToEpochSeconds(e.archivedAt!)),
      customValue1: Value(e.customValue1),
      customValue2: Value(e.customValue2),
      customValue3: Value(e.customValue3),
      customValue4: Value(e.customValue4),
      isDirty: Value(isDirty),
      isDeleted: Value(e.isDeleted),
      documents: Value(
        jsonEncode(e.documents.map((d) => d.toApi().toJson()).toList()),
      ),
      payload: jsonEncode(e.toApiJson(preserveTempId: true)),
    );
  }

  /// Decoded once per distinct row — see [decodeRow].
  Expense _fromRow(ExpenseRow row) =>
      decodeRow('${row.companyId}/${row.id}', row, _decode);

  Expense _decode(ExpenseRow row) {
    final json = jsonDecode(row.payload) as Map<String, dynamic>;
    final api = ExpenseApi.fromJson(json);
    // is_dirty is local-only; documents live in their own column. Overlay
    // both onto the API-derived domain so the UI sees current state.
    return Expense.fromApi(api).copyWith(
      isDirty: row.isDirty,
      isDeleted: row.isDeleted,
      archivedAt: epochSecondsToUtcOrNull(row.archivedAt ?? 0),
      // The local save path writes `payload` from `toApiJson`, which
      // deliberately omits the server-assigned timestamps — so a dirty row's
      // decoded `created_at` / `updated_at` fall back to the DTO default of 0
      // and `epochSecondsToUtc` (no zero guard) turns that into 1970. Read
      // them from the authoritative columns instead, exactly as
      // `TagRepository._fromRow` does.
      createdAt: epochSecondsToUtc(row.createdAt),
      updatedAt: epochSecondsToUtc(row.updatedAt),
      documents: decodeDocumentsColumn(row.documents),
    );
  }

  /// The row's `documents` column decoded, or null when the row isn't cached
  /// locally, which skips the write. Write-avoidance, not correctness — see
  /// [applyDocumentChangedTemplate].
  Future<List<DocumentApi>?> _readDocuments(
    String companyId,
    String entityId,
  ) async {
    final row = await db.expenseDao
        .watchById(companyId: companyId, id: entityId)
        .first;
    return row == null ? null : decodeRawDocumentsColumn(row.documents);
  }

  Future<void> _writeDocuments(
    String companyId,
    String entityId,
    String json,
  ) =>
      (db.update(db.expenses)..where(
            (e) => e.companyId.equals(companyId) & e.id.equals(entityId),
          ))
          .write(ExpensesCompanion(documents: Value(json)));
}

/// [e] with a `bulk_update` [column] applied the way the server applies it
/// (`BaseRepository::bulkUpdate`): a tax is `name||rate`, a new client drops
/// the project, and a project brings its client ([projectClientId], when
/// known).
Expense expenseWithBulkUpdate(
  Expense e,
  String column,
  String newValue, {
  String? projectClientId,
}) {
  final tax = parseBulkUpdateTaxValue(newValue);
  final name = tax?.name ?? '';
  final rate = tax == null ? Decimal.zero : parseMoney(tax.rate);
  switch (column) {
    case 'tax1':
      return e.copyWith(taxName1: name, taxRate1: rate);
    case 'tax2':
      return e.copyWith(taxName2: name, taxRate2: rate);
    case 'tax3':
      return e.copyWith(taxName3: name, taxRate3: rate);
    case 'custom_value1':
      return e.copyWith(customValue1: newValue);
    case 'custom_value2':
      return e.copyWith(customValue2: newValue);
    case 'custom_value3':
      return e.copyWith(customValue3: newValue);
    case 'custom_value4':
      return e.copyWith(customValue4: newValue);
    case 'uses_inclusive_taxes':
      return e.copyWith(usesInclusiveTaxes: newValue == '1');
    case 'should_be_invoiced':
      return e.copyWith(shouldBeInvoiced: newValue == '1');
    case 'private_notes':
      return e.copyWith(privateNotes: newValue);
    case 'public_notes':
      return e.copyWith(publicNotes: newValue);
    case 'client_id':
      return e.copyWith(clientId: newValue, projectId: '');
    case 'project_id':
      return e.copyWith(
        projectId: newValue,
        clientId: projectClientId ?? e.clientId,
      );
    default:
      throw ArgumentError('Unsupported expense bulk_update column: $column');
  }
}

/// The expense a duplicate's receipt was to move to is no longer on the
/// device, or is deleted: the match on screen is stale.
class DuplicateGoneException implements Exception {
  const DuplicateGoneException();

  @override
  String toString() => 'DuplicateGoneException';
}

/// Move receipt refused: the expense it would delete is invoiced or linked to
/// a transaction, or a queued bank link names it.
class ExpenseLinkedException implements Exception {
  const ExpenseLinkedException();

  @override
  String toString() => 'ExpenseLinkedException';
}

/// A document whose download came back empty: the server had no file to send.
class EmptyDocumentException implements Exception {
  const EmptyDocumentException(this.name);
  final String name;

  @override
  String toString() => 'EmptyDocumentException($name)';
}
