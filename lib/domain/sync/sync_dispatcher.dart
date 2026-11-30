import 'package:admin/data/db/app_database.dart';
import 'package:admin/domain/sync/mutation.dart';

/// Per-entity dispatcher invoked by [SyncRepository] to send one outbox row.
///
/// The dispatcher knows how to (a) translate the outbox row's payload + kind
/// into a server call, and (b) write the canonical response back through the
/// owning repository (`applyCreateResponse`, `applyUpdateResponse`, etc.).
///
/// One dispatcher per [EntityType]; registered in `EntityRegistry`.
abstract class SyncDispatcher {
  Future<void> dispatch({required OutboxRow row, required MutationKind kind});

  /// Hard-delete the local record for a discarded never-synced offline
  /// `create` (see `SyncRepository.discardOutboxRow`). Only
  /// `BaseEntitySyncDispatcher` (the CRUD path that mints `tmp_` ids) does
  /// real work here; the user / company / settings / disabled dispatchers
  /// have no offline create-with-tmp-id flow, so a ghost create can never
  /// route through them and they implement this as a no-op.
  Future<void> deleteLocalRecord({
    required String companyId,
    required String id,
  });

  /// Clear the local record's `is_dirty` flag after a non-ghost discard
  /// (the user dropped a pending/dead edit to a record that exists
  /// server-side — see `SyncRepository.discardOutboxRow`). Without this the
  /// abandoned optimistic values stay `is_dirty=true` and every refresh
  /// skips them (`upsertAllPreservingDirty`), so the discarded edit lingers
  /// forever. Like [deleteLocalRecord], only `BaseEntitySyncDispatcher` (the
  /// CRUD path) does real work; the settings-only / create-less dispatchers
  /// implement it as a no-op.
  Future<void> clearLocalDirty({required String companyId, required String id});
}

/// Optional: told when an outbox row stops being one the server will apply
/// as queued — it went dead, was discarded, or landed with nothing applied
/// after it (a committed write whose reply could not be applied). A
/// repository that wrote a local *projection* of the row's effect on OTHER
/// records (a payment's on its invoices and client) releases it here, so a
/// server copy can replace it (docs/entering-a-payment.md § A payment shows
/// its effect at once). Not a [SyncDispatcher] member, so the many fakes that
/// implement that need not change. Must not throw; the engine swallows it.
abstract interface class OutboxRowReleaseListener {
  Future<void> onOutboxRowReleased(OutboxRow row);
}
