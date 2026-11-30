import 'package:drift/drift.dart';

import 'package:admin/data/db/dao/_search_fold.dart';

/// Builds a case- and accent-insensitive search over one or more JSON keys dug
/// out of an entity's `payload` blob with SQLite's JSON1 `json_extract`.
///
/// [search] is bound as a `?` variable by [searchLike] — it is **never**
/// string-interpolated into the SQL text, so a `'` (or any other character) in
/// the user's search term is treated as a literal, not as SQL. The JSON keys
/// are hardcoded call-site literals, never user input, so interpolating them
/// into the path is safe.
///
/// Replaces the hand-built per-DAO helpers that concatenated the raw search
/// term straight into a `LIKE` clause in the SQL text, which both broke on
/// apostrophes and was injectable.
///
/// A payload that isn't a JSON object reads as empty: `json_extract` on one
/// throws "malformed JSON", which failed the whole list's search, not just
/// that row's match. Payloads are written by `jsonEncode`, so the same `{`
/// shape check the contacts and line-item searches use is enough (a
/// `json_valid` guard would parse every payload twice).
///
/// [precheck] puts [payloadTextMayMatch] in front; a caller that already has
/// one around this (a billing DAO's `billingPayloadMatches`) passes false.
Expression<bool> payloadJsonLike(
  String search,
  List<String> jsonKeys, {
  bool precheck = true,
}) {
  Expression<bool> likeKey(String key) => searchLike(
    CustomExpression<String>(
      "COALESCE(CASE WHEN substr(payload, 1, 1) = '{' "
      "THEN json_extract(payload, '\$.$key') END, '')",
    ),
    search,
  );

  final any = jsonKeys.map(likeKey).reduce((a, b) => a | b);
  if (!precheck) return any;
  // The whole-text pre-check first: a row whose payload holds the word
  // nowhere skips every `json_extract` (`payloadTextMayMatch`).
  return payloadTextMayMatch(
        const CustomExpression<String>('payload'),
        search,
      ) &
      any;
}
