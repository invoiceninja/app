import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/router.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/contact.dart';
import 'package:admin/data/repositories/statics_repository.dart';
import 'package:admin/domain/columns/column_cells.dart';
import 'package:admin/domain/columns/column_factories.dart';
import 'package:admin/domain/columns/column_definition.dart';
import 'package:admin/domain/columns/custom_field_columns.dart';
import 'package:admin/domain/columns/ids/client_column_ids.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/group_name_label.dart';
import 'package:admin/ui/features/clients/widgets/overdue_clients_scope.dart';
import 'package:admin/utils/notes_html.dart';

// `kColumnFlexMinWidth` moved to `lib/ui/core/list/entity_list_constants.dart`
// so every entity's list screen can use the same value.
export 'package:admin/ui/core/list/entity_list_constants.dart'
    show kColumnFlexMinWidth;

// Id constants live in a leaf file the data layer can import without
// dragging this Widget-bearing registry (and the UI graph) along.
export 'package:admin/domain/columns/ids/client_column_ids.dart';

typedef ClientColumn = ColumnDefinition<Client>;

/// Default columns the old admin-portal exposes when the user has never
/// customized — mirrors `admin-portal/lib/ui/client/client_presenter.dart`
/// `getDefaultTableFields`. Order matters: the table renders left-to-right.
const List<String> kDefaultClientColumns = <String>[
  ClientFieldIds.number,
  ClientFieldIds.name,
  ClientFieldIds.balance,
  ClientFieldIds.paidToDate,
  ClientFieldIds.contactName,
  ClientFieldIds.contactEmail,
  ClientFieldIds.lastLoginAt,
];

/// Every column the new app knows how to render for the client list.
///
/// The ids are admin-portal's and React's, so a layout saved in either app
/// round-trips through this one. Unknown ids read from the server are not in
/// this list but are preserved in storage via `extraJson` (see UserSettings
/// DAO).
///
/// A column holding a reference shows its name, resolved locally and never
/// over the network: country, currency and language from the static catalog,
/// the group from the `group_settings` table, the classification through the
/// translation the client form's picker shows.
final List<ClientColumn> kAllClientColumns = <ClientColumn>[
  ClientColumn(
    id: ClientFieldIds.number,
    labelKey: 'number',
    width: 100,
    cellBuilder: (c, ctx) => cellLink(
      ctx,
      c.number,
      onTap: () => goEntityFullDetail(ctx, '/clients', c.id),
    ),
    valueBuilder: (c) => cellNonZeroString(c.number),
  ),
  ClientColumn(
    id: ClientFieldIds.name,
    labelKey: 'name',
    cellBuilder: (c, _) =>
        cellText(c.displayName.isNotEmpty ? c.displayName : c.name, bold: true),
    valueBuilder: (c) =>
        cellNonZeroString(c.displayName.isNotEmpty ? c.displayName : c.name),
  ),
  ClientColumn(
    id: ClientFieldIds.balance,
    labelKey: 'balance',
    width: 120,
    align: ColumnAlign.end,
    cellBuilder: clientBalanceCell,
    valueBuilder: (c) => cellMoneyValue(c.balance),
  ),
  ClientColumn(
    id: ClientFieldIds.paidToDate,
    labelKey: 'paid_to_date',
    width: 120,
    align: ColumnAlign.end,
    cellBuilder: (c, context) => cellMoney(
      c.paidToDate,
      context,
      cents: false,
      clientCurrencyId: c.currencyId,
    ),
    valueBuilder: (c) => cellMoneyValue(c.paidToDate),
  ),
  ClientColumn(
    id: ClientFieldIds.creditBalance,
    labelKey: 'credit_balance',
    width: 120,
    align: ColumnAlign.end,
    cellBuilder: (c, context) => cellMoney(
      c.creditBalance,
      context,
      cents: false,
      clientCurrencyId: c.currencyId,
    ),
    valueBuilder: (c) => cellMoneyValue(c.creditBalance),
  ),
  ClientColumn(
    id: ClientFieldIds.contactName,
    labelKey: 'contact_name',
    width: 160,
    cellBuilder: (c, _) {
      final ct = _primary(c.contacts);
      if (ct == null) return cellEmpty();
      final n = ('${ct.firstName} ${ct.lastName}').trim();
      return cellText(n);
    },
    valueBuilder: (c) {
      final ct = _primary(c.contacts);
      if (ct == null) return null;
      return cellNonZeroString(('${ct.firstName} ${ct.lastName}').trim());
    },
  ),
  ClientColumn(
    id: ClientFieldIds.contactEmail,
    labelKey: 'contact_email',
    width: 200,
    cellBuilder: (c, _) {
      final ct = _primary(c.contacts);
      return cellText(ct?.email ?? '');
    },
    valueBuilder: (c) => cellNonZeroString(_primary(c.contacts)?.email ?? ''),
  ),
  ClientColumn(
    id: ClientFieldIds.contactPhone,
    labelKey: 'contact_phone',
    width: 140,
    cellBuilder: (c, _) {
      final ct = _primary(c.contacts);
      return cellText(ct?.phone ?? '');
    },
    valueBuilder: (c) => cellNonZeroString(_primary(c.contacts)?.phone ?? ''),
  ),
  ClientColumn(
    id: ClientFieldIds.lastLoginAt,
    labelKey: 'last_login',
    width: 120,
    cellBuilder: (c, ctx) =>
        c.lastLogin == null ? cellEmpty() : cellDate(c.lastLogin!, ctx),
    valueBuilder: (c) => c.lastLogin?.toIso8601String(),
  ),
  ClientColumn(
    id: ClientFieldIds.idNumber,
    labelKey: 'id_number',
    width: 120,
    cellBuilder: (c, _) => cellText(c.idNumber),
    valueBuilder: (c) => cellNonZeroString(c.idNumber),
  ),
  ClientColumn(
    id: ClientFieldIds.vatNumber,
    labelKey: 'vat_number',
    width: 120,
    cellBuilder: (c, _) => cellText(c.vatNumber),
    valueBuilder: (c) => cellNonZeroString(c.vatNumber),
  ),
  ClientColumn(
    id: ClientFieldIds.address1,
    labelKey: 'address1',
    width: 200,
    cellBuilder: (c, _) => cellText(c.address1),
    valueBuilder: (c) => cellNonZeroString(c.address1),
  ),
  ClientColumn(
    id: ClientFieldIds.address2,
    labelKey: 'address2',
    width: 160,
    cellBuilder: (c, _) => cellText(c.address2),
    valueBuilder: (c) => cellNonZeroString(c.address2),
  ),
  ClientColumn(
    id: ClientFieldIds.city,
    labelKey: 'city',
    width: 120,
    cellBuilder: (c, _) => cellText(c.city),
    valueBuilder: (c) => cellNonZeroString(c.city),
  ),
  ClientColumn(
    id: ClientFieldIds.state,
    labelKey: 'state',
    width: 100,
    cellBuilder: (c, _) => cellText(c.state),
    valueBuilder: (c) => cellNonZeroString(c.state),
  ),
  ClientColumn(
    id: ClientFieldIds.postalCode,
    labelKey: 'postal_code',
    width: 110,
    cellBuilder: (c, _) => cellText(c.postalCode),
    valueBuilder: (c) => cellNonZeroString(c.postalCode),
  ),
  ClientColumn(
    id: ClientFieldIds.country,
    labelKey: 'country',
    width: 140,
    cellBuilder: (c, ctx) =>
        cellResolvedName(_statics(ctx).country(c.countryId)?.name),
    valueBuilder: (c) => cellNonZeroString(c.countryId),
    copiesCellName: true,
  ),
  ClientColumn(
    id: ClientFieldIds.phone,
    labelKey: 'phone',
    width: 130,
    cellBuilder: (c, _) => cellText(c.phone),
    valueBuilder: (c) => cellNonZeroString(c.phone),
  ),
  ClientColumn(
    id: ClientFieldIds.website,
    labelKey: 'website',
    width: 160,
    cellBuilder: (c, _) => cellText(c.website),
    valueBuilder: (c) => cellNonZeroString(c.website),
  ),
  // The client's OWN currency and language (`settings.currency_id` /
  // `language_id`), blank when it inherits one from its group or the company —
  // the edit form's Settings card shows the same. React's Currency column does
  // this too; its Language column falls back to the company's language, which
  // reads a group's language wrong, so it isn't followed. Payload-only, so
  // neither sorts.
  ClientColumn(
    id: ClientFieldIds.currency,
    labelKey: 'currency',
    width: 100,
    // The ISO code, as React's column and the other lists' Currency columns.
    cellBuilder: (c, ctx) =>
        cellResolvedName(_statics(ctx).currency(c.currencyId)?.code),
    valueBuilder: (c) => cellNonZeroString(c.currencyId),
    copiesCellName: true,
    sortable: false,
  ),
  ClientColumn(
    id: ClientFieldIds.language,
    labelKey: 'language',
    width: 130,
    cellBuilder: (c, ctx) =>
        cellResolvedName(_statics(ctx).language(c.languageId)?.name),
    valueBuilder: (c) => cellNonZeroString(c.languageId),
    copiesCellName: true,
    sortable: false,
  ),
  ClientColumn(
    id: ClientFieldIds.group,
    labelKey: 'group',
    width: 140,
    cellBuilder: (c, _) => c.groupSettingsId.isEmpty
        ? cellEmpty()
        : GroupNameLabel(groupId: c.groupSettingsId, link: true),
    valueBuilder: (c) => cellNonZeroString(c.groupSettingsId),
    copiesCellName: true,
  ),
  ClientColumn(
    id: ClientFieldIds.classification,
    labelKey: 'classification',
    width: 130,
    // The label the client form's Classification picker shows for the value.
    cellBuilder: (c, ctx) => cellResolvedName(
      c.classification.isEmpty ? null : ctx.tr(c.classification),
    ),
    valueBuilder: (c) => cellNonZeroString(c.classification),
    copiesCellName: true,
  ),
  ClientColumn(
    id: ClientFieldIds.publicNotes,
    labelKey: 'public_notes',
    width: 200,
    cellBuilder: (c, _) => cellNotes(c.publicNotes),
    valueBuilder: (c) => cellNonZeroString(plainTextFromHtml(c.publicNotes)),
  ),
  ClientColumn(
    id: ClientFieldIds.privateNotes,
    labelKey: 'private_notes',
    width: 200,
    cellBuilder: (c, _) => cellNotes(c.privateNotes),
    valueBuilder: (c) => cellNonZeroString(plainTextFromHtml(c.privateNotes)),
  ),
  // The company's own labels ('Region'), type-aware values and the
  // hiding of unconfigured slots are applied by
  // `decorateCustomFieldColumns` — see `custom_field_columns.dart`.
  ...customFieldColumns<Client>(
    prefix: 'client',
    ids: const [
      ClientFieldIds.custom1,
      ClientFieldIds.custom2,
      ClientFieldIds.custom3,
      ClientFieldIds.custom4,
    ],
    values: [
      (c) => c.customValue1,
      (c) => c.customValue2,
      (c) => c.customValue3,
      (c) => c.customValue4,
    ],
  ),
  colCreatedAt<Client>(ClientFieldIds.createdAt, (c) => c.createdAt),
  colUpdatedAt<Client>(
    ClientFieldIds.updatedAt,
    (c) => c.updatedAt,
    width: 110,
  ),
  colArchivedAt<Client>(ClientFieldIds.archivedAt, (c) => c.archivedAt),
  // ── Standard record metadata ──────────────────────────────────────────
  // Shared across every entity list; see `column_factories.dart`. Created /
  // archived / deleted are real Drift columns and sort; state, documents and
  // the two user columns are derived or payload-only and don't.
  colUserName<Client>(
    ClientFieldIds.assignedUserId,
    (c) => c.assignedUserId,
    labelKey: 'assigned_user',
    sortable: true,
  ),
  colEntityState<Client>(
    ClientFieldIds.entityState,
    archivedAt: (c) => c.archivedAt,
    isDeleted: (c) => c.isDeleted,
  ),
  colFlag<Client>(
    ClientFieldIds.isDeleted,
    (c) => c.isDeleted,
    labelKey: 'is_deleted',
  ),
  colDocumentsCount<Client>(
    ClientFieldIds.documents,
    (c) => c.documents.length,
  ),
  // Created by. `labelKey: 'user'` — NOT `created_by`, which is
  // "Created by :name" and would leak the raw placeholder.
  colUserName<Client>(ClientFieldIds.userId, (c) => c.userId, labelKey: 'user'),
  // Attached tags. Display-only (not a sortable Drift column).
  colTags<Client>(ClientFieldIds.tagIds, 'client', (c) => c.tagIds),
];

final Map<String, ClientColumn> clientColumnsById = {
  for (final c in kAllClientColumns) c.id: c,
};

/// Resolve a list of wire ids to renderable column definitions. Unknown ids
/// are dropped here — but never dropped from the underlying storage list.
List<ClientColumn> resolveClientColumns(List<String> ids) {
  final out = <ClientColumn>[];
  for (final id in ids) {
    final col = clientColumnsById[id];
    if (col != null) out.add(col);
  }
  return out;
}

/// The static catalog (countries, currencies, languages): loaded at sign-in
/// and read synchronously, so a cell needs no watch.
StaticsRepository _statics(BuildContext context) =>
    context.read<Services>().statics;

Contact? _primary(List<Contact> contacts) {
  if (contacts.isEmpty) return null;
  for (final ct in contacts) {
    if (ct.isPrimary) return ct;
  }
  return contacts.first;
}

/// The Clients list's Balance cell: what a client owes is the figure the list
/// is scanned for, so a balance above zero is drawn at weight 600 — and in the
/// `overdue` red when the client has a past-due invoice ([OverdueClientsScope],
/// the Overdue tab's predicate; docs/entity-lists.md § A client's balance is
/// red only when it is late). A zero keeps [cellMoney]'s dimmed dash, and a
/// negative balance (a credit) stays plain — it is not money owed. Formatting
/// is still [cellMoney]'s; only the weight and ink are added here, so no other
/// money column changes.
Widget clientBalanceCell(Client c, BuildContext context) {
  final cell = cellMoney(
    c.balance,
    context,
    cents: true,
    clientCurrencyId: c.currencyId,
  );
  if (c.balance <= Decimal.zero || cell is! MoneyCellText) return cell;
  return MoneyCellText(
    text: cell.text,
    isZero: false,
    strong: true,
    overdue: OverdueClientsScope.isOverdue(context, c.id),
  );
}
