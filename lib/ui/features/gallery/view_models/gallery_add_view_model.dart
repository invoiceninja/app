import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:admin/data/models/gallery/gallery_models.dart';
import 'package:admin/data/repositories/gallery_import_repository.dart';
import 'package:admin/domain/gallery/gallery_add.dart';
import 'package:admin/domain/gallery/gallery_presentation.dart';

/// Why Add can't run. Shown in place of the Add button, never as an error
/// after pressing it (PLAN 3h).
enum GalleryAddBlock {
  /// Only admins add templates (StoreDesignRequest).
  noPermission,

  /// A hosted plan without custom designs; the preview still works.
  proRequired,

  /// This server is older than the item's `min_version`.
  needsNewerServer,
}

enum GalleryAddPhase { loading, ready, adding, done, failed }

/// The confirm dialog for one item or a set (PLAN 3h, 3j): where it goes,
/// what it's used for, what changes, and the outcome with Undo.
class GalleryAddViewModel extends ChangeNotifier {
  GalleryAddViewModel({
    required this.items,
    required GalleryImportRepository repository,
    required this.canAdd,
    this.setId,
    this.setName,
    this.serverVersion,
  }) : _repo = repository {
    for (final item in items) {
      _selected.add(item.id);
      final main = galleryMainTarget(item);
      _useFor[item.id] = {?main};
    }
  }

  /// One item, or a set's items.
  final List<GalleryItem> items;
  final GalleryImportRepository _repo;

  /// The user may add (an admin).
  final bool canAdd;
  final String? setId;
  final String? setName;

  /// This server's version, for "This server runs 5.13.2".
  final String? serverVersion;

  GalleryAddPhase _phase = GalleryAddPhase.loading;
  String? _failure;
  Map<String, GalleryAddInfo> _info = const {};
  GalleryLevel _level = const GalleryCompanyLevel();

  /// The level [_info]'s current values describe.
  GalleryLevel? _infoLevel;
  final Set<String> _selected = {};
  final Map<String, Set<GalleryUseTarget>> _useFor = {};
  bool _restyleExisting = false;
  bool _changeOverrides = false;
  bool _turnOnAttachPdf = false;
  bool _portalAck = false;
  bool _addAnother = false;
  GalleryAddPreview? _preview;
  bool _previewFailed = false;
  List<GalleryAddItemResult> _results = const [];
  bool _undoing = false;
  bool _undone = false;
  int _generation = 0;
  bool _disposed = false;

  bool get isSet => setId != null;
  GalleryAddPhase get phase => _phase;
  String? get failure => _failure;
  GalleryLevel get level => _level;
  GalleryAddPreview? get preview => _preview;
  bool get previewFailed => _previewFailed;
  bool get restyleExisting => _restyleExisting;
  bool get changeOverrides => _changeOverrides;
  bool get turnOnAttachPdf => _turnOnAttachPdf;
  bool get portalAck => _portalAck;
  List<GalleryAddItemResult> get results => _results;
  bool get undoing => _undoing;
  bool get undone => _undone;

  GalleryAddInfo? infoOf(String id) => _info[id];

  /// What [target] uses now at the current level, or null while that
  /// level's values aren't known — never the previous level's.
  String? currentValueOf(String id, GalleryUseTarget target) =>
      _infoLevel == _level ? _info[id]?.currentValues[target] : null;
  bool isSelected(String id) => _selected.contains(id);
  Set<GalleryUseTarget> useForOf(String id) => _useFor[id] ?? const {};

  /// The targets [item] offers at the current level (purchase-order designs
  /// are company-wide only).
  List<GalleryUseTarget> targetsOf(GalleryItem item) => [
    for (final t in galleryUseTargets(item))
      if (!t.companyOnly || _level is GalleryCompanyLevel) t,
  ];

  /// "You added … on 12 Mar", for a single item not being added again.
  GalleryAlreadyAdded? get alreadyAdded {
    if (isSet || _addAnother) return null;
    return _info[items.single.id]?.alreadyAdded;
  }

  /// What stops Add, if anything. For a set, the items that can't be added
  /// are left out instead, unless none can.
  GalleryAddBlock? get block {
    if (!canAdd) return GalleryAddBlock.noPermission;
    if (_info.isEmpty) return null;
    final infos = [for (final i in items) ?_info[i.id]];
    if (infos.isNotEmpty && infos.every((i) => !i.planAllows)) {
      return GalleryAddBlock.proRequired;
    }
    if (infos.isNotEmpty && infos.every((i) => !i.serverVersionOk)) {
      return GalleryAddBlock.needsNewerServer;
    }
    return null;
  }

  /// The highest `min_version` this server is short of.
  String? get requiredVersion {
    String? best;
    for (final item in items) {
      if (_info[item.id]?.serverVersionOk ?? true) continue;
      final v = galleryRequiresVersion(item, baseline: '0.0.0');
      if (v != null && (best == null || compareSemver(v, best) > 0)) best = v;
    }
    return best;
  }

  /// Items Add would send.
  List<GalleryItem> get chosen => [
    for (final i in items)
      if (_selected.contains(i.id) &&
          (_info[i.id]?.planAllows ?? true) &&
          (_info[i.id]?.serverVersionOk ?? true))
        i,
  ];

  /// Items the dialog describes: the ticked ones, available or not — a
  /// blocked dialog still says what Add would do.
  List<GalleryItem> get shown => [
    for (final i in items)
      if (_selected.contains(i.id) &&
          (!isSet ||
              ((_info[i.id]?.planAllows ?? true) &&
                  (_info[i.id]?.serverVersionOk ?? true))))
        i,
  ];

  bool get _choosesPortalBelowCompany =>
      _level is! GalleryCompanyLevel &&
      chosen.any((i) => useForOf(i.id).contains(GalleryUseTarget.portal));

  /// Applying a portal style to a group or client needs a tick first: the
  /// sign-in page keeps the company look (PLAN 3h).
  bool get needsPortalAck => _choosesPortalBelowCompany;

  /// A group or a client is named, not just its kind picked.
  bool get levelChosen => switch (_level) {
    GalleryCompanyLevel() => true,
    GalleryGroupLevel(:final id) => id.isNotEmpty,
    GalleryClientLevel(:final id) => id.isNotEmpty,
  };

  /// A receipt target is ticked: only then may Attach PDF be turned on.
  bool get offersAttachPdf => shown.any(
    (i) => useForOf(i.id).any(
      (t) =>
          t == GalleryUseTarget.paymentReceipt ||
          t == GalleryUseTarget.refundReceipt,
    ),
  );

  /// Clients with their own value can be changed too (company level only).
  bool get offersChangeOverrides =>
      _level is GalleryCompanyLevel && overridesBelow > 0;

  bool get canSubmit =>
      _phase == GalleryAddPhase.ready &&
      levelChosen &&
      block == null &&
      alreadyAdded == null &&
      chosen.isNotEmpty &&
      (!needsPortalAck || _portalAck);

  /// Any chosen target restyles documents — offers "Also restyle".
  bool get offersRestyle =>
      chosen.any((i) => useForOf(i.id).any((t) => t.restylesDocuments));

  /// Clients below the level that keep their own value for a chosen target.
  int get overridesBelow {
    var n = 0;
    for (final i in shown) {
      final counts = _info[i.id]?.overriddenBelow ?? const {};
      for (final t in useForOf(i.id)) {
        final c = counts[t] ?? 0;
        if (c > n) n = c;
      }
    }
    return n;
  }

  Future<void> load() async {
    final generation = ++_generation;
    _phase = GalleryAddPhase.loading;
    _failure = null;
    _notify();
    unawaited(_loadPreview());
    try {
      final info = await _repo.info([for (final i in items) i.id], _level);
      if (generation != _generation) return;
      _info = info;
      _infoLevel = _level;
      _phase = GalleryAddPhase.ready;
    } on GalleryImportException catch (e) {
      if (generation != _generation) return;
      _failure = e.code;
      _phase = GalleryAddPhase.failed;
    } catch (_) {
      if (generation != _generation) return;
      _failure = 'failed';
      _phase = GalleryAddPhase.failed;
    }
    _notify();
  }

  Future<void> _loadPreview() async {
    if (_preview != null || items.isEmpty) return;
    try {
      _preview = await _repo.preview(items.first);
    } catch (_) {
      _previewFailed = true;
    }
    _notify();
  }

  /// Another level: its current values are fetched again; a target it
  /// doesn't offer is dropped.
  void setLevel(GalleryLevel level) {
    if (level == _level) return;
    _level = level;
    _portalAck = false;
    _changeOverrides = false;
    for (final item in items) {
      final allowed = targetsOf(item).toSet();
      _useFor[item.id] = useForOf(item.id).intersection(allowed);
    }
    // A kind picked but nothing named yet: nothing to ask about.
    if (levelChosen) {
      unawaited(_reloadInfo());
    } else {
      _notify();
    }
  }

  Future<void> _reloadInfo() async {
    final generation = ++_generation;
    _notify();
    try {
      final info = await _repo.info([for (final i in items) i.id], _level);
      if (generation != _generation) return;
      _info = info;
      _infoLevel = _level;
    } catch (_) {
      // No current values for this level; Add re-checks on the server.
    }
    _notify();
  }

  void toggleItem(String id, bool on) {
    on ? _selected.add(id) : _selected.remove(id);
    _notify();
  }

  void toggleTarget(String id, GalleryUseTarget target, bool on) {
    final set = {...useForOf(id)};
    on ? set.add(target) : set.remove(target);
    _useFor[id] = set;
    _notify();
  }

  void setRestyleExisting(bool v) {
    _restyleExisting = v;
    _notify();
  }

  void setChangeOverrides(bool v) {
    _changeOverrides = v;
    _notify();
  }

  void setTurnOnAttachPdf(bool v) {
    _turnOnAttachPdf = v;
    _notify();
  }

  void setPortalAck(bool v) {
    _portalAck = v;
    _notify();
  }

  /// "Add another copy" of an item already added.
  void addAnotherCopy() {
    _addAnother = true;
    _notify();
  }

  Future<void> submit() async {
    if (!canSubmit) return;
    final chosen = this.chosen;
    _phase = GalleryAddPhase.adding;
    _notify();
    try {
      _results = await _repo.add(
        GalleryAddRequest(
          ids: [for (final i in chosen) i.id],
          setId: setId,
          useFor: {for (final i in chosen) i.id: useForOf(i.id)},
          level: _level,
          // A tick the dialog no longer shows is never sent.
          restyleExisting: offersRestyle && _restyleExisting,
          changeOverrides: offersChangeOverrides && _changeOverrides,
          turnOnAttachPdf: offersAttachPdf && _turnOnAttachPdf,
        ),
      );
      _phase = GalleryAddPhase.done;
    } on GalleryImportException catch (e) {
      _failure = e.code;
      _phase = GalleryAddPhase.failed;
    } catch (_) {
      _failure = 'failed';
      _phase = GalleryAddPhase.failed;
    }
    _notify();
  }

  final Set<String> _undoneImports = {};
  bool _undoFailed = false;

  /// The last Undo didn't finish: some items are still added.
  bool get undoFailed => _undoFailed;

  /// Something added can still be undone.
  bool get canUndo => added.any((r) => r.importId != null);

  /// Undoes every item this dialog added. One that fails stays added; a
  /// retry undoes only what's left.
  Future<void> undo() async {
    final pending = [
      for (final r in _results)
        if (r.added &&
            r.importId != null &&
            !_undoneImports.contains(r.importId))
          r.importId!,
    ];
    if (pending.isEmpty || _undoing) return;
    _undoing = true;
    _undoFailed = false;
    _notify();
    for (final id in pending) {
      try {
        await _repo.undo(id);
        _undoneImports.add(id);
      } catch (_) {
        _undoFailed = true;
        break;
      }
    }
    _undone = added.isEmpty;
    _undoing = false;
    _notify();
  }

  /// Items added and not undone.
  List<GalleryAddItemResult> get added => [
    for (final r in _results)
      if (r.added && !_undoneImports.contains(r.importId)) r,
  ];

  List<GalleryAddItemResult> get notAdded => [
    for (final r in _results)
      if (!r.added) r,
  ];

  GalleryItem? itemOf(String id) {
    for (final i in items) {
      if (i.id == id) return i;
    }
    return null;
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
