import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:logging/logging.dart';

import 'package:admin/data/db/dao/_page_rows.dart';
import 'package:admin/data/db/dao/_search_fold.dart';
import 'package:admin/data/db/dao/_distinct_stream.dart';
import 'package:admin/data/db/dao/_payload_search.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/db/dao/billing_extra_filters.dart';
import 'package:admin/data/db/dao/base_entity_dao.dart';
import 'package:admin/data/db/dao/list_totals_query.dart';
import 'package:admin/data/db/dao/entity_query_helpers.dart';
import 'package:admin/data/db/tables/payments_table.dart';
import 'package:admin/data/models/api/payment_api_model.dart';
import 'package:admin/data/models/domain/payment.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/models/value/money.dart';
import 'package:admin/data/models/value/payment_type.dart';
import 'package:admin/domain/entity_state.dart';
import 'package:admin/domain/payment_status.dart';

part 'payment_dao.g.dart';

final _log = Logger('PaymentDao');

/// Stable field-id constants used by the list ViewModel for column +
/// sort selection. Keep in sync with `PaymentRepository.watchPage`.
class PaymentFieldIds {
  static const String number = 'number';
  static const String date = 'date';
  static const String amount = 'amount';
  static const String applied = 'applied';
  static const String refunded = 'refunded';
  static const String clientId = 'client_id';
  static const String vendorId = 'vendor_id';
  static const String projectId = 'project_id';
  static const String currencyId = 'currency_id';
  static const String exchangeCurrencyId = 'exchange_currency_id';
  static const String typeId = 'type_id';
  static const String statusId = 'status_id';
  static const String gatewayId = 'company_gateway_id';
  static const String transactionReference = 'transaction_reference';
  static const String privateNotes = 'private_notes';
  static const String updatedAt = 'updated_at';
  static const String createdAt = 'created_at';
  static const String customValue1 = 'custom_value1';
  static const String customValue2 = 'custom_value2';
  static const String customValue3 = 'custom_value3';
  static const String customValue4 = 'custom_value4';
  // Display-only (tags live in the payload) — never add to sortOptions.
  static const String tagIds = 'payment_tag_ids';

  /// The invoices this payment is applied to, read from the paymentables —
  /// display-only. The id is admin-portal's (`PaymentFields.invoiceNumber`),
  /// so a layout saved there shows the column here.
  static const String invoiceNumber = 'invoice_number';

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

@DriftAccessor(tables: [Payments])
class PaymentDao extends BaseEntityDao<$PaymentsTable, PaymentRow>
    with _$PaymentDaoMixin {
  PaymentDao(super.db);

  @override
  $PaymentsTable get table => payments;
  @override
  GeneratedColumn<String> get idColumn => payments.id;
  @override
  GeneratedColumn<String> get companyIdColumn => payments.companyId;
  @override
  GeneratedColumn<bool> get isDeletedColumn => payments.isDeleted;
  @override
  GeneratedColumn<bool> get isDirtyColumn => payments.isDirty;

  @override
  GeneratedColumn<int>? get archivedAtColumn => payments.archivedAt;

  @override
  GeneratedColumn<int>? get updatedAtColumn => payments.updatedAt;

  @override
  Expression<bool>? badgeModePredicate(
    String modeId, {
    required String companyId,
    required String currentUserId,
  }) => switch (modeId) {
    // Money received but not yet applied to a document — the one thing on this
    // row that's genuinely waiting on the user. Same clause `watchPage` uses
    // for the virtual `-1`/`-2` statuses: the completed-ish gate is
    // load-bearing, since `applied < amount` is just the normal state of a
    // pending or failed payment.
    'unapplied' =>
      (payments.statusId.equals(kPaymentStatusCompleted) |
              payments.statusId.equals(kPaymentStatusPartiallyRefunded)) &
          payments.amount.cast<double>().isBiggerThan(
            payments.applied.cast<double>(),
          ),
    'failed' => payments.statusId.equals(kPaymentStatusFailed),
    'pending' => payments.statusId.equals(kPaymentStatusPending),
    _ => null,
  };

  /// Money received but not applied (docs/entity-lists.md § A money list's
  /// totals line): each completed or partially refunded payment's
  /// [unappliedAmount] — the row's own `unapplied` — where that is above zero.
  /// In the payment's own currency, else its client's; an archived or deleted
  /// client's payments are left out. The `REAL` comparison — the Unapplied
  /// tab's — only narrows the rows read (`unappliedAmount` is zero unless
  /// `amount > applied`); the figure itself is worked out in `Decimal`.
  @override
  ListTotalsQuery? listTotalsQuery(String companyId) => ListTotalsQuery(
    where:
        payments.statusId.isIn([
          kPaymentStatusCompleted,
          kPaymentStatusPartiallyRefunded,
        ]) &
        payments.amount.cast<double>().isBiggerThan(
          payments.applied.cast<double>(),
        ) &
        clientActiveFilter(clientId: payments.clientId, companyId: companyId),
    amount: payments.amount,
    figure: (
      reads: [payments.applied, payments.refunded, payments.paymentables],
      of: (row) => unappliedAmount(
        amount: parseMoney(row.read(payments.amount)),
        applied: parseMoney(row.read(payments.applied)),
        refunded: parseMoney(row.read(payments.refunded)),
        paymentables: _storedPaymentables(row.read(payments.paymentables)),
      ),
    ),
    positiveOnly: true,
    currency: payments.currencyId,
    clientId: payments.clientId,
  );

  /// Money received but not applied ([listTotalsQuery]) from clients who still
  /// owe something.
  Future<RecordSums> sumUnapplied({required String companyId}) {
    final query = listTotalsQuery(companyId)!;
    return sumRecords(
      companyId: companyId,
      query: ListTotalsQuery(
        where:
            query.where &
            clientOwesFilter(clientId: payments.clientId, companyId: companyId),
        amount: query.amount,
        figure: query.figure,
        positiveOnly: query.positiveOnly,
        currency: query.currency,
        clientId: query.clientId,
      ),
    );
  }

  /// Payments that failed since [since], of clients who still owe something
  /// and have paid nothing as large since: one that was tried again and went
  /// through is no one's problem.
  ///
  /// Deleted ones too, which nearly all of them are: the server deletes a
  /// payment as it fails (`deletePayment()`, then `STATUS_FAILED`). One the
  /// *user* deletes is cancelled instead, so it isn't among them.
  Future<RecordSums> sumFailed({
    required String companyId,
    required Date since,
  }) => sumRecords(
    companyId: companyId,
    base:
        payments.companyId.equals(companyId) &
        (payments.isDeleted.equals(true) | payments.archivedAt.isNull()),
    query: ListTotalsQuery(
      where:
          payments.statusId.equals(kPaymentStatusFailed) &
          payments.date.isBiggerOrEqualValue(since.toIso()) &
          const CustomExpression<bool>(
            'NOT EXISTS (SELECT 1 FROM payments AS later '
            'WHERE later.company_id = payments.company_id '
            'AND later.client_id = payments.client_id '
            'AND later.is_deleted = 0 '
            "AND later.status_id IN ('$kPaymentStatusCompleted', "
            "'$kPaymentStatusPartiallyRefunded') "
            'AND CAST(later.amount AS REAL) >= CAST(payments.amount AS REAL) '
            'AND (later.date > payments.date OR (later.date = payments.date '
            'AND later.created_at >= payments.created_at)))',
          ) &
          clientNotDeletedFilter(
            clientId: payments.clientId,
            companyId: companyId,
          ) &
          clientOwesFilter(clientId: payments.clientId, companyId: companyId),
      amount: payments.amount,
      currency: payments.currencyId,
      clientId: payments.clientId,
    ),
  );

  /// How many payments were entered by hand since [since], archived ones too.
  Future<int> countManual({
    required String companyId,
    required Date since,
  }) async {
    final count = countAll();
    final row =
        await (selectOnly(payments)
              ..addColumns([count])
              ..where(
                payments.companyId.equals(companyId) &
                    payments.isDeleted.equals(false) &
                    payments.isManual.equals(true) &
                    payments.date.isBiggerOrEqualValue(since.toIso()),
              ))
            .getSingle();
    return row.read(count) ?? 0;
  }

  /// Windowed list watch. Filters: state (active/archived/deleted), free-text
  /// search across number + transaction_reference + private_notes (payload
  /// JSON extract), optional status set, optional has-unapplied-funds chip
  /// (filters to rows where `applied < amount` — Decimal comparison via
  /// CAST). Sort field is one of [PaymentFieldIds].
  Stream<List<PaymentRow>> watchPage({
    required String companyId,
    required int offset,
    required int limit,
    String? search,
    Set<EntityState> states = const {EntityState.active},
    Set<String> statusIds = const {},
    bool hasUnappliedFundsOnly = false,
    String sortField = PaymentFieldIds.date,
    bool sortAscending = false,
    String? clientId,
    Set<String> clientIds = const {},
    Set<String> customValues1 = const {},
    Set<String> customValues2 = const {},
    Set<String> customValues3 = const {},
    Set<String> customValues4 = const {},
    String? dateOp,
    String? dateValue,
    String? dateStart,
    String? dateEnd,
    String? badgeModeId,
  }) {
    final q = select(payments)..where((p) => p.companyId.equals(companyId));
    // Status-tab strip (#98): the SAME predicate the tab's count uses, so
    // the number above the list and the rows in it can't disagree. Applied
    // here (pre-LIMIT) rather than post-decode, so the Drift window stays
    // aligned with the page count.
    final badgeFilter = badgeModeListFilter(badgeModeId, companyId: companyId);
    if (badgeFilter != null) q.where((_) => badgeFilter);

    if (clientId != null && clientId.isNotEmpty) {
      q.where((p) => p.clientId.equals(clientId));
    }
    if (clientIds.isNotEmpty) {
      q.where((p) => p.clientId.isIn(clientIds.toList()));
    }
    // Workspace list: hide rows of soft-deleted clients (offline parity with
    // the server `without_deleted_clients` filter). Suppressed under an explicit
    // client scope so a client's detail tabs still show its rows.
    if ((clientId == null || clientId.isEmpty) && clientIds.isEmpty) {
      q.where(
        (p) =>
            clientNotDeletedFilter(clientId: p.clientId, companyId: companyId),
      );
    }
    // Custom-field filters mirror server `custom_value1..4` (exact-set local
    // predicate is source of truth — same idiom as ClientDao/InvoiceDao).
    if (customValues1.isNotEmpty) {
      q.where((p) => p.customValue1.isIn(customValues1.toList()));
    }
    if (customValues2.isNotEmpty) {
      q.where((p) => p.customValue2.isIn(customValues2.toList()));
    }
    if (customValues3.isNotEmpty) {
      q.where((p) => p.customValue3.isIn(customValues3.toList()));
    }
    if (customValues4.isNotEmpty) {
      q.where((p) => p.customValue4.isIn(customValues4.toList()));
    }
    if (dateStart != null && dateEnd != null) {
      q.where((p) => p.date.isBetweenValues(dateStart, dateEnd));
    }
    // Single-date comparators (>, >=, <, <=, =) live in the `op:value`
    // slot; without this mirror the chip narrowed only the server fetch.
    final datePred = comparableDatePredicate(
      payments.date,
      op: dateOp,
      value: dateValue,
    );
    if (datePred != null) q.where((p) => datePred);

    if (states.isNotEmpty) {
      q.where(
        (p) => entityStateFilter(
          states: states,
          archivedAt: p.archivedAt,
          isDeleted: p.isDeleted,
        ),
      );
    }

    if (statusIds.isNotEmpty) {
      // The two virtual statuses (`-1` / `-2`) translate to a balance
      // predicate on `applied < amount` since the server never persists
      // them. Strip them out of the IN clause and OR in the predicate.
      final hasVirtual =
          statusIds.contains(kPaymentStatusUnapplied) ||
          statusIds.contains(kPaymentStatusPartiallyUnapplied);
      final persisted = statusIds
          .where(
            (id) =>
                id != kPaymentStatusUnapplied &&
                id != kPaymentStatusPartiallyUnapplied,
          )
          .toList(growable: false);
      q.where((p) {
        Expression<bool>? clause;
        if (persisted.isNotEmpty) {
          clause = p.statusId.isIn(persisted);
        }
        if (hasVirtual) {
          // Virtual codes (-1 unapplied / -2 partially unapplied) are only
          // reachable from completed or partially-refunded payments — same
          // gate `Payment.calculatedStatusId` enforces. Without this filter,
          // pending / failed / cancelled rows with `applied < amount`
          // (which is just the normal pre-completion state) would leak in.
          final completedish =
              p.statusId.equals(kPaymentStatusCompleted) |
              p.statusId.equals(kPaymentStatusPartiallyRefunded);
          final unapplied =
              completedish &
              p.amount.cast<double>().isBiggerThan(p.applied.cast<double>());
          clause = clause == null ? unapplied : clause | unapplied;
        }
        return clause ?? const Constant(true);
      });
    }

    if (hasUnappliedFundsOnly) {
      q.where(
        (p) => p.amount.cast<double>().isBiggerThan(p.applied.cast<double>()),
      );
    }

    if (search != null && search.isNotEmpty) {
      q.where(
        (p) => everyWordMatches(
          search,
          (word) =>
              searchLike(p.number, word) |
              searchLike(p.transactionReference, word) |
              p.privateNotesLikePayload(word) |
              searchLike(p.customValue1, word) |
              searchLike(p.customValue2, word) |
              searchLike(p.customValue3, word) |
              searchLike(p.customValue4, word) |
              clientNameMatchesFilter(
                clientId: p.clientId,
                companyId: companyId,
                search: word,
                includeContacts: true,
              ),
        ),
      );
    }

    final mode = sortAscending ? OrderingMode.asc : OrderingMode.desc;
    q.orderBy([
      (p) =>
          OrderingTerm(expression: _sortExpression(p, sortField), mode: mode),
      ..._enteredOrder(mode),
      (p) => OrderingTerm(expression: p.id),
    ]);

    return pageRows(q, limit: limit, offset: offset);
  }

  /// The tie-break for rows the sort column can't tell apart, in the order
  /// they were entered: a payment's `date` is date-only, so two of one day
  /// tie, and the hashed id the tie used to fall to put an 8:00 payment above
  /// an 11:20 one (beta feedback, 5.1.44). Runs with the sort, as the server
  /// pages a tie by `id` in the sort's direction (`serverSortParams`) and
  /// React lists payments `sort=id|desc`. A payment created on this device
  /// and not sent yet has no `created_at` (0): it is the newest of all.
  ///
  /// The `0` is a literal, never a bound `?`: the payments' sort and
  /// parent-record indexes are built on this exact order (`kPaymentSortKey`,
  /// `app_database.dart`), and no index matches a bound value.
  static List<OrderClauseGenerator<$PaymentsTable>> _enteredOrder(
    OrderingMode mode,
  ) => [
    (p) => OrderingTerm(
      expression: p.createdAt.equalsExp(const Constant(0)),
      mode: mode,
    ),
    (p) => OrderingTerm(expression: p.createdAt, mode: mode),
  ];

  Expression _sortExpression(Payments p, String field) {
    switch (field) {
      case PaymentFieldIds.number:
        return p.number.lower();
      case PaymentFieldIds.date:
        return p.date;
      case PaymentFieldIds.amount:
        return p.amount.cast<double>();
      case PaymentFieldIds.applied:
        return p.applied.cast<double>();
      case PaymentFieldIds.refunded:
        return p.refunded.cast<double>();
      case PaymentFieldIds.clientId:
        return p.clientId;
      case PaymentFieldIds.vendorId:
        return p.vendorId;
      case PaymentFieldIds.projectId:
        return p.projectId;
      case PaymentFieldIds.currencyId:
        return p.currencyId;
      case PaymentFieldIds.exchangeCurrencyId:
        return p.exchangeCurrencyId;
      case PaymentFieldIds.typeId:
        return p.typeId;
      case PaymentFieldIds.statusId:
        return p.statusId;
      case PaymentFieldIds.gatewayId:
        return p.companyGatewayId;
      case PaymentFieldIds.transactionReference:
        return p.transactionReference.lower();
      case PaymentFieldIds.updatedAt:
        return p.updatedAt;
      case PaymentFieldIds.createdAt:
        return p.createdAt;
      case PaymentFieldIds.customValue1:
        return p.customValue1.lower();
      case PaymentFieldIds.customValue2:
        return p.customValue2.lower();
      case PaymentFieldIds.customValue3:
        return p.customValue3.lower();
      case PaymentFieldIds.customValue4:
        return p.customValue4.lower();
      case PaymentFieldIds.archivedAt:
        return p.archivedAt;
      case PaymentFieldIds.isDeleted:
        return p.isDeleted;
      default:
        throw ArgumentError(
          'Unknown sort field "$field" for Payment — add a case in '
          '_sortExpression or stop exposing it as a sort option.',
        );
    }
  }

  /// Cheap streams used by cross-entity navigation (client / invoice detail
  /// pages → "Linked payments" card). Filters by a single id + excludes
  /// deleted rows.

  Stream<List<PaymentRow>> watchForClient({
    required String companyId,
    required String clientId,
    Set<EntityState> states = const {EntityState.active},
  }) {
    final q = select(payments)
      ..where(
        (p) => p.companyId.equals(companyId) & p.clientId.equals(clientId),
      );
    if (states.isNotEmpty) {
      q.where(
        (p) => entityStateFilter(
          states: states,
          archivedAt: p.archivedAt,
          isDeleted: p.isDeleted,
        ),
      );
    }
    q.orderBy([
      (p) => OrderingTerm(expression: p.date, mode: OrderingMode.desc),
      ..._enteredOrder(OrderingMode.desc),
    ]);
    return q.watch().distinctRows();
  }

  /// The type of [clientId]'s most recent manual payment, or null when the
  /// client has none on this device (invoiceninja/app#191 — a new payment
  /// for the client defaults to it; docs/payment-types.md).
  ///
  /// Manual only: an online charge (`is_manual = false`) says nothing about
  /// how this client pays when the user records a payment by hand. Payment
  /// type 32 (Credit) is skipped too — the server marks an applied credit
  /// (`CreditService`) and a subscription change as manual, and neither is a
  /// payment method. Archived payments count; deleted ones don't.
  ///
  /// Order: the payment date, then an unsynced row first (an offline create
  /// has `created_at` 0, so on the same day it would otherwise lose to any
  /// synced payment), then `created_at`. Ids are hashed, so they can't break
  /// a tie.
  Future<String?> latestManualTypeForClient({
    required String companyId,
    required String clientId,
  }) async {
    final q = select(payments)
      ..where(
        (p) =>
            p.companyId.equals(companyId) &
            p.clientId.equals(clientId) &
            p.isDeleted.equals(false) &
            p.isManual.equals(true) &
            p.typeId.isNotIn(const ['', '0', kCreditPaymentTypeId]),
      )
      ..orderBy([
        (p) => OrderingTerm(expression: p.date, mode: OrderingMode.desc),
        (p) => OrderingTerm(expression: p.isDirty, mode: OrderingMode.desc),
        (p) => OrderingTerm(expression: p.createdAt, mode: OrderingMode.desc),
      ])
      ..limit(1);
    final row = await q.getSingleOrNull();
    return row?.typeId;
  }

  /// The amounts of this client's payments dated [date] that were entered on
  /// this device and never reached the server: what it would list as already
  /// recorded, it can't.
  Future<List<String>> unsentAmounts({
    required String companyId,
    required String clientId,
    required String date,
  }) async {
    final q = select(payments)
      ..where(
        (p) =>
            p.companyId.equals(companyId) &
            p.clientId.equals(clientId) &
            p.date.equals(date) &
            p.isDeleted.equals(false) &
            p.id.like('tmp_%'),
      );
    return [for (final row in await q.get()) row.amount];
  }

  /// Watch payments that reference a given invoice in their `paymentables`
  /// JSON array. Used by the Invoice detail page's "Payments" card.
  Stream<List<PaymentRow>> watchForInvoice({
    required String companyId,
    required String invoiceId,
    Set<EntityState> states = const {EntityState.active},
  }) {
    final q = select(payments)
      ..where(
        (p) =>
            p.companyId.equals(companyId) &
            p.paymentablesContainsInvoice(invoiceId),
      );
    if (states.isNotEmpty) {
      q.where(
        (p) => entityStateFilter(
          states: states,
          archivedAt: p.archivedAt,
          isDeleted: p.isDeleted,
        ),
      );
    }
    q.orderBy([
      (p) => OrderingTerm(expression: p.date, mode: OrderingMode.desc),
      ..._enteredOrder(OrderingMode.desc),
    ]);
    return q.watch().distinctRows();
  }

  /// Payments that allocate to [creditId] (a credit-reversal paymentable) —
  /// used to converge refund-adjusted payments when a credit is deleted.
  Stream<List<PaymentRow>> watchForCredit({
    required String companyId,
    required String creditId,
    Set<EntityState> states = const {EntityState.active},
  }) {
    final q = select(payments)
      ..where(
        (p) =>
            p.companyId.equals(companyId) &
            p.paymentablesContainsCredit(creditId),
      );
    if (states.isNotEmpty) {
      q.where(
        (p) => entityStateFilter(
          states: states,
          archivedAt: p.archivedAt,
          isDeleted: p.isDeleted,
        ),
      );
    }
    q.orderBy([
      (p) => OrderingTerm(expression: p.date, mode: OrderingMode.desc),
      ..._enteredOrder(OrderingMode.desc),
    ]);
    return q.watch().distinctRows();
  }
}

/// Free-text search + paymentables-contains helpers. SQLite's JSON1
/// `json_extract` digs the private_notes out of the `payload` blob;
/// `EXISTS (SELECT 1 FROM json_each(paymentables) ...)` scans the
/// allocations list without normalizing.
extension on Payments {
  Expression<bool> privateNotesLikePayload(String search) =>
      payloadJsonLike(search, const ['private_notes']);

  Expression<bool> paymentablesContainsInvoice(String invoiceId) {
    final escaped = invoiceId.replaceAll("'", "''");
    return CustomExpression<bool>(
      "EXISTS (SELECT 1 FROM json_each(COALESCE(paymentables, '[]')) "
      "WHERE json_extract(value, '\$.invoice_id') = '$escaped')",
    );
  }

  Expression<bool> paymentablesContainsCredit(String creditId) {
    final escaped = creditId.replaceAll("'", "''");
    return CustomExpression<bool>(
      "EXISTS (SELECT 1 FROM json_each(COALESCE(paymentables, '[]')) "
      "WHERE json_extract(value, '\$.credit_id') = '$escaped')",
    );
  }
}

/// A row's stored `paymentables` JSON (`PaymentRepository._apiToCompanion`)
/// decoded; none when the column is empty or unreadable, which leaves
/// [unappliedAmount] reading every refund as one of unapplied money — low,
/// never high.
List<Paymentable> _storedPaymentables(String? json) {
  if (json == null || json.isEmpty) return const [];
  try {
    final decoded = jsonDecode(json);
    if (decoded is! List) return const [];
    return [
      for (final m in decoded.whereType<Map<String, dynamic>>())
        Paymentable.fromApi(PaymentableApi.fromJson(m)),
    ];
  } catch (e) {
    _log.warning('failed to decode stored paymentables: $e');
    return const [];
  }
}
