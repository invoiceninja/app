import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show protected, visibleForTesting;

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/db/dao/_search_fold.dart';
import 'package:admin/data/db/dao/list_totals_query.dart';
import 'package:admin/data/db/company_scoped_dao.dart';
import 'package:admin/domain/sidebar_badge_modes.dart';

/// Universal CRUD-list scaffolding for per-entity DAOs. Owns the five
/// methods every entity DAO needs to expose identically — `watchById`,
/// `watchCount`, `upsert`, `upsertAll`, `deleteById` — leaving the
/// concrete subclass to wire its table reference + the three column
/// expressions the base needs at runtime.
///
/// The mixins in `tables/_entity_table_mixin.dart` guarantee every entity
/// table has these three columns by the right name; the override hooks
/// here just bind them so the base can build queries without resorting
/// to dynamic column lookups.
///
/// Concrete DAOs still own `watchPage` (entity-specific filters + sort
/// expressions vary too much to share) and any entity-specific queries
/// — see [ClientDao.watchDistinctCustomValues], [TaskDao.watchRunning],
/// etc. The Drift-generated `_$XxxDaoMixin` still wires `@DriftAccessor`
/// like before.
abstract class BaseEntityDao<TableT extends Table, RowT>
    extends DatabaseAccessor<AppDatabase>
    with CompanyScopedDao {
  BaseEntityDao(super.db);

  /// The entity's Drift table accessor (e.g. `products`). [TableT] is the
  /// Drift-generated `$XxxTable` (a subclass of the hand-written `Xxx`
  /// table-source), so the runtime select/delete/insert flows here carry
  /// the same typing the per-DAO code would.
  TableInfo<TableT, RowT> get table;

  /// `id` column. Always non-null; `tmp_<uuid>` until the server assigns
  /// a real one.
  GeneratedColumn<String> get idColumn;

  /// `company_id` column. Every list query scopes by it — direct table
  /// access bypassing this check is caught by the `CompanyScopedDao` lint.
  GeneratedColumn<String> get companyIdColumn;

  /// `is_deleted` column. Soft-delete marker; the default `watchCount`
  /// excludes deleted rows.
  GeneratedColumn<bool> get isDeletedColumn;

  /// `is_dirty` column. Local-only flag — true means an unsynced edit is
  /// pending in the outbox. Used by [upsertAllPreservingDirty] to skip
  /// server-payload upserts that would otherwise clobber the user's
  /// in-flight edit.
  GeneratedColumn<bool> get isDirtyColumn;

  /// `updated_at` — bound by the DAOs whose entity is topped up from the
  /// `/refresh` delta, so [updatedAtAmong] can power the staleness guard in
  /// `BaseEntityRepository.applyRefreshDeltaTemplate`. Every entity table has
  /// the column (via `EntityTimestampColumns`); leaving it null on a DAO opts
  /// that DAO out of the guard, which is why
  /// `refresh_delta_coverage_test` asserts every delta-wired entity binds it —
  /// an unbound column would silently disable the guard rather than fail.
  GeneratedColumn<int>? get updatedAtColumn => null;

  /// Stored `updated_at` for whichever of [ids] exist in [companyId]. Ids with
  /// no local row are simply absent from the map.
  ///
  /// Backs the "never apply a row older than the one we hold" guard on the
  /// `/refresh` delta path. The `/refresh` response is computed server-side
  /// *before* it is persisted here, so an outbox echo that lands in between
  /// carries a NEWER row than the delta does — and because that echo has
  /// already cleared `is_dirty`, [upsertAllPreservingDirty] would not skip it.
  /// Without this the user's just-saved change visibly reverts until the next
  /// tick. Returns `const {}` when [updatedAtColumn] is unbound.
  Future<Map<String, int>> updatedAtAmong({
    required String companyId,
    required List<String> ids,
  }) async {
    final column = updatedAtColumn;
    if (column == null || ids.isEmpty) return const {};
    final out = <String, int>{};
    for (final chunk in chunkIdsForSqlIn(ids)) {
      final q = selectOnly(table)
        ..addColumns([idColumn, column])
        ..where(companyIdColumn.equals(companyId) & idColumn.isIn(chunk));
      for (final r in await q.get()) {
        if (r.read(idColumn) case final id?) out[id] = r.read(column) ?? 0;
      }
    }
    return out;
  }

  /// Count of non-deleted rows for [companyId]. Drives the empty-state UI
  /// and total-count badges on list screens.
  ///
  /// Note this counts archived rows too. That's wrong for the sidebar badge
  /// (whose list shows active rows only) — see [watchBadgeCount] — but it's
  /// the long-standing behaviour for the other ~10 callers, so it stays.
  Stream<int> watchCount({required String companyId}) {
    final count = countAll();
    final q = selectOnly(table)
      ..addColumns([count])
      ..where(
        companyIdColumn.equals(companyId) & isDeletedColumn.equals(false),
      );
    return q.map((row) => row.read(count) ?? 0).watchSingle();
  }

  // -- Sidebar counter badge ------------------------------------------------

  /// `archived_at` — bound by the DAOs whose entity shows a sidebar badge, so
  /// [watchBadgeCount] can exclude archived rows and match the list the user
  /// sees when they click the row. Every entity table has the column (via
  /// `EntityTimestampColumns`); leaving it null on a DAO simply opts that DAO
  /// out of the active-only filter.
  GeneratedColumn<int>? get archivedAtColumn => null;

  /// Extra predicate for a non-`total` [SidebarBadgeMode]. Return null for a
  /// mode this entity doesn't understand — the count then falls back to
  /// counting everything, which is friendlier than showing a hard zero. The
  /// coherence check in `sidebar_badge_count_test` is what stops a *declared*
  /// mode from quietly landing in that fallback; hence `@visibleForTesting`
  /// alongside `@protected`.
  @protected
  @visibleForTesting
  Expression<bool>? badgeModePredicate(
    String modeId, {
    required String companyId,
    required String currentUserId,
  }) => null;

  /// Live count behind the sidebar badge: active rows for [companyId] that
  /// match [modeId]. `total` counts them all; every other id delegates to
  /// [badgeModePredicate]. [currentUserId] is only read by the
  /// `assigned_to_me` mode.
  Stream<int> watchBadgeCount({
    required String companyId,
    String modeId = kBadgeModeTotal,
    String currentUserId = '',
  }) {
    if (modeId == kBadgeModeNone) return Stream.value(0);
    // `COUNT(*)`, not `COUNT(id)`: `id` is in no index, so counting it read
    // every row. With nothing but the WHERE to evaluate, the count is answered
    // from the table's `idx_<table>_company_active` covering index
    // (`createActiveRecordIndexes`).
    final count = countAll();
    final q = selectOnly(table)
      ..addColumns([count])
      ..where(badgeBaseFilter(companyId));
    final extra = modeId == kBadgeModeTotal
        ? null
        : badgeModePredicate(
            modeId,
            companyId: companyId,
            currentUserId: currentUserId,
          );
    if (extra != null) q.where(extra);
    // `distinct`: Drift re-runs this on every write to the table, and a sync
    // writes a page at a time — an unchanged count used to re-emit and rebuild
    // its sidebar row or status tab each time. Safe for a consumer that
    // re-listens (a Drift stream replays its latest value to each listener,
    // and `distinct` keeps its state per subscription); a cache in front of it
    // must replay too — see `CachedStream`.
    return q.map((row) => row.read(count) ?? 0).watchSingle().distinct();
  }

  // -- List totals line ----------------------------------------------------

  /// What this entity's list totals line sums when the server can't say
  /// (docs/entity-lists.md § A money list's totals line), or null for a list
  /// that has no line. The query is ANDed onto [badgeBaseFilter], so archived
  /// and deleted rows never count.
  @protected
  @visibleForTesting
  ListTotalsQuery? listTotalsQuery(String companyId) => null;

  /// Live per-currency sum behind the list's totals line, over the rows this
  /// device holds — `''` keys the company's currency. Null when the entity
  /// has no line. Under-reports on a large account until a Sync, like the
  /// sidebar counters.
  Stream<Map<String, Decimal>>? watchListTotals({required String companyId}) {
    final query = listTotalsQuery(companyId);
    if (query == null) return null;
    final currency = listTotalsCurrencyExpression(
      attachedDatabase,
      table,
      query,
    );
    final q = selectOnly(table)
      ..addColumns([
        query.amount,
        ...query.less,
        ...?query.figure?.reads,
        currency,
      ])
      ..where(badgeBaseFilter(companyId) & query.where);
    return q.watch().map((rows) => sumListTotalsRows(rows, query, currency));
  }

  /// The active records (or those of [base], where some others count too)
  /// [query] matches, counted and added up by currency.
  /// Reads only what it sums, so it is cheap on a large cache; summed in
  /// `Decimal`, never in SQL, and in slices, so a figure worked out of each
  /// row's JSON never holds a frame up.
  Future<RecordSums> sumRecords({
    required String companyId,
    required ListTotalsQuery query,
    Expression<bool>? base,
  }) async {
    final currency = listTotalsCurrencyExpression(
      attachedDatabase,
      table,
      query,
    );
    final resolved = switch (query.clientId) {
      null => null,
      final clientId => clientCurrencyResolved(
        attachedDatabase,
        table,
        clientId,
      ),
    };
    final rows =
        await (selectOnly(table)
              ..addColumns([
                idColumn,
                query.amount,
                ...query.less,
                ...?query.figure?.reads,
                currency,
                ?resolved,
              ])
              ..where((base ?? badgeBaseFilter(companyId)) & query.where))
            .get();
    final out = <String?, ({int count, Decimal total})>{};
    var counted = 0;
    String? id;
    for (final (i, row) in rows.indexed) {
      if (i > 0 && i % 250 == 0) await Future<void>.delayed(Duration.zero);
      final amount = listTotalsFigureOf(row, query);
      if (query.positiveOnly && amount <= Decimal.zero) continue;
      final own = row.read(currency) ?? '';
      final key = own.isEmpty && resolved != null && row.read(resolved) != true
          ? null
          : own;
      final sum = out[key] ?? (count: 0, total: Decimal.zero);
      out[key] = (count: sum.count + 1, total: sum.total + amount);
      id = row.read(idColumn);
      counted++;
    }
    return RecordSums(out, onlyId: counted == 1 ? id : null);
  }

  /// Rows whose client still owes something: it has an unpaid invoice on this
  /// device.
  @protected
  Expression<bool> clientOwesFilter({
    required GeneratedColumn<String> clientId,
    required String companyId,
  }) {
    final invoices = attachedDatabase.invoices;
    return clientId.isInQuery(
      selectOnly(invoices)
        ..addColumns([invoices.clientId])
        ..where(
          invoices.companyId.equals(companyId) &
              invoices.isDeleted.equals(false) &
              invoices.archivedAt.isNull() &
              invoices.statusId.isIn(const ['2', '3']) &
              invoices.balance.cast<double>().isBiggerThanValue(0),
        ),
    );
  }

  /// The list-filter form of [badgeModePredicate]: the SAME expression
  /// [watchBadgeCount] counts, packaged for a `watchPage` WHERE clause.
  ///
  /// This is what makes the status-tab strip (issue #98) honest — the tab's
  /// count and the tab's rows are one predicate, so "Draft 6" above five rows
  /// is structurally impossible rather than merely unlikely.
  ///
  /// Null means "don't narrow": an absent id, [kBadgeModeTotal], or a mode this
  /// entity doesn't understand. [kBadgeModeNone] returns a hard false so a
  /// hidden-badge row can't accidentally read as "everything".
  ///
  /// `currentUserId` is fixed at `''` because no *tab* is
  /// [kBadgeModeAssignedToMe] (`list_status_tabs.dart` omits it, and its test
  /// keeps that true). Should one ever be added, [assignedToUserFilter] fails
  /// closed on an empty id rather than matching every row.
  @protected
  Expression<bool>? badgeModeListFilter(
    String? modeId, {
    required String companyId,
  }) {
    if (modeId == null || modeId.isEmpty || modeId == kBadgeModeTotal) {
      return null;
    }
    if (modeId == kBadgeModeNone) return const Constant(false);
    return badgeModePredicate(modeId, companyId: companyId, currentUserId: '');
  }

  /// The company + active-state predicate every badge count starts from. Also
  /// used to scope the cross-entity subqueries (a vendor's unpaid expenses
  /// shouldn't count an expense the user archived).
  @protected
  Expression<bool> badgeBaseFilter(String companyId) {
    final base =
        companyIdColumn.equals(companyId) & isDeletedColumn.equals(false);
    final archived = archivedAtColumn;
    return archived == null ? base : base & archived.isNull();
  }

  /// `assigned_to_me` predicate. An empty [userId] matches **nothing** — a
  /// logged-out or mid-switch session must show no rows rather than every row.
  ///
  /// Pass [column] when the entity has a real `assigned_user_id` column; omit
  /// it for tasks / expenses, whose tables don't, and the value is read out of
  /// the `payload` JSON instead (the same `json_extract` idiom `ProductDao`
  /// uses for the inventory fields).
  @protected
  Expression<bool> assignedToUserFilter(
    String userId, {
    GeneratedColumn<String>? column,
  }) {
    if (userId.isEmpty) return const Constant(false);
    if (column != null) return column.equals(userId);
    return const CustomExpression<String>(
      "COALESCE(json_extract(payload, '\$.assigned_user_id'), '')",
    ).equals(userId);
  }

  /// Whether any of [companyId]'s [recent] most recently updated records
  /// holds [fragment] verbatim in its `payload` JSON — a capability probe over
  /// what the server has sent (`QuoteRepository.serverModelsOptionalLines`),
  /// not a search: [fragment] is matched as the exact text `jsonEncode`
  /// writes.
  ///
  /// Bounded to the newest rows on purpose. `payload LIKE '%…%'` can use no
  /// index, and on a server without the capability there is never a hit, so
  /// an unbounded probe read every payload of the table on every call. The
  /// proof such a probe looks for is a record the server wrote after gaining
  /// the capability — by definition among the newest.
  Future<bool> anyPayloadContains({
    required String companyId,
    required String fragment,
    int recent = 200,
  }) async {
    final rows = await customSelect(
      'SELECT 1 FROM (SELECT payload FROM ${table.actualTableName} '
      'WHERE company_id = ? ORDER BY updated_at DESC LIMIT ?) '
      'WHERE payload LIKE ? LIMIT 1',
      variables: [
        Variable.withString(companyId),
        Variable.withInt(recent),
        Variable.withString('%$fragment%'),
      ],
      readsFrom: {table},
    ).get();
    return rows.isNotEmpty;
  }

  /// The payloads, by id, of [companyId]'s records the server has not seen yet
  /// (`tmp_` ids), less the deleted ones.
  Future<Map<String, String>> unsentPayloads(String companyId) async => {
    for (final row in await customSelect(
      'SELECT id, payload FROM ${table.actualTableName} '
      "WHERE company_id = ? AND id LIKE 'tmp\\_%' ESCAPE '\\' "
      'AND is_deleted = 0',
      variables: [Variable.withString(companyId)],
      readsFrom: {table},
    ).get())
      row.read<String>('id'): row.read<String>('payload'),
  };

  /// One-shot batch read by id — one query (per [chunkIdsForSqlIn] slice)
  /// instead of N `watchById(...).first` subscriptions. Ids the cache does
  /// not hold are simply absent from the result.
  Future<List<RowT>> getByIds({
    required String companyId,
    required Iterable<String> ids,
  }) async {
    final list = ids.toSet().toList(growable: false);
    if (list.isEmpty) return const [];
    return [
      for (final chunk in chunkIdsForSqlIn(list))
        ...await (select(table)..where(
              (_) => companyIdColumn.equals(companyId) & idColumn.isIn(chunk),
            ))
            .get(),
    ];
  }

  /// Those of [names] that are some record's own `name` in [companyId], in any
  /// state; none on a table without one.
  Future<Set<String>> namesAmong({
    required String companyId,
    required Set<String> names,
  }) async {
    final column = table.columnsByName['name'];
    if (column is! GeneratedColumn<String> || names.isEmpty) return const {};
    final found = <String>{};
    for (final chunk in chunkIdsForSqlIn(names.toList())) {
      final q = selectOnly(table, distinct: true)
        ..addColumns([column])
        ..where(companyIdColumn.equals(companyId) & column.isIn(chunk));
      for (final row in await q.get()) {
        if (row.read(column) case final name?) found.add(name);
      }
    }
    return found;
  }

  /// Whether a record of [companyId] other than those in [excludeIds] holds
  /// exactly [value] in [column] (`number`, `id_number`) — in any state,
  /// archived and deleted included, as the server's
  /// `Rule::unique(...)->where('company_id', …)` counts them. False when the
  /// table has no such column. The local half of the number check
  /// (`NumberAvailabilityRepository`, docs/form-fields.md).
  ///
  /// [onlyUnsynced] narrows it to records the server has not seen as stored
  /// — dirty, or still under a `tmp_` id; [skipDeleted] leaves soft-deleted
  /// records out (an invoice's delete renames its number on the server).
  Future<bool> anotherRecordHolds({
    required String companyId,
    required String column,
    required String value,
    Set<String> excludeIds = const {},
    bool onlyUnsynced = false,
    bool skipDeleted = false,
  }) async {
    final col = table.columnsByName[column];
    if (col is! GeneratedColumn<String>) return false;
    final q = selectOnly(table)
      ..addColumns([idColumn])
      ..where(
        companyIdColumn.equals(companyId) &
            col.equals(value) &
            (excludeIds.isEmpty
                ? const Constant(true)
                : idColumn.isNotIn(excludeIds)) &
            (onlyUnsynced
                ? isDirtyColumn.equals(true) |
                      idColumn.substr(1, 4).equals('tmp_')
                : const Constant(true)) &
            (skipDeleted
                ? isDeletedColumn.equals(false)
                : const Constant(true)),
      )
      ..limit(1);
    return await q.getSingleOrNull() != null;
  }

  /// Single-row watch. Used by detail screens and edit screens that survive
  /// the tmp→real id swap (`id_remap` resolves the watched id under the
  /// hood, so callers don't have to track the swap themselves).
  Stream<RowT?> watchById({required String companyId, required String id}) {
    final q = select(table)
      ..where((_) => companyIdColumn.equals(companyId) & idColumn.equals(id))
      ..limit(1);
    return q.watchSingleOrNull();
  }

  /// Predicate that excludes rows whose client is soft-deleted in [companyId],
  /// while preserving rows that have no client (`client_id == ''`). Mirrors the
  /// server `without_deleted_clients=true` filter for the offline cache: a
  /// client delete doesn't cascade to its rows in Drift, so client-bearing DAOs
  /// AND this into `watchPage` to drop them from workspace lists. The `clients`
  /// subquery makes the watch reactive to client deletes.
  ///
  /// Apply it ONLY when the list is NOT scoped to a single client — viewing a
  /// (soft-deleted) client's own detail tabs must still show that client's rows.
  Expression<bool> clientNotDeletedFilter({
    required GeneratedColumn<String> clientId,
    required String companyId,
  }) {
    final clients = attachedDatabase.clients;
    final deletedClientIds = selectOnly(clients)
      ..addColumns([clients.id])
      ..where(
        clients.companyId.equals(companyId) & clients.isDeleted.equals(true),
      );
    return clientId.equals('') | clientId.isNotInQuery(deletedClientIds);
  }

  /// Predicate matching exactly the rows the server's
  /// `without_deleted_clients=true` returns: those with no client, or whose
  /// client is neither deleted **nor archived** (`QueryFilters
  /// ::without_deleted_clients` is `is_deleted = 0 AND deleted_at IS NULL`).
  ///
  /// Stricter than [clientNotDeletedFilter], which drops only deleted
  /// clients' rows and is what the workspace lists use. This one exists for
  /// callers that have to describe the *same set* as a server count taken
  /// with that parameter — `RelatedRowsProof` measures the rows the device
  /// holds against such a count, and a row the count leaves out must not be
  /// counted towards it.
  Expression<bool> clientActiveFilter({
    required GeneratedColumn<String> clientId,
    required String companyId,
  }) {
    final clients = attachedDatabase.clients;
    final inactiveClientIds = selectOnly(clients)
      ..addColumns([clients.id])
      ..where(
        clients.companyId.equals(companyId) &
            (clients.isDeleted.equals(true) | clients.archivedAt.isNotNull()),
      );
    return clientId.equals('') | clientId.isNotInQuery(inactiveClientIds);
  }

  /// [clientActiveFilter] for a vendor: the rows the server's
  /// `without_deleted_vendors=true` returns — those with no vendor, or whose
  /// vendor is neither deleted nor archived.
  Expression<bool> vendorActiveFilter({
    required GeneratedColumn<String> vendorId,
    required String companyId,
  }) {
    final vendors = attachedDatabase.vendors;
    final inactiveVendorIds = selectOnly(vendors)
      ..addColumns([vendors.id])
      ..where(
        vendors.companyId.equals(companyId) &
            (vendors.isDeleted.equals(true) | vendors.archivedAt.isNotNull()),
      );
    return vendorId.equals('') | vendorId.isNotInQuery(inactiveVendorIds);
  }

  /// Predicate matching rows whose client's name matches the free-text
  /// [search]. Mirrors the server's `orWhereHas('client', name LIKE)` so the
  /// local search view surfaces the same client-name hits the API returns —
  /// without this the UI (which reads from Drift, not the API response)
  /// filters the server's client-name matches back out, so e.g. searching
  /// invoices by client name shows nothing.
  ///
  /// [includeContacts] adds the server's `orWhereHas('client.contacts')`
  /// (first name, last name, email; the client's `contact_search` adds the
  /// phone) — set it exactly where that entity's `*Filters::filter` has it.
  ///
  /// OR this into `watchPage`'s search predicate on client-bearing DAOs. The
  /// `clients` subquery keeps the watch reactive to client renames.
  Expression<bool> clientNameMatchesFilter({
    required GeneratedColumn<String> clientId,
    required String companyId,
    required String search,
    bool includeContacts = false,
  }) {
    final clients = attachedDatabase.clients;
    var match = searchLike(clients.name, search);
    if (includeContacts) {
      match =
          match |
          contactSearchMatches(
            column: clients.contactSearch,
            payload: clients.payload,
            keys: kClientContactSearchKeys,
            search: search,
          );
    }
    final matchingClientIds = selectOnly(clients)
      ..addColumns([clients.id])
      ..where(clients.companyId.equals(companyId) & match);
    return clientId.isInQuery(matchingClientIds);
  }

  /// Vendor-name counterpart of [clientNameMatchesFilter]. Mirrors the server
  /// `orWhereHas('vendor', name LIKE)` for vendor-bearing DAOs (expense,
  /// purchase_order, recurring_expense).
  Expression<bool> vendorNameMatchesFilter({
    required GeneratedColumn<String> vendorId,
    required String companyId,
    required String search,
  }) {
    final vendors = attachedDatabase.vendors;
    final matchingVendorIds = selectOnly(vendors)
      ..addColumns([vendors.id])
      ..where(
        vendors.companyId.equals(companyId) & searchLike(vendors.name, search),
      );
    return vendorId.isInQuery(matchingVendorIds);
  }

  /// Project-name counterpart of [clientNameMatchesFilter]. Mirrors the
  /// server `orWhereHas('project', name LIKE)` in `TaskFilters::filter` for
  /// project-bearing DAOs — without this the local task search hides the
  /// project-name matches the API returns. The `projects` subquery keeps the
  /// watch reactive to project renames.
  Expression<bool> projectNameMatchesFilter({
    required GeneratedColumn<String> projectId,
    required String companyId,
    required String search,
  }) {
    final projects = attachedDatabase.projects;
    final matchingProjectIds = selectOnly(projects)
      ..addColumns([projects.id])
      ..where(
        projects.companyId.equals(companyId) &
            searchLike(projects.name, search),
      );
    return projectId.isInQuery(matchingProjectIds);
  }

  /// Expense-category-name counterpart of [clientNameMatchesFilter]. Mirrors
  /// the server `orWhereHas('category', name LIKE)` in `ExpenseFilters` /
  /// `RecurringExpenseFilters` for category-bearing DAOs (expense,
  /// recurring_expense) — without this the local search hides the
  /// category-name matches the API returns. The `expenseCategories` subquery
  /// keeps the watch reactive to category renames.
  Expression<bool> categoryNameMatchesFilter({
    required GeneratedColumn<String> categoryId,
    required String companyId,
    required String search,
  }) {
    final categories = attachedDatabase.expenseCategories;
    final matchingCategoryIds = selectOnly(categories)
      ..addColumns([categories.id])
      ..where(
        categories.companyId.equals(companyId) &
            searchLike(categories.name, search),
      );
    return categoryId.isInQuery(matchingCategoryIds);
  }

  /// Insert-or-update one row. The repository uses this on every applyXxx
  /// response handler.
  Future<void> upsert(Insertable<RowT> row) =>
      into(table).insertOnConflictUpdate(row);

  /// Batched insert-or-update; short-circuits when the list is empty so
  /// callers don't have to guard themselves.
  Future<void> upsertAll(List<Insertable<RowT>> rows) async {
    if (rows.isEmpty) return;
    await batch((b) => b.insertAllOnConflictUpdate(table, rows));
  }

  /// Server-refresh upsert that preserves the user's in-flight edits.
  ///
  /// For ids whose existing local row has `is_dirty = true`, the incoming
  /// companion is dropped — the user's pending edit (and the queued
  /// outbox row carrying it) survives the refresh. Everything else is
  /// upserted normally.
  ///
  /// Use this on every server-payload write path: `ensurePageLoaded`
  /// (paged refresh) and `applyBundle` (login/refresh fan-out). Single-
  /// row `applyXxxResponse` handlers use [upsert] through
  /// `BaseEntityRepository.applyEchoTemplate` instead: clearing the dirty bit
  /// is right only when no NEWER edit of the record is still queued — the
  /// bit may have been set by a later save than the mutation that just
  /// succeeded (it used to be cleared unconditionally, losing that save).
  ///
  /// It also drops a row whose `updated_at` is strictly OLDER than the one
  /// stored, where [updatedAtColumn] is bound — the guard the `/refresh` delta
  /// already had ([updatedAtAmong]). A page GET the server answered before a
  /// save committed can arrive after the drain applied that save's reply and
  /// cleared `is_dirty`; written, it reverted the save on screen, and the next
  /// edit, seeded from the stale row, PUT the old content back over it. An
  /// equal timestamp still applies, and a local save never touches
  /// `updated_at`, so a refetch of an unchanged record always lands.
  ///
  /// And it drops a row that would write exactly what is stored already
  /// ([rowChangesStored]) — compared column by column, never by `updated_at`
  /// alone: the server stamps whole seconds, so two edits in one second share
  /// one. Every page fetch, search reply, detail recheck and delta re-delivers
  /// rows the device holds, and Drift notifies per table, not per row: each
  /// such write re-ran every query watching the table (the list, its status
  /// counts, the sidebar badge, every name label) for nothing. When nothing is
  /// left, nothing is written, and no stream hears of it.
  ///
  /// One transaction, so a save committing between the reads and the write
  /// cannot be overwritten while it is still dirty.
  Future<void> upsertAllPreservingDirty({
    required String companyId,
    required Map<String, Insertable<RowT>> byId,
  }) async {
    if (byId.isEmpty) return;
    await transaction(() async {
      final ids = byId.keys.toList(growable: false);
      final stamp = updatedAtColumn;
      // The flags first: only a row stamped no newer than its stored copy can
      // be identical to it, so only those pay for a whole-row read. A delta's
      // rows are all newer and skip it.
      final flags = await storedColumnsAmong(
        this,
        table,
        companyIdColumn: companyIdColumn,
        idColumn: idColumn,
        companyId: companyId,
        ids: ids,
        columns: [idColumn, isDirtyColumn, ?stamp],
      );
      final filtered = <Insertable<RowT>>[];
      final compare = <String>[];
      for (final MapEntry(key: id, value: row) in byId.entries) {
        final current = flags[id];
        if (current == null) {
          filtered.add(row);
          continue;
        }
        if (current[isDirtyColumn.name] == true) continue;
        if (stamp == null) {
          compare.add(id);
          continue;
        }
        final storedAt = current[stamp.name] as int?;
        if (_isOlderThanStored(row, storedAt)) continue;
        final incomingAt = updatedAtOf(row);
        if (incomingAt != null && storedAt != null && incomingAt > storedAt) {
          filtered.add(row);
        } else {
          compare.add(id);
        }
      }
      if (compare.isNotEmpty) {
        final stored = await storedColumnsAmong(
          this,
          table,
          companyIdColumn: companyIdColumn,
          idColumn: idColumn,
          companyId: companyId,
          ids: compare,
        );
        for (final id in compare) {
          final row = byId[id]!;
          final current = stored[id];
          if (current == null || rowChangesStored(row, current)) {
            filtered.add(row);
          }
        }
      }
      await upsertAll(filtered);
    });
  }

  /// Whether [row] carries an `updated_at` strictly older than [stored].
  /// False when either is unknown: a companion that leaves the column absent,
  /// or an id with no local row.
  bool _isOlderThanStored(Insertable<RowT> row, int? stored) {
    if (stored == null) return false;
    final incoming = updatedAtOf(row);
    return incoming != null && incoming < stored;
  }

  /// The `updated_at` [row] would write, or null when [updatedAtColumn] is
  /// unbound or the companion leaves the column absent.
  int? updatedAtOf(Insertable<RowT> row) {
    final column = updatedAtColumn;
    if (column == null) return null;
    final value = row.toColumns(false)[column.name];
    return value is Variable<int> ? value.value : null;
  }

  /// Move the local row [fromId] to [toId], keeping its content and its
  /// dirty flag, and replacing whatever was stored under [toId]. Used when an
  /// offline create's response lands while a newer local edit of the same
  /// record is still queued: the record takes its real id, but the content
  /// the user is still sending wins over the server's older copy.
  ///
  /// The `payload` JSON's `id` moves too: repositories decode the model from
  /// the payload, not the id column, so moving only the column left the
  /// record calling itself by its temp id — and anything done to it queued
  /// against an id the server has never heard of.
  ///
  /// [serverUpdatedAt], the create response's `updated_at`, replaces the
  /// row's: a create can be stamped by the device clock (a new product, a
  /// quick-added task), and kept under the real id that stamp outranked every
  /// later server copy whenever the clock ran fast, since
  /// [upsertAllPreservingDirty] drops a copy older than the stored row.
  Future<void> rekeyRow({
    required String companyId,
    required String fromId,
    required String toId,
    int? serverUpdatedAt,
  }) async {
    final name = table.actualTableName;
    final payloadId = table.$columns.any((c) => c.name == 'payload')
        ? ', payload = CASE WHEN json_valid(payload) '
              "THEN json_set(payload, '\$.id', ?1) ELSE payload END"
        : '';
    final stampColumn = updatedAtColumn;
    final stamp = stampColumn != null && serverUpdatedAt != null
        ? ', ${stampColumn.name} = $serverUpdatedAt'
        : '';
    await customUpdate(
      'DELETE FROM $name WHERE company_id = ? AND id = ?',
      variables: [Variable.withString(companyId), Variable.withString(toId)],
      updates: {table},
      updateKind: UpdateKind.delete,
    );
    await customUpdate(
      'UPDATE $name SET id = ?1$payloadId$stamp '
      'WHERE company_id = ?2 AND id = ?3',
      variables: [
        Variable.withString(toId),
        Variable.withString(companyId),
        Variable.withString(fromId),
      ],
      updates: {table},
      updateKind: UpdateKind.update,
    );
  }

  /// Hard-delete a single row. Repositories use this when the outbox drain
  /// confirms a delete (the row has been removed server-side too).
  Future<int> deleteById({required String companyId, required String id}) {
    return (delete(table)..where(
          (_) => companyIdColumn.equals(companyId) & idColumn.equals(id),
        ))
        .go();
  }

  /// Write only the columns [patch] sets on one row — every other column,
  /// the stored `payload` included, keeps its bytes. A status verb's local
  /// result goes through this (`BaseEntityRepository.enqueueStatusVerb`).
  Future<void> patchById({
    required String companyId,
    required String id,
    required Insertable<RowT> patch,
  }) {
    return (update(table)..where(
          (_) => companyIdColumn.equals(companyId) & idColumn.equals(id),
        ))
        .write(patch);
  }

  /// Clear the `is_dirty` flag on one row without otherwise touching it.
  /// Used when a pending offline edit is DISCARDED (the outbox row dropped):
  /// the now-abandoned optimistic values must no longer be protected from
  /// the next server refresh (`upsertAllPreservingDirty` skips dirty rows),
  /// or the discarded edit would linger on screen forever. A partial update
  /// via [RawValuesInsertable] so the generic base doesn't need the concrete
  /// row companion.
  Future<void> clearDirtyById({required String companyId, required String id}) {
    return (update(table)..where(
          (_) => companyIdColumn.equals(companyId) & idColumn.equals(id),
        ))
        .write(
          RawValuesInsertable<RowT>({
            isDirtyColumn.name: const Constant(false),
          }),
        );
  }

  /// Optimistically flag a row archived (`archived_at = atEpochSeconds`,
  /// `is_dirty = true`) without the concrete row companion — the offline
  /// `archive` action calls this so the row visibly leaves the active list
  /// immediately, before the server round-trip. `is_dirty=true` protects the
  /// optimistic flip from a `/refresh` (`upsertAllPreservingDirty` skips dirty
  /// rows) until the sync response reconciles it. Mirrors [clearDirtyById];
  /// `archived_at` is the shared `_entity_table_mixin` column name.
  Future<void> setArchived({
    required String companyId,
    required String id,
    required int atEpochSeconds,
  }) {
    return (update(table)..where(
          (_) => companyIdColumn.equals(companyId) & idColumn.equals(id),
        ))
        .write(
          RawValuesInsertable<RowT>({
            'archived_at': Constant(atEpochSeconds),
            isDirtyColumn.name: const Constant(true),
          }),
        );
  }

  /// Optimistically restore a row to the active state (`archived_at = NULL`,
  /// `is_deleted = false`, `is_dirty = true`) — the offline `restore` action,
  /// which is the inverse of *both* archive and delete (it surfaces on
  /// archived and deleted rows), so it clears both flags. See [setArchived].
  Future<void> markRestored({required String companyId, required String id}) {
    return (update(table)..where(
          (_) => companyIdColumn.equals(companyId) & idColumn.equals(id),
        ))
        .write(
          RawValuesInsertable<RowT>({
            'archived_at': const Constant<int>(null),
            isDeletedColumn.name: const Constant(false),
            isDirtyColumn.name: const Constant(true),
          }),
        );
  }

  /// Optimistically flag a row deleted (`is_deleted = true`, `is_dirty = true`)
  /// — the offline `delete` action. Invoice Ninja delete is a soft-delete, so
  /// the row stays and just drops out of the active list via the [EntityState]
  /// filter. See [setArchived]; `purge` (hard delete) is not covered here.
  Future<void> markDeletedDirty({
    required String companyId,
    required String id,
  }) {
    return (update(table)..where(
          (_) => companyIdColumn.equals(companyId) & idColumn.equals(id),
        ))
        .write(
          RawValuesInsertable<RowT>({
            isDeletedColumn.name: const Constant(true),
            isDirtyColumn.name: const Constant(true),
          }),
        );
  }
}

/// Every stored column (or just [columns]) of whichever of [ids] exist in
/// [companyId], by id and then by column name. The values are the SQL-side ones (before any type
/// converter), which is what an `Insertable`'s `toColumns` holds too, so
/// [rowChangesStored] can compare the two directly. Ids with no local row are
/// absent. Chunked like every id list ([chunkIdsForSqlIn]).
///
/// A whole-row read is far cheaper than the write it can save: writing a page
/// re-runs every query watching the table.
///
/// The whole row is read as the table's own row class, whose generated
/// mapping is the cheap way to read every column: `selectOnly` with all of
/// them took twice as long, a lookup per column per row, and made storing a
/// re-delivered page of 50 invoices dearer than writing it had been
/// (docs/performance-tracking.md § Checking a page against the stored rows
/// read every column the slow way).
Future<Map<String, Map<String, Object?>>>
storedColumnsAmong<T extends Table, R>(
  DatabaseConnectionUser db,
  TableInfo<T, R> table, {
  required GeneratedColumn<String> companyIdColumn,
  required GeneratedColumn<String> idColumn,
  required String companyId,
  required List<String> ids,
  List<GeneratedColumn<Object>>? columns,
}) async {
  if (ids.isEmpty) return const {};
  final out = <String, Map<String, Object?>>{};
  if (columns == null) {
    for (final chunk in chunkIdsForSqlIn(ids)) {
      final q = db.select(
        table,
      )..where((_) => companyIdColumn.equals(companyId) & idColumn.isIn(chunk));
      for (final row in await q.get()) {
        // Every generated row class is an `Insertable` of itself, and its
        // `toColumns` holds the SQL-side values, converters applied.
        final values = <String, Object?>{
          for (final MapEntry(key: name, value: expression)
              in (row as Insertable<Object?>).toColumns(false).entries)
            name: switch (expression) {
              Variable(:final value) => value,
              Constant(:final value) => value,
              // Never produced by a row class; kept as itself, it compares
              // unequal, which only costs a write.
              _ => expression,
            },
        };
        if (values[idColumn.name] case final String id) out[id] = values;
      }
    }
    return out;
  }
  for (final chunk in chunkIdsForSqlIn(ids)) {
    final q = db.selectOnly(table)
      ..addColumns(columns)
      ..where(companyIdColumn.equals(companyId) & idColumn.isIn(chunk));
    for (final r in await q.get()) {
      final id = r.read(idColumn);
      if (id == null) continue;
      out[id] = {for (final c in columns) c.name: r.read(c)};
    }
  }
  return out;
}

/// Whether upserting [row] over [stored] (one entry of [storedColumnsAmong])
/// would change anything: some column [row] sets holds a different value. A
/// column [row] leaves absent is not written by an upsert, so it is not
/// compared. Anything but a plain value (a SQL expression) counts as a change,
/// since only running it can tell.
bool rowChangesStored(Insertable<Object?> row, Map<String, Object?> stored) {
  for (final MapEntry(key: name, value: expression)
      in row.toColumns(false).entries) {
    final Object? incoming;
    if (expression is Variable) {
      incoming = expression.value;
    } else if (expression is Constant) {
      incoming = expression.value;
    } else {
      return true;
    }
    if (!stored.containsKey(name)) return true;
    if (!_sqlValueEquals(incoming, stored[name])) return true;
  }
  return false;
}

bool _sqlValueEquals(Object? a, Object? b) {
  if (a is Uint8List && b is Uint8List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
  return a == b;
}

/// Split [ids] into slices small enough for a single `WHERE id IN (...)`.
///
/// SQLite caps host parameters at `SQLITE_MAX_VARIABLE_NUMBER` (32766 on the
/// builds we ship), and past it the statement fails to even prepare:
/// `SqliteException(1): too many SQL variables`. Nothing hit that while the
/// only callers were page-sized (<= 50 rows), but the `/refresh` delta
/// (invoiceninja/app#170) hands these helpers **every row the server
/// changed since the last sync** — after a long absence on a busy account that
/// is unbounded. Measured: 5 000 ids is fine, 60 000 throws.
///
/// 500 is deliberately far below the limit; an extra round trip per 500 ids is
/// nothing next to the writes they gate.
Iterable<List<String>> chunkIdsForSqlIn(
  List<String> ids, {
  int size = 500,
}) sync* {
  for (var i = 0; i < ids.length; i += size) {
    yield ids.sublist(i, i + size > ids.length ? ids.length : i + size);
  }
}
