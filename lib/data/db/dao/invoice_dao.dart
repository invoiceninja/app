import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart';

import 'package:admin/data/db/dao/_page_rows.dart';
import 'package:admin/data/db/dao/_search_fold.dart';
import 'package:admin/data/db/dao/_distinct_stream.dart';
import 'package:admin/data/db/dao/_payload_search.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/db/dao/billing_extra_filters.dart';
import 'package:admin/data/db/dao/base_entity_dao.dart';
import 'package:admin/data/db/dao/entity_query_helpers.dart';
import 'package:admin/data/db/dao/list_totals_query.dart';
import 'package:admin/data/db/tables/invoices_table.dart';
import 'package:admin/data/models/domain/invoice_status.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/entity_state.dart';
import 'package:admin/domain/sidebar_badge_modes.dart';

part 'invoice_dao.g.dart';

/// Stable field-id constants used by the list ViewModel for column +
/// sort selection. Keep in sync with `InvoiceRepository.watchPage` +
/// `InvoiceDao._sortExpression`.
class InvoiceFieldIds {
  static const String number = 'number';
  static const String status = 'status_id';
  static const String clientId = 'client_id';
  static const String vendorId = 'vendor_id';
  static const String projectId = 'project_id';
  static const String date = 'date';
  static const String dueDate = 'due_date';
  static const String lastSentDate = 'last_sent_date';
  static const String partialDueDate = 'partial_due_date';
  static const String amount = 'amount';
  static const String balance = 'balance';
  static const String paidToDate = 'paid_to_date';
  static const String partial = 'partial';
  static const String poNumber = 'po_number';
  static const String recurringId = 'recurring_id';
  static const String designId = 'design_id';
  static const String assignedUserId = 'assigned_user_id';
  static const String publicNotes = 'public_notes';
  static const String privateNotes = 'private_notes';
  static const String updatedAt = 'updated_at';
  static const String createdAt = 'created_at';
  static const String customValue1 = 'custom_value1';
  static const String customValue2 = 'custom_value2';
  static const String customValue3 = 'custom_value3';
  static const String customValue4 = 'custom_value4';
  // Display-only (tags live in the payload) — never add to sortOptions.
  static const String tagIds = 'invoice_tag_ids';

  // ── Standard record metadata ────────────────────────────────────────
  /// Real Drift column (`EntityTimestampColumns`) — sortable.
  static const String archivedAt = 'archived_at';

  /// Real Drift column (`EntityFlagColumns`) — sortable.
  static const String isDeleted = 'is_deleted';

  /// Derived from `archived_at` + `is_deleted`; no column to order by, so the
  /// column is display-only.
  static const String entityState = 'entity_state';

  /// When a contact opened the document (an invitation's `viewed_date`), or
  /// No — React's and admin-portal's `is_viewed`, so a saved
  /// layout carries over. Derived from the invitations in the payload, so
  /// display-only.
  static const String isViewed = 'is_viewed';

  /// Attachment count, read from the `documents` JSON column. Display-only.
  static const String documents = 'documents';

  /// Creator. Payload-only on every table — display-only.
  static const String userId = 'user_id';
}

@DriftAccessor(tables: [Invoices])
class InvoiceDao extends BaseEntityDao<$InvoicesTable, InvoiceRow>
    with _$InvoiceDaoMixin {
  InvoiceDao(super.db);

  @override
  $InvoicesTable get table => invoices;
  @override
  GeneratedColumn<String> get idColumn => invoices.id;
  @override
  GeneratedColumn<String> get companyIdColumn => invoices.companyId;
  @override
  GeneratedColumn<bool> get isDeletedColumn => invoices.isDeleted;
  @override
  GeneratedColumn<bool> get isDirtyColumn => invoices.isDirty;

  @override
  GeneratedColumn<int>? get archivedAtColumn => invoices.archivedAt;

  @override
  GeneratedColumn<int>? get updatedAtColumn => invoices.updatedAt;

  @override
  Expression<bool>? badgeModePredicate(
    String modeId, {
    required String companyId,
    required String currentUserId,
  }) => switch (modeId) {
    'overdue' => invoiceOverdueFilter(invoices, Date.today().toIso()),
    // Sent + partial, matching the server's `client_status=unpaid`.
    'unpaid' => invoices.statusId.isIn([
      InvoiceStatus.sent.wireId,
      InvoiceStatus.partial.wireId,
    ]),
    'draft' => invoices.statusId.equals(InvoiceStatus.draft.wireId),
    'paid' => invoices.statusId.equals(InvoiceStatus.paid.wireId),
    kBadgeModeAssignedToMe => assignedToUserFilter(
      currentUserId,
      column: invoices.assignedUserId,
    ),
    _ => null,
  };

  /// Windowed list watch. Filters: state (active/archived/deleted), free-text
  /// search across number, po_number, public / private notes, custom values,
  /// the client (and its contacts), the project, and line items' notes and
  /// product keys — `InvoiceFilters::filter`'s fields. Sort field is one of
  /// [InvoiceFieldIds].
  Stream<List<InvoiceRow>> watchPage({
    required String companyId,
    required int offset,
    required int limit,
    String? search,
    Set<EntityState> states = const {EntityState.active},
    String sortField = InvoiceFieldIds.number,
    bool sortAscending = false,
    String? clientId,
    String? projectId,
    Set<String> clientIds = const {},
    Set<String> statusIds = const {},
    Set<String> customValues1 = const {},
    Set<String> customValues2 = const {},
    Set<String> customValues3 = const {},
    Set<String> customValues4 = const {},
    String? overdueAsOf,
    String? dateOp,
    String? dateValue,
    String? dueDateOp,
    String? dueDateValue,
    String? dateStart,
    String? dateEnd,
    String? dueDateStart,
    String? dueDateEnd,
    String? badgeModeId,

    /// Optional secondary sort key, applied between [sortField] and the `id`
    /// backstop.
    ///
    /// Exists because `date` is date-only: every document a company issued today
    /// ties on it, and the `id` backstop is a hashid in ASCENDING order, so
    /// "the five most recent" silently returns an arbitrary — effectively
    /// oldest — five. Three properties are load-bearing:
    ///
    ///  * it **appends**, never replaces. Rows can tie on both keys (a bulk
    ///    import shares `date` and a whole-second `created_at`), and without the
    ///    final `id` the order is non-deterministic, so `distinctRows()` can flap
    ///    between emissions.
    ///  * it carries **its own direction** ([tieBreakAscending]) — the `id`
    ///    backstop is ascending whatever [sortAscending] says, so a caller
    ///    wanting `date desc, created_at desc` cannot inherit one.
    ///  * `created_at` **defaults to 0** and an offline create stamps epoch 0, so
    ///    a plain `created_at DESC` sorts the row the user just made LAST.
    ///    [_tieBreakExpression] maps 0 to the max signed 64-bit value for that
    ///    reason — NOT to null, which is the same bug by a prettier route; see
    ///    there.
    ///
    /// Validated eagerly: drift invokes these generators inside `orderBy`, so an
    /// unmapped field throws [ArgumentError] at the call site rather than inside
    /// a stream nobody is listening to yet.
    String? tieBreakField,
    bool tieBreakAscending = false,

    /// Only what a payment can be applied to ([invoicePayableFilter]) —
    /// before the LIMIT, so the window is not spent on rows that drop out.
    bool payableOnly = false,
  }) {
    final q = select(invoices)..where((e) => e.companyId.equals(companyId));
    if (payableOnly) q.where(invoicePayableFilter);
    // Status-tab strip (#98): the SAME predicate the tab's count uses, so
    // the number above the list and the rows in it can't disagree. Applied
    // here (pre-LIMIT) rather than post-decode, so the Drift window stays
    // aligned with the page count.
    final badgeFilter = badgeModeListFilter(badgeModeId, companyId: companyId);
    if (badgeFilter != null) q.where((_) => badgeFilter);

    if (clientId != null && clientId.isNotEmpty) {
      q.where((e) => e.clientId.equals(clientId));
    }
    // Project-scoped embedded list (Project detail tab). Single FK equals,
    // in-memory only — not forwarded as a server filter.
    if (projectId != null && projectId.isNotEmpty) {
      q.where((e) => e.projectId.equals(projectId));
    }
    if (clientIds.isNotEmpty) {
      q.where((e) => e.clientId.isIn(clientIds.toList()));
    }
    // Workspace list: hide rows of soft-deleted clients (offline parity with
    // the server `without_deleted_clients` filter). Suppressed under an explicit
    // client scope so a client's detail tabs still show its rows.
    if ((clientId == null || clientId.isEmpty) && clientIds.isEmpty) {
      q.where(
        (e) =>
            clientNotDeletedFilter(clientId: e.clientId, companyId: companyId),
      );
    }
    // Custom-field filters mirror the server `custom_value1..4` (single-value
    // substring server-side; the exact-set local predicate is the source of
    // truth — same idiom as ClientDao).
    if (customValues1.isNotEmpty) {
      q.where((e) => e.customValue1.isIn(customValues1.toList()));
    }
    if (customValues2.isNotEmpty) {
      q.where((e) => e.customValue2.isIn(customValues2.toList()));
    }
    if (customValues3.isNotEmpty) {
      q.where((e) => e.customValue3.isIn(customValues3.toList()));
    }
    if (customValues4.isNotEmpty) {
      q.where((e) => e.customValue4.isIn(customValues4.toList()));
    }
    if (statusIds.isNotEmpty) {
      q.where((e) => e.statusId.isIn(statusIds.toList()));
    }
    if (overdueAsOf != null) {
      q.where((e) => invoiceOverdueFilter(e, overdueAsOf));
    }
    if (dateStart != null && dateEnd != null) {
      q.where((e) => e.date.isBetweenValues(dateStart, dateEnd));
    }
    // Single-date comparators (>, >=, <, <=, =) live in the `op:value`
    // slot; without this mirror the chip narrowed only the server fetch.
    final datePred = comparableDatePredicate(
      invoices.date,
      op: dateOp,
      value: dateValue,
    );
    if (datePred != null) q.where((e) => datePred);
    final dueDatePred = comparableDatePredicate(
      invoices.dueDate,
      op: dueDateOp,
      value: dueDateValue,
    );
    if (dueDatePred != null) q.where((e) => dueDatePred);
    if (dueDateStart != null && dueDateEnd != null) {
      q.where((e) => e.dueDate.isBetweenValues(dueDateStart, dueDateEnd));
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
              searchLike(e.poNumber, word) |
              searchLike(e.customValue1, word) |
              searchLike(e.customValue2, word) |
              searchLike(e.customValue3, word) |
              searchLike(e.customValue4, word) |
              // The server also LIKEs these (`InvoiceFilters`).
              serverDateLike(e.date, word) |
              serverDecimalLike(e.amount, word) |
              serverDecimalLike(e.balance, word) |
              clientNameMatchesFilter(
                clientId: e.clientId,
                companyId: companyId,
                search: word,
                includeContacts: true,
              ) |
              projectNameMatchesFilter(
                projectId: e.projectId,
                companyId: companyId,
                search: word,
              ) |
              // invoiceninja/app#185: the server searches line items too.
              // Notes and line items share one payload pre-check.
              billingPayloadMatches(
                payload: e.payload,
                search: word,
                notes: e.notesLikePayload(word, precheck: false),
              ),
        ),
      );
    }

    q.orderBy([
      (e) => OrderingTerm(
        expression: _sortExpression(e, sortField),
        mode: sortAscending ? OrderingMode.asc : OrderingMode.desc,
      ),
      // Optional secondary key, APPENDED before the `id` backstop rather than
      // replacing it — see [tieBreakField].
      if (tieBreakField != null)
        (e) => OrderingTerm(
          expression: _tieBreakExpression(e, tieBreakField),
          mode: tieBreakAscending ? OrderingMode.asc : OrderingMode.desc,
        ),
      (e) => OrderingTerm(expression: e.id),
    ]);

    return pageRows(q, limit: limit, offset: offset);
  }

  /// [tieBreakField] resolved to an expression, with one correction.
  ///
  /// `created_at` is `withDefault(0)` and `<Entity>EditViewModel` stamps epoch 0
  /// on a local create, so under DESC a plain column would sort the row the user
  /// just made to the BOTTOM — the exact inversion a "most recent first" caller
  /// is asking this to prevent. Mapping 0 to the max signed 64-bit value makes
  /// an unsynced create lead instead.
  ///
  /// Deliberately NOT `NULLIF(created_at, 0)`: SQLite ranks NULL below every
  /// value, so under DESC those rows would sort LAST — the same bug, reached by
  /// a more idiomatic-looking route.
  Expression _tieBreakExpression(Invoices e, String field) {
    final expr = _sortExpression(e, field);
    if (field != InvoiceFieldIds.createdAt) return expr;
    return CustomExpression<int>(
      'CASE created_at WHEN 0 THEN 9223372036854775807 ELSE created_at END',
    );
  }

  Expression _sortExpression(Invoices e, String field) {
    switch (field) {
      case InvoiceFieldIds.number:
        return documentNumberSortKey(e.number);
      case InvoiceFieldIds.status:
        return e.statusId;
      case InvoiceFieldIds.clientId:
        return e.clientId;
      case InvoiceFieldIds.vendorId:
        return e.vendorId;
      case InvoiceFieldIds.projectId:
        return e.projectId;
      case InvoiceFieldIds.date:
        return e.date;
      case InvoiceFieldIds.dueDate:
        return e.dueDate;
      case InvoiceFieldIds.lastSentDate:
        return e.lastSentDate;
      case InvoiceFieldIds.partialDueDate:
        return e.partialDueDate;
      case InvoiceFieldIds.amount:
        return e.amount.cast<double>();
      case InvoiceFieldIds.balance:
        return e.balance.cast<double>();
      case InvoiceFieldIds.paidToDate:
        return e.paidToDate.cast<double>();
      case InvoiceFieldIds.partial:
        return e.partial.cast<double>();
      case InvoiceFieldIds.poNumber:
        return e.poNumber.lower();
      case InvoiceFieldIds.designId:
        return e.designId;
      case InvoiceFieldIds.assignedUserId:
        return e.assignedUserId;
      case InvoiceFieldIds.updatedAt:
        return e.updatedAt;
      case InvoiceFieldIds.createdAt:
        return e.createdAt;
      case InvoiceFieldIds.customValue1:
        return e.customValue1.lower();
      case InvoiceFieldIds.customValue2:
        return e.customValue2.lower();
      case InvoiceFieldIds.customValue3:
        return e.customValue3.lower();
      case InvoiceFieldIds.customValue4:
        return e.customValue4.lower();
      case InvoiceFieldIds.archivedAt:
        return e.archivedAt;
      case InvoiceFieldIds.isDeleted:
        return e.isDeleted;
      default:
        // Silent fallback would mask real failures — see expense_dao.dart
        // for the rationale.
        throw ArgumentError(
          'Unknown sort field "$field" for Invoice — add a case in '
          '_sortExpression or stop exposing it as a sort option.',
        );
    }
  }

  /// What is past due on this device today: the Overdue tab's own rows
  /// ([invoiceOverdueFilter]), each by what is left to pay.
  Future<Map<String?, ({int count, Decimal total})>> overdueByCurrency({
    required String companyId,
  }) async => (await sumRecords(
    companyId: companyId,
    query: _owed(invoiceOverdueFilter(invoices, Date.today().toIso())),
  )).byCurrency;

  /// Some unpaid invoices, by what is left to pay on them.
  ListTotalsQuery _owed(Expression<bool> where) => ListTotalsQuery(
    where: where,
    amount: invoices.balance,
    clientId: invoices.clientId,
  );

  Expression<bool> get _unpaid =>
      invoices.statusId.isIn([
        InvoiceStatus.sent.wireId,
        InvoiceStatus.partial.wireId,
      ]) &
      invoices.balance.cast<double>().isBiggerThanValue(0);

  /// [overdueByCurrency], less those of a deleted client: the rows the Overdue
  /// list shows.
  Future<RecordSums> sumOverdue({
    required String companyId,
    required Date today,
  }) => sumRecords(
    companyId: companyId,
    query: _owed(
      invoiceOverdueFilter(invoices, today.toIso()) &
          clientNotDeletedFilter(
            clientId: invoices.clientId,
            companyId: companyId,
          ),
    ),
  );

  /// Drafts begun before [createdBefore] (epoch seconds).
  Future<RecordSums> sumDrafts({
    required String companyId,
    required int createdBefore,
  }) => sumRecords(
    companyId: companyId,
    query: ListTotalsQuery(
      where:
          invoices.statusId.equals(InvoiceStatus.draft.wireId) &
          // 0 is one made offline, or not known.
          invoices.createdAt.isBetweenValues(1, createdBefore) &
          clientNotDeletedFilter(
            clientId: invoices.clientId,
            companyId: companyId,
          ),
      amount: invoices.amount,
      clientId: invoices.clientId,
    ),
  );

  /// Unpaid invoices of clients known to be deleted: the lists leave them out
  /// and no reminder goes out for them, so nobody sees them any more.
  Future<RecordSums> sumOfDeletedClients({required String companyId}) =>
      sumRecords(
        companyId: companyId,
        query: _owed(
          _unpaid &
              clientNotDeletedFilter(
                clientId: invoices.clientId,
                companyId: companyId,
              ).not(),
        ),
      );

  /// Unpaid invoices whose last news is that an email of theirs bounced or was
  /// called spam, and which nobody has looked at in the portal. Only as fresh
  /// as each invoice's own last sync.
  Future<RecordSums> sumUndelivered({required String companyId}) => sumRecords(
    companyId: companyId,
    query: _owed(
      _unpaid &
          clientNotDeletedFilter(
            clientId: invoices.clientId,
            companyId: companyId,
          ) &
          // The text first: reading every unpaid invoice's JSON is slow, and
          // hardly any has the word at all.
          const CustomExpression<bool>(
            "(instr(payload, 'bounced') > 0 OR instr(payload, 'spam') > 0) "
            'AND CASE WHEN json_valid(payload) THEN EXISTS ('
            "SELECT 1 FROM json_each(payload, '\$.invitations') AS i "
            "WHERE json_extract(i.value, '\$.email_status') "
            "IN ('bounced', 'spam')) "
            'AND NOT EXISTS ('
            "SELECT 1 FROM json_each(payload, '\$.invitations') AS i "
            "WHERE COALESCE(json_extract(i.value, '\$.viewed_date'), '') "
            "<> '') ELSE 0 END",
          ),
    ),
  );

  /// The deleted clients that still have unpaid invoices, at most [limit].
  Future<Set<String>> deletedClientIds({
    required String companyId,
    int limit = 10,
  }) async {
    final q = selectOnly(invoices, distinct: true)
      ..addColumns([invoices.clientId])
      ..where(
        badgeBaseFilter(companyId) &
            _unpaid &
            clientNotDeletedFilter(
              clientId: invoices.clientId,
              companyId: companyId,
            ).not(),
      )
      ..limit(limit);
    return {for (final row in await q.get()) ?row.read(invoices.clientId)};
  }

  /// How many invoices were billed (sent, partly paid or paid, archived ones
  /// too) and how many cancelled, dated [since] or later.
  Future<({int billed, int cancelled})> countSince({
    required String companyId,
    required Date since,
  }) async {
    final billed = countAll(
      filter: invoices.statusId.isIn(const ['2', '3', '4']),
    );
    final cancelled = countAll(filter: invoices.statusId.equals('5'));
    final row =
        await (selectOnly(invoices)
              ..addColumns([billed, cancelled])
              ..where(
                invoices.companyId.equals(companyId) &
                    invoices.isDeleted.equals(false) &
                    invoices.date.isBiggerOrEqualValue(since.toIso()),
              ))
            .getSingle();
    return (billed: row.read(billed) ?? 0, cancelled: row.read(cancelled) ?? 0);
  }

  /// Clients billed the same amount by hand in at least [months] different
  /// months from [since] to [until], most months first, at most [limit]; none
  /// that has a recurring invoice here that is active or paused, nor an invoice
  /// of one.
  Future<List<({String clientId, int months})>> billedAlike({
    required String companyId,
    required Date since,
    required Date until,
    required int months,
    required int limit,
  }) async {
    // Grouped first, then looked into: a recurring invoice's own invoices can
    // only be told by their JSON.
    final rows = await customSelect(
      'WITH alike AS ('
      'SELECT client_id, amount, COUNT(DISTINCT substr(date, 1, 7)) AS months '
      'FROM invoices '
      "WHERE company_id = ?1 AND is_deleted = 0 AND status_id IN ('2', '3', '4') "
      "AND date BETWEEN ?2 AND ?4 AND client_id <> '' "
      'AND CAST(amount AS REAL) > 0 '
      'GROUP BY client_id, amount HAVING months >= ?3) '
      'SELECT a.client_id AS client_id, MAX(a.months) AS months FROM alike a '
      'JOIN clients c ON c.company_id = ?1 AND c.id = a.client_id '
      'AND c.is_deleted = 0 AND c.archived_at IS NULL '
      'WHERE NOT EXISTS (SELECT 1 FROM recurring_invoices r '
      'WHERE r.company_id = ?1 AND r.client_id = a.client_id '
      "AND r.is_deleted = 0 AND r.status_id IN ('2', '3')) "
      'AND NOT EXISTS (SELECT 1 FROM invoices i '
      'WHERE i.company_id = ?1 AND i.client_id = a.client_id '
      'AND i.amount = a.amount AND i.date >= ?2 AND json_valid(i.payload) '
      "AND COALESCE(json_extract(i.payload, '\$.recurring_id'), '') <> '') "
      'GROUP BY a.client_id ORDER BY months DESC, a.client_id LIMIT ?5',
      variables: [
        Variable.withString(companyId),
        Variable.withString(since.toIso()),
        Variable.withInt(months),
        Variable.withString(until.toIso()),
        Variable.withInt(limit),
      ],
      readsFrom: {
        invoices,
        attachedDatabase.clients,
        attachedDatabase.recurringInvoices,
      },
    ).get();
    return [
      for (final r in rows)
        (clientId: r.read<String>('client_id'), months: r.read<int>('months')),
    ];
  }

  /// Cheap stream used by the Client detail page's "Invoices" card. Filters
  /// by `client_id` + excludes deleted rows by default.
  Stream<List<InvoiceRow>> watchForClient({
    required String companyId,
    required String clientId,
    Set<EntityState> states = const {EntityState.active},
  }) {
    final q = select(invoices)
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

  /// Cheap stream used by the Payment Link detail page's "Invoices" card.
  /// Filters by `subscription_id` + excludes deleted rows by default.
  Stream<List<InvoiceRow>> watchForSubscription({
    required String companyId,
    required String subscriptionId,
    Set<EntityState> states = const {EntityState.active},
  }) {
    final q = select(invoices)
      ..where(
        (e) =>
            e.companyId.equals(companyId) &
            e.subscriptionId.equals(subscriptionId),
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

  Stream<List<InvoiceRow>> watchForProject({
    required String companyId,
    required String projectId,
    Set<EntityState> states = const {EntityState.active},
  }) {
    final q = select(invoices)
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
}

/// Free-text search helper. SQLite's JSON1 `json_extract` digs notes out of
/// the `payload` blob; same technique as `task_dao.dart`/`expense_dao.dart`.
extension on Invoices {
  Expression<bool> notesLikePayload(String search, {bool precheck = true}) =>
      payloadJsonLike(search, const [
        'public_notes',
        'private_notes',
      ], precheck: precheck);
}

/// An invoice a payment can be applied to: a server row (never a `tmp_`
/// one the server has not seen) owing something — a draft by its amount (the
/// server marks it sent first), any other by its balance. The status itself
/// is the caller's `statusIds`.
Expression<bool> invoicePayableFilter(Invoices e) =>
    e.id.substr(1, 4).equals('tmp_').not() &
    ((e.statusId.equals('1') & e.amount.cast<double>().isBiggerThanValue(0)) |
        (e.statusId.equals('1').not() &
            e.balance.cast<double>().isBiggerThanValue(0)));

/// SQL mirror of `Invoice.isPastDue` — the single source of truth for what
/// "overdue" means, shared by the list's `overdue:true` filter chip and the
/// sidebar counter so the two can never disagree.
///
/// Balance > 0, not draft / paid / cancelled / reversed, and the effective due
/// date (`partial_due_date ?? due_date`) is before [asOf] — pass
/// `Date.today().toIso()` so the predicate and the domain getter share a clock.
///
/// `NULLIF(col, '')` is load-bearing: the date columns default to `''`, and in
/// SQLite `'' < '2026-08-07'` is TRUE, so without it every dateless invoice
/// would count as overdue.
Expression<bool> invoiceOverdueFilter(Invoices e, String asOf) {
  const effectiveDue = CustomExpression<String>(
    "COALESCE(NULLIF(partial_due_date, ''), NULLIF(due_date, ''))",
  );
  return e.balance.cast<double>().isBiggerThanValue(0) &
      // Drafts are never past due (nothing has been sent yet) — the getter
      // says so and the server's own filter is
      // `whereIn(status_id, [SENT, PARTIAL])`. Without this the chip returned
      // rows whose pill reads "Draft".
      e.statusId.equals('1').not() &
      e.statusId.isIn(const ['4', '5', '6']).not() &
      effectiveDue.isNotNull() &
      effectiveDue.isSmallerThanValue(asOf);
}
