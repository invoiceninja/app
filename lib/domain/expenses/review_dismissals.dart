/// The review inbox's dismissed cards — "Not a pair" and "No receipt needed"
/// — as the device stores them (`DevicePrefKeys.reviewDismissals`): JSON
/// `{companyId: [cardKey, ...]}`, oldest first, at most
/// [kReviewDismissalCap] per company (docs/expense-review-inbox.md § The
/// inbox screen and its controller).
///
/// A key is the matcher's own (`pairKey`, `needsReceiptKey`), so it names a
/// transaction and an expense by id. One named by a `tmp_` id (a record
/// created offline) is read through `id_remap` once its create lands
/// ([reviewDismissalsRemapped]), as R1's kept-both pairs are.
///
/// Pure: no Flutter, no store.
library;

import 'dart:convert';

/// How many dismissals a company keeps; the oldest go first.
const int kReviewDismissalCap = 500;

/// [companyId]'s dismissed keys, oldest first.
List<String> reviewDismissalsFor(String json, String companyId) => [
  for (final e in _companyList(json, companyId))
    if (e is String && e.isNotEmpty) e,
];

/// [json] with [key] dismissed in [companyId], as the newest: a key
/// dismissed again moves to the end, and past [kReviewDismissalCap] the
/// oldest go.
String recordReviewDismissal(String json, String companyId, String key) {
  final all = _decode(json);
  final list = [
    for (final e in reviewDismissalsFor(json, companyId))
      if (e != key) e,
    key,
  ];
  all[companyId] = list.length > kReviewDismissalCap
      ? list.sublist(list.length - kReviewDismissalCap)
      : list;
  return jsonEncode(all);
}

/// [json] without [key] in [companyId] (an Undo).
String forgetReviewDismissal(String json, String companyId, String key) {
  final list = reviewDismissalsFor(json, companyId);
  if (!list.contains(key)) return json;
  final all = _decode(json);
  all[companyId] = [
    for (final e in list)
      if (e != key) e,
  ];
  return jsonEncode(all);
}

/// The `tmp_` ids [companyId]'s dismissals name.
Set<String> reviewDismissalTempIds(String json, String companyId) => {
  for (final key in reviewDismissalsFor(json, companyId))
    for (final id in idsOfCardKey(key))
      if (id.startsWith('tmp_')) id,
};

/// [companyId]'s dismissed keys with each id in [remap] (a `tmp_` id to the
/// real one its create got) read as its real id.
Set<String> reviewDismissalsRemapped(
  String json,
  String companyId,
  Map<String, String> remap,
) => {
  for (final key in reviewDismissalsFor(json, companyId))
    remapCardKey(key, remap),
};

/// The ids a card key names: `pair:<t>|<e>` → `[t, e]`, `receipt:<t>` →
/// `[t]`.
List<String> idsOfCardKey(String key) {
  final colon = key.indexOf(':');
  if (colon < 0) return const [];
  return key.substring(colon + 1).split('|');
}

/// [key] with each id in [remap] replaced.
String remapCardKey(String key, Map<String, String> remap) {
  if (remap.isEmpty) return key;
  final colon = key.indexOf(':');
  if (colon < 0) return key;
  final ids = key.substring(colon + 1).split('|');
  return '${key.substring(0, colon + 1)}'
      '${ids.map((id) => remap[id] ?? id).join('|')}';
}

Map<String, Object?> _decode(String json) {
  if (json.isEmpty) return {};
  try {
    final v = jsonDecode(json);
    return v is Map<String, Object?> ? v : {};
  } on FormatException {
    return {};
  }
}

List<Object?> _companyList(String json, String companyId) {
  final v = _decode(json)[companyId];
  return v is List ? v : const [];
}
