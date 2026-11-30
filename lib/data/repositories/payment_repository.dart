import 'dart:async';
import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value, BooleanExpressionOperators;
import 'package:logging/logging.dart';

import 'package:admin/data/db/dao/base_entity_dao.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/db/dao/billing_extra_filters.dart';
import 'package:admin/data/db/dao/payment_dao.dart';
import 'package:admin/data/models/api/document_api_model.dart';
import 'package:admin/data/models/api/payment_api_model.dart';
import 'package:admin/data/models/domain/payment.dart';
import 'package:admin/data/repositories/_repository_helpers.dart';
import 'package:admin/data/repositories/ensure_loaded_outcome.dart';
import 'package:admin/data/repositories/payment_projection_store.dart';
import 'package:admin/data/models/value/money.dart';
import 'package:admin/data/services/request_scope.dart';
import 'package:admin/domain/sync/sync_dispatcher.dart';
import 'package:admin/data/repositories/tag_denormalization.dart';
import 'package:admin/data/repositories/base_entity_repository.dart';
import 'package:admin/data/repositories/embedded_documents_owner.dart';
import 'package:admin/data/repositories/entity_comment_mutations.dart';
import 'package:admin/data/repositories/document_bearing_repository.dart';
import 'package:admin/data/services/payments_api.dart';
import 'package:admin/domain/entity_state.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/domain/sync/mutation.dart';
import 'package:admin/data/models/value/parsing.dart';
import 'package:admin/domain/sidebar_badge_modes.dart';

final _log = Logger('PaymentRepository');

/// Source of truth for Payment data. UI watches Drift via [watchPage] and
/// [watch]; network only writes. Every mutation goes through the outbox.
///
/// Mirrors `ExpenseRepository`: document-bearing, password-gated
/// delete/purge/documentDelete. Adds two payment-only flows — `refund`
/// (`POST /payments/refund`) and `apply` (`PUT /payments/{id}` with an
/// `invoices` allocations array) — enqueued as their own `MutationKind`
/// variants and dispatched via `customActions`.
class PaymentRepository extends BaseEntityRepository<Payment, PaymentApi>
    with EntityCommentMutations<Payment, PaymentApi>
    implements
        PendingUploadsRepository,
        EmbeddedDocumentsOwner,
        OutboxRowReleaseListener {
  PaymentRepository({
    required super.db,
    required this.api,
    super.uuid,
    super.now,
    super.onEnqueued,
    this.onRelatedEntitiesAffected,
    this.pageSize = 50,
  }) : super(
         entityType: EntityType.payment,
         requiresPasswordFor: const {
           MutationKind.delete,
           MutationKind.purge,
           MutationKind.documentDelete,
         },
       );

  final PaymentsApi api;
  final int pageSize;

  /// What a queued payment does to its invoices and client, shown before the
  /// server answers (docs/entering-a-payment.md § A payment shows its effect
  /// at once).
  late final PaymentProjectionStore _projection = PaymentProjectionStore(db);

  /// Fired after a payment mutation is applied, so the affected invoice(s) and
  /// client — which the server changed as a side effect (balance / paid_to_date
  /// / status_id) — are force-refetched into Drift instead of staying stale
  /// until a manual full resync (issue #7). Wired by DI; null in tests that
  /// don't exercise the side-effect refresh.
  final RelatedEntitiesRefresher? onRelatedEntitiesAffected;

  @override
  String get entityTypeName => 'payment';

  /// Watch the first [loadedPages] pages of payment rows. Filters and sort
  /// mirror what the list ViewModel exposes; the dedicated
  /// `hasUnappliedFundsOnly` flag matches the "Has unapplied funds" chip.
  Stream<List<Payment>> watchPage({
    required String companyId,
    int loadedPages = 1,
    String? search,
    Set<EntityState> states = const {EntityState.active},
    Set<String> statusIds = const {},
    bool hasUnappliedFundsOnly = false,
    String sortField = PaymentFieldIds.date,
    bool sortAscending = false,
    String? clientId,
    Map<int, Set<String>> customFilters = const {},
    Map<String, Set<String>> extraFilters = const {},
    // Status-tab filter — see `list_status_tabs.dart`.
    String? badgeModeId,
  }) {
    assert(
      loadedPages >= 1,
      'loadedPages is 1-based; pass 1 for the first page',
    );
    final dateRange = parseDateRangeFilter(extraFilters, now: now());
    // Single-date comparators live in the `op:value` slot, not the range
    // slot — mirror them locally or the chip only narrows the server fetch.
    final dateCmp = parseComparableDateFilter(extraFilters, 'date', now: now());
    // Fold the `client_status` filter into `statusIds` — the DAO already
    // resolves numeric ('1'..'6') + virtual ('-1'/'-2') discriminators,
    // and `parsePaymentStatusFilter` maps the wire labels onto them.
    final mergedStatusIds = {
      ...statusIds,
      ...parsePaymentStatusFilter(extraFilters),
    };
    return db.paymentDao
        .watchPage(
          badgeModeId: badgeModeId,
          companyId: companyId,
          offset: 0,
          limit: pageSize * loadedPages,
          search: search,
          states: states,
          statusIds: mergedStatusIds,
          hasUnappliedFundsOnly: hasUnappliedFundsOnly,
          sortField: sortField,
          sortAscending: sortAscending,
          clientId: clientId,
          clientIds: parseClientIdFilter(extraFilters),
          customValues1: customFilters[1] ?? const {},
          customValues2: customFilters[2] ?? const {},
          customValues3: customFilters[3] ?? const {},
          customValues4: customFilters[4] ?? const {},
          dateOp: dateCmp.op,
          dateValue: dateCmp.value,
          dateStart: dateRange.start,
          dateEnd: dateRange.end,
        )
        .map((rows) {
          final items = rows.map(_fromRow);
          // `tag_ids` lives only in the payload — post-decode predicate.
          final tagIds = extraFilters['tag_ids'] ?? const <String>{};
          if (tagIds.isEmpty) return items.toList(growable: false);
          return items
              .where((p) => matchesTagIdFilter(p.tagIds, tagIds))
              .toList(growable: false);
        });
  }

  Stream<int> watchCount({required String companyId}) =>
      db.paymentDao.watchCount(companyId: companyId);

  /// Live count behind this entity's sidebar counter badge. [modeId] is one of
  /// the entity's `SidebarBadgeMode` ids; [currentUserId] is read only by the
  /// `assigned_to_me` mode.
  Stream<int> watchBadgeCount({
    required String companyId,
    String modeId = kBadgeModeTotal,
    String currentUserId = '',
  }) => db.paymentDao.watchBadgeCount(
    companyId: companyId,
    modeId: modeId,
    currentUserId: currentUserId,
  );

  Stream<List<Payment>> watchForClient({
    required String companyId,
    required String clientId,
  }) {
    if (clientId.isEmpty) {
      return Stream<List<Payment>>.value(const <Payment>[]);
    }
    return db.paymentDao
        .watchForClient(companyId: companyId, clientId: clientId)
        .map((rows) => rows.map(_fromRow).toList(growable: false));
  }

  /// The type of [clientId]'s most recent manual payment on this device, or
  /// null (`PaymentDao.latestManualTypeForClient`). Pair with
  /// [refreshLatestForClient] to include payments not paged in yet.
  Future<String?> lastManualTypeForClient({
    required String companyId,
    required String clientId,
  }) {
    if (clientId.isEmpty) return Future.value(null);
    return db.paymentDao.latestManualTypeForClient(
      companyId: companyId,
      clientId: clientId,
    );
  }

  /// `(companyId, clientId)` pairs [refreshLatestForClient] already fetched
  /// this session.
  final Set<String> _latestFetched = {};

  /// Fetch [clientId]'s newest page of payments (archived included) into
  /// Drift, at most once per client per session, so
  /// [lastManualTypeForClient] sees a payment this device never paged in.
  /// A narrowed fetch — it neither reads nor advances the sync cursor.
  /// Returns whether a fetch ran and succeeded; a failure (offline, say) is
  /// swallowed and may be retried on the next call.
  Future<bool> refreshLatestForClient({
    required String companyId,
    required String clientId,
  }) async {
    if (clientId.isEmpty || clientId.startsWith('tmp_')) return false;
    final key = '$companyId|$clientId';
    if (!_latestFetched.add(key)) return false;
    try {
      await ensurePageLoaded(
        companyId: companyId,
        page: 1,
        states: const {EntityState.active, EntityState.archived},
        extraFilters: {
          'client_id': {clientId},
          'sort': {'date|desc'},
        },
      );
      return true;
    } catch (_) {
      _latestFetched.remove(key);
      return false;
    }
  }

  Stream<List<Payment>> watchForInvoice({
    required String companyId,
    required String invoiceId,
  }) {
    if (invoiceId.isEmpty) {
      return Stream<List<Payment>>.value(const <Payment>[]);
    }
    return db.paymentDao
        .watchForInvoice(companyId: companyId, invoiceId: invoiceId)
        .map((rows) => rows.map(_fromRow).toList(growable: false));
  }

  @override
  Stream<Payment?> watchByRealId({
    required String companyId,
    required String id,
  }) => db.paymentDao
      .watchById(companyId: companyId, id: id)
      .map((row) => row == null ? null : _fromRow(row));

  /// Fetch one page from the server and upsert into Drift. Includes
  /// `client,invoices,paymentables` so the detail + refund screens have
  /// everything they need.
  Future<bool> ensurePageLoaded({
    required String companyId,
    required int page,
    String? search,
    Set<EntityState> states = const {EntityState.active},
    Map<String, Set<String>> extraFilters = const {},
    bool ignoreCursor = false,
  }) => ensurePageLoadedTemplate(
    companyId: companyId,
    page: page,
    pageSize: pageSize,
    search: search,
    states: states,
    // `PaymentFilters` has no `date()` comparison, only the base
    // `date_range` — see `singleDatesAsServerWindows`.
    extraFilters: singleDatesAsServerWindows(extraFilters, const {
      'date': 'date_range',
    }, now: now()),
    ignoreCursor: ignoreCursor,
    excludeDeletedClients: true,
    staticFilters: const {'include': 'client,invoices,paymentables,documents'},
    listCall: api.list,
    itemsOf: (l) => l.data,
    idOf: (a) => a.id,
    toCompanion: (a) => _apiToCompanion(a, companyId),
    upsert: (byId) => db.paymentDao.upsertAllPreservingDirty(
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

  /// Create a new payment offline. [sendEmail] threads through the
  /// outbox as a synthetic `_send_email` flag that [PaymentsApi.create]
  /// lifts to `?email_receipt=…` (always-appended on create).
  Future<SaveResult<Payment>> create({
    required String companyId,
    required Payment draft,
    required bool sendEmail,
    String? existingTempId,
  }) async {
    final tmpId = existingTempId ?? mintTempId();
    final stored = draft.copyWith(id: tmpId);
    final companion = _domainToCompanion(stored, companyId, isDirty: true);

    final payload = <String, dynamic>{
      ...stored.toApiJson(),
      kPaymentSendEmailKey: sendEmail,
    };
    var rowId = 0;
    ProjectedIds? superseded;
    await db.transaction(() async {
      // A re-save over this payment's create still queued: that create's
      // projection is already on its invoices and client, and the dedup below
      // takes its row.
      final prior = await db.outboxDao.pendingRowsForEntity(
        companyId: companyId,
        entityType: entityTypeName,
        entityId: tmpId,
        mutationKind: MutationKind.create.wireName,
      );
      // A re-save of a create that failed: its death took its projection
      // back where it could ([onOutboxRowReleased]), and where it could not,
      // what the records show is not known to be without it.
      final failedRow = prior.isEmpty && existingTempId != null
          ? await _failedCreateOf(companyId, tmpId)
          : null;
      final failed = failedRow == null
          ? null
          : _decodePayload(failedRow.payload);
      await db.paymentDao.upsert(companion);
      await dedupPendingMutations(
        companyId: companyId,
        entityId: tmpId,
        kind: MutationKind.create,
      );
      final before = prior.isEmpty ? null : _decodePayload(prior.last.payload);
      Object? record;
      if (failed != null) {
        if (await _projection.isTakenBack(
              companyId: companyId,
              record: failed[kPaymentProjectionKey],
            ) ||
            await _takeBackSafely(companyId, failed[kPaymentProjectionKey])) {
          record = await _projectCreate(companyId, stored, payload);
        }
        // Otherwise written over since, or recorded nothing: left to the
        // server's copy, never projected over a projection still showing.
        // Either way the failed create's projection is dealt with — here,
        // when this re-save came before its death's release work.
        await _markSettled(failedRow!.id, failed);
      } else if (prior.isEmpty) {
        record = await _projectCreate(companyId, stored, payload);
      } else if (before != null &&
          _projectionKey(before) == _projectionKey(payload)) {
        // The same allocations: what is shown stands.
        record = before[kPaymentProjectionKey];
      } else if (before != null &&
          await _takeBackSafely(companyId, before[kPaymentProjectionKey])) {
        // Changed allocations: the old projection is taken back from what
        // it recorded, and the new one goes on in its place.
        record = await _projectCreate(companyId, stored, payload);
        superseded = PaymentProjectionStore.idsOfPayload(before);
      } else {
        // Changed allocations over records written since (or a row queued
        // before projections were recorded): "before" is not underneath any
        // more, so the old projection is released for the server's copy
        // rather than projected over, counted twice otherwise.
        superseded = before == null
            ? null
            : PaymentProjectionStore.idsOfPayload(before);
      }
      rowId = await enqueueMutation(
        companyId: companyId,
        entityId: tmpId,
        kind: MutationKind.create,
        payload: {...payload, kPaymentProjectionKey: ?record},
      );
    });
    final released = superseded;
    if (released != null) {
      await _releaseAndRefetch(companyId, released);
    }
    return SaveResult(entity: stored, outboxRowId: rowId);
  }

  Future<SaveResult<Payment>> save({
    required String companyId,
    required Payment payment,
    required bool sendEmail,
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
      final resolvedId = await resolveId(payment.id);
      if (resolvedId != payment.id) {
        // The create landed while the form was open: keep the number it
        // got (docs/after-saving.md).
        payment = payment.copyWith(
          id: resolvedId,
          number: await numberKeptOnRebind(
            draftNumber: payment.number,
            storedNumber: () async => (await db.paymentDao.getByIds(
              companyId: companyId,
              ids: [resolvedId],
            )).firstOrNull?.number,
          ),
        );
      }

      final companion = _domainToCompanion(payment, companyId, isDirty: true);
      // Never re-send allocations on an update. The server's
      // PaymentRepository::applyPayment re-applies every `invoices`/`credits`
      // entry on PUT with no dedupe, so echoing an existing payment's
      // paymentables back double-applies it against the invoice (balance and
      // paid_to_date corrupted) — or 422s outright once the payment is fully
      // applied. Allocating funds is its own flow ([apply], a separate
      // `MutationKind.applyPayment` PUT). React's edit hook deletes both keys
      // before PUT for the same reason (useSave.ts).
      final updateJson = payment.toApiJson(preserveTempId: true)
        ..remove('invoices')
        ..remove('credits');
      await db.paymentDao.upsert(companion);
      await dedupPendingMutations(
        companyId: companyId,
        entityId: payment.id,
        kind: MutationKind.update,
      );
      rowId = await enqueueMutation(
        companyId: companyId,
        entityId: payment.id,
        kind: MutationKind.update,
        payload: <String, dynamic>{
          ...updateJson,
          kPaymentSendEmailKey: sendEmail,
        },
      );
    });
    return SaveResult(entity: payment, outboxRowId: rowId);
  }

  /// Email the payment's receipt to the client — `POST /payments/bulk`
  /// `{action: 'email', ids: [id]}`, the route React and v1 use.
  ///
  /// Never a re-save with `?email_receipt=true`: the server reads that flag
  /// only while CREATING a payment (`PaymentRepository::applyPayment` gates it
  /// on `! $is_existing_payment`), so on an existing one it sent nothing — the
  /// Send Email action used to toast "Emailed" for a receipt that never went.
  /// A payment still being created is fine: the row waits behind the create
  /// and its temp id is rewritten when the create lands.
  Future<void> emailReceipt({
    required String companyId,
    required String paymentId,
  }) async {
    await enqueueMutation(
      companyId: companyId,
      entityId: paymentId,
      kind: MutationKind.emailEntity,
      payload: <String, dynamic>{'id': paymentId},
    );
  }

  /// Refund a payment. Posts `POST /payments/refund` via the outbox.
  /// [invoices] entries shape: `{invoice_id, amount}` per row.
  Future<void> refund({
    required String companyId,
    required String paymentId,
    required String date,
    required List<Map<String, dynamic>> invoices,
    required bool sendEmail,
    required bool gatewayRefund,
  }) async {
    await enqueueMutation(
      companyId: companyId,
      entityId: paymentId,
      kind: MutationKind.refundPayment,
      payload: <String, dynamic>{
        'id': paymentId,
        'date': date,
        'invoices': invoices,
        'send_email': sendEmail,
        'gateway_refund': gatewayRefund,
      },
    );
  }

  /// Apply unapplied payment funds to one or more invoices. Hits
  /// `PUT /payments/{id}` with body `{invoices: [...]}`.
  Future<void> apply({
    required String companyId,
    required String paymentId,
    required List<Map<String, dynamic>> allocations,
  }) async {
    await db.transaction(() async {
      final payment = (await db.paymentDao.getByIds(
        companyId: companyId,
        ids: [paymentId],
      )).firstOrNull;
      // Projected before the row is queued, so the row can keep what it
      // wrote for a take-back, as a create's does ([onOutboxRowReleased]).
      Map<String, Object?>? record;
      if (payment != null) {
        // An existing payment's paid-to-date was counted when it was created.
        await _projectSafely(
          () async => record = (await _projection.project(
            companyId: companyId,
            clientId: payment.clientId,
            invoices: allocations,
            hasCredits: false,
            newPayment: false,
            amount: Decimal.zero,
            exchangeRate: parseMoney(payment.exchangeRate),
            currencyId: payment.currencyId,
          )).record,
        );
      }
      await enqueueMutation(
        companyId: companyId,
        entityId: paymentId,
        kind: MutationKind.applyPayment,
        payload: <String, dynamic>{
          'id': paymentId,
          'invoices': allocations,
          kPaymentProjectionKey: ?record,
        },
      );
    });
  }

  /// What of [payment]'s unapplied money is still free to apply: its
  /// [Payment.unapplied] less what its Apply rows still waiting to land
  /// (`pending`, `in_flight`, `unconfirmed`) allocate, never below zero.
  ///
  /// The payment's own `applied` is left to the server's copy, so offline a
  /// second Apply read the whole unapplied amount again and projected the same
  /// money onto another invoice — which the server then refused (422).
  /// `unconfirmed` counts: it may have gone through, and the server would
  /// refuse the money twice rather than the device spending it twice.
  Future<Decimal> unappliedNow({
    required String companyId,
    required Payment payment,
  }) async {
    final rows =
        await (db.select(db.outbox)..where(
              (o) =>
                  o.companyId.equals(companyId) &
                  o.entityType.equals(entityTypeName) &
                  o.entityId.equals(payment.id) &
                  o.mutationKind.equals(MutationKind.applyPayment.wireName) &
                  o.state.isIn(const ['pending', 'in_flight', 'unconfirmed']),
            ))
            .get();
    var queued = Decimal.zero;
    for (final row in rows) {
      final invoices = _decodePayload(row.payload)?['invoices'];
      if (invoices is! List) continue;
      for (final raw in invoices) {
        if (raw is Map) queued += parseMoney(raw['amount']);
      }
    }
    final free = payment.unapplied - queued;
    return free > Decimal.zero ? free : Decimal.zero;
  }

  /// Projects a create, returning what it wrote for [_takeBackSafely] — null
  /// when the projection failed and what it wrote is unknown.
  Future<Map<String, Object?>?> _projectCreate(
    String companyId,
    Payment payment,
    Map<String, dynamic> payload,
  ) async {
    final invoices = payload['invoices'];
    final credits = payload['credits'];
    Map<String, Object?>? record;
    await _projectSafely(
      () async => record = (await _projection.project(
        companyId: companyId,
        clientId: payment.clientId,
        invoices: invoices is List ? invoices : const [],
        hasCredits: credits is List && credits.isNotEmpty,
        newPayment: true,
        amount: payment.amount,
        exchangeRate: payment.exchangeRate,
        currencyId: payment.currencyId,
      )).record,
    );
    return record;
  }

  /// A projection is a convenience: a bug in it must never cost the payment
  /// its outbox row, so it is logged and the server's copy shows instead.
  Future<void> _projectSafely(Future<Object?> Function() project) async {
    try {
      await project();
    } catch (e, st) {
      _log.warning('Projecting a payment onto its invoices failed', e, st);
    }
  }

  /// Takes back the projection a replaced create [record]ed
  /// ([PaymentProjectionStore.takeBack]); false — nothing written — when it
  /// cannot be taken back exactly, or fails, or was settled already
  /// ([_kProjectionSettled]).
  Future<bool> _takeBackSafely(String companyId, Object? record) async {
    if (_isSettled(record)) return false;
    try {
      return await _projection.takeBack(companyId: companyId, record: record);
    } catch (e, st) {
      _log.warning('Taking back a payment projection failed', e, st);
      return false;
    }
  }

  /// What decides a create's projection: its client, amount, rate, currency
  /// and allocations. Two payloads with the same key project the same.
  static String _projectionKey(Map<String, dynamic> payload) {
    String allocations(Object? raw, String idKey) {
      if (raw is! List) return '';
      final parts = [
        for (final r in raw)
          if (r is Map) '${r[idKey]}=${parseMoney(r['amount'])}',
      ]..sort();
      return parts.join(',');
    }

    return [
      payload['client_id'],
      parseMoney(payload['amount']),
      parseMoney(payload['exchange_rate']),
      payload['currency_id'],
      allocations(payload['invoices'], 'invoice_id'),
      allocations(payload['credits'], 'credit_id'),
    ].join('|');
  }

  static Map<String, dynamic>? _decodePayload(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return null;
  }

  /// [tmpId]'s newest failed (`dead`) create, or null when it has none.
  Future<OutboxRow?> _failedCreateOf(String companyId, String tmpId) async {
    final dead = await db.outboxDao.deadSavesForEntity(
      companyId: companyId,
      entityType: entityTypeName,
      entityId: tmpId,
    );
    return dead
        .where((r) => r.mutationKind == MutationKind.create.wireName)
        .lastOrNull;
  }

  /// Marks a dead row's projection record once what it projected has been
  /// dealt with — taken back, or the take-back refused (written over since) —
  /// at its death, or by a re-save that got there first. Nothing takes it
  /// back again ([_takeBackSafely]): an identical payment queued since shows
  /// exactly what this one's "after" did, and a second take-back, when the
  /// dead row was later discarded, removed THAT one's projection.
  static const _kProjectionSettled = 'settled';

  static bool _isSettled(Object? record) =>
      record is Map && record[_kProjectionSettled] == true;

  /// Notes on dead row [rowId] ([payload], as stored) that its projection is
  /// settled ([_kProjectionSettled]).
  Future<void> _markSettled(int rowId, Map<String, dynamic> payload) async {
    final record = payload[kPaymentProjectionKey];
    if (record is! Map || _isSettled(record)) return;
    await db.outboxDao.replaceDeadPayload(
      id: rowId,
      payload: jsonEncode({
        ...payload,
        kPaymentProjectionKey: {...record, _kProjectionSettled: true},
      }),
    );
  }

  /// A payment row that will not be applied as queued — dead, discarded, or
  /// settled after a committed write: release what it projected and refetch
  /// those invoices and that client, so they show the server's copy again.
  ///
  /// One that never reached the server first has its projection taken back
  /// from what it recorded ([PaymentProjectionStore.takeBack]) — exact, and
  /// offline too, where the refetch fails quietly and the release alone left
  /// the invoices reading Paid with their flag cleared. Where it cannot be
  /// taken back (written over since, or nothing recorded) the release and
  /// refetch stand alone, as before.
  ///
  /// Once per row: a death takes it back and marks the record settled
  /// ([_markSettled]), in one transaction with a fresh read of the row, so
  /// a later discard — or a re-save that took it back first, in the window
  /// where the form wakes on the death before this runs — never takes back
  /// an identical payment queued since.
  @override
  Future<void> onOutboxRowReleased(OutboxRow row) async {
    if (!PaymentProjectionStore.projects(row.mutationKind)) return;
    final payload = _decodePayload(row.payload);
    if (payload == null) return;
    if (payload[kPaymentProjectionKey] != null) {
      await db.transaction(() => _takeBackOnce(row, payload));
    }
    String? paymentClientId;
    if (payload['client_id'] == null) {
      paymentClientId = (await db.paymentDao.getByIds(
        companyId: row.companyId,
        ids: [row.entityId],
      )).firstOrNull?.clientId;
    }
    await _releaseAndRefetch(
      row.companyId,
      PaymentProjectionStore.idsOfPayload(
        payload,
        paymentClientId: paymentClientId,
      ),
      exceptRowId: row.id,
    );
  }

  /// [onOutboxRowReleased]'s take-back, for a row known never to have reached
  /// the server: dead (refused — one whose outcome is unknown waits as
  /// `unconfirmed` instead), or discarded while `pending` or `dead`. Not a row
  /// settled after a committed write, nor one discarded in flight or
  /// unconfirmed. A dead row is read afresh and marked settled; a discarded
  /// one carries, as it was deleted, whether its death settled it.
  Future<void> _takeBackOnce(
    OutboxRow row,
    Map<String, dynamic> payload,
  ) async {
    final current = await db.outboxDao.byId(row.id);
    if (current != null) {
      if (current.state != 'dead') return;
      final stored = _decodePayload(current.payload);
      if (stored == null) return;
      await _takeBackSafely(row.companyId, stored[kPaymentProjectionKey]);
      await _markSettled(current.id, stored);
    } else if (row.state == 'pending' || row.state == 'dead') {
      await _takeBackSafely(row.companyId, payload[kPaymentProjectionKey]);
    }
  }

  /// Release [ids]' projection and refetch them, without waiting for the
  /// fetch and outside any drain's scope: it is not part of a row's attempt,
  /// and offline it fails quietly, leaving the released rows to the next
  /// fetch. A `tmp_` record has no server copy to fetch.
  Future<void> _releaseAndRefetch(
    String companyId,
    ProjectedIds ids, {
    int? exceptRowId,
  }) async {
    await _projection.release(
      companyId: companyId,
      invoiceIds: ids.invoiceIds,
      clientIds: ids.clientIds,
      exceptRowId: exceptRowId,
    );
    bool real(String id) => !id.startsWith('tmp_');
    RequestScope.outside(() {
      unawaited(
        _refreshRelated(
          companyId,
          invoiceIds: ids.invoiceIds.where(real),
          clientId: ids.clientIds.where(real).firstOrNull ?? '',
        ),
      );
    });
  }

  @override
  Future<void> uploadDocument({
    required String companyId,
    required String entityId,
    required UploadSource source,
  }) {
    return enqueueMutation(
      companyId: companyId,
      entityId: entityId,
      kind: MutationKind.documentUpload,
      payload: {'entity_id': entityId, ...source.toPayload()},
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
  }) => db.paymentDao.deleteById(companyId: companyId, id: id);

  @override
  BaseEntityDao<dynamic, dynamic> get localDao => db.paymentDao;

  @override
  Future<void> applyCreateResponse({
    required String companyId,
    required String tempId,
    required PaymentApi serverResponse,
  }) async {
    await applyCreateResponseTemplate(
      companyId: companyId,
      tempId: tempId,
      realId: serverResponse.id,
      companion: _apiToCompanion(serverResponse, companyId),
      upsert: db.paymentDao.upsert,
      deleteById: (id) =>
          db.paymentDao.deleteById(companyId: companyId, id: id),
    );
    await _refreshRelatedFromResponse(companyId, serverResponse);
  }

  @override
  Future<void> applyUpdateResponse({
    required String companyId,
    required PaymentApi serverResponse,
  }) async {
    await applyEchoTemplate(
      companyId: companyId,
      id: serverResponse.id,
      write: () =>
          db.paymentDao.upsert(_apiToCompanion(serverResponse, companyId)),
    );
    await _refreshRelatedFromResponse(companyId, serverResponse);
  }

  /// Force-refetch payments by id (e.g. the payment a bank-transaction match
  /// created/linked). See [refreshByIdsTemplate].
  /// Lazily hydrate a single payment into Drift on a cache miss — backs detail
  /// screens reached from the dashboard (whose rows live only in the dashboard
  /// cache, not the entity table). Deduped / negative-cached in the template.
  Future<EnsureLoadedOutcome> ensureLoaded({
    required String companyId,
    required String id,
  }) => ensureLoadedTemplate(
    companyId: companyId,
    id: id,
    fetch: (id) async => (await api.get(id)).data,
    idOf: (a) => a.id,
    toCompanion: (a) => _apiToCompanion(a, companyId),
    upsert: (byId) => db.paymentDao.upsertAllPreservingDirty(
      companyId: companyId,
      byId: byId,
    ),
  );

  @override
  Future<void> refreshByIds({
    required String companyId,
    required Iterable<String> ids,
  }) async {
    await refreshByIdsTemplate<PaymentApi, PaymentsCompanion>(
      companyId: companyId,
      ids: ids,
      fetch: (id) async => (await api.get(id)).data,
      idOf: (a) => a.id,
      toCompanion: (a) => _apiToCompanion(a, companyId),
      upsert: (byId) => db.paymentDao.upsertAllPreservingDirty(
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
    final existing = await db.paymentDao
        .watchById(companyId: companyId, id: id)
        .first;
    if (existing == null) return;
    await db.paymentDao.upsert(
      existing
          .toCompanion(true)
          .copyWith(isDeleted: const Value(true), isDirty: const Value(false)),
    );
    // Deleting/voiding a payment reverses its invoices'/credits' balance/status
    // server-side. No server response here, so source the affected ids from the
    // soft-deleted row (read above, before the write).
    final stored = _allocatedIdsFromStored(existing.paymentables);
    await _refreshRelated(
      companyId,
      invoiceIds: stored.invoiceIds,
      creditIds: stored.creditIds,
      clientId: existing.clientId,
    );
  }

  /// Fire [onRelatedEntitiesAffected] for the invoice(s), credit(s), and client
  /// carried by a payment [serverResponse]. `paymentables` are a default include
  /// (create / update / apply / refund responses all list them) and hold BOTH
  /// invoice and credit allocations (each row has `invoice_id` xor `credit_id`).
  Future<void> _refreshRelatedFromResponse(
    String companyId,
    PaymentApi serverResponse,
  ) async {
    final paymentables = serverResponse.paymentables ?? const [];
    // The payment landed: its projection on these records gives way to the
    // server's copy, which the refetch below brings. Released first — the
    // refetch writes through `upsertAllPreservingDirty`, which skips a dirty
    // row. The row being applied is still in the outbox, so it is excluded
    // from what still holds a projection.
    try {
      await _projection.release(
        companyId: companyId,
        invoiceIds: paymentables.map((p) => p.invoiceId),
        clientIds: [serverResponse.clientId],
        exceptRowId: RequestScope.current?.sourceRowId,
      );
    } catch (e) {
      _log.warning('Releasing the payment projection failed: $e');
    }
    return _refreshRelated(
      companyId,
      invoiceIds: paymentables.map((p) => p.invoiceId),
      creditIds: paymentables.map((p) => p.creditId),
      clientId: serverResponse.clientId,
    );
  }

  Future<void> _refreshRelated(
    String companyId, {
    required Iterable<String> invoiceIds,
    Iterable<String> creditIds = const [],
    required String clientId,
  }) async {
    final cb = onRelatedEntitiesAffected;
    if (cb == null) return;
    final invIds = invoiceIds.where((id) => id.isNotEmpty).toSet();
    final credIds = creditIds.where((id) => id.isNotEmpty).toSet();
    final cliId = clientId.trim();
    if (invIds.isEmpty && credIds.isEmpty && cliId.isEmpty) return;
    try {
      await cb(companyId, {
        if (invIds.isNotEmpty) EntityType.invoice: invIds,
        if (credIds.isNotEmpty) EntityType.credit: credIds,
        if (cliId.isNotEmpty) EntityType.client: {cliId},
      });
    } catch (e) {
      _log.warning('onRelatedEntitiesAffected failed: $e');
    }
  }

  /// Invoice + credit ids from a payment row's stored `paymentables` JSON column
  /// (encoded by [_apiToCompanion]); used on delete/void where there is no server
  /// response to read.
  ({Set<String> invoiceIds, Set<String> creditIds}) _allocatedIdsFromStored(
    String? paymentablesJson,
  ) {
    const empty = (invoiceIds: <String>{}, creditIds: <String>{});
    if (paymentablesJson == null || paymentablesJson.isEmpty) return empty;
    try {
      final decoded = jsonDecode(paymentablesJson);
      if (decoded is! List) return empty;
      final rows = decoded.whereType<Map<String, dynamic>>();
      return (
        invoiceIds: {
          for (final m in rows)
            if ((m['invoice_id'] ?? '').toString().isNotEmpty)
              m['invoice_id'].toString(),
        },
        creditIds: {
          for (final m in rows)
            if ((m['credit_id'] ?? '').toString().isNotEmpty)
              m['credit_id'].toString(),
        },
      );
    } catch (e) {
      _log.warning('failed to decode stored paymentables: $e');
      return empty;
    }
  }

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
  /// A top-up, not a bundle: payments still load page-by-page through
  /// `BaseEntityApi`. Upsert-only and dirty-preserving, the cursor is never
  /// marked full, and a row older than the one already stored is dropped —
  /// see `BaseEntityRepository.applyRefreshDeltaTemplate` and `docs/sync.md`
  /// § The refresh delta tops up the browsable tables.
  Future<void> applyRefreshDelta({
    required String companyId,
    required List<PaymentApi> bundle,
  }) => applyRefreshDeltaTemplate<PaymentApi, PaymentsCompanion>(
    companyId: companyId,
    bundle: bundle,
    idOf: (a) => a.id,
    updatedAtOf: (a) => a.updatedAt,
    toCompanion: (a) => _apiToCompanion(a, companyId),
    upsert: (byId) => db.paymentDao.upsertAllPreservingDirty(
      companyId: companyId,
      byId: byId,
    ),
    storedUpdatedAt: db.paymentDao.updatedAtAmong,
  );
  PaymentsCompanion _apiToCompanion(PaymentApi a, String companyId) {
    return PaymentsCompanion.insert(
      id: a.id,
      companyId: companyId,
      number: Value(a.number),
      date: Value(a.date),
      amount: Value(moneyString(a.amount)),
      applied: Value(moneyString(a.applied)),
      refunded: Value(moneyString(a.refunded)),
      exchangeRate: Value(moneyString(a.exchangeRate)),
      statusId: Value(a.statusId),
      typeId: Value(a.typeId),
      clientId: Value(a.clientId),
      vendorId: Value(a.vendorId),
      projectId: Value(a.projectId),
      companyGatewayId: Value(a.companyGatewayId),
      gatewayTypeId: Value(a.gatewayTypeId),
      currencyId: Value(a.currencyId),
      exchangeCurrencyId: Value(a.exchangeCurrencyId),
      transactionReference: Value(a.transactionReference),
      isManual: Value(a.isManual),
      updatedAt: a.updatedAt,
      createdAt: Value(a.createdAt),
      archivedAt: a.archivedAt > 0 ? Value(a.archivedAt) : const Value(null),
      customValue1: Value(a.customValue1),
      customValue2: Value(a.customValue2),
      customValue3: Value(a.customValue3),
      customValue4: Value(a.customValue4),
      isDirty: const Value(false),
      isDeleted: Value(a.isDeleted),
      paymentables: a.paymentables == null
          ? const Value.absent()
          : Value(jsonEncode(a.paymentables!.map((p) => p.toJson()).toList())),
      invoices: a.invoices == null
          ? const Value.absent()
          : Value(jsonEncode(a.invoices!.map((i) => i.toJson()).toList())),
      credits: a.credits == null
          ? const Value.absent()
          : Value(jsonEncode(a.credits!.map((c) => c.toJson()).toList())),
      documents: a.documents == null
          ? const Value.absent()
          : Value(jsonEncode(a.documents!.map((d) => d.toJson()).toList())),
      payload: jsonEncode(a.toJson()),
    );
  }

  PaymentsCompanion _domainToCompanion(
    Payment p,
    String companyId, {
    required bool isDirty,
  }) {
    return PaymentsCompanion.insert(
      id: p.id,
      companyId: companyId,
      number: Value(p.number),
      date: Value(p.date?.toIso() ?? ''),
      amount: Value(p.amount.toString()),
      applied: Value(p.applied.toString()),
      refunded: Value(p.refunded.toString()),
      exchangeRate: Value(p.exchangeRate.toString()),
      statusId: Value(p.statusId),
      typeId: Value(p.typeId),
      clientId: Value(p.clientId),
      vendorId: Value(p.vendorId),
      projectId: Value(p.projectId),
      companyGatewayId: Value(p.companyGatewayId),
      gatewayTypeId: Value(p.gatewayTypeId),
      currencyId: Value(p.currencyId),
      exchangeCurrencyId: Value(p.exchangeCurrencyId),
      transactionReference: Value(p.transactionReference),
      isManual: Value(p.isManual),
      updatedAt: dateToEpochSeconds(p.updatedAt),
      createdAt: Value(dateToEpochSeconds(p.createdAt)),
      archivedAt: p.archivedAt == null
          ? const Value.absent()
          : Value(dateToEpochSeconds(p.archivedAt!)),
      customValue1: Value(p.customValue1),
      customValue2: Value(p.customValue2),
      customValue3: Value(p.customValue3),
      customValue4: Value(p.customValue4),
      isDirty: Value(isDirty),
      isDeleted: Value(p.isDeleted),
      paymentables: Value(
        jsonEncode(
          p.paymentables
              .map(
                (pa) => <String, dynamic>{
                  'id': pa.id,
                  'invoice_id': pa.invoiceId,
                  'credit_id': pa.creditId,
                  'amount': pa.amount.toString(),
                  'refunded': pa.refunded.toString(),
                  'created_at': pa.createdAt,
                  'updated_at': pa.updatedAt,
                  'archived_at': pa.archivedAt,
                },
              )
              .toList(),
        ),
      ),
      invoices: Value(
        jsonEncode(
          p.invoices
              .map(
                (i) => <String, dynamic>{
                  'id': i.id,
                  'number': i.number,
                  'amount': i.amount.toString(),
                  'balance': i.balance.toString(),
                  'paid_to_date': i.paidToDate.toString(),
                  'is_deleted': i.isDeleted,
                },
              )
              .toList(),
        ),
      ),
      credits: Value(
        jsonEncode(
          p.credits
              .map(
                (c) => <String, dynamic>{
                  'id': c.id,
                  'number': c.number,
                  'amount': c.amount.toString(),
                  'balance': c.balance.toString(),
                },
              )
              .toList(),
        ),
      ),
      documents: Value(
        jsonEncode(p.documents.map((d) => d.toApi().toJson()).toList()),
      ),
      payload: jsonEncode(p.toApiJson(preserveTempId: true)),
    );
  }

  /// Decoded once per distinct row — see [decodeRow].
  Payment _fromRow(PaymentRow row) =>
      decodeRow('${row.companyId}/${row.id}', row, _decode);

  Payment _decode(PaymentRow row) {
    final json = jsonDecode(row.payload) as Map<String, dynamic>;
    // Overlay the nested-array columns onto the payload so the domain
    // factory sees the freshest data without re-parsing payload-embedded
    // arrays that may have aged behind a server-include refresh.
    final paymentables = _decodeList(row.paymentables);
    final invoices = _decodeList(row.invoices);
    final credits = _decodeList(row.credits);
    if (paymentables != null) json['paymentables'] = paymentables;
    if (invoices != null) json['invoices'] = invoices;
    if (credits != null) json['credits'] = credits;
    final api = PaymentApi.fromJson(json);
    return Payment.fromApi(api).copyWith(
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
    final row = await db.paymentDao
        .watchById(companyId: companyId, id: entityId)
        .first;
    return row == null ? null : decodeRawDocumentsColumn(row.documents);
  }

  Future<void> _writeDocuments(
    String companyId,
    String entityId,
    String json,
  ) =>
      (db.update(db.payments)..where(
            (e) => e.companyId.equals(companyId) & e.id.equals(entityId),
          ))
          .write(PaymentsCompanion(documents: Value(json)));
}

List<dynamic>? _decodeList(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is List) return decoded;
  } catch (_) {}
  return null;
}
