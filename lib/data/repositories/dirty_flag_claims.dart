import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/repositories/payment_projection_store.dart';

/// Whether something other than the row being settled still explains the
/// `is_dirty` flag of the [entityType] record [entityId] — so the flag must
/// stay, or the next server copy (a page fetch, the `/refresh` delta, both of
/// which read the flag and nothing else) would be written over it:
///
/// * another change of the record still waiting to land — pending, in
///   flight or unconfirmed ([OutboxDao.hasActiveRowsForEntity]);
/// * an edit of it, failed included ([OutboxDao.hasEditRowForEntity]) — a
///   dead edit's local row is where the user's unsaved work lives, and its
///   form reopens onto it with Retry;
/// * a queued payment's projection onto this invoice or client
///   ([PaymentProjectionStore.holds]; docs/entering-a-payment.md § A payment
///   shows its effect at once).
///
/// The one rule for releasing a flag a row set when that row ends without
/// a server copy to apply: a verb that dies or is discarded
/// (`SyncRepository`), and one that lands with no record in its reply
/// (`BaseEntitySyncDispatcher`). [exceptRowId] is the row being dispatched,
/// still `in_flight`; a dead or discarded row is out of the active states, or
/// gone, already.
Future<bool> isDirtyFlagClaimed(
  AppDatabase db, {
  required String companyId,
  required String entityType,
  required String entityId,
  int? exceptRowId,
}) async =>
    await db.outboxDao.hasActiveRowsForEntity(
      companyId: companyId,
      entityType: entityType,
      entityId: entityId,
      exceptRowId: exceptRowId,
    ) ||
    await db.outboxDao.hasEditRowForEntity(
      companyId: companyId,
      entityType: entityType,
      entityId: entityId,
    ) ||
    await PaymentProjectionStore(
      db,
    ).holds(companyId: companyId, entityType: entityType, entityId: entityId);
