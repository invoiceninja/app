import 'package:admin/data/db/app_database.dart';
import 'package:admin/domain/entity_registry.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/sync/mutation.dart';

/// Looks up a translation key, with `:placeholder` params.
typedef FailedRecordTr =
    String Function(String key, [Map<String, String>? params]);

/// What the user calls the record a failed change was for — "Invoice 0042",
/// "Client Acme", or, for a new billing document whose number the server
/// assigns, "Invoice for Acme" — or null when nothing names it. The one place
/// a sync failure's notice names its record: the shell's toast and modal
/// (`SyncEventListener`) and an open form's late failure
/// (docs/sync.md § A failure names its record, once).
///
/// The stored record comes first: a status verb's payload is only its id,
/// and a save's may predate a rename. [payloadLabel] (the row's own
/// `number` / `name`, `SyncRepository.recordLabelOf`) answers for a record
/// the device does not hold.
Future<String?> failedRecordLabel({
  required AppDatabase db,
  required EntityRegistry registry,
  required FailedRecordTr tr,
  required EntityType type,
  required String companyId,
  required String entityId,
  String? payloadLabel,
}) async {
  final wireName = registry[type]?.wireName;
  if (wireName == null) return null;
  final noun = tr(wireName);
  _Identity identity;
  try {
    identity = await _identityOf(db, type, companyId, entityId);
  } catch (_) {
    identity = const _Identity();
  }
  final own = identity.label?.trim() ?? '';
  if (own.isNotEmpty) return '$noun $own';
  final party = identity.party?.trim() ?? '';
  if (party.isNotEmpty) {
    return tr('record_for_party', {'record': noun, 'party': party});
  }
  final hint = payloadLabel?.trim() ?? '';
  if (hint.isNotEmpty) return '$noun $hint';
  return null;
}

/// The title of a sync failure's notice: "Mark Sent failed · Invoice 0042"
/// for a refused status verb or lifecycle change ([kLocallyProjectedKinds]),
/// else "Could not save Invoice 0042"; without a [record], the same without
/// it.
String failedChangeTitle(
  FailedRecordTr tr, {
  required MutationKind? kind,
  required String? record,
}) {
  final verb = kind == null ? null : _verbKeys[kind];
  if (verb != null) {
    return record == null
        ? tr('action_failed', {'action': tr(verb)})
        : tr('action_failed_record', {'action': tr(verb), 'record': record});
  }
  return record == null
      ? tr('could_not_save')
      : tr('could_not_save_record', {'record': record});
}

/// The label of each [kLocallyProjectedKinds] verb, as its button reads.
const Map<MutationKind, String> _verbKeys = {
  MutationKind.archive: 'archive',
  MutationKind.restore: 'restore',
  MutationKind.delete: 'delete',
  MutationKind.markSent: 'mark_sent',
  MutationKind.markPaid: 'mark_paid',
  MutationKind.cancelEntity: 'cancel_invoice',
  MutationKind.approve: 'approve',
};

class _Identity {
  const _Identity({this.label, this.party});

  /// The record's own number or name.
  final String? label;

  /// Its client's (or vendor's) name, for a record with no number yet.
  final String? party;
}

Future<_Identity> _identityOf(
  AppDatabase db,
  EntityType type,
  String companyId,
  String id,
) async {
  final ids = [id];
  Future<_Identity> billing(
    String? number,
    String? clientId, [
    String? vendorId,
  ]) async {
    if (number != null && number.trim().isNotEmpty) {
      return _Identity(label: number);
    }
    return _Identity(
      party: await _partyName(db, companyId, clientId, vendorId),
    );
  }

  switch (type) {
    case EntityType.invoice:
      final r = (await db.invoiceDao.getByIds(
        companyId: companyId,
        ids: ids,
      )).firstOrNull;
      return r == null ? const _Identity() : billing(r.number, r.clientId);
    case EntityType.quote:
      final r = (await db.quoteDao.getByIds(
        companyId: companyId,
        ids: ids,
      )).firstOrNull;
      return r == null ? const _Identity() : billing(r.number, r.clientId);
    case EntityType.credit:
      final r = (await db.creditDao.getByIds(
        companyId: companyId,
        ids: ids,
      )).firstOrNull;
      return r == null ? const _Identity() : billing(r.number, r.clientId);
    case EntityType.recurringInvoice:
      final r = (await db.recurringInvoiceDao.getByIds(
        companyId: companyId,
        ids: ids,
      )).firstOrNull;
      return r == null ? const _Identity() : billing(r.number, r.clientId);
    case EntityType.purchaseOrder:
      final r = (await db.purchaseOrderDao.getByIds(
        companyId: companyId,
        ids: ids,
      )).firstOrNull;
      return r == null
          ? const _Identity()
          : billing(r.number, r.clientId, r.vendorId);
    case EntityType.payment:
      final r = (await db.paymentDao.getByIds(
        companyId: companyId,
        ids: ids,
      )).firstOrNull;
      return r == null
          ? const _Identity()
          : billing(r.number, r.clientId, r.vendorId);
    case EntityType.client:
      final r = (await db.clientDao.getByIds(
        companyId: companyId,
        ids: ids,
      )).firstOrNull;
      return _Identity(label: _named(r?.displayName, r?.name));
    case EntityType.vendor:
      final r = (await db.vendorDao.getByIds(
        companyId: companyId,
        ids: ids,
      )).firstOrNull;
      return _Identity(label: _named(r?.displayName, r?.name));
    case EntityType.project:
      final r = (await db.projectDao.getByIds(
        companyId: companyId,
        ids: ids,
      )).firstOrNull;
      return _Identity(label: r?.name);
    case EntityType.product:
      final r = (await db.productDao.getByIds(
        companyId: companyId,
        ids: ids,
      )).firstOrNull;
      return _Identity(label: r?.productKey);
    default:
      return const _Identity();
  }
}

String? _named(String? displayName, String? name) =>
    (displayName ?? '').trim().isNotEmpty ? displayName : name;

Future<String?> _partyName(
  AppDatabase db,
  String companyId,
  String? clientId,
  String? vendorId,
) async {
  if (clientId != null && clientId.isNotEmpty) {
    final c = (await db.clientDao.getByIds(
      companyId: companyId,
      ids: [clientId],
    )).firstOrNull;
    final name = _named(c?.displayName, c?.name);
    if ((name ?? '').trim().isNotEmpty) return name;
  }
  if (vendorId != null && vendorId.isNotEmpty) {
    final v = (await db.vendorDao.getByIds(
      companyId: companyId,
      ids: [vendorId],
    )).firstOrNull;
    return _named(v?.displayName, v?.name);
  }
  return null;
}
