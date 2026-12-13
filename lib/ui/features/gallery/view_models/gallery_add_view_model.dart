import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:admin/data/models/gallery/gallery_models.dart';
import 'package:admin/data/repositories/gallery_import_repository.dart';

/// Where the Add dialog is.
enum GalleryAddStep {
  /// Says what Add does; Add starts it.
  confirm,

  /// Waiting for the server.
  adding,

  /// At least one design was added.
  added,

  /// Nothing was added, for a reason about the item (gone, withdrawn, needs
  /// a newer server).
  refused,

  /// Nothing was added; the dialog closes into the by-hand steps.
  byHand,

  /// The server's answer was lost: it may have been added.
  noAnswer,
}

/// The Add dialog's state (docs/template-gallery.md): one import by ID, and
/// what came of it.
class GalleryAddViewModel extends ChangeNotifier {
  GalleryAddViewModel({
    required this.items,
    this.set,
    required GalleryImportRepository repository,
    Iterable<String> existingNames = const [],
    required Future<void> Function(List<String> designIds) fetchDesigns,
    Future<void> Function()? refreshDesigns,
  }) : assert(set != null || items.length == 1),
       _repo = repository,
       _existing = {for (final n in existingNames) _nameKey(n)},
       _fetchDesigns = fetchDesigns,
       _refreshDesigns = refreshDesigns;

  /// The item, or the set's items (styles included).
  final List<GalleryItem> items;
  final GallerySet? set;
  final GalleryImportRepository _repo;
  final Set<String> _existing;
  final Future<void> Function(List<String> designIds) _fetchDesigns;
  final Future<void> Function()? _refreshDesigns;

  GalleryAddStep _step = GalleryAddStep.confirm;
  GalleryAddStep get step => _step;

  GalleryImportOutcome? _outcome;

  /// The server's answer, once there is one.
  GalleryImportOutcome? get outcome => _outcome;

  GalleryNotSentReason? _notSent;

  /// Why the last Add didn't go out; Add again is safe.
  GalleryNotSentReason? get notSent => _notSent;

  /// The new designs being fetched into the local store, once added.
  Future<void>? designsFetched;

  bool _disposed = false;

  /// What the import sends: the set's ID, or the item's.
  String get importId => set?.id ?? items.single.id;

  /// The items the server adds: designs and templates.
  List<GalleryItem> get designs => [
    for (final i in items)
      if (i.isPdf) i,
  ];

  /// The email and portal styles, which are added from their own pages.
  List<GalleryItem> get styles => [
    for (final i in items)
      if (i.kind == GalleryKind.emailStyle || i.kind == GalleryKind.portalStyle)
        i,
  ];

  /// The designs this company already has a design named like (the server
  /// adds them as "Name 2").
  List<String> get nameClashes => [
    for (final d in designs)
      if (_existing.contains(_nameKey(d.name))) d.name,
  ];

  GalleryByHandReason? get byHandReason => switch (_outcome) {
    GalleryImportByHand(:final reason) => reason,
    _ => null,
  };

  /// The gallery item [id], to name a result.
  GalleryItem? itemOf(String id) {
    for (final i in items) {
      if (i.id == id) return i;
    }
    return null;
  }

  Future<void> add() async {
    if (_step == GalleryAddStep.adding) return;
    _step = GalleryAddStep.adding;
    _notSent = null;
    _notify();
    final outcome = await _repo.add(importId);
    if (_disposed) return;
    _outcome = outcome;
    switch (outcome) {
      case GalleryImportAdded():
        _step = GalleryAddStep.added;
        designsFetched = _fetch([for (final r in outcome.added) r.designId]);
      case GalleryImportRefused():
        _step = GalleryAddStep.refused;
      case GalleryImportByHand():
        _step = GalleryAddStep.byHand;
      case GalleryImportNoAnswer():
        _step = GalleryAddStep.noAnswer;
        // Custom Designs shows a copy that did land once this is in.
        final refresh = _refreshDesigns;
        if (refresh != null) designsFetched = _quietly(refresh);
      case GalleryImportNotSent(:final reason):
        _step = GalleryAddStep.confirm;
        _notSent = reason;
    }
    _notify();
  }

  /// Fetches the new designs, so the pickers and Custom Designs list them
  /// at once rather than after the next refresh. A failure is left to the
  /// next refresh: the designs are on the server either way.
  Future<void> _fetch(List<String> ids) =>
      ids.isEmpty ? Future.value() : _quietly(() => _fetchDesigns(ids));

  static Future<void> _quietly(Future<void> Function() work) async {
    try {
      await work();
    } catch (_) {
      // Best effort: the next refresh brings them.
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

String _nameKey(String name) => name.trim().toLowerCase();
