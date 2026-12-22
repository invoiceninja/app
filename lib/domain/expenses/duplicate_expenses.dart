/// Which saved expenses a new one may duplicate (`docs/expense-duplicates.md`).
///
/// A leaf with no Flutter or Drift in it: the repository picks the
/// candidates out of the local store, and this decides which of them match
/// and in what order, so every rule is unit-testable.
///
/// Two kinds of match:
/// - **the same file**: a receipt on the new expense is one already attached
///   to a saved expense (a fingerprint this device recorded, or the same name
///   and size on a stored document);
/// - **the same details**: the same vendor, the same amount in the same
///   currency, and dates no more than [kDuplicateDayWindow] days apart.
///
/// A match is a prompt, never a block: the user keeps both, opens the other,
/// or attaches the receipt to it.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:decimal/decimal.dart';

import 'package:admin/data/models/domain/document.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/expenses/expense_split.dart';

/// How many days apart two expenses' dates may be and still match.
const int kDuplicateDayWindow = 3;

/// The most matches a prompt shows.
const int kDuplicateMaxShown = 3;

enum DuplicateReason {
  /// A file on the new expense is already attached to this one.
  sameFile,

  /// Same vendor, amount and currency, dates within [kDuplicateDayWindow].
  sameDetails,
}

class DuplicateMatch {
  const DuplicateMatch({
    required this.expense,
    required this.reason,
    this.daysApart,
  });

  final Expense expense;
  final DuplicateReason reason;

  /// Whole days between the two dates (never negative), when both have one.
  final int? daysApart;

  @override
  String toString() => 'DuplicateMatch(${expense.id}, $reason, $daysApart)';
}

/// The SHA-256 of a file's bytes, as lowercase hex — the fingerprint this
/// device records for a receipt it attached, because the server's document
/// `hash` is a random storage name, not a digest of the content.
String receiptFingerprint(Uint8List bytes) => sha256.convert(bytes).toString();

/// A file the new expense holds, as the duplicate check sees it.
class DuplicateFileProbe {
  const DuplicateFileProbe({
    required this.name,
    required this.size,
    this.fingerprint,
  });

  final String name;
  final int size;
  final String? fingerprint;
}

/// The saved expenses [candidate] may duplicate, most likely first, at most
/// [kDuplicateMaxShown].
///
/// [others] is whatever the store holds near the candidate (its own id and
/// deleted rows are skipped here, so the caller needn't). [companyCurrencyId]
/// stands in for an expense with no currency of its own. [fingerprintOwners]
/// maps a recorded fingerprint to the expense it was attached to;
/// [files] are the new expense's own files. [dismissed] holds ids the user
/// already chose to keep both with.
List<DuplicateMatch> findDuplicateExpenses({
  required Expense candidate,
  required Iterable<Expense> others,
  required String companyCurrencyId,
  List<DuplicateFileProbe> files = const [],
  Map<String, String> fingerprintOwners = const {},
  Set<String> dismissed = const {},
}) {
  final byFile = <String>{
    for (final f in files)
      if (f.fingerprint != null && fingerprintOwners[f.fingerprint] != null)
        fingerprintOwners[f.fingerprint]!,
  };
  final matches = <DuplicateMatch>[];
  for (final other in others) {
    if (other.id == candidate.id || other.isDeleted) continue;
    if (dismissed.contains(other.id)) continue;
    final days = _daysApart(candidate.date, other.date);
    // Read from the notes only once a pair matches: far cheaper to match.
    bool parts() => arePartsOfOneReceipt(candidate, other);
    if (byFile.contains(other.id) || _sharesAFile(files, other.documents)) {
      if (parts()) continue;
      matches.add(
        DuplicateMatch(
          expense: other,
          reason: DuplicateReason.sameFile,
          daysApart: days,
        ),
      );
    } else if (_sameDetails(candidate, other, companyCurrencyId, days)) {
      if (parts()) continue;
      matches.add(
        DuplicateMatch(
          expense: other,
          reason: DuplicateReason.sameDetails,
          daysApart: days,
        ),
      );
    }
  }
  matches.sort(_moreLikelyFirst);
  return matches.take(kDuplicateMaxShown).toList();
}

/// Whether [a] and [b] are two parts of one split receipt: their notes say
/// so ([SplitPartNote]), of the same receipt and split, each another part.
/// The same part twice is the receipt split twice, and a duplicate.
bool arePartsOfOneReceipt(Expense a, Expense b) {
  final pa = SplitPartNote.of(a);
  if (pa == null) return false;
  final pb = SplitPartNote.of(b);
  return pb != null &&
      pa.part != pb.part &&
      pa.count == pb.count &&
      pa.total == pb.total &&
      pa.words == pb.words;
}

/// Whether [e] has what the details check needs: a vendor, a non-zero
/// amount and a date. Until it does, no "same details" match can be made —
/// the form shows nothing while the user is still filling it in.
bool canMatchDetails(Expense e) =>
    e.vendorId.isNotEmpty && e.amount != Decimal.zero && e.date != null;

bool _sameDetails(Expense a, Expense b, String companyCurrencyId, int? days) {
  if (!canMatchDetails(a) || days == null) return false;
  if (a.vendorId != b.vendorId) return false;
  if (days > kDuplicateDayWindow) return false;
  String currency(Expense e) =>
      e.currencyId.isEmpty ? companyCurrencyId : e.currencyId;
  if (currency(a) != currency(b)) return false;
  // The amount as typed, or the total once taxes are counted: a receipt read
  // fills the total, while the saved one may hold the net with its taxes.
  return a.amount == b.amount ||
      a.grossAmount == b.grossAmount ||
      a.amount == b.grossAmount ||
      a.grossAmount == b.amount;
}

/// The same name and the same size: the server keeps a document's name and
/// byte count, which for the same file shared twice are both unchanged. A
/// zero size proves nothing.
bool _sharesAFile(List<DuplicateFileProbe> files, List<Document> documents) {
  for (final f in files) {
    if (f.size <= 0 || f.name.isEmpty) continue;
    for (final d in documents) {
      if (d.size == f.size && d.name == f.name) {
        return true;
      }
    }
  }
  return false;
}

int? _daysApart(Date? a, Date? b) {
  if (a == null || b == null) return null;
  return a.differenceInDays(b).abs();
}

int _moreLikelyFirst(DuplicateMatch a, DuplicateMatch b) {
  if (a.reason != b.reason) {
    return a.reason == DuplicateReason.sameFile ? -1 : 1;
  }
  final da = a.daysApart ?? 1 << 20;
  final db = b.daysApart ?? 1 << 20;
  if (da != db) return da.compareTo(db);
  // Newest first.
  final ad = a.expense.date;
  final bd = b.expense.date;
  if (ad != null && bd != null && ad != bd) return bd.compareTo(ad);
  return b.expense.createdAt.compareTo(a.expense.createdAt);
}

/// The name the server gives the email body it keeps with an expense the
/// expense mailbox made (`InboundMailEngine::processHtmlBodyToDocument`).
/// Nothing else on an expense says it came in by email.
const String kMailboxBodyDocumentName = 'E-Mail.html';

/// Whether [e] holds the email body the expense mailbox attaches to every
/// expense it makes: the only sign the app can read that it came in by email.
bool cameInByEmail(Expense e) =>
    e.documents.any((d) => d.name == kMailboxBodyDocumentName);

/// [e]'s files other than the mailbox's email body. Two expenses made from
/// one email each carry the same body, so it is never a reason to match, and
/// it is not the receipt a user moves.
List<Document> receiptDocumentsOf(Expense e) => [
  for (final d in e.documents)
    if (d.name != kMailboxBodyDocumentName) d,
];

/// The receipts of [e] that "Move receipt" adds to [other]: those [other]
/// does not already hold by the same name and size, the rule the matcher
/// uses ([_sharesAFile]; a zero size proves nothing). A mailbox expense
/// matched by its file usually moves none — the delete is all that is left.
List<Document> receiptsToMove(Expense e, Expense other) => [
  for (final d in receiptDocumentsOf(e))
    if (d.size <= 0 ||
        d.name.isEmpty ||
        !other.documents.any((o) => o.name == d.name && o.size == d.size))
      d,
];

/// A saved expense's own files, as the duplicate check sees them.
List<DuplicateFileProbe> fileProbesOf(Expense e) => [
  for (final d in receiptDocumentsOf(e))
    DuplicateFileProbe(name: d.name, size: d.size),
];

/// Whether [other] came before [e]: created earlier, the id breaking a tie.
/// A record not yet stamped by the server (a `tmp_` id, or no creation time)
/// is the newest there is. The flag on a pair goes on the newer one only.
bool isOlderExpense(Expense other, Expense e) {
  int stamp(Expense x) =>
      x.id.startsWith('tmp_') || x.createdAt.millisecondsSinceEpoch <= 0
      ? 1 << 62
      : x.createdAt.millisecondsSinceEpoch;
  final a = stamp(other);
  final b = stamp(e);
  if (a != b) return a < b;
  return other.id.compareTo(e.id) < 0;
}

/// The older saved expense [e] most likely duplicates, or null: the rule of
/// [findDuplicateExpenses] over [others] that came before it
/// ([isOlderExpense]), its files being its own documents. [dismissed] holds
/// the ids the user kept both with.
DuplicateMatch? olderDuplicateOf({
  required Expense e,
  required Iterable<Expense> others,
  required String companyCurrencyId,
  Set<String> dismissed = const {},
}) {
  if (e.isDeleted) return null;
  final matches = findDuplicateExpenses(
    candidate: e,
    others: others.where((o) => isOlderExpense(o, e)),
    companyCurrencyId: companyCurrencyId,
    files: fileProbesOf(e),
    dismissed: dismissed,
  );
  return matches.isEmpty ? null : matches.first;
}

/// [olderDuplicateOf] for each of [probes] over [candidates], keyed by the
/// probe's id; a probe with none is absent. For a list's loaded rows: each
/// probe is compared only with the candidates that could match it — the same
/// vendor, or a file of the same name and size — found through an index
/// built once, never with every candidate (a few hundred rows against up to
/// two thousand candidates, on the UI isolate). [dismissedFor] gives the ids
/// a probe was kept with.
Map<String, DuplicateMatch> olderDuplicatesAmong({
  required Iterable<Expense> probes,
  required List<Expense> candidates,
  required String companyCurrencyId,
  Set<String> Function(String expenseId)? dismissedFor,
}) {
  // Positions, so a probe's bucket keeps the candidates' order and ties sort
  // as they would over the whole list.
  final byVendor = <String, List<int>>{};
  final byFile = <(String, int), List<int>>{};
  for (var i = 0; i < candidates.length; i++) {
    final c = candidates[i];
    if (c.vendorId.isNotEmpty) (byVendor[c.vendorId] ??= []).add(i);
    for (final d in c.documents) {
      if (d.size > 0 && d.name.isNotEmpty) {
        (byFile[(d.name, d.size)] ??= []).add(i);
      }
    }
  }
  final out = <String, DuplicateMatch>{};
  for (final e in probes) {
    final bucket = <int>{
      if (canMatchDetails(e)) ...?byVendor[e.vendorId],
      for (final f in fileProbesOf(e))
        if (f.size > 0 && f.name.isNotEmpty) ...?byFile[(f.name, f.size)],
    };
    if (bucket.isEmpty) continue;
    final match = olderDuplicateOf(
      e: e,
      others: [for (final i in bucket.toList()..sort()) candidates[i]],
      companyCurrencyId: companyCurrencyId,
      dismissed: dismissedFor?.call(e.id) ?? const {},
    );
    if (match != null) out[e.id] = match;
  }
  return out;
}

/// Whether [e] could have an older duplicate at all: it has the details the
/// details rule needs, or a file to compare.
bool canHaveDuplicate(Expense e) =>
    !e.isDeleted &&
    (canMatchDetails(e) || fileProbesOf(e).any((f) => f.size > 0));

/// Whether "Move receipt" is offered on [e], a duplicate of [other]: [e] has
/// a receipt to move, both are on the server, and [e] is neither invoiced nor
/// linked to a bank transaction (deleting it would undo either) — nor about to
/// be: [claimedIds] are the expenses a queued bank link names
/// (`BankLinkClaims.expenseIds`), whose link has not reached the server yet.
bool moveReceiptOffered(
  Expense e,
  Expense other, {
  Set<String> claimedIds = const {},
}) =>
    receiptDocumentsOf(e).isNotEmpty &&
    !e.id.startsWith('tmp_') &&
    !other.id.startsWith('tmp_') &&
    e.invoiceId.isEmpty &&
    e.transactionId.isEmpty &&
    !claimedIds.contains(e.id) &&
    !e.isDeleted &&
    !other.isDeleted;

/// The most fingerprints, and kept-both pairs, remembered per company.
const int kDuplicateMemoryCap = 500;

/// The fingerprints recorded for [companyId] in the stored [json]
/// (`DevicePrefKeys.receiptFingerprints`), each to the expense it went to.
/// Anything unreadable reads as none.
Map<String, String> receiptFingerprintOwners(String json, String companyId) {
  final out = <String, String>{};
  for (final e in _companyList(json, companyId)) {
    if (e is List && e.length >= 2 && e[0] is String && e[1] is String) {
      out[e[0] as String] = e[1] as String;
    }
  }
  return out;
}

/// [json] with [fingerprints] recorded as attached to [expenseId] under
/// [companyId], newest last, the oldest dropped past [kDuplicateMemoryCap].
/// A fingerprint recorded before moves to the new owner.
String recordReceiptFingerprints(
  String json,
  String companyId,
  Iterable<String> fingerprints,
  String expenseId,
) {
  final all = _decode(json);
  final fresh = fingerprints.toSet();
  final kept = [
    for (final e in _companyList(json, companyId))
      if (e is List && e.isNotEmpty && !fresh.contains(e[0])) e,
    for (final f in fresh) [f, expenseId],
  ];
  all[companyId] = _capped(kept);
  return jsonEncode(all);
}

/// [json] with every owner [from] renamed [to] — a `tmp_` id once its
/// create lands.
String remapReceiptFingerprintOwner(
  String json,
  String companyId,
  String from,
  String to,
) {
  final all = _decode(json);
  final list = _companyList(json, companyId);
  if (!list.any((e) => e is List && e.length >= 2 && e[1] == from)) {
    return json;
  }
  all[companyId] = [
    for (final e in list)
      if (e is List && e.length >= 2 && e[1] == from) [e[0], to] else e,
  ];
  return jsonEncode(all);
}

/// The expenses the user kept alongside [expenseId] in [companyId].
Set<String> keptBothWith(String json, String companyId, String expenseId) {
  final out = <String>{};
  for (final e in _companyList(json, companyId)) {
    if (e is! String) continue;
    final ids = e.split('|');
    if (ids.length != 2) continue;
    if (ids[0] == expenseId) out.add(ids[1]);
    if (ids[1] == expenseId) out.add(ids[0]);
  }
  return out;
}

/// [keptBothWith] for every expense of [companyId] at once: [json] decoded a
/// single time, for a list that asks about each of its rows.
Map<String, Set<String>> keptBothIndex(String json, String companyId) {
  final out = <String, Set<String>>{};
  for (final e in _companyList(json, companyId)) {
    if (e is! String) continue;
    final ids = e.split('|');
    if (ids.length != 2) continue;
    (out[ids[0]] ??= {}).add(ids[1]);
    (out[ids[1]] ??= {}).add(ids[0]);
  }
  return out;
}

/// The `tmp_` ids in [companyId]'s kept-both pairs: expenses kept on New
/// Expense before their create landed.
Set<String> keptBothTempIds(String json, String companyId) => {
  for (final e in _companyList(json, companyId))
    if (e is String)
      for (final id in e.split('|'))
        if (id.startsWith('tmp_')) id,
};

/// [keptBothIndex] with each id in [remap] (a `tmp_` id to the real one its
/// create got) read as its real id.
Map<String, Set<String>> keptBothIndexRemapped(
  String json,
  String companyId,
  Map<String, String> remap,
) {
  final out = <String, Set<String>>{};
  for (final MapEntry(key: id, value: others) in keptBothIndex(
    json,
    companyId,
  ).entries) {
    (out[remap[id] ?? id] ??= {}).addAll({
      for (final o in others) remap[o] ?? o,
    });
  }
  return out;
}

/// [json] with [a] and [b] recorded as kept both, in either order.
String recordKeptBoth(String json, String companyId, String a, String b) {
  final pair = ([a, b]..sort()).join('|');
  final all = _decode(json);
  final list = [
    for (final e in _companyList(json, companyId))
      if (e != pair) e,
    pair,
  ];
  all[companyId] = _capped(list);
  return jsonEncode(all);
}

/// [json] with [a] and [b] no longer kept both: the Undo of a Keep both
/// that recorded them (the review inbox). As it is when they were not.
String forgetKeptBoth(String json, String companyId, String a, String b) {
  final pair = ([a, b]..sort()).join('|');
  final list = _companyList(json, companyId);
  if (!list.contains(pair)) return json;
  final all = _decode(json);
  all[companyId] = [
    for (final e in list)
      if (e != pair) e,
  ];
  return jsonEncode(all);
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

List<Object?> _capped(List<Object?> list) => list.length > kDuplicateMemoryCap
    ? list.sublist(list.length - kDuplicateMemoryCap)
    : list;
