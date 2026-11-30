import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/invoice_status.dart';
import 'package:admin/data/models/value/money.dart';
import 'package:admin/domain/payments/payment_projection.dart';
import 'package:admin/domain/sync/mutation.dart';

/// The invoices and client a payment row's projection may have touched.
typedef ProjectedIds = ({Set<String> invoiceIds, Set<String> clientIds});

/// What [PaymentProjectionStore.project] wrote: the ids, and a [record] of
/// each record's state before and after, for [PaymentProjectionStore.takeBack]
/// — empty when it wrote nothing.
typedef Projection = ({
  Set<String> invoiceIds,
  Set<String> clientIds,
  Map<String, Object?> record,
});

/// Writes what a queued payment will do to its invoices and client, so they
/// show it at once, and lets a server copy replace it once the payment lands
/// or fails (docs/entering-a-payment.md § A payment shows its effect at once).
///
/// **A projected row is written `is_dirty`.** That is what keeps it on screen
/// while the payment waits — offline, or behind other rows — since every
/// fetch writes through `upsertAllPreservingDirty`, which skips a dirty row,
/// and it is what shows the record as not yet synced. **The flag is released
/// ([release]) before the payment's follow-up refetch is queued** — when the
/// payment lands (`PaymentRepository._refreshRelatedFromResponse`), and when
/// its row dies, is discarded or settles after a committed write
/// (`OutboxRowReleaseListener`) — so that refetch, and every later fetch,
/// writes the server's copy over the projection. A flag is released only
/// when nothing else explains it: no queued or failed change of that record
/// (`hasActiveRowsForEntity`, `hasEditRowForEntity`), and no OTHER queued
/// payment that allocates to it, whose projection it also carries. So a real
/// queued edit of the invoice is never exposed to a refetch, and a projection
/// is never left dirty with no outbox row to settle it.
///
/// Runs inside the caller's transaction, beside the enqueue.
class PaymentProjectionStore {
  PaymentProjectionStore(this.db);

  final AppDatabase db;

  static const _activeStates = ['pending', 'in_flight', 'unconfirmed'];

  /// Project a payment's [invoices] allocations (`{invoice_id, amount}` rows)
  /// onto the invoices and [clientId]'s client. [newPayment] is a create:
  /// only a new payment moves the client's paid-to-date, by
  /// [clientPaidToDateDelta] of [amount]. Returns the ids it wrote.
  ///
  /// Skipped, all of it, when the payment carries an exchange rate or a
  /// currency other than its client's; the client's part is skipped when it
  /// also applies credits (`ApplyCreditPayment` moves the client too) or when
  /// any allocated invoice was not projected. An invoice the device does not
  /// hold is skipped — there is nothing to show.
  ///
  /// The returned [Projection.record] is what [takeBack] needs to undo it; a
  /// create keeps it in its outbox row (`kPaymentProjectionKey`).
  Future<Projection> project({
    required String companyId,
    required String clientId,
    required List<Object?> invoices,
    required bool hasCredits,
    required bool newPayment,
    required Decimal amount,
    required Decimal exchangeRate,
    required String currencyId,
    // False re-projects the invoices alone ([reprojectOnto]): the client was
    // not overwritten, and its share is already on it.
    bool includeClient = true,
  }) async {
    const none = (
      invoiceIds: <String>{},
      clientIds: <String>{},
      record: <String, Object?>{},
    );
    if (exchangeRate != Decimal.zero && exchangeRate != Decimal.one) {
      return none;
    }
    final allocations = <String, Decimal>{};
    for (final raw in invoices) {
      if (raw is! Map) continue;
      final id = (raw['invoice_id'] ?? '').toString();
      final paid = parseMoney(raw['amount']);
      if (id.isEmpty || paid <= Decimal.zero) continue;
      allocations[id] = (allocations[id] ?? Decimal.zero) + paid;
    }
    final client = clientId.isEmpty
        ? null
        : (await db.clientDao.getByIds(
            companyId: companyId,
            ids: [clientId],
          )).firstOrNull;
    if (client != null && currencyId.isNotEmpty) {
      final clientCurrency = _clientCurrency(client.payload);
      if (clientCurrency.isNotEmpty && clientCurrency != currencyId) {
        return none;
      }
    }
    final rows = await db.invoiceDao.getByIds(
      companyId: companyId,
      ids: allocations.keys,
    );
    final invoiceIds = <String>{};
    final invoiceRecord = <String, Object?>{};
    var clientBalanceDelta = Decimal.zero;
    // The client carries a queued Mark Sent's step, so it is held at the
    // projection even where the deltas cancel out (a whole invoice paid):
    // the Mark Sent's landing would otherwise refetch the client mid-way,
    // owing an invoice the payment has not paid yet.
    var holdClient = false;
    for (final row in rows) {
      // An invoice of another client is the server's to judge.
      if (row.isDeleted || (clientId.isNotEmpty && row.clientId != clientId)) {
        continue;
      }
      final before = _stateOf(row);
      final queuedMarkSent =
          includeClient &&
          row.statusId == InvoiceStatus.sent.wireId &&
          await _sentByQueuedMarkSent(companyId, row.id);
      final projected = projectInvoicePayment(
        before,
        allocations[row.id]!,
        localDraftEdit: queuedMarkSent
            ? await db.outboxDao.hasEditRowForEntity(
                companyId: companyId,
                entityType: 'invoice',
                entityId: row.id,
              )
            : row.isDirty,
        sentByQueuedMarkSent: queuedMarkSent,
      );
      if (projected == null) continue;
      if (!await _writeInvoice(row, projected.invoice)) continue;
      holdClient |= queuedMarkSent;
      clientBalanceDelta += projected.clientBalanceDelta;
      invoiceIds.add(row.id);
      invoiceRecord[row.id] = {
        'before': _stateToJson(before),
        'after': _stateToJson(projected.invoice),
        'dirty': row.isDirty,
      };
    }
    final clientIds = <String>{};
    Map<String, Object?>? clientRecord;
    // The client's balance is the sum of what came off each invoice: with
    // one left to the server, the sum here would be wrong.
    final everyInvoice = invoiceIds.length == allocations.length;
    if (includeClient &&
        client != null &&
        everyInvoice &&
        !hasCredits &&
        !client.isDeleted) {
      final paidDelta = newPayment
          ? clientPaidToDateDelta(
              amount: amount,
              invoicesTotal: allocations.values.fold(
                Decimal.zero,
                (a, b) => a + b,
              ),
            )
          : Decimal.zero;
      if (clientBalanceDelta != Decimal.zero ||
          paidDelta != Decimal.zero ||
          holdClient) {
        final written = await _writeClient(
          client,
          clientBalanceDelta,
          paidDelta,
        );
        if (written != null) {
          clientIds.add(client.id);
          clientRecord = {
            'id': client.id,
            'balance': clientBalanceDelta.toString(),
            'paid_to_date': paidDelta.toString(),
            'after_balance': written.balance.toString(),
            'after_paid_to_date': written.paidToDate.toString(),
            'dirty': client.isDirty,
          };
        }
      }
    }
    return (
      invoiceIds: invoiceIds,
      clientIds: clientIds,
      record: <String, Object?>{
        if (invoiceRecord.isNotEmpty) 'invoices': invoiceRecord,
        'client': ?clientRecord,
      },
    );
  }

  /// Takes back a projection [project] wrote, from its record: each invoice
  /// gets its money fields from before, and the client loses the deltas — so
  /// a re-save of a queued create with other allocations can project the new
  /// ones exactly, offline too, where no server copy can stand in
  /// (docs/entering-a-payment.md § A payment shows its effect at once).
  ///
  /// All or nothing, and only while every record still shows exactly what
  /// the projection left: anything written over it since (a server copy,
  /// another payment, a status verb, an edit of the amount) means "before"
  /// is no longer what lies underneath, so nothing is touched. Returns
  /// whether it took the projection back. Each record gets its flag from
  /// before back, or stays dirty while a change of its own is queued.
  Future<bool> takeBack({
    required String companyId,
    required Object? record,
  }) async {
    final parsed = _parseRecord(record);
    if (parsed == null) return false;
    final invoices = parsed.invoices;
    final rawClient = parsed.client;

    // Check everything before writing anything: a partial take-back would
    // leave some records without the payment and others with it twice.
    final rows = await _invoiceRows(companyId, invoices.keys);
    for (final e in invoices.entries) {
      final row = rows[e.key];
      if (row == null || _stateOf(row) != e.value.after) return false;
    }
    ClientRow? client;
    if (rawClient != null) {
      client = await _clientShowing(
        companyId,
        rawClient,
        balance: parseMoney(rawClient['after_balance']),
        paidToDate: parseMoney(rawClient['after_paid_to_date']),
      );
      if (client == null) return false;
    }

    for (final e in invoices.entries) {
      await _writeInvoice(
        rows[e.key]!,
        e.value.before,
        isDirty:
            e.value.dirty || await _changeQueued(companyId, 'invoice', e.key),
      );
    }
    if (client != null && rawClient != null) {
      await _writeClient(
        client,
        -parseMoney(rawClient['balance']),
        -parseMoney(rawClient['paid_to_date']),
        isDirty:
            rawClient['dirty'] == true ||
            await _changeQueued(companyId, 'client', client.id),
      );
    }
    return true;
  }

  /// Whether every record a projection [record]ed shows exactly what it
  /// showed before the projection — taken back already ([takeBack], when its
  /// row died), or a server copy that never had the payment. False when the
  /// record does not decode, or anything shows something else: the
  /// projection, or what was written over it since.
  Future<bool> isTakenBack({
    required String companyId,
    required Object? record,
  }) async {
    final parsed = _parseRecord(record);
    if (parsed == null) return false;
    final rows = await _invoiceRows(companyId, parsed.invoices.keys);
    for (final e in parsed.invoices.entries) {
      final row = rows[e.key];
      if (row == null || _stateOf(row) != e.value.before) return false;
    }
    final rawClient = parsed.client;
    return rawClient == null ||
        await _clientShowing(
              companyId,
              rawClient,
              balance:
                  parseMoney(rawClient['after_balance']) -
                  parseMoney(rawClient['balance']),
              paidToDate:
                  parseMoney(rawClient['after_paid_to_date']) -
                  parseMoney(rawClient['paid_to_date']),
            ) !=
            null;
  }

  /// [record]'s invoices (each one's state before and after, and its flag
  /// from before) and its client entry, or null when it does not decode.
  static ({
    Map<
      String,
      ({InvoicePaymentState before, InvoicePaymentState after, bool dirty})
    >
    invoices,
    Map<Object?, Object?>? client,
  })?
  _parseRecord(Object? record) {
    if (record is! Map) return null;
    final rawInvoices = record['invoices'] ?? const <String, Object?>{};
    final rawClient = record['client'];
    if (rawInvoices is! Map || (rawClient != null && rawClient is! Map)) {
      return null;
    }
    final invoices =
        <
          String,
          ({InvoicePaymentState before, InvoicePaymentState after, bool dirty})
        >{};
    for (final e in rawInvoices.entries) {
      final v = e.value;
      final before = v is Map ? _stateFromJson(v['before']) : null;
      final after = v is Map ? _stateFromJson(v['after']) : null;
      if (before == null || after == null) return null;
      invoices[e.key.toString()] = (
        before: before,
        after: after,
        dirty: (v as Map)['dirty'] == true,
      );
    }
    return (invoices: invoices, client: rawClient as Map<Object?, Object?>?);
  }

  Future<Map<String, InvoiceRow>> _invoiceRows(
    String companyId,
    Iterable<String> ids,
  ) async => {
    for (final row in await db.invoiceDao.getByIds(
      companyId: companyId,
      ids: ids,
    ))
      row.id: row,
  };

  /// The client a projection record's [rawClient] entry names, when it shows
  /// exactly [balance] and [paidToDate]; else null.
  Future<ClientRow?> _clientShowing(
    String companyId,
    Map<Object?, Object?> rawClient, {
    required Decimal balance,
    required Decimal paidToDate,
  }) async {
    final client = (await db.clientDao.getByIds(
      companyId: companyId,
      ids: [(rawClient['id'] ?? '').toString()],
    )).firstOrNull;
    final payload = client == null ? null : _decodeObject(client.payload);
    if (client == null ||
        payload == null ||
        parseMoney(client.balance) != balance ||
        parseMoney(payload['paid_to_date']) != paidToDate) {
      return null;
    }
    return client;
  }

  /// Clear the projection flag on [invoiceIds] / [clientIds] where nothing
  /// else explains it (see the class doc). [exceptRowId] is the payment row
  /// being settled, still in the outbox while its reply is applied.
  Future<void> release({
    required String companyId,
    required Iterable<String> invoiceIds,
    required Iterable<String> clientIds,
    int? exceptRowId,
  }) async {
    final invoices = invoiceIds.where((id) => id.isNotEmpty).toSet();
    final clients = clientIds.where((id) => id.isNotEmpty).toSet();
    if (invoices.isEmpty && clients.isEmpty) return;
    await db.transaction(() async {
      final held = await _heldByQueuedPayments(companyId, exceptRowId);
      for (final id in invoices) {
        if (held.invoiceIds.contains(id)) continue;
        if (await _changeQueued(companyId, 'invoice', id)) continue;
        await db.invoiceDao.clearDirtyById(companyId: companyId, id: id);
      }
      for (final id in clients) {
        if (held.clientIds.contains(id)) continue;
        if (await _changeQueued(companyId, 'client', id)) continue;
        await db.clientDao.clearDirtyById(companyId: companyId, id: id);
      }
    });
  }

  /// The invoice and client ids a payment row's [payload] may have projected:
  /// its `invoices[].invoice_id` and `client_id`. An apply row carries no
  /// client — [paymentClientId] is the payment's.
  static ProjectedIds idsOfPayload(
    Map<String, dynamic> payload, {
    String? paymentClientId,
  }) {
    final invoices = payload['invoices'];
    final clientId = (payload['client_id'] ?? paymentClientId ?? '').toString();
    return (
      invoiceIds: {
        if (invoices is List)
          for (final raw in invoices)
            if (raw is Map && (raw['invoice_id'] ?? '').toString().isNotEmpty)
              raw['invoice_id'].toString(),
      },
      clientIds: {if (clientId.isNotEmpty) clientId},
    );
  }

  /// Whether [kind] is a payment row that projects ([PaymentRepository.create]
  /// and `apply`).
  static bool projects(String mutationKind) =>
      mutationKind == MutationKind.create.wireName ||
      mutationKind == MutationKind.applyPayment.wireName;

  Future<bool> _changeQueued(String companyId, String type, String id) async =>
      await db.outboxDao.hasActiveRowsForEntity(
        companyId: companyId,
        entityType: type,
        entityId: id,
      ) ||
      await db.outboxDao.hasEditRowForEntity(
        companyId: companyId,
        entityType: type,
        entityId: id,
      );

  /// The payment rows that allocate to invoice [invoiceId] and have not been
  /// sent — `pending`, newer than [afterRowId] — oldest first. A server copy
  /// of the invoice written under them (an earlier status verb's echo, a
  /// create response) does not include them, so each is projected onto it
  /// again ([reprojectOnto]), in queue order with the invoice's own queued
  /// verbs (`BaseEntityRepository.reapplyQueuedProjections`). Not one in
  /// flight or unconfirmed: it may already be in that copy, and a payment,
  /// unlike a verb, would be counted twice.
  Future<List<OutboxRow>> pendingRowsAllocatingTo({
    required String companyId,
    required String invoiceId,
    int? afterRowId,
  }) async {
    final rows =
        await (db.select(db.outbox)
              ..where(
                (o) =>
                    o.companyId.equals(companyId) &
                    o.entityType.equals('payment') &
                    o.state.equals('pending') &
                    o.mutationKind.isIn([
                      MutationKind.create.wireName,
                      MutationKind.applyPayment.wireName,
                    ]) &
                    (afterRowId == null
                        ? const Constant(true)
                        : o.id.isBiggerThanValue(afterRowId)),
              )
              ..orderBy([(o) => OrderingTerm.asc(o.id)]))
            .get();
    return [
      for (final row in rows)
        if (_allocationsTo(row.payload, invoiceId).isNotEmpty) row,
    ];
  }

  /// Projects payment [row]'s allocation to invoice [invoiceId] onto it
  /// again — the invoice alone, with the checks [project] made when the
  /// payment was queued (its rate, its currency against the client's, the
  /// invoice's client).
  Future<void> reprojectOnto({
    required OutboxRow row,
    required String invoiceId,
  }) async {
    final payload = _decodeObject(row.payload);
    if (payload == null) return;
    final allocations = _allocationsTo(row.payload, invoiceId);
    if (allocations.isEmpty) return;
    String clientId;
    Decimal exchangeRate;
    String currencyId;
    if (row.mutationKind == MutationKind.create.wireName) {
      clientId = (payload['client_id'] ?? '').toString();
      exchangeRate = parseMoney(payload['exchange_rate']);
      currencyId = (payload['currency_id'] ?? '').toString();
    } else {
      final payment = (await db.paymentDao.getByIds(
        companyId: row.companyId,
        ids: [row.entityId],
      )).firstOrNull;
      if (payment == null) return;
      clientId = payment.clientId;
      exchangeRate = parseMoney(payment.exchangeRate);
      currencyId = payment.currencyId;
    }
    await project(
      companyId: row.companyId,
      clientId: clientId,
      invoices: allocations,
      hasCredits: false,
      newPayment: false,
      amount: Decimal.zero,
      exchangeRate: exchangeRate,
      currencyId: currencyId,
      includeClient: false,
    );
  }

  /// Whether invoice [invoiceId] reads Sent only because a Mark Sent of it is
  /// still waiting to land, and no payment row queued after that Mark Sent
  /// allocates to it — the one that does has already projected the client's
  /// step of the Mark Sent ([projectInvoicePayment]'s `sentByQueuedMarkSent`),
  /// and a second would count the invoice's amount twice.
  Future<bool> _sentByQueuedMarkSent(String companyId, String invoiceId) async {
    final verbs = await db.outboxDao.activeProjectedRowsForEntity(
      companyId: companyId,
      entityType: 'invoice',
      entityId: invoiceId,
    );
    final markSent = verbs
        .where((r) => r.mutationKind == MutationKind.markSent.wireName)
        .lastOrNull;
    if (markSent == null) return false;
    final since =
        await (db.select(db.outbox)..where(
              (o) =>
                  o.companyId.equals(companyId) &
                  o.entityType.equals('payment') &
                  o.state.isIn(_activeStates) &
                  o.mutationKind.isIn([
                    MutationKind.create.wireName,
                    MutationKind.applyPayment.wireName,
                  ]) &
                  o.id.isBiggerThanValue(markSent.id),
            ))
            .get();
    return !since.any((r) => _allocationsTo(r.payload, invoiceId).isNotEmpty);
  }

  /// [payload]'s `invoices[]` rows for [invoiceId].
  static List<Object?> _allocationsTo(String payload, String invoiceId) {
    Object? decoded;
    try {
      decoded = jsonDecode(payload);
    } catch (_) {
      return const [];
    }
    if (decoded is! Map) return const [];
    final invoices = decoded['invoices'];
    if (invoices is! List) return const [];
    return [
      for (final raw in invoices)
        if (raw is Map && (raw['invoice_id'] ?? '').toString() == invoiceId)
          raw,
    ];
  }

  /// Whether a payment row still waiting to land has projected onto the
  /// [entityType] record [entityId] — an invoice it allocates to, or its
  /// client. Such a record's `is_dirty` is the projection's, so a release
  /// for some other reason (a status verb on the invoice dying or being
  /// discarded, `SyncRepository`) must leave it.
  Future<bool> holds({
    required String companyId,
    required String entityType,
    required String entityId,
  }) async {
    if (entityType != 'invoice' && entityType != 'client') return false;
    final held = await _heldByQueuedPayments(companyId, null);
    return entityType == 'invoice'
        ? held.invoiceIds.contains(entityId)
        : held.clientIds.contains(entityId);
  }

  /// What the payment rows still waiting to land have projected: their
  /// allocations, and their clients (an apply row's through its payment).
  Future<ProjectedIds> _heldByQueuedPayments(
    String companyId,
    int? exceptRowId,
  ) async {
    final rows =
        await (db.select(db.outbox)..where(
              (o) =>
                  o.companyId.equals(companyId) &
                  o.entityType.equals('payment') &
                  o.state.isIn(_activeStates) &
                  o.mutationKind.isIn([
                    MutationKind.create.wireName,
                    MutationKind.applyPayment.wireName,
                  ]) &
                  (exceptRowId == null
                      ? const Constant(true)
                      : o.id.equals(exceptRowId).not()),
            ))
            .get();
    final invoiceIds = <String>{};
    final clientIds = <String>{};
    final paymentIds = <String>{};
    for (final row in rows) {
      Map<String, dynamic> payload;
      try {
        payload = jsonDecode(row.payload) as Map<String, dynamic>;
      } catch (_) {
        continue;
      }
      final ids = idsOfPayload(payload);
      invoiceIds.addAll(ids.invoiceIds);
      clientIds.addAll(ids.clientIds);
      if (ids.clientIds.isEmpty) paymentIds.add(row.entityId);
    }
    if (paymentIds.isNotEmpty) {
      final payments = await db.paymentDao.getByIds(
        companyId: companyId,
        ids: paymentIds,
      );
      for (final p in payments) {
        if (p.clientId.isNotEmpty) clientIds.add(p.clientId);
      }
    }
    return (invoiceIds: invoiceIds, clientIds: clientIds);
  }

  /// Whether it wrote: a row whose payload does not decode is left alone,
  /// since the domain model is read from the payload.
  Future<bool> _writeInvoice(
    InvoiceRow row,
    InvoicePaymentState s, {
    bool isDirty = true,
  }) async {
    final payload = _decodeObject(row.payload);
    if (payload == null) return false;
    payload['status_id'] = s.statusId;
    payload['balance'] = s.balance.toString();
    payload['paid_to_date'] = s.paidToDate.toString();
    payload['partial'] = s.partial.toString();
    payload['partial_due_date'] = s.partialDueDate;
    await (db.update(db.invoices)..where(
          (t) => t.companyId.equals(row.companyId) & t.id.equals(row.id),
        ))
        .write(
          InvoicesCompanion(
            statusId: Value(s.statusId),
            balance: Value(s.balance.toString()),
            paidToDate: Value(s.paidToDate.toString()),
            partial: Value(s.partial.toString()),
            partialDueDate: Value(s.partialDueDate),
            isDirty: Value(isDirty),
            payload: Value(jsonEncode(payload)),
          ),
        );
    return true;
  }

  /// The client's new balance and paid-to-date, or null when its payload
  /// does not decode and it was left alone.
  Future<({Decimal balance, Decimal paidToDate})?> _writeClient(
    ClientRow row,
    Decimal balanceDelta,
    Decimal paidDelta, {
    bool isDirty = true,
  }) async {
    final payload = _decodeObject(row.payload);
    if (payload == null) return null;
    final balance = parseMoney(row.balance) + balanceDelta;
    final paidToDate = parseMoney(payload['paid_to_date']) + paidDelta;
    payload['balance'] = balance.toString();
    payload['paid_to_date'] = paidToDate.toString();
    await (db.update(db.clients)..where(
          (t) => t.companyId.equals(row.companyId) & t.id.equals(row.id),
        ))
        .write(
          ClientsCompanion(
            balance: Value(balance.toString()),
            isDirty: Value(isDirty),
            payload: Value(jsonEncode(payload)),
          ),
        );
    return (balance: balance, paidToDate: paidToDate);
  }

  static InvoicePaymentState _stateOf(InvoiceRow row) => InvoicePaymentState(
    statusId: row.statusId,
    amount: parseMoney(row.amount),
    balance: parseMoney(row.balance),
    paidToDate: parseMoney(row.paidToDate),
    partial: parseMoney(row.partial),
    partialDueDate: row.partialDueDate,
  );

  static Map<String, Object?> _stateToJson(InvoicePaymentState s) => {
    'status_id': s.statusId,
    'amount': s.amount.toString(),
    'balance': s.balance.toString(),
    'paid_to_date': s.paidToDate.toString(),
    'partial': s.partial.toString(),
    'partial_due_date': s.partialDueDate,
  };

  static InvoicePaymentState? _stateFromJson(Object? json) {
    if (json is! Map) return null;
    return InvoicePaymentState(
      statusId: (json['status_id'] ?? '').toString(),
      amount: parseMoney(json['amount']),
      balance: parseMoney(json['balance']),
      paidToDate: parseMoney(json['paid_to_date']),
      partial: parseMoney(json['partial']),
      partialDueDate: (json['partial_due_date'] ?? '').toString(),
    );
  }

  static Map<String, dynamic>? _decodeObject(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return null;
  }

  /// The client's currency as the server stores it: a cascade setting
  /// (`settings.currency_id`), the top-level field only as a fallback.
  static String _clientCurrency(String payload) {
    final json = _decodeObject(payload);
    final settings = json?['settings'];
    final fromSettings = settings is Map
        ? (settings['currency_id'] ?? '').toString()
        : '';
    return fromSettings.isNotEmpty
        ? fromSettings
        : (json?['currency_id'] ?? '').toString();
  }
}
