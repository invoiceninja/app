/// How an editor's draft is kept on the device and read back
/// (docs/unsaved-edit-drafts.md): the record as its save sends it — the
/// wire JSON `toApiJson(preserveTempId: true)` writes and `fromApi` reads —
/// so what is kept is exactly what the form can save, and a restore can
/// compare it field by field (`carryChangedFields`).
///
/// One per entity, beside its `carryEdit` (`carry_edit_entities.dart`), which
/// reads the record through the same two functions.
class EditDraftCodec<T> {
  const EditDraftCodec({required this.toJson, required this.fromJson});

  final Map<String, dynamic> Function(T record) toJson;
  final T Function(Map<String, dynamic> json) fromJson;
}
