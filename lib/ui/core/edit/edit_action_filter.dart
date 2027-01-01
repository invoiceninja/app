import 'package:admin/ui/core/detail/entity_detail_actions_row.dart';

/// Adapts a detail-screen action list for the edit/create AppBar overflow
/// bar, porting the old admin-portal `getActions` show/hide rules without
/// touching any per-entity `itemsFor` body.
///
/// Three adjustments vs. the detail surface:
///
///  * **Edit is always dropped** ([EntityActionItem.isEdit]) — pointless on
///    the screen that *is* the editor. Not the *primary* item: a sent
///    invoice's primary is Enter Payment, which the editor's menu must keep.
///  * **Pure navigation actions are always dropped.** An item flagged
///    [EntityActionItem.isNavigationOnly] (View client / View vendor) persists
///    nothing, but `EntityEditScaffold._onAction` treats any action without a
///    `saveParamFor` entry as an after-save action — so on a dirty form it
///    would save first, and in create mode create the record. See the field's
///    own doc.
///  * **On create**, lifecycle/clone actions the old app hid on a new
///    record are dropped: `clone`, the whole clone group, `archive`,
///    `restore`, `delete`. The caller supplies [isLifecycle] (a tiny
///    per-entity tear-off over the action enum). The clone *group* parent
///    is dropped as a whole — its kind should satisfy [isLifecycle] — so
///    no empty submenu is left behind.
///  * **On create**, an action that writes onto the record itself
///    ([EntityActionItem.needsSavedRecord] — Add comment, Log call) is
///    dropped on every entity: a record that does not exist yet cannot take a
///    note.
///
///  * **On create**, when the caller passes [offeredOnCreate], only the
///    actions it names are kept. The billing documents pass it: React's
///    create page offers Save alone, and a new invoice's bar drew Enter
///    Payment, Mark Sent, Mark Paid and Run Template before there was an
///    invoice to act on. PDF and Send Email stay — each saves first and then
///    runs (`dispatchAfterSaveOnCreate`), and "save and send" is what a new
///    user came to do. A group is kept or dropped whole, by its own kind.
///
///  * **On create**, [leadsOnCreate] goes first: Send Email on a billing
///    document. It is what a new one is written for, and it sat under PDF.
///    An existing record keeps the order its own page has.
///
/// On an existing record (`isCreate == false`) the full set is kept (minus
/// Edit), matching the detail screen.
///
/// **Every kept item is demoted** ([EntityActionItem.isPrimary] cleared): the
/// edit screen draws one primary, Save. Passing the flag through drew a sent
/// invoice's Enter Payment (or a task's Start) filled beside it — two accents
/// competing for the same glance.
List<EntityActionItem<A>> filterForEditScreen<A>(
  List<EntityActionItem<A>> items, {
  required bool isCreate,
  required bool Function(A kind) isLifecycle,
  bool Function(A kind)? offeredOnCreate,
  A? leadsOnCreate,
}) {
  final kept = [
    for (final item in items)
      if (!item.isEdit &&
          !item.isNavigationOnly &&
          !(isCreate && (isLifecycle(item.kind) || item.needsSavedRecord)) &&
          !(isCreate && !(offeredOnCreate?.call(item.kind) ?? true)))
        item.isPrimary ? item.copyWith(isPrimary: false) : item,
  ];
  if (!isCreate || leadsOnCreate == null) return kept;
  return [
    for (final item in kept)
      if (item.kind == leadsOnCreate) item,
    for (final item in kept)
      if (item.kind != leadsOnCreate) item,
  ];
}
