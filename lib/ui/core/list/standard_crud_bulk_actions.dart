import 'package:admin/ui/core/list/generic_list_view_model.dart';

/// Archive / Restore / Delete bulk actions — the trio every CRUD-list entity
/// exposes on the multiselect AppBar. Concat with entity-specific actions:
///
/// ```dart
/// @override
/// Iterable<BulkAction<Invoice>> get bulkActions => [
///   ...standardCrudBulkActions(
///     isArchived: isArchived,
///     isDeleted: isDeleted,
///     archive: (id) => repo.archive(companyId: companyId, id: id),
///     restore: (id) => repo.restore(companyId: companyId, id: id),
///     delete: (id) => repo.delete(companyId: companyId, id: id),
///   ),
///   BulkAction<Invoice>(id: 'email', /* ... */),
/// ];
/// ```
///
/// Delete asks "Are you sure?" ([BulkAction.confirm]) and no password: the
/// server wants none for an ordinary record, and neither does React
/// (invoiceninja/app#260). Archive asks nothing: the result toast offers
/// Undo (`EntityListScreenScaffold._onBulk`), which restores the selection.
/// Restore is the reversal, so it isn't gated at all.
///
/// [canDelete] narrows Delete's eligibility beyond "not already deleted" for
/// an entity the server refuses to delete in some state (a payment applied to
/// a deleted invoice) — an ineligible row is left out exactly like an
/// already-deleted one (not counted in the result toast), rather than queued
/// to dead-letter. The per-row menu hides Delete for such a row and its
/// dispatch explains why.
///
/// [restoresDeleted] false is for an entity the server can archive, restore
/// and delete but never bring back once deleted (a payment:
/// `PaymentRepository::restore` returns early for one, so a queued restore
/// "succeeds" and changes nothing). Restore then takes only archived rows,
/// Delete's result toast offers no Undo, and Delete asks even with **Confirm
/// actions** off.
List<BulkAction<T>> standardCrudBulkActions<T>({
  required bool Function(T) isArchived,
  required bool Function(T) isDeleted,
  required Future<void> Function(String id) archive,
  required Future<void> Function(String id) restore,
  required Future<void> Function(String id) delete,
  bool Function(T)? canDelete,
  bool restoresDeleted = true,
}) => [
  BulkAction<T>(
    id: 'archive',
    labelKey: 'archive',
    eligible: (t) => !isArchived(t) && !isDeleted(t),
    apply: archive,
  ),
  BulkAction<T>(
    id: 'restore',
    labelKey: 'restore',
    eligible: (t) => isDeleted(t) ? restoresDeleted : isArchived(t),
    apply: restore,
  ),
  BulkAction<T>(
    id: 'delete',
    labelKey: 'delete',
    eligible: (t) => !isDeleted(t) && (canDelete?.call(t) ?? true),
    apply: delete,
    confirm: true,
    confirmAlways: !restoresDeleted,
    isDestructive: true,
    undoable: restoresDeleted,
  ),
];
