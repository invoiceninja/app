import 'dart:async';
import 'dart:convert';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/widgets.dart';
import 'package:logging/logging.dart';

import 'package:admin/data/repositories/edit_draft_repository.dart';
import 'package:admin/ui/core/edit/edit_draft_codec.dart';
import 'package:admin/ui/core/edit/generic_edit_view_model.dart';

final _log = Logger('EditDraftKeeper');

/// Keeps one editor's unsaved changes on the device while it holds them
/// (docs/unsaved-edit-drafts.md): a write [debounce] after the last change,
/// and at once when the app goes to the background, loses focus or is asked
/// to quit; the row goes as soon as the form is clean again — saved,
/// discarded, or edited back to what it opened on.
///
/// What is written is the draft as the save would send it ([EditDraftCodec])
/// and, for an existing record, the record as the form opened on it, so a
/// restore lays only the user's changes over the record as stored by then.
///
/// Owned by `EntityEditScreenScaffold`, one per editor, following whichever
/// view model the editor holds ([attach]). [close] when the editor goes: a
/// form still holding changes leaves its row behind, to be offered back.
class EditDraftKeeper<T> with WidgetsBindingObserver {
  EditDraftKeeper({
    required EditDraftRepository repository,
    required EditDraftCodec<T> codec,
    required this.companyId,
    required this.userId,
    required this.entityType,
    required this.recordId,
    required this.route,
    required String Function(Map<String, dynamic> json) labelOf,
    this.debounce = kDebounce,
  }) : _repo = repository,
       _codec = codec,
       _labelOf = labelOf,
       _generation = repository.dataGeneration,
       owner = repository.openEditor(
         companyId: companyId,
         entityType: entityType,
         recordId: recordId,
       ) {
    WidgetsBinding.instance.addObserver(this);
  }

  /// How long typing must pause before the draft is written.
  static const kDebounce = Duration(milliseconds: 1500);

  /// How long a quit waits for the last write.
  static const kExitFlushTimeout = Duration(seconds: 1);

  final EditDraftRepository _repo;
  final EditDraftCodec<T> _codec;
  final String Function(Map<String, dynamic> json) _labelOf;
  final int _generation;

  final String companyId;
  final String userId;

  /// The outbox wire name of the entity.
  final String entityType;

  /// The record the editor opened on, `''` for a new one.
  final String recordId;

  /// The entity's route, for the way back to the editor.
  final String route;
  final Duration debounce;

  /// This editor's token in [EditDraftRepository]: its row is the one
  /// written under it.
  final String owner;

  GenericEditViewModel<T>? _vm;
  int? _rowId;
  Timer? _timer;
  bool _closed = false;

  /// What the row holds now, so a notify that changed nothing writes
  /// nothing.
  T? _written;
  String? _writtenRecordId;
  int _inFlight = 0;

  /// Writes and deletes, in order: a delete queued behind a write reads the
  /// row id that write produced.
  Future<void> _chain = Future<void>.value();

  /// Follow [vm] — the editor's view model, or the one a stay-in-editor Save
  /// reloaded it into. The row stays this editor's either way.
  void attach(GenericEditViewModel<T> vm) {
    if (_closed || identical(vm, _vm)) return;
    _vm?.removeListener(_onChange);
    _vm = vm;
    vm.addListener(_onChange);
    _onChange();
  }

  /// Take over row [id] — a draft nobody closed, which the user restored into
  /// this editor (and [EditDraftRepository.adopt] handed to [owner]). The
  /// next change writes into it.
  void takeRow(int id) {
    if (_closed) return;
    final previous = _rowId;
    _rowId = id;
    _written = null;
    if (previous != null && previous != id) {
      _enqueue(() => _repo.clear(id: previous, owner: owner));
    }
  }

  /// The record id the draft is filed under: the form's record, or the
  /// `tmp_` id a new record's form queued its create under — so a restore
  /// reopens that record instead of making it a second time.
  String _recordIdOf(GenericEditViewModel<T> vm) =>
      vm.isCreate ? (vm.recoveryTempId ?? '') : recordId;

  bool _upToDate(GenericEditViewModel<T> vm) =>
      _rowId != null &&
      identical(_written, vm.draft) &&
      _writtenRecordId == _recordIdOf(vm);

  void _onChange() {
    final vm = _vm;
    if (vm == null || _closed) return;
    if (!vm.isDirty) {
      _timer?.cancel();
      _timer = null;
      _clearRow();
      return;
    }
    if (_upToDate(vm)) return;
    _timer?.cancel();
    _timer = Timer(debounce, () => unawaited(flush()));
  }

  /// Write the draft now, if the form holds changes the row does not.
  /// [commitPending]: first commit what a field is still holding back (a
  /// line-item cell's debounce, a notes editor) — for the app going to the
  /// background, where the next moment may be a kill.
  Future<void> flush({bool commitPending = false}) {
    _timer?.cancel();
    _timer = null;
    final vm = _vm;
    if (vm == null || vm.isDisposed) return _chain;
    if (commitPending) {
      try {
        vm.flushPendingEdits();
      } catch (e, st) {
        _log.warning('Committing pending edits before a draft write', e, st);
      }
    }
    if (!vm.isDirty || _upToDate(vm)) return _chain;
    final draft = vm.draft;
    final original = vm.isCreate ? null : vm.original;
    final rid = _recordIdOf(vm);
    final String draftJson;
    final String? baseJson;
    final String label;
    try {
      final json = _codec.toJson(draft);
      draftJson = jsonEncode(json);
      baseJson = original == null ? null : jsonEncode(_codec.toJson(original));
      label = _labelOf(json);
    } catch (e, st) {
      _log.warning('Encoding an unsaved $entityType draft failed', e, st);
      return _chain;
    }
    // A new record's form whose create was queued now edits that record.
    _repo.retarget(owner, rid);
    _inFlight++;
    return _enqueue(() async {
      try {
        final id = await _repo.write(
          id: _rowId,
          owner: owner,
          generation: _generation,
          companyId: companyId,
          userId: userId,
          entityType: entityType,
          recordId: rid,
          route: route,
          baseJson: baseJson,
          draftJson: draftJson,
          label: label,
        );
        if (id != null) {
          _rowId = id;
          _written = draft;
          _writtenRecordId = rid;
        }
      } finally {
        _inFlight--;
      }
    });
  }

  void _clearRow() {
    _written = null;
    if (_rowId == null && _inFlight == 0) return;
    _enqueue(() async {
      final id = _rowId;
      _rowId = null;
      _written = null;
      if (id != null) await _repo.clear(id: id, owner: owner);
    });
  }

  Future<void> _enqueue(Future<void> Function() step) =>
      _chain = _chain.then((_) => step()).catchError((Object e, StackTrace st) {
        _log.warning('Keeping an unsaved $entityType draft failed', e, st);
      });

  /// The editor is going. A form still holding changes keeps its row — the
  /// latest of them written first — to be offered back as a draft nobody
  /// closed; a clean one's row goes. Call before the view model is disposed.
  Future<void> close() {
    if (_closed) return _chain;
    final vm = _vm;
    if (vm != null && !vm.isDisposed && vm.isDirty) {
      unawaited(flush());
    } else {
      _timer?.cancel();
      _timer = null;
      _clearRow();
    }
    _closed = true;
    vm?.removeListener(_onChange);
    _vm = null;
    WidgetsBinding.instance.removeObserver(this);
    // Released once the last write or delete is in: until then a row this
    // editor is about to delete would read as nobody's.
    return _chain.whenComplete(() => _repo.closeEditor(owner));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) return;
    // Inactive (a desktop window losing focus, a phone's app switcher),
    // hidden, paused, detached: the next moment may be a kill.
    unawaited(flush(commitPending: true));
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    try {
      await flush(commitPending: true).timeout(kExitFlushTimeout);
    } catch (_) {
      // The quit goes ahead: the last debounced write is on disk already.
    }
    return AppExitResponse.exit;
  }
}
