import 'dart:convert';

import 'package:crypto/crypto.dart';

/// The record types the device's own search (Spotlight) lists
/// (docs/system-search.md § What goes in). Nothing else is ever indexed:
/// never tasks, expenses, payments, products, recurring invoices or
/// documents.
enum SystemSearchKind {
  client('client', 5000),
  vendor('vendor', 5000),
  invoice('invoice', 2000),
  quote('quote', 2000),
  credit('credit', 2000),
  purchaseOrder('purchase_order', 2000),
  project('project', 1000);

  const SystemSearchKind(this.word, this.capPerCompany);

  /// The entity's registry name, its translation key (the type word in a
  /// result's line), and the last segment of its index domain.
  final String word;

  /// The newest this many records of one company (by `updated_at`).
  final int capPerCompany;

  /// The billing documents, whose title is a number.
  bool get isBillingDoc => switch (this) {
    invoice || quote || credit || purchaseOrder => true,
    client || vendor || project => false,
  };
}

/// At most this many items on the device in all, the oldest dropped first.
const int kSystemSearchDeviceCap = 20000;

/// One row as the source reads it: only the columns an item is built from
/// (docs/system-search.md § What goes in). Never an amount, a note, an email
/// field, a phone number or an address.
class SystemSearchRow {
  const SystemSearchRow({
    required this.kind,
    required this.companyId,
    required this.id,
    this.name = '',
    this.displayName = '',
    this.number = '',
    this.partyName = '',
    this.partyDisplayName = '',
    this.partyNumber = '',
    this.date = '',
    this.poNumber = '',
    this.archived = false,
    this.deleted = false,
    this.updatedAt = 0,
  });

  final SystemSearchKind kind;
  final String companyId;
  final String id;

  /// A client's, vendor's or project's own name.
  final String name;

  /// A client's or vendor's display name (which the server may have taken
  /// from a contact's name, or email).
  final String displayName;

  final String number;

  /// A billing document's client (a purchase order's vendor), or a
  /// project's client: their name, display name and number.
  final String partyName;
  final String partyDisplayName;
  final String partyNumber;

  /// A billing document's date, ISO `yyyy-MM-dd`.
  final String date;

  /// An invoice's PO number (a keyword).
  final String poNumber;

  final bool archived;
  final bool deleted;

  /// Epoch seconds, as the server stamps it.
  final int updatedAt;
}

/// One item in the device's search index.
class SystemSearchItem {
  SystemSearchItem({
    required this.id,
    required this.kind,
    required this.companyId,
    required this.title,
    required this.description,
    required this.keywords,
    required this.updatedAt,
  });

  /// The record's own link, `invoiceninja://app/<route>?company=<id>`: the
  /// item's identifier, and what a tap opens (docs/system-search.md § Opening
  /// a result).
  final String id;
  final SystemSearchKind kind;
  final String companyId;
  final String title;
  final String description;
  final List<String> keywords;

  /// Epoch seconds: the item's modification date.
  final int updatedAt;

  /// `<companyId>.<type>`: deleting the domain `<companyId>` deletes every
  /// type of that company (Core Spotlight deletes domains recursively).
  String get domain => '$companyId.${kind.word}';

  late final String _written = jsonEncode([
    id,
    domain,
    title,
    description,
    keywords,
    updatedAt,
  ]);

  /// Over everything written, so a change to any field reaches the index
  /// (contacts sync's lesson: a field left out of the hash never propagates),
  /// and keyed with the ledger's [salt], so the ledger beside the index can't
  /// confirm a guessed name.
  String hashWith(String salt) => Hmac(
    sha256,
    utf8.encode(salt),
  ).convert(utf8.encode(_written)).toString().substring(0, 24);

  /// What the channel carries to Swift (`SystemSearchCore.Item`), with its
  /// hash taken with the ledger's [salt].
  Map<String, Object> toChannel(String salt) => {
    'id': id,
    'domain': domain,
    'title': title,
    'description': description,
    'keywords': keywords,
    'updated': updatedAt,
    'hash': hashWith(salt),
  };
}

/// What the index holds for one identifier, as the ledger records it.
class SystemSearchLedgerEntry {
  const SystemSearchLedgerEntry({required this.hash, required this.indexedAt});

  final String hash;

  /// Epoch seconds.
  final int indexedAt;
}

/// What one pass sends: the items to put (new, changed, or not rewritten for
/// [kSystemSearchRefreshAfter]) and the identifiers to delete.
class SystemSearchDiff {
  const SystemSearchDiff({required this.puts, required this.deletes});

  final List<SystemSearchItem> puts;
  final List<String> deletes;

  bool get isEmpty => puts.isEmpty && deletes.isEmpty;
}

/// An item is rewritten after this long even when unchanged, so its 30-day
/// expiry never runs out while the app is in use.
const Duration kSystemSearchRefreshAfter = Duration(days: 7);

/// The puts and deletes that make the index hold exactly [items], given what
/// the [ledger] says it holds. Pure.
SystemSearchDiff diffSystemSearch({
  required List<SystemSearchItem> items,
  required Map<String, SystemSearchLedgerEntry> ledger,
  required DateTime now,
  required String salt,
}) {
  final refreshBefore =
      now.subtract(kSystemSearchRefreshAfter).millisecondsSinceEpoch ~/ 1000;
  final wanted = <String>{};
  final puts = <SystemSearchItem>[];
  for (final item in items) {
    if (!wanted.add(item.id)) continue;
    final had = ledger[item.id];
    if (had == null ||
        had.hash != item.hashWith(salt) ||
        had.indexedAt < refreshBefore) {
      puts.add(item);
    }
  }
  return SystemSearchDiff(
    puts: puts,
    deletes: [
      for (final id in ledger.keys)
        if (!wanted.contains(id)) id,
    ],
  );
}
