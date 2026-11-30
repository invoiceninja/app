import 'package:flutter/foundation.dart';

import 'package:admin/ui/features/billing_shared/billing_doc_type.dart';

/// Where a cached render came from. A record screen shows the server's own
/// render of the stored document (`/download`: the signature, embedded
/// documents, the e-invoice), an editor a `live_preview` of its draft — the
/// same record can render differently through the two, so a render from one
/// is only ever a head start for the other, never the answer.
enum PdfRenderSource { record, draft }

/// One document's live PDF, as the cache files it: the company, the type,
/// the record's id and where the render came from. The delivery note is a
/// separate render of the same document, so the cache keys on it too, but
/// the view chooses it, not the caller.
@immutable
class PdfRenderKey {
  const PdfRenderKey({
    required this.companyId,
    required this.type,
    required this.id,
    this.source = PdfRenderSource.record,
  });

  final String companyId;
  final BillingDocType type;
  final String id;
  final PdfRenderSource source;

  String _slot(bool deliveryNote) =>
      '$companyId|${type.name}|$id|${deliveryNote ? 'note' : 'doc'}';

  @override
  bool operator ==(Object other) =>
      other is PdfRenderKey &&
      other.companyId == companyId &&
      other.type == type &&
      other.id == id &&
      other.source == source;

  @override
  int get hashCode => Object.hash(companyId, type, id, source);
}

/// A cached render and what it was rendered from.
class PdfRenderHit {
  PdfRenderHit._(this.bytes, this.revision, this.source, this.at);

  final Uint8List bytes;

  /// The record (the freezed value — deep `==`) the render was made of.
  final Object? revision;
  final PdfRenderSource source;
  final DateTime at;
}

/// The last few PDF renders of billing documents, so a record opened again —
/// `J` / `K` back and forth, the editor over its own record, the record again
/// after the editor — shows its PDF in the first frame instead of a spinner
/// in front of a server render (docs/pdf-preview-refresh.md § A reopened
/// document shows its last render at once).
///
/// **A head start, not a source of truth.** A hit is shown at once and, as a
/// rule, refreshed quietly over it, exactly as a `contentRevision` change
/// does: a render can be out of date with no change to its record (a new
/// company logo, a design edited on the server), and the next open must show
/// that. The one exception is a render seconds old — [freshFor], 30 s — of
/// the same [PdfRenderSource] and a record equal (deep freezed `==`) to the
/// one on screen: `J` / `K` back and forth reuses it without a fetch.
///
/// **Bounded twice**: at most [maxEntries] renders and [maxBytes] in all, the
/// least recently used dropped first. In memory only, and cleared when the
/// session ends or the company changes (`Services`): a PDF is the document
/// itself, and a second user on this install must not inherit one.
class PdfRenderCache {
  PdfRenderCache({
    this.maxEntries = 10,
    this.maxBytes = 32 * 1024 * 1024,
    this.freshFor = const Duration(seconds: 30),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final int maxEntries;
  final int maxBytes;
  final Duration freshFor;
  final DateTime Function() _now;

  /// Insertion-ordered: the first key is the least recently used.
  final Map<String, PdfRenderHit> _entries = <String, PdfRenderHit>{};
  final Map<String, Future<void>> _inFlight = <String, Future<void>>{};
  int _bytes = 0;
  int _generation = 0;

  @visibleForTesting
  int get length => _entries.length;

  @visibleForTesting
  int get totalBytes => _bytes;

  /// The last render of [key]'s document (either source), or null. Touches
  /// it, so the LRU keeps what is being revisited.
  PdfRenderHit? lookup(PdfRenderKey key, {required bool deliveryNote}) {
    final slot = key._slot(deliveryNote);
    final hit = _entries.remove(slot);
    if (hit == null) return null;
    _entries[slot] = hit;
    return hit;
  }

  /// Whether [hit] is the render [key] would fetch for [revision] now — the
  /// one case a view may skip its fetch.
  bool isFresh(PdfRenderHit hit, PdfRenderKey key, Object? revision) =>
      hit.source == key.source &&
      revision != null &&
      hit.revision == revision &&
      _now().difference(hit.at) < freshFor;

  /// Whether a render of [key] is cached at all.
  bool contains(PdfRenderKey key, {required bool deliveryNote}) =>
      _entries.containsKey(key._slot(deliveryNote));

  /// Files [bytes] as [key]'s render of [revision]. A render larger than
  /// [maxBytes] on its own is not kept.
  void put(
    PdfRenderKey key, {
    required bool deliveryNote,
    required Object? revision,
    required Uint8List bytes,
  }) {
    final slot = key._slot(deliveryNote);
    final old = _entries.remove(slot);
    if (old != null) _bytes -= old.bytes.lengthInBytes;
    if (bytes.lengthInBytes > maxBytes) return;
    _entries[slot] = PdfRenderHit._(bytes, revision, key.source, _now());
    _bytes += bytes.lengthInBytes;
    while (_entries.length > maxEntries || _bytes > maxBytes) {
      final first = _entries.keys.first;
      _bytes -= _entries.remove(first)!.bytes.lengthInBytes;
    }
  }

  /// Renders [key]'s document ahead of the user opening it — the record a
  /// `J` / `K` press lands on next. Does nothing when a render of it is
  /// already cached or on its way; a failure is dropped (the record screen
  /// will fetch and say so itself).
  Future<void> prefetch(
    PdfRenderKey key, {
    required Object? revision,
    required Future<Uint8List> Function() fetch,
  }) {
    final slot = key._slot(false);
    if (_entries.containsKey(slot)) return Future<void>.value();
    final running = _inFlight[slot];
    if (running != null) return running;
    final generation = _generation;
    final future = () async {
      try {
        final bytes = await fetch();
        // Signed out, or another company, while it was on the wire.
        if (generation != _generation) return;
        put(key, deliveryNote: false, revision: revision, bytes: bytes);
      } catch (_) {
        // A neighbour's render is a nicety; its own screen reports failures.
      } finally {
        if (generation == _generation) _inFlight.remove(slot)?.ignore();
      }
    }();
    _inFlight[slot] = future;
    return future;
  }

  /// Drops every render. Bumps a generation, so a prefetch still on the wire
  /// cannot put the outgoing session's document back.
  void clear() {
    _entries.clear();
    _inFlight.clear();
    _bytes = 0;
    _generation++;
  }
}

/// How a record screen renders a neighbouring record's live PDF, for
/// [PdfRenderCache.prefetch]: its key, the record it renders, and the fetch.
typedef PdfNeighbourRender = ({
  PdfRenderKey key,
  Object revision,
  Future<Uint8List> Function() fetch,
});
