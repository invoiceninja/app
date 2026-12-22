import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart';
import 'package:logging/logging.dart';

import 'package:admin/data/db/dao/_page_rows.dart';
import 'package:admin/data/db/dao/_search_fold.dart';
import 'package:admin/data/db/dao/_distinct_stream.dart';
import 'package:admin/data/db/dao/_payload_search.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/db/dao/base_entity_dao.dart';
import 'package:admin/data/db/dao/list_totals_query.dart';
import 'package:admin/data/db/dao/billing_extra_filters.dart';
import 'package:admin/data/db/dao/entity_query_helpers.dart';
import 'package:admin/data/db/tables/expenses_table.dart';
import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/models/value/money.dart';
import 'package:admin/domain/entity_state.dart';
import 'package:admin/domain/sidebar_badge_modes.dart';

part 'expense_dao.g.dart';

final _log = Logger('ExpenseDao');

/// Stable field-id constants used by the list ViewModel for column +
/// sort selection. Keep in sync with `ExpenseRepository.watchPage`.
class ExpenseFieldIds {
  static const String number = 'number';
  static const String date = 'date';
  static const String paymentDate = 'payment_date';
  static const String amount = 'amount';
  static const String vendorId = 'vendor_id';
  static const String clientId = 'client_id';
  static const String projectId = 'project_id';
  static const String categoryId = 'category_id';
  static const String invoiceId = 'invoice_id';
  static const String transactionId = 'transaction_id';
  static const String currencyId = 'currency_id';
  static const String status = 'status';
  static const String publicNotes = 'public_notes';
  static const String privateNotes = 'private_notes';
  static const String updatedAt = 'updated_at';
  static const String createdAt = 'created_at';
  static const String customValue1 = 'custom_value1';
  static const String customValue2 = 'custom_value2';
  static const String customValue3 = 'custom_value3';
  static const String customValue4 = 'custom_value4';

  // admin-portal's `ExpenseFields` ids, so a layout saved there round-trips.
  // All but `should_be_invoiced` (a real column) and `net_amount` (sorted by
  // the stored `amount`, as React's `net_amount` column sorts) live only in
  // the payload and sort through `json_extract`.
  static const String transactionReference = 'transaction_reference';
  static const String paymentType = 'payment_type';
  static const String netAmount = 'net_amount';
  static const String exchangeRate = 'exchange_rate';
  static const String shouldBeInvoiced = 'should_be_invoiced';
  static const String taxName1 = 'tax_name1';
  static const String taxName2 = 'tax_name2';
  static const String taxName3 = 'tax_name3';
  static const String taxRate1 = 'tax_rate1';
  static const String taxRate2 = 'tax_rate2';
  static const String taxRate3 = 'tax_rate3';
  // Display-only (tags live in the payload) — never add to sortOptions.
  static const String tagIds = 'expense_tag_ids';

  /// Column id only — this table has no `assigned_user_id` column (the value
  /// lives in the payload JSON), so it is never a valid *sort* field. Same
  /// shape as [TaskFieldIds.assignedUserId].
  static const String assignedUserId = 'assigned_user_id';

  // ── Standard record metadata ────────────────────────────────────────
  /// Real Drift column (`EntityTimestampColumns`) — sortable.
  static const String archivedAt = 'archived_at';

  /// Real Drift column (`EntityFlagColumns`) — sortable.
  static const String isDeleted = 'is_deleted';

  /// Derived from `archived_at` + `is_deleted`; no column to order by, so the
  /// column is display-only.
  static const String entityState = 'entity_state';

  /// Attachment count, read from the `documents` JSON column. Display-only.
  static const String documents = 'documents';

  /// Creator. Payload-only on every table — display-only.
  static const String userId = 'user_id';
}

@DriftAccessor(tables: [Expenses])
class ExpenseDao extends BaseEntityDao<$ExpensesTable, ExpenseRow>
    with _$ExpenseDaoMixin {
  ExpenseDao(super.db);

  @override
  $ExpensesTable get table => expenses;
  @override
  GeneratedColumn<String> get idColumn => expenses.id;
  @override
  GeneratedColumn<String> get companyIdColumn => expenses.companyId;
  @override
  GeneratedColumn<bool> get isDeletedColumn => expenses.isDeleted;
  @override
  GeneratedColumn<bool> get isDirtyColumn => expenses.isDirty;

  @override
  GeneratedColumn<int>? get archivedAtColumn => expenses.archivedAt;

  @override
  GeneratedColumn<int>? get updatedAtColumn => expenses.updatedAt;

  @override
  Expression<bool>? badgeModePredicate(
    String modeId, {
    required String companyId,
    required String currentUserId,
  }) => switch (modeId) {
    'unpaid' ||
    'pending' ||
    'logged' => expenseClientStatusFilter(expenses, modeId),
    // No `assigned_user_id` column on this table — read it out of the payload.
    kBadgeModeAssignedToMe => assignedToUserFilter(currentUserId),
    _ => null,
  };

  /// Expenses waiting to be billed (docs/entity-lists.md § A money list's
  /// totals line): marked to be invoiced and on no invoice yet — the Pending
  /// tab's predicate — summed by [Expense.grossAmount], as the list rows show
  /// it, in the expense's own currency. An archived or deleted client's
  /// expenses are left out; one with no client is kept.
  @override
  ListTotalsQuery? listTotalsQuery(String companyId) => ListTotalsQuery(
    where:
        expenseClientStatusFilter(expenses, 'pending')! &
        clientActiveFilter(clientId: expenses.clientId, companyId: companyId),
    amount: expenses.amount,
    figure: (
      reads: [expenses.payload],
      of: (row) => _grossAmount(
        row.read(expenses.payload),
        parseMoney(row.read(expenses.amount)),
      ),
    ),
    currency: expenses.currencyId,
  );

  /// Expenses waiting to be billed ([listTotalsQuery]), to a client, since
  /// before [createdBefore] (epoch seconds).
  Future<RecordSums> sumToInvoice({
    required String companyId,
    required int createdBefore,
  }) {
    final query = listTotalsQuery(companyId)!;
    return sumRecords(
      companyId: companyId,
      query: ListTotalsQuery(
        where:
            query.where &
            expenses.clientId.equals('').not() &
            expenses.createdAt.isBetweenValues(1, createdBefore),
        amount: query.amount,
        figure: query.figure,
        currency: query.currency,
      ),
    );
  }

  /// Windowed list watch. Filters: state (active/archived/deleted), free-text
  /// search across number + public_notes + private_notes (via payload JSON
  /// extract). Sort field is one of [ExpenseFieldIds].
  Stream<List<ExpenseRow>> watchPage({
    required String companyId,
    required int offset,
    required int limit,
    String? search,
    Set<EntityState> states = const {EntityState.active},
    String sortField = ExpenseFieldIds.date,
    bool sortAscending = false,
    String? clientId,
    String? vendorId,
    String? projectId,
    Set<String> clientIds = const {},
    Set<String> categoryIds = const {},
    Set<String> projectIds = const {},
    Set<String> vendorIds = const {},
    Set<String> statuses = const {},
    Set<String> customValues1 = const {},
    Set<String> customValues2 = const {},
    Set<String> customValues3 = const {},
    Set<String> customValues4 = const {},
    String? dateOp,
    String? dateValue,
    String? dateStart,
    String? dateEnd,
    String? badgeModeId,
    bool excludeDeletedClients = true,
    bool unlinkedOnly = false,
  }) {
    final q = select(expenses)..where((e) => e.companyId.equals(companyId));
    // The server's `match_transactions`: no bank transaction yet. Before the
    // limit, so an old one behind a window of linked ones is still found.
    if (unlinkedOnly) {
      // The shape check as in `payloadJsonLike`: `json_extract` throws on a
      // payload that isn't JSON, which would fail the whole read.
      q.where(
        (_) => const CustomExpression<String>(
          "COALESCE(CASE WHEN substr(payload, 1, 1) = '{' "
          "THEN json_extract(payload, '\$.transaction_id') END, '')",
        ).equals(''),
      );
    }
    // The search field's custom-field and Date chips, mirroring the server's
    // `custom_value1..4` and `date_range` (the repository turns a single-date
    // comparator into the window that means the same before the fetch).
    for (final (column, values) in [
      (expenses.customValue1, customValues1),
      (expenses.customValue2, customValues2),
      (expenses.customValue3, customValues3),
      (expenses.customValue4, customValues4),
    ]) {
      if (values.isNotEmpty) q.where((_) => column.isIn(values.toList()));
    }
    if (dateStart != null && dateEnd != null) {
      q.where((e) => e.date.isBetweenValues(dateStart, dateEnd));
    }
    final datePred = comparableDatePredicate(
      expenses.date,
      op: dateOp,
      value: dateValue,
    );
    if (datePred != null) q.where((_) => datePred);
    // Status-tab strip (#98): the SAME predicate the tab's count uses, so
    // the number above the list and the rows in it can't disagree. Applied
    // here (pre-LIMIT) rather than post-decode, so the Drift window stays
    // aligned with the page count.
    final badgeFilter = badgeModeListFilter(badgeModeId, companyId: companyId);
    if (badgeFilter != null) q.where((_) => badgeFilter);

    if (clientId != null && clientId.isNotEmpty) {
      q.where((e) => e.clientId.equals(clientId));
    }
    if (vendorId != null && vendorId.isNotEmpty) {
      q.where((e) => e.vendorId.equals(vendorId));
    }
    // Project-scoped embedded list (Project detail tab). Single FK equals,
    // distinct from the server-CSV `projectIds` set below.
    if (projectId != null && projectId.isNotEmpty) {
      q.where((e) => e.projectId.equals(projectId));
    }
    if (clientIds.isNotEmpty) {
      q.where((e) => e.clientId.isIn(clientIds.toList()));
    }
    // Workspace list: hide rows of soft-deleted clients (offline parity with
    // the server `without_deleted_clients` filter). Suppressed under an explicit
    // client scope so a client's detail tabs still show its rows. Client-less
    // expenses (empty client_id) are preserved by the helper. Skipped when
    // [excludeDeletedClients] is false: the Expense Tax report keeps them, as
    // the server's `ExpenseExport` does.
    if (excludeDeletedClients &&
        (clientId == null || clientId.isEmpty) &&
        clientIds.isEmpty) {
      q.where(
        (e) =>
            clientNotDeletedFilter(clientId: e.clientId, companyId: companyId),
      );
    }
    if (categoryIds.isNotEmpty) {
      q.where((e) => e.categoryId.isIn(categoryIds.toList()));
    }
    // Server `project_ids` / `vendor_ids` (CSV hashids) — mirror locally on
    // the already-denormalized FK columns, no decode.
    if (projectIds.isNotEmpty) {
      q.where((e) => e.projectId.isIn(projectIds.toList()));
    }
    if (vendorIds.isNotEmpty) {
      q.where((e) => e.vendorId.isIn(vendorIds.toList()));
    }

    if (statuses.isNotEmpty) {
      // Computed expense status — mirror admin-portal `Expense.matchesStatuses`
      // over the denormalized columns: invoiced = invoice_id set; pending =
      // not-invoiced + should_be_invoiced; logged = not-invoiced + not-pending;
      // paid / unpaid = the `is_paid` triple. Selecting multiple ORs, so the
      // paid/unpaid overlap with the lifecycle statuses is intentional.
      q.where((e) {
        Expression<bool>? clause;
        for (final s in statuses) {
          final p = expenseClientStatusFilter(e, s);
          if (p == null) continue;
          clause = clause == null ? p : clause | p;
        }
        return clause ?? const Constant(true);
      });
    }

    if (states.isNotEmpty) {
      q.where(
        (e) => entityStateFilter(
          states: states,
          archivedAt: e.archivedAt,
          isDeleted: e.isDeleted,
        ),
      );
    }

    if (search != null && search.isNotEmpty) {
      q.where(
        (e) => everyWordMatches(
          search,
          (word) =>
              searchLike(e.number, word) |
              // `ExpenseFilters` / `RecurringExpenseFilters` LIKE the amount.
              serverDecimalLike(e.amount, word) |
              e.transactionReferenceLikePayload(word) |
              searchLike(e.customValue1, word) |
              searchLike(e.customValue2, word) |
              searchLike(e.customValue3, word) |
              searchLike(e.customValue4, word) |
              clientNameMatchesFilter(
                clientId: e.clientId,
                companyId: companyId,
                search: word,
              ) |
              vendorNameMatchesFilter(
                vendorId: e.vendorId,
                companyId: companyId,
                search: word,
              ) |
              categoryNameMatchesFilter(
                categoryId: e.categoryId,
                companyId: companyId,
                search: word,
              ),
        ),
      );
    }

    q.orderBy([
      (e) => OrderingTerm(
        expression: _sortExpression(e, sortField),
        mode: sortAscending ? OrderingMode.asc : OrderingMode.desc,
      ),
      (e) => OrderingTerm(expression: e.id),
    ]);

    return pageRows(q, limit: limit, offset: offset);
  }

  Expression _sortExpression(Expenses e, String field) {
    switch (field) {
      case ExpenseFieldIds.number:
        return documentNumberSortKey(e.number);
      case ExpenseFieldIds.date:
        return e.date;
      case ExpenseFieldIds.paymentDate:
        return e.paymentDate;
      case ExpenseFieldIds.amount:
      // Net sorts by the stored amount too, as React's `net_amount` column
      // (`id: 'amount'`) is sorted by the server.
      case ExpenseFieldIds.netAmount:
        return e.amount.cast<double>();
      case ExpenseFieldIds.shouldBeInvoiced:
        return e.shouldBeInvoiced;
      // Payload-only columns: without a case the header tap would throw (see
      // `default`).
      case ExpenseFieldIds.transactionReference:
      case ExpenseFieldIds.taxName1:
      case ExpenseFieldIds.taxName2:
      case ExpenseFieldIds.taxName3:
        return CustomExpression<String>(
          "LOWER(COALESCE(json_extract(payload, '\$.$field'), ''))",
        );
      case ExpenseFieldIds.exchangeRate:
      case ExpenseFieldIds.taxRate1:
      case ExpenseFieldIds.taxRate2:
      case ExpenseFieldIds.taxRate3:
        return CustomExpression<double>(
          "CAST(COALESCE(json_extract(payload, '\$.$field'), 0) AS REAL)",
        );
      // NOT the `$field` shape: the column id is `payment_type`, the payload
      // key `payment_type_id`. By id, numerically, as the server sorts it.
      case ExpenseFieldIds.paymentType:
        return CustomExpression<int>(
          "CAST(COALESCE(NULLIF(json_extract(payload, '\$.payment_type_id'), ''), 0) AS INTEGER)",
        );
      case ExpenseFieldIds.vendorId:
        return e.vendorId;
      case ExpenseFieldIds.clientId:
        return e.clientId;
      case ExpenseFieldIds.projectId:
        return e.projectId;
      case ExpenseFieldIds.categoryId:
        return e.categoryId;
      case ExpenseFieldIds.invoiceId:
        return e.invoiceId;
      case ExpenseFieldIds.currencyId:
        return e.currencyId;
      case ExpenseFieldIds.createdAt:
        return e.createdAt;
      case ExpenseFieldIds.updatedAt:
        return e.updatedAt;
      case ExpenseFieldIds.customValue1:
        return e.customValue1.lower();
      case ExpenseFieldIds.customValue2:
        return e.customValue2.lower();
      case ExpenseFieldIds.customValue3:
        return e.customValue3.lower();
      case ExpenseFieldIds.customValue4:
        return e.customValue4.lower();
      case ExpenseFieldIds.archivedAt:
        return e.archivedAt;
      case ExpenseFieldIds.isDeleted:
        return e.isDeleted;
      default:
        // Silent fallback masks the real failure (user clicks a column
        // header → list re-orders by date with no error). The
        // user-facing sort dropdown only exposes mapped ids, so this
        // case is unreachable today — but if a future code path
        // (saved view, deep link, column-header click) passes an
        // unmapped id, we want to hear about it loudly.
        throw ArgumentError(
          'Unknown sort field "$field" for Expense — add a case in '
          '_sortExpression or stop exposing it as a sort option.',
        );
    }
  }

  /// The category of the newest expense recorded for this vendor, over all
  /// time, passing over those without one, or whose category is no longer
  /// active: New Expense's last-resort category (`predictExpenseCategory`'s
  /// `lastCategoryId`), for a vendor used less than once a year.
  Future<String?> latestCategoryForVendor({
    required String companyId,
    required String vendorId,
  }) async {
    final categories = attachedDatabase.expenseCategories;
    final q =
        select(expenses).join([
            innerJoin(
              categories,
              categories.id.equalsExp(expenses.categoryId) &
                  categories.companyId.equalsExp(expenses.companyId),
              useColumns: false,
            ),
          ])
          ..where(
            expenses.companyId.equals(companyId) &
                expenses.vendorId.equals(vendorId) &
                expenses.isDeleted.equals(false) &
                categories.isDeleted.equals(false) &
                categories.archivedAt.isNull(),
          )
          ..orderBy([
            OrderingTerm(expression: expenses.date, mode: OrderingMode.desc),
            OrderingTerm(expression: expenses.isDirty, mode: OrderingMode.desc),
            OrderingTerm(
              expression: expenses.createdAt,
              mode: OrderingMode.desc,
            ),
          ])
          ..limit(1);
    return (await q.getSingleOrNull())?.readTable(expenses).categoryId;
  }

  /// The vendor's expenses dated [since] or later, newest first, at most
  /// [limit]: what `predictExpenseCategory` reads. Archived ones count, as
  /// history; deleted ones and those with no date don't.
  ///
  /// Served by `idx_expenses_company_vendor_id` (company, vendor, date): a
  /// range read of the vendor's rows, never the company's.
  Future<List<ExpenseRow>> recentForVendor({
    required String companyId,
    required String vendorId,
    required Date since,
    int limit = 50,
  }) => _recentFor(
    companyId: companyId,
    parent: expenses.vendorId,
    parentId: vendorId,
    since: since,
    limit: limit,
  );

  /// [recentForVendor] for a client's expenses: what `predictBillable`
  /// reads. Served by `idx_expenses_company_client_id`.
  Future<List<ExpenseRow>> recentForClient({
    required String companyId,
    required String clientId,
    required Date since,
    int limit = 50,
  }) => _recentFor(
    companyId: companyId,
    parent: expenses.clientId,
    parentId: clientId,
    since: since,
    limit: limit,
  );

  Future<List<ExpenseRow>> _recentFor({
    required String companyId,
    required GeneratedColumn<String> parent,
    required String parentId,
    required Date since,
    required int limit,
  }) async {
    if (parentId.isEmpty) return const [];
    final q = select(expenses)
      ..where(
        (e) =>
            e.companyId.equals(companyId) &
            parent.equals(parentId) &
            e.isDeleted.equals(false) &
            e.date.isBiggerOrEqualValue(since.toIso()),
      )
      // As [latestCategoryForVendor]: a same-day local edit is the newer.
      ..orderBy([
        (e) => OrderingTerm(expression: e.date, mode: OrderingMode.desc),
        (e) => OrderingTerm(expression: e.isDirty, mode: OrderingMode.desc),
        (e) => OrderingTerm(expression: e.createdAt, mode: OrderingMode.desc),
      ])
      ..limit(limit);
    return q.get();
  }

  /// The stored expenses a new one may duplicate (`docs/expense-duplicates.md`):
  /// the vendor's within [dayWindow] days of [date], those named in [ids]
  /// (the owners of recorded fingerprints), and any whose payload holds one of
  /// [fileNames] as a document name. Not deleted. `findDuplicateExpenses`
  /// decides which of them match; this only narrows the rows it reads.
  Future<List<ExpenseRow>> duplicateCandidates({
    required String companyId,
    String vendorId = '',
    Date? date,
    int dayWindow = 3,
    Set<String> ids = const {},
    Set<String> fileNames = const {},
    int limit = 50,
  }) {
    final q = select(expenses);
    q.where((e) {
      final any = <Expression<bool>>[
        if (vendorId.isNotEmpty && date != null)
          e.vendorId.equals(vendorId) &
              e.date.isBetweenValues(
                date.addDays(-dayWindow).toIso(),
                date.addDays(dayWindow).toIso(),
              ),
        if (ids.isNotEmpty) e.id.isIn(ids),
        // The name as `jsonEncode` writes it inside the documents array; the
        // size is compared in Dart. The documents column first: an upload
        // writes there, not into the payload.
        for (final name in fileNames)
          if (name.isNotEmpty)
            FunctionCallExpression<int>('instr', [
              coalesce([e.documents, e.payload]),
              Variable.withString('"name":${jsonEncode(name)}'),
            ]).isBiggerThanValue(0),
      ];
      if (any.isEmpty) return const Constant(false);
      return e.companyId.equals(companyId) &
          e.isDeleted.equals(false) &
          any.reduce((a, b) => a | b);
    });
    q
      ..orderBy([
        (e) => OrderingTerm(expression: e.date, mode: OrderingMode.desc),
      ])
      ..limit(limit);
    return q.get();
  }

  /// [duplicateCandidates] for many expenses in one read — the list's
  /// "Possible duplicate" flags (`docs/expense-duplicates.md`): each vendor's
  /// expenses dated within one of its [vendorWindows] (inclusive ISO date
  /// ranges), and any whose documents hold one of [fileNames]. Not deleted.
  ///
  /// The terms are OR-ed as a balanced tree: a long page makes hundreds of
  /// them, and a left-deep chain past 1000 is more than SQLite will parse.
  Future<List<ExpenseRow>> duplicateCandidatesForMany({
    required String companyId,
    Map<String, List<(Date, Date)>> vendorWindows = const {},
    Set<String> fileNames = const {},
    int limit = 2000,
  }) {
    final q = select(expenses);
    q.where((e) {
      final any = <Expression<bool>>[
        for (final entry in vendorWindows.entries)
          if (entry.key.isNotEmpty)
            for (final (from, to) in entry.value)
              e.vendorId.equals(entry.key) &
                  e.date.isBetweenValues(from.toIso(), to.toIso()),
        for (final name in fileNames)
          if (name.isNotEmpty)
            FunctionCallExpression<int>('instr', [
              coalesce([e.documents, e.payload]),
              Variable.withString('"name":${jsonEncode(name)}'),
            ]).isBiggerThanValue(0),
      ];
      if (any.isEmpty) return const Constant(false);
      return e.companyId.equals(companyId) &
          e.isDeleted.equals(false) &
          _anyOf(any);
    });
    q
      ..orderBy([
        (e) => OrderingTerm(expression: e.date, mode: OrderingMode.desc),
      ])
      ..limit(limit);
    return q.get();
  }

  static Expression<bool> _anyOf(List<Expression<bool>> terms) {
    if (terms.length == 1) return terms.single;
    final mid = terms.length ~/ 2;
    return _anyOf(terms.sublist(0, mid)) | _anyOf(terms.sublist(mid));
  }

  /// The review inbox's expenses (docs/expense-review-inbox.md § The inbox
  /// screen and its controller): live ones (neither deleted nor archived)
  /// dated on or after [fromIso], an ISO `YYYY-MM-DD` that compares
  /// lexically — the window, widened by the days a bank may post after a
  /// receipt. Undated rows are never in it: the matcher needs a date.
  Stream<List<ExpenseRow>> watchReviewWindow({
    required String companyId,
    required String fromIso,
  }) {
    final q = select(expenses)
      ..where(
        (e) =>
            e.companyId.equals(companyId) &
            e.isDeleted.equals(false) &
            e.archivedAt.isNull() &
            e.date.isBiggerOrEqualValue(fromIso),
      );
    return q.watch().distinctRows();
  }

  /// [ids] of [companyId], whatever their state or date: the expenses a
  /// window's converted transactions name, so the inbox can tell whether
  /// they hold a receipt.
  Stream<List<ExpenseRow>> watchByIds({
    required String companyId,
    required Set<String> ids,
  }) {
    if (ids.isEmpty) return Stream.value(const []);
    final q = select(expenses)
      ..where((e) => e.companyId.equals(companyId) & e.id.isIn(ids.toList()));
    return q.watch().distinctRows();
  }

  /// Cheap streams used by cross-entity navigation (vendor/client/project
  /// detail pages → "Linked expenses" card). Each filters by a single id +
  /// excludes deleted rows.
  ///
  /// [activeClientsOnly] leaves out expenses billed to an archived or deleted
  /// client — the rows the vendor's Expenses tab does not fetch and its count
  /// does not include (see [clientActiveFilter]).
  Stream<List<ExpenseRow>> watchForVendor({
    required String companyId,
    required String vendorId,
    Set<EntityState> states = const {EntityState.active},
    bool activeClientsOnly = false,
  }) {
    final q = select(expenses)
      ..where(
        (e) => e.companyId.equals(companyId) & e.vendorId.equals(vendorId),
      );
    if (activeClientsOnly) {
      q.where(
        (e) => clientActiveFilter(clientId: e.clientId, companyId: companyId),
      );
    }
    if (states.isNotEmpty) {
      q.where(
        (e) => entityStateFilter(
          states: states,
          archivedAt: e.archivedAt,
          isDeleted: e.isDeleted,
        ),
      );
    }
    q.orderBy([
      (e) => OrderingTerm(expression: e.date, mode: OrderingMode.desc),
    ]);
    return q.watch().distinctRows();
  }

  Stream<List<ExpenseRow>> watchForClient({
    required String companyId,
    required String clientId,
    Set<EntityState> states = const {EntityState.active},
  }) {
    final q = select(expenses)
      ..where(
        (e) => e.companyId.equals(companyId) & e.clientId.equals(clientId),
      );
    if (states.isNotEmpty) {
      q.where(
        (e) => entityStateFilter(
          states: states,
          archivedAt: e.archivedAt,
          isDeleted: e.isDeleted,
        ),
      );
    }
    q.orderBy([
      (e) => OrderingTerm(expression: e.date, mode: OrderingMode.desc),
    ]);
    return q.watch().distinctRows();
  }

  Stream<List<ExpenseRow>> watchForProject({
    required String companyId,
    required String projectId,
    Set<EntityState> states = const {EntityState.active},
  }) {
    final q = select(expenses)
      ..where(
        (e) => e.companyId.equals(companyId) & e.projectId.equals(projectId),
      );
    if (states.isNotEmpty) {
      q.where(
        (e) => entityStateFilter(
          states: states,
          archivedAt: e.archivedAt,
          isDeleted: e.isDeleted,
        ),
      );
    }
    q.orderBy([
      (e) => OrderingTerm(expression: e.date, mode: OrderingMode.desc),
    ]);
    return q.watch().distinctRows();
  }

  Stream<List<ExpenseRow>> watchForCategory({
    required String companyId,
    required String categoryId,
    Set<EntityState> states = const {EntityState.active},
  }) {
    final q = select(expenses)
      ..where(
        (e) => e.companyId.equals(companyId) & e.categoryId.equals(categoryId),
      );
    if (states.isNotEmpty) {
      q.where(
        (e) => entityStateFilter(
          states: states,
          archivedAt: e.archivedAt,
          isDeleted: e.isDeleted,
        ),
      );
    }
    q.orderBy([
      (e) => OrderingTerm(expression: e.date, mode: OrderingMode.desc),
    ]);
    return q.watch().distinctRows();
  }
}

/// Free-text search helper. SQLite's JSON1 `json_extract` digs the
/// transaction_reference + notes out of the `payload` blob so we don't have
/// to denormalize all of them. Mirrors the technique used in
/// `task_dao.dart` for description search.
extension on Expenses {
  Expression<bool> transactionReferenceLikePayload(String search) =>
      payloadJsonLike(search, const [
        'transaction_reference',
        'public_notes',
        'private_notes',
      ]);
}

/// SQL mirror of the computed expense status (admin-portal
/// `Expense.matchesStatuses`), over the denormalized `invoice_id` /
/// `should_be_invoiced` / `is_paid` columns. Shared by the list's
/// `client_status` chip and the sidebar counter. Returns null for a label this
/// mirror doesn't model.
///
/// `paid`/`unpaid` deliberately overlap the lifecycle statuses — an expense can
/// be both invoiced and unpaid — and the caller ORs whatever it selects.
Expression<bool>? expenseClientStatusFilter(Expenses e, String status) {
  final notInvoiced = e.invoiceId.equals('');
  return switch (status) {
    'invoiced' => notInvoiced.not(),
    'pending' => notInvoiced & e.shouldBeInvoiced.equals(true),
    'logged' => notInvoiced & e.shouldBeInvoiced.equals(false),
    'paid' => e.isPaid.equals(true),
    'unpaid' => e.isPaid.equals(false),
    _ => null,
  };
}

/// [Expense.grossAmount] of a row: its payload's taxes on its `amount` column.
/// The bare amount when the payload is unreadable.
Decimal _grossAmount(String? payload, Decimal amount) {
  try {
    final json = jsonDecode(payload ?? '');
    if (json is! Map<String, dynamic>) return amount;
    return Expense.fromApi(
      ExpenseApi.fromJson(json),
    ).copyWith(amount: amount).grossAmount;
  } catch (e) {
    _log.warning('failed to decode an expense payload: $e');
    return amount;
  }
}
