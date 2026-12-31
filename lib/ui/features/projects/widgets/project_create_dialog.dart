import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/project.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/dialogs/discard_changes_dialog.dart';
import 'package:admin/ui/core/edit/entity_edit_field.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/form_save_scope.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/clients/widgets/client_picker_field_with_create.dart';
import 'package:admin/ui/features/projects/view_models/project_edit_view_model.dart';
import 'package:admin/ui/features/projects/widgets/project_task_rate_seed.dart';
import 'package:admin/utils/formatting.dart';

/// Quick "New Project" form, opened from a Project picker's create row
/// (`ProjectPickerField`) so a half-written task or expense is never
/// abandoned to add a project — the old app's "+" on the task form's Project
/// field, and React's `CreateProjectModal`.
///
/// Just what the server needs and what a task bills by: the name (seeded
/// from what was typed in the picker), the client (`StoreProjectRequest`
/// requires one; seeded from the form's client, still editable) and the task
/// rate (the company default, then the client's). Everything else is on the
/// full project screen.
///
/// Creates through the normal offline-first pipeline and returns the created
/// project — carrying a `tmp_` id when it hasn't synced yet — so the caller
/// can select it immediately. Null when cancelled.
Future<Project?> showProjectCreateDialog(
  BuildContext context, {
  required String companyId,
  String initialName = '',
  String initialClientId = '',
}) {
  return showDialog<Project>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    // Typed input — a stray barrier tap must not bin it.
    barrierDismissible: false,
    builder: (_) => _ProjectCreateDialog(
      companyId: companyId,
      initialName: initialName,
      initialClientId: initialClientId,
    ),
  );
}

class _ProjectCreateDialog extends StatefulWidget {
  const _ProjectCreateDialog({
    required this.companyId,
    required this.initialName,
    required this.initialClientId,
  });

  final String companyId;
  final String initialName;
  final String initialClientId;

  @override
  State<_ProjectCreateDialog> createState() => _ProjectCreateDialogState();
}

class _ProjectCreateDialogState extends State<_ProjectCreateDialog> {
  late final Services _services;
  late final ProjectEditViewModel _vm;
  late final Project _seed;
  bool _wired = false;

  /// Latched once the dialog has committed to popping, so the frame between
  /// `save()` clearing `isSaving` and the actual pop can't take a second
  /// submit (which would create a second project).
  bool _closing = false;

  /// Whether the user typed a task rate. A seeded one (the company's, then
  /// the client's) is not an edit: it never asks to discard, and a client
  /// picked later may replace it. A typed one is never overwritten.
  bool _rateEdited = false;

  /// The fields, under one key in both presentations: a fold or a resize
  /// across [Breakpoints.wide] swaps the windowed dialog for the full-screen
  /// one, and the field being typed in moves with its text, focus and
  /// keyboard instead of being built again (docs/foldables.md).
  final GlobalKey _fieldsKey = GlobalKey();

  // Built here rather than in `initState`: the required-field messages are
  // resolved through `Localizations`, an inherited lookup.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_wired) return;
    _wired = true;
    _services = context.read<Services>();
    _seed = emptyProject().copyWith(
      name: widget.initialName.trim(),
      clientId: widget.initialClientId,
    );
    _vm = ProjectEditViewModel(
      repo: _services.projects,
      companyId: widget.companyId,
      nameRequiredMessage: context.tr('please_enter_a_name'),
      clientRequiredMessage: context.tr('please_select_a_client'),
      // `cloneFrom` is "start from this draft, still a create".
      cloneFrom: _seed,
      useCommaAsDecimalPlace:
          _services
              .formatterIfReady(widget.companyId)
              ?.settings
              .useCommaAsDecimalPlace ??
          false,
      sync: _services.sync,
      connectivity: _services.connectivity,
      // Shorter than the 30 s default: this modal is blocking another form.
      onlineSaveTimeout: const Duration(seconds: 8),
    );
    // The company's default task rate, as the full New Project screen seeds
    // it; a no-op once the user has typed one.
    unawaited(seedCompanyTaskRate(_services, widget.companyId, _vm));
  }

  @override
  void dispose() {
    _vm.dispose();
    super.dispose();
  }

  /// Dirty against what the dialog opened with. A seeded rate is not an
  /// edit, so it alone never asks to discard; a typed one is ([_rateEdited]).
  bool get _dirty =>
      _vm.draft.name != _seed.name ||
      _vm.draft.clientId != _seed.clientId ||
      _rateEdited;

  Future<void> _handleClose() async {
    // Also guards the system-back path, which reaches here through PopScope
    // without passing the buttons' own `isSaving` checks — popping mid-save
    // would "cancel" a project that has already been written locally.
    if (_vm.isSaving || _closing) return;
    if (_dirty && !await showDiscardChangesDialog(context)) return;
    if (!mounted) return;
    _closing = true;
    // A previous attempt that failed left a local `tmp_` project plus its
    // outbox row. The user is abandoning the form, so bin both — otherwise a
    // project they thought they discarded appears in the picker and syncs.
    await _discardFailedAttempt();
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  Future<void> _save() async {
    // `_closing` covers the window between `save()` returning and the pop:
    // `isSaving` is already false by then, so a second Enter would otherwise
    // start a fresh create and write a SECOND project.
    if (_vm.isSaving || _closing) return;
    // Read before the save: a successful one clears it, and the superseded
    // row below is found by it.
    final priorTmpId = _vm.recoveryTempId;
    // `save()` runs the VM's `validate()` first (name and client required),
    // which fills `fieldErrors` without writing an outbox row.
    final saved = await _vm.save();
    if (!mounted) return;

    if (saved == null && _vm.lastSaveWasDiscarded) {
      Notify.warning(context, context.tr('save_discarded_before_sent'));
      return;
    }

    if (saved == null && _vm.unconfirmedRowId != null) {
      // The create may already have gone through under an id the device
      // never learned. Saving again could make a second project, so close,
      // hand back nothing, and say where the change waits for a decision.
      _closing = true;
      final router = GoRouter.maybeOf(context);
      Notify.warning(
        context,
        context.tr('may_have_been_sent_title'),
        detail: context.tr('may_have_been_sent_help'),
        action: router == null
            ? null
            : NotifyAction(context.tr('view'), () => router.go('/sync/outbox')),
      );
      Navigator.of(context).pop();
      return;
    }

    if (saved == null) {
      // Field errors render inline, and `submitError` is kept on a 422 too
      // (`GenericEditViewModel`), so the toast also covers a key this short
      // form has no field for. The failed attempt is kept on purpose:
      // `recoveryTempId` makes the next Save repair it in place, and Cancel
      // bins it (`_handleClose`).
      if (_vm.submitError != null) {
        Notify.error(
          context,
          context.tr('could_not_save'),
          detail: _vm.submitError,
        );
      }
      return;
    }

    _closing = true;
    // This save superseded any earlier 422, whose dead row now holds a stale
    // payload.
    await _deletePriorDeadRow(priorTmpId);
    if (!mounted) return;

    // The create may have drained inside the await window, in which case
    // Drift now holds the real row and the tmp id is gone. `watch` resolves
    // tmp → real through `id_remap`. Time-boxed so a stream that never emits
    // can't strand the dialog open over an already-created project.
    final fresh = await _services.projects
        .watch(companyId: widget.companyId, id: saved.id)
        .first
        .timeout(const Duration(seconds: 2), onTimeout: () => null);
    if (!mounted) return;
    Notify.success(
      context,
      context.tr(
        _vm.lastSaveWasOptimistic ? 'saving_in_background' : 'created_project',
      ),
    );
    Navigator.of(context).pop(fresh ?? saved);
  }

  /// Drop a superseded 422's row after a successful re-save. Deletes the row
  /// only — the local project record is the one just saved and must survive.
  Future<void> _deletePriorDeadRow(String? tmpId) async {
    if (tmpId == null) return;
    final row = await _services.db.outboxDao.findDeadSaveForEntity(
      companyId: widget.companyId,
      entityType: 'project',
      entityId: tmpId,
    );
    if (row == null) return;
    await _services.sync.supersedeDeadSave(row.id);
    _vm.clearFailedSync();
  }

  /// Bin a failed attempt entirely — the outbox row *and* the never-synced
  /// local project `discardOutboxRow` ghost-deletes with it. Dead or still
  /// queued; never one that went `unconfirmed` (it may have made the project,
  /// so it waits in the Outbox for the user to Check).
  Future<void> _discardFailedAttempt() async {
    final tmpId = _vm.recoveryTempId;
    if (tmpId == null) return;
    final row = await _services.db.outboxDao.findDiscardableForEntity(
      companyId: widget.companyId,
      entityType: 'project',
      entityId: tmpId,
    );
    if (row == null || row.state == 'unconfirmed') return;
    await _services.sync.discardOutboxRow(row.id);
    _vm.clearFailedSync();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _vm,
      builder: (context, _) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _handleClose();
        },
        // `barrierDismissible: false` disables the route's own dismiss, so
        // Escape is routed through the same close path as Cancel.
        child: Actions(
          actions: <Type, Action<Intent>>{
            DismissIntent: CallbackAction<DismissIntent>(
              onInvoke: (_) {
                _handleClose();
                return null;
              },
            ),
          },
          child: MediaQuery.sizeOf(context).width < Breakpoints.wide
              ? _fullscreen(context)
              : _windowed(context),
        ),
      ),
    );
  }

  /// A phone or a narrow window: a 360 dp phone left the windowed dialog
  /// about 230 px across, the client picker's name cut short under the
  /// keyboard. Full screen, like the New Client dialog.
  Widget _fullscreen(BuildContext context) {
    return Dialog.fullscreen(
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.tr('new_project')),
          leading: IconButton(
            icon: const Icon(Icons.close),
            tooltip: context.tr('cancel'),
            onPressed: _vm.isSaving ? null : _handleClose,
          ),
        ),
        body: SafeArea(
          child: FormSaveScope(
            onSubmit: _save,
            enabled: !_vm.isSaving,
            child: SingleChildScrollView(
              padding: EdgeInsets.all(InSpacing.lg(context)),
              child: _fields(context),
            ),
          ),
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: EdgeInsets.all(InSpacing.lg(context)),
            child: _actions(context),
          ),
        ),
      ),
    );
  }

  Widget _windowed(BuildContext context) {
    return AlertDialog(
      title: Text(context.tr('new_project')),
      // Tight, not a loose `ConstrainedBox(maxWidth:)`: `AlertDialog` wraps
      // its content in an `IntrinsicWidth`, and the fields lay out through a
      // `LayoutBuilder`, which can't answer an intrinsic query.
      content: SizedBox(
        width: 420,
        child: FormSaveScope(
          onSubmit: _save,
          enabled: !_vm.isSaving,
          child: SingleChildScrollView(child: _fields(context)),
        ),
      ),
      actions: [_actions(context)],
    );
  }

  Widget _fields(BuildContext context) {
    final draft = _vm.draft;
    return Column(
      key: _fieldsKey,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        EntityEditField(
          label: context.tr('name'),
          initial: draft.name,
          autofocus: true,
          onChanged: _vm.setName,
          errorText: _vm.fieldErrorFor('name'),
          textCapitalization: TextCapitalization.words,
        ),
        ClientPickerFieldWithCreate(
          companyId: widget.companyId,
          selectedClientId: draft.clientId,
          label: context.tr('client'),
          errorText: _vm.fieldErrorFor('client_id'),
          enabled: !_vm.isSaving,
          onSelected: (c) {
            _vm.setClientId(c?.id ?? '');
            // The client's own default task rate wins over the company's, as
            // on the full project screen (React's client resolver) — but
            // never over a rate the user typed.
            unawaited(
              seedClientTaskRate(
                context.read<Services>(),
                widget.companyId,
                _vm,
                c,
                rateEdited: () => _rateEdited,
              ),
            );
          },
        ),
        EntityEditField(
          numeric: true,
          useCommaAsDecimalPlace: _vm.useCommaAsDecimalPlace,
          label: context.tr('task_rate'),
          initial: decimalInputText(draft.taskRate),
          onChanged: (v) {
            _rateEdited = true;
            _vm.setTaskRate(v);
          },
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          errorText: _vm.fieldErrorFor('task_rate'),
        ),
      ],
    );
  }

  Widget _actions(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        OutlinedButton(
          style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
          onPressed: _vm.isSaving ? null : _handleClose,
          child: Text(context.tr('cancel')),
        ),
        SizedBox(width: InSpacing.md(context)),
        PrimaryDialogAction(
          label: context.tr('save'),
          enabled: !_vm.isSaving,
          busy: _vm.isSaving,
          // The Name field owns focus; Enter still submits via FormSaveScope.
          autofocus: false,
          // The Client picker swallows Enter to pick an option, so the hint
          // would sometimes lie.
          showEnterHint: false,
          onPressed: _save,
        ),
      ],
    );
  }
}
