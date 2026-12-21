import 'package:admin/domain/system_search/system_search_item.dart';

/// The app's bundled words in the app's language (`lookupBundled`, as the
/// widgets use): the type words and the draft titles.
typedef SystemSearchTr =
    String Function(String key, [Map<String, String>? params]);

/// The longest title, description and keyword the index is given; Swift
/// bounds them again (`SystemSearchCore`).
const int kSystemSearchMaxText = 200;

/// The middle dot between the parts of a result's line.
const String kSystemSearchSeparator = ' · ';

final RegExp _emailLike = RegExp(r'[^\s<>()@]+@[^\s<>()@]+\.[^\s<>()@]+');

/// Whether [value] is or holds an email address (`Acme <a@b.co>` too). A
/// client's display name can be its contact's email (the server falls back
/// to it), and an email address never goes into the device's search.
bool looksLikeEmail(String value) => _emailLike.hasMatch(value);

/// What a client or vendor is called in the index: its display name, else its
/// name, never anything that looks like an email address; else its number;
/// else null, and the item is skipped.
String? systemSearchPartyName({
  required String displayName,
  required String name,
  required String number,
}) {
  for (final candidate in [displayName, name, number]) {
    final v = candidate.trim();
    if (v.isNotEmpty && !looksLikeEmail(v)) return v;
  }
  return null;
}

/// The digits of a document number alone (`INV-0142` → `0142`), so typing
/// the number without its prefix finds it. Null when that adds nothing.
String? numberDigits(String number) {
  final digits = number.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.isEmpty || digits == number) return null;
  return digits;
}

String _bounded(String value) {
  final v = value.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (v.length <= kSystemSearchMaxText) return v;
  return v.substring(0, kSystemSearchMaxText);
}

/// The items the index should hold for [rows], newest first, at most
/// [deviceCap] (docs/system-search.md § What goes in). Pure.
///
/// - Only rows of the companies in [companyNames] (the session's), each
///   company's newest [SystemSearchKind.capPerCompany] per type.
/// - Never a deleted record, nor a `tmp_` one (created offline, not yet
///   synced): its identifier would change.
/// - An archived record says so in its title, where a narrow row can't cut it.
/// - The company is named on the line only when there are two or more, and
///   before the date, which a narrow row truncates first.
/// - [linkFor] is the record's link (`buildEntityDeepLink`); a record without
///   one is skipped.
List<SystemSearchItem> buildSystemSearchItems({
  required Iterable<SystemSearchRow> rows,
  required Map<String, String> companyNames,
  required SystemSearchTr tr,
  required String Function(String companyId, String isoDate) formatDate,
  required String? Function(SystemSearchKind kind, String companyId, String id)
  linkFor,
  int deviceCap = kSystemSearchDeviceCap,
}) {
  final showCompany = companyNames.length >= 2;
  final grouped = <(String, SystemSearchKind), List<SystemSearchRow>>{};
  for (final row in rows) {
    if (!companyNames.containsKey(row.companyId)) continue;
    if (row.deleted) continue;
    final id = row.id.trim();
    if (id.isEmpty || id.startsWith('tmp_')) continue;
    (grouped[(row.companyId, row.kind)] ??= []).add(row);
  }
  final items = <SystemSearchItem>[];
  for (final MapEntry(key: (companyId, kind), value: list) in grouped.entries) {
    list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final company = companyNames[companyId]!.trim();
    for (final row in list.take(kind.capPerCompany)) {
      final item = _itemFor(
        row,
        company: showCompany && company.isNotEmpty ? company : null,
        tr: tr,
        formatDate: formatDate,
        linkFor: linkFor,
      );
      if (item != null) items.add(item);
    }
  }
  items.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  return items.length <= deviceCap ? items : items.sublist(0, deviceCap);
}

SystemSearchItem? _itemFor(
  SystemSearchRow row, {
  required String? company,
  required SystemSearchTr tr,
  required String Function(String companyId, String isoDate) formatDate,
  required String? Function(SystemSearchKind kind, String companyId, String id)
  linkFor,
}) {
  final link = linkFor(row.kind, row.companyId, row.id.trim());
  if (link == null) return null;
  final typeWord = tr(row.kind.word);
  final number = row.number.trim();
  String title;
  final line = <String>[];
  final keywords = <String>[];
  switch (row.kind) {
    case SystemSearchKind.client || SystemSearchKind.vendor:
      final name = systemSearchPartyName(
        displayName: row.displayName,
        name: row.name,
        number: number,
      );
      if (name == null) return null;
      title = name;
      line.add(typeWord);
      if (company != null) line.add(company);
      if (number.isNotEmpty) keywords.add(number);
    case SystemSearchKind.project:
      final name = systemSearchPartyName(
        displayName: '',
        name: row.name,
        number: number,
      );
      if (name == null) return null;
      title = name;
      line.add(typeWord);
      final client = systemSearchPartyName(
        displayName: row.partyDisplayName,
        name: row.partyName,
        number: row.partyNumber,
      );
      if (client != null) line.add(client);
      if (company != null) line.add(company);
      if (number.isNotEmpty) keywords.add(number);
    case SystemSearchKind.invoice ||
        SystemSearchKind.quote ||
        SystemSearchKind.credit ||
        SystemSearchKind.purchaseOrder:
      final party = systemSearchPartyName(
        displayName: row.partyDisplayName,
        name: row.partyName,
        number: row.partyNumber,
      );
      if (number.isNotEmpty) {
        title = '$typeWord $number';
        keywords.add(number);
        final digits = numberDigits(number);
        if (digits != null) keywords.add(digits);
      } else {
        // A draft with no number yet: told apart by its client.
        if (party == null) return null;
        title = row.kind == SystemSearchKind.purchaseOrder
            ? tr('spotlight_draft_purchase_order', {'vendor': party})
            : tr('spotlight_draft_${row.kind.word}', {'client': party});
      }
      if (party != null) line.add(party);
      if (company != null) line.add(company);
      final date = row.date.trim();
      if (date.isNotEmpty) {
        final shown = formatDate(row.companyId, date).trim();
        if (shown.isNotEmpty) line.add(shown);
      }
      if (row.kind == SystemSearchKind.invoice) {
        final po = row.poNumber.trim();
        if (po.isNotEmpty) keywords.add(po);
      }
  }
  if (row.archived) title = '$title (${tr('archived')})';
  if (line.isEmpty) line.add(typeWord);
  return SystemSearchItem(
    id: link,
    kind: row.kind,
    companyId: row.companyId,
    title: _bounded(title),
    description: _bounded(line.join(kSystemSearchSeparator)),
    keywords: [
      for (final k in keywords.map(_bounded).toSet())
        if (k.isNotEmpty && !looksLikeEmail(k)) k,
    ],
    updatedAt: row.updatedAt,
  );
}
