import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/repositories/client_repository.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/clients_api.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/domain/sync/base_entity_sync_dispatcher.dart';
import 'package:admin/domain/sync/mutation.dart';

/// The [MutationKind.logoUpload] dispatcher — a group's or a client's own
/// Company Details logo (Settings at group / client scope → Company Details →
/// Logo). Spread into the GroupSetting + Client dispatchers' `customActions`;
/// the company's own logo is an `update` row with `_action: upload_logo` on
/// `CompanySyncDispatcher`.
///
/// [upload] sends the multipart request and returns the refreshed record,
/// which the dispatcher applies like any other reply. [afterUpload], when
/// given, runs on that reply and returns the record to apply instead — the
/// client's settings restore ([restoreClientSettingsAfterLogo]).
Map<MutationKind, CustomMutationHandler<TInner>> logoUploadHandlers<TInner>({
  required Future<TInner> Function({
    required String entityId,
    required UploadSource source,
    required String idempotencyKey,
  })
  upload,
  Future<TInner> Function({
    required OutboxRow row,
    required String entityId,
    required TInner uploaded,
  })?
  afterUpload,
}) {
  return {
    MutationKind.logoUpload: ({required row, required payload}) async {
      final entityId = payload['entity_id'] as String? ?? row.entityId;
      final source = UploadSource.fromPayload(payload);
      // The logo screen queues the cropped bytes, so this only trips on a
      // malformed row — dead-letter it loudly rather than draining as a
      // silent success the user believes saved (the document upload's rule).
      if (!await source.exists()) {
        throw const ServerException(
          400,
          'The logo is no longer available on this device — upload it again.',
        );
      }
      final uploaded = await upload(
        entityId: entityId,
        source: source,
        idempotencyKey: row.idempotencyKey,
      );
      final after = afterUpload;
      if (after == null) return uploaded;
      return after(row: row, entityId: entityId, uploaded: uploaded);
    },
  };
}

/// The client's `afterUpload` for [logoUploadHandlers]: put back the settings
/// the upload reset.
///
/// `POST /clients/{id}` runs a full client update, and with no `settings` in
/// the multipart body `UpdateClientRequest` seeds `{currency_id: <company
/// currency>}` — so the reply carries the new logo and none of the client's
/// other overrides (React and admin-portal send the same request and lose
/// them; BACKEND.md H7). A `PUT` of the local row's settings plus the new logo
/// puts them back, and its reply is what gets applied. Under a key derived
/// from the row's, so each of the two requests keeps its own stable key
/// across retries.
Future<ClientApi> Function({
  required OutboxRow row,
  required String entityId,
  required ClientApi uploaded,
})
restoreClientSettingsAfterLogo(ClientsApi api, ClientRepository repo) {
  return ({required row, required entityId, required uploaded}) async {
    final logo = uploaded.settings?['company_logo'];
    if (logo is! String || logo.isEmpty) return uploaded;
    final settings = await repo.settingsWithLogo(
      companyId: row.companyId,
      id: entityId,
      companyLogo: logo,
    );
    if (settings == null) return uploaded;
    final restored = await api.update(
      id: entityId,
      payload: {'settings': settings},
      idempotencyKey: '${row.idempotencyKey}-settings',
    );
    return restored.data;
  };
}
