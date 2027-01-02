import 'dart:async';
import 'dart:convert';

import 'package:collection/collection.dart';

import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:admin/ui/core/sync/outbox_error_text.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/repositories/edit_draft_repository.dart';
import 'package:admin/data/repositories/number_availability_repository.dart';
import 'package:admin/data/repositories/sync_repository.dart';
import 'package:admin/domain/number_lookup.dart';
import 'package:admin/domain/sync/sync_event.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/dialogs/confirm_action_dialog.dart';
import 'package:admin/ui/core/edit/after_saving.dart';
import 'package:admin/ui/core/edit/carry_edit.dart';
import 'package:admin/ui/core/edit/edit_draft_codec.dart';
import 'package:admin/ui/core/edit/edit_draft_keeper.dart';
import 'package:admin/ui/core/edit/recovered_draft_banner.dart';
import 'package:admin/ui/core/edit/entity_edit_scaffold.dart';
import 'package:admin/ui/core/edit/generic_edit_view_model.dart';
import 'package:admin/ui/core/list/master_detail_layout.dart';
import 'package:admin/ui/core/sync/failed_record_label.dart';
import 'package:admin/ui/core/sync/require_synced.dart';
import 'package:admin/ui/core/utils/in_front.dart';
import 'package:admin/ui/core/utils/router_state.dart';
import 'package:admin/ui/core/widgets/empty_state.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/core/widgets/form_save_scope.dart';
import 'package:admin/ui/core/sync/unconfirmed_change_actions.dart';
import 'package:admin/ui/core/widgets/save_failed_banner.dart';
import 'package:admin/ui/core/widgets/sync_first_banner.dart';

final _log = Logger('EntityEditScreenScaffold');

/// Outer scaffold for every entity edit / create screen.
///
/// Wraps [EntityEditScaffold] with the boilerplate every concrete edit
/// screen needs:
///
///   * VM lifecycle — sync construction for `create`, async fetch + ctor
///     for `edit`. The "Loading…" placeholder Scaffold while the existing
///     row is being read.
///   * Dead-outbox-row recovery — on load, look up the newest `dead` row for
///     this entity and hydrate its `fieldErrorsJson` + `lastError` onto the VM
///     so the form opens pre-flagged with a stated reason. On a successful
///     save, delete the prior dead row so the Outbox screen does not keep
///     showing the stale failure. On a fresh rejection, re-link to the new
///     dead row so the SaveFailedBanner's Discard / Retry target the *fresh*
///     failure.
///   * The SaveFailedBanner wired into `topBanner` (renders nothing when the
///     VM holds no rejection, so always safe to pass).
///
/// Per-entity screens become ~30 lines: a single
/// `EntityEditScreenScaffold<T, VM>(...)` invocation with builders that
/// know how to construct the VM, fetch the existing row and render the form.
///
/// It also owns what happens after a save (docs/after-saving.md): a plain
/// Save keeps the editor open when "After Saving" says so — an existing
/// record reloads from the stored copy, a new one moves to its own edit
/// route — and otherwise, or after a save an action made, goes to the record
/// ([goAfterEntitySave]).
class EntityEditScreenScaffold<T, VM extends GenericEditViewModel<T>>
    extends StatefulWidget {
  const EntityEditScreenScaffold({
    super.key,
    required this.existingId,
    required this.entityTypeName,
    required this.fetchExisting,
    required this.buildVm,
    required this.titleBuilder,
    required this.titleWhileLoading,
    required this.bodyBuilder,
    this.bannerBuilder,
    this.presentFieldErrors,
    required this.resetToEmpty,
    this.onSaved,
    this.continueAfterSave,
    this.basePath,
    this.viewsNewRecord = false,
    this.canKeepEditing,
    this.reloadVm,
    this.carryEdit,
    this.draftCodec,
    required this.entityIdOf,
    this.canSave,
    this.embedded = false,
    this.actionsBuilder,
    this.saveParamFor,
    this.confirmSaveParam,
    this.confirmSave,
    this.onAfterSaveAction,
    this.onAfterSaveActionOnCreate,
    this.titleTrailingBuilder,
    this.printAction,
    this.seedFromList = true,
  });

  /// Existing entity id when editing; null for create.
  final String? existingId;

  /// Whether the form may open on the row the list beside it shows, before
  /// the stored read answers (docs/edit-screen-first-frame.md). False while
  /// the route carries a one-shot request the body serves as it mounts — the
  /// record screen's "open this line" (`OpenLineItemRequest`): a seeded form
  /// the stored row then replaced would serve it twice, two line dialogs, and
  /// what was typed in the first went to a form already gone.
  final bool seedFromList;

  /// Outbox wire name for this entity (e.g. `'client'`, `'product'`).
  /// Used to scope the dead-row lookup.
  final String entityTypeName;

  /// Read the existing row once so the VM can be seeded. Called only when
  /// [existingId] is non-null. Reading once (not subscribing) matches the
  /// edit-screen semantics: the form snapshots the row, then owns the
  /// draft until save.
  final Future<T?> Function(
    BuildContext context,
    Services services,
    String companyId,
    String id,
  )
  fetchExisting;

  /// Construct the VM. `existing` is non-null when editing, null when
  /// creating.
  final VM Function(
    BuildContext context,
    Services services,
    String companyId,
    T? existing,
  )
  buildVm;

  /// AppBar title once the VM is ready.
  final String Function(BuildContext context, VM vm) titleBuilder;

  /// See [EntityEditScaffold.titleTrailing] — a billing document's status
  /// pill beside its title. Null draws nothing.
  final Widget? Function(BuildContext context, VM vm)? titleTrailingBuilder;

  /// AppBar title while the existing row is being fetched.
  final String Function(BuildContext context) titleWhileLoading;

  final Widget Function(BuildContext context, VM vm) bodyBuilder;

  /// An entity's own strip under the save-failed banner, above the form —
  /// full width in both layouts, put in place without scrolling (New
  /// Expense's receipt reading, `ReceiptReadBanner`).
  final Widget Function(BuildContext context, VM vm)? bannerBuilder;

  /// The rejected save's field errors as the save-failed banner shows them
  /// (`SaveFailedBanner.presentFieldErrors`). Null: as the server sent them.
  final Map<String, List<String>> Function(
    BuildContext context,
    Map<String, List<String>> errors,
  )?
  presentFieldErrors;

  /// Called by the discard guard. Typically `(vm) => vm.resetToEmpty()`.
  final void Function(VM vm) resetToEmpty;

  /// Replaces the scaffold's own post-save navigation, for every save — a
  /// plain one and one an action made — after dead-row cleanup. For an
  /// editor that is not on an entity route of its own (a gateway under
  /// Settings) and for tests. Null ⇒ the scaffold decides, from [basePath]
  /// and "After Saving" (docs/after-saving.md).
  final FutureOr<void> Function(BuildContext context, VM vm, T saved)? onSaved;

  /// Where a save goes instead of "After Saving", when it returns true: New
  /// Expense with more receipts to enter opens on the next one.
  final bool Function(BuildContext context, VM vm)? continueAfterSave;

  /// The entity's route (`/invoices`, `/settings/payment_links`): the record
  /// is `<basePath>/<id>`, its editor `<basePath>/<id>/edit`. Required when
  /// [onSaved] is null.
  final String? basePath;

  /// Whether a new record's Save goes to the record, whatever "After Saving"
  /// says: a client, vendor or project, whose page is where its work starts.
  /// v1 always did, and so does React for a vendor.
  final bool viewsNewRecord;

  /// Whether the record just saved may stay open in its editor — false
  /// where reopening it would be refused (a now-locked invoice, an invoiced
  /// task), so a plain Save goes to the record instead, with no dialog. Asked
  /// only when "After Saving" keeps the editor open. Null ⇒ always.
  final Future<bool> Function(
    BuildContext context,
    Services services,
    String companyId,
    T saved,
  )?
  canKeepEditing;

  /// Builds the view model a stay-in-editor Save reloads into — [buildVm]
  /// without the route's one-shot extras (an "Add to invoice" draft, a
  /// requested blank contact), which the record just saved already settled.
  /// Null ⇒ [buildVm], for a screen whose edit route carries none
  /// (docs/after-saving.md).
  final VM Function(
    BuildContext context,
    Services services,
    String companyId,
    T existing,
  )?
  reloadVm;

  /// The draft a new record's form carries into the record's editor when an
  /// edit was typed while its create was out ([GenericEditViewModel.
  /// editedDuringSave]): [stored] — the server's copy — with only what
  /// changed between [sent] and [edited] laid over it, through
  /// `carryChangedFields` (`carry_edit.dart`). A list it could not carry
  /// safely (contacts added or removed meanwhile) stays as stored, and the
  /// user is told. Without it that edit is lost, as it was before
  /// (docs/after-saving.md).
  final CarriedEdit<T> Function(T sent, T edited, T stored)? carryEdit;

  /// How the form's unsaved changes are kept on the device while it holds
  /// them, so a crash or a force-quit does not lose them, and read back when
  /// the editor opens again (docs/unsaved-edit-drafts.md). The entity's
  /// codec from `carry_edit_entities.dart`, beside [carryEdit], which a
  /// restore lays the draft over the stored record with. Null: nothing is
  /// kept.
  final EditDraftCodec<T>? draftCodec;

  /// Drafts the user chose to restore from the shell's notice, on their way
  /// to the editor that opens on their record, by company, route and record
  /// (`''` for a new one): one-shot, taken by that editor, and stale after
  /// [_kCarryTtl], like [_carriedEdits].
  static final Map<String, ({int draftId, DateTime at})> _restoreRequests = {};

  /// Ask the editor about to open at [route] on [recordId] (`''`: a new
  /// record's form) to restore draft [draftId] as it opens, instead of
  /// offering it (docs/unsaved-edit-drafts.md). The caller then navigates
  /// there ([draftEditorPath]).
  static void requestDraftRestore({
    required String companyId,
    required String route,
    required String recordId,
    required int draftId,
  }) {
    _restoreRequests.removeWhere(
      (_, r) => DateTime.now().difference(r.at) >= _kCarryTtl,
    );
    _restoreRequests['$companyId|$route|$recordId'] = (
      draftId: draftId,
      at: DateTime.now(),
    );
  }

  /// The editor a draft of [recordId] at [route] belongs to.
  static String draftEditorPath({
    required String route,
    required String recordId,
  }) => recordId.isEmpty ? '$route/new' : '$route/$recordId/edit';

  /// Edits on their way from a create form to the record's editor, by
  /// company and `<basePath>/<id>`: one-shot, taken (or dropped, when the
  /// record can't be read) by the editor that opens there, and stale after
  /// [_kCarryTtl] — a navigation that never arrived leaves nothing behind
  /// for a later visit.
  static final Map<String, _CarriedEdit> _carriedEdits = {};

  static const _kCarryTtl = Duration(minutes: 1);

  /// Editors open on a record that has never synced (a `tmp_` id), by that
  /// id: each answers whether it is on screen, and so shows a failure of the
  /// record's saves itself ([showsFailuresOf]).
  static final Map<String, bool Function()> _failureOwners = {};

  /// Whether an editor on screen shows the failed save of [entityId] itself,
  /// in its banner and inline, so the shell says nothing more (docs/sync.md
  /// § A failure names its record, once). Only a record that has never synced:
  /// a new record's save moves its form to the record's own editor, and the
  /// form that made the save, which would have shown it, is gone.
  static bool showsFailuresOf(String entityId) =>
      _failureOwners[entityId]?.call() ?? false;

  /// Stands in for an editor on screen on [entityId]
  /// ([showsFailuresOf]); the returned callback takes it away.
  @visibleForTesting
  static VoidCallback debugShowFailuresOf(String entityId) {
    bool owner() => true;
    _failureOwners[entityId] = owner;
    return () {
      if (identical(_failureOwners[entityId], owner)) {
        _failureOwners.remove(entityId);
      }
    };
  }

  /// Optional Save-button gate. Defaults to `!vm.isSaving`.
  final bool Function(VM vm)? canSave;

  /// Read the entity id from a draft. Every entity has an `id` field but
  /// the generic [T] does not advertise that, so the caller supplies the
  /// accessor (typically `(c) => c.id`). Used to look up the dead outbox
  /// row that holds prior 422 errors.
  final String Function(T draft) entityIdOf;

  /// When `true`, the underlying [EntityEditScaffold] renders without
  /// its own `Scaffold` / `AppBar` — the host shell (typically
  /// `MasterDetailLayout` on wide desktop) owns the chrome.
  final bool embedded;

  /// Builds the right-aligned, overflow-aware header action cluster.
  /// Receives the live VM so the per-entity closure can read `vm.draft` /
  /// `vm.isCreate` (e.g. to apply `filterForEditScreen`). Returns an
  /// `EntityOverflowActionBar<A>` with the plain [saveButton] forwarded as
  /// its `leading:` child; wire each item's `onTap` to the type-erased
  /// sink. Null => no action bar.
  final Widget Function(
    BuildContext context,
    VM vm,
    void Function(Object action) onTap,
    Widget saveButton,
  )?
  actionsBuilder;

  /// Per-entity SAVE-PARAM classifier (typically `<E>Actions.saveParamFor`
  /// composed with the action-enum cast). Null => all actions after-save.
  final Map<String, String>? Function(Object action)? saveParamFor;

  /// Confirmation for a SAVE-PARAM action, forwarded to [EntityEditScaffold].
  /// See its doc for why this is a hook rather than `EntityActionItem.confirm`.
  final Future<bool> Function(BuildContext context, Object action)?
  confirmSaveParam;

  /// Asked before every save (Save, Enter, a save-first action); false
  /// leaves the form as it is. Forwarded to [EntityEditScaffold].
  final Future<bool> Function(BuildContext context, VM vm)? confirmSave;

  /// Per-entity AFTER-SAVE dispatcher (typically
  /// `(ctx, saved, a) => InvoiceActions.dispatch(ctx, services,
  /// companyId, saved, a as InvoiceAction)`).
  final Future<void> Function(BuildContext context, T saved, Object action)?
  onAfterSaveAction;

  /// Per-entity CREATE-mode AFTER-SAVE dispatcher (typically
  /// `(ctx, saved, a) => dispatchAfterSaveOnCreate<E, EAction>(...)`). Forwarded
  /// to [EntityEditScaffold.onAfterSaveActionOnCreate]; see that field for the
  /// tmp-id-resolution + navigation-ownership contract. Null for entities with
  /// no navigating after-save actions.
  final Future<bool> Function(BuildContext context, T saved, Object action)?
  onAfterSaveActionOnCreate;

  /// The AFTER-SAVE action that prints the record (a billing document's
  /// Print PDF), forwarded to [EntityEditScaffold.printAction]: ⌘P / Ctrl+P
  /// saves then runs it, and so does a plain Save while "Print After Saving"
  /// is on (docs/after-saving.md). Null for an entity with nothing to print.
  final Object? printAction;

  @override
  State<EntityEditScreenScaffold<T, VM>> createState() =>
      _EntityEditScreenScaffoldState<T, VM>();
}

/// One wait for an editor's form to be free ([_EntityEditScreenScaffoldState.
/// _whenFormIsFree]).
class _FormWait {
  VoidCallback? listener;
  Timer? timer;

  /// Something covered the form when this was last asked.
  bool covered = false;

  void cancel() {
    timer?.cancel();
    if (listener case final l?) FocusManager.instance.removeListener(l);
  }
}

class _EntityEditScreenScaffoldState<T, VM extends GenericEditViewModel<T>>
    extends State<EntityEditScreenScaffold<T, VM>> {
  VM? _vm;

  /// Bumped when a stay-in-editor Save swaps in a view model reloaded from
  /// the stored record: the form below remounts on it, so no field or tab
  /// keeps state seeded from the view model it replaced.
  int _generation = 0;

  /// The form subtree of the current [_generation] — read for its scroll
  /// offsets just before a reload remounts it. A fresh key per generation:
  /// one key kept across would reparent the old subtree instead.
  GlobalKey _formKey = GlobalKey();
  bool _ready = false;
  bool _bootstrapped = false;
  bool _notFound = false;

  /// [EntityEditScreenScaffold.fetchExisting] threw: the record may well
  /// exist, it just could not be read, so the screen says so and offers
  /// Retry — as a record screen does — rather than "not found", an endless
  /// spinner, or a provisional form that never comes to life.
  bool _loadFailed = false;

  /// The form is built from the record the list beside it already shows,
  /// and [EntityEditScreenScaffold.fetchExisting] — the stored row and, for
  /// an invoice, the lock check — has not answered yet. The form is on screen
  /// but inert: no pointer reaches it and Save is off, so nothing can be
  /// edited or saved on the strength of the seed alone
  /// (docs/edit-screen-first-frame.md).
  bool _provisional = false;

  /// What the provisional form was built from.
  T? _seed;
  late final String _companyId;

  // Bootstrap runs in didChangeDependencies (not initState) so the
  // create-mode `buildVm` closure may legally read inherited widgets —
  // e.g. InvoiceEditScreen's `buildVm` calls `ctx.tr(...)`, which
  // registers a Localizations dependency and asserts if done in initState.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    assert(
      widget.onSaved != null || widget.basePath != null,
      'EntityEditScreenScaffold needs a basePath to navigate after a save',
    );
    // Read on every call, so a branch switch or a route over this one calls
    // again: a landed create's move waits for the editor to be on screen.
    if (_onStage() && _landedSwapWaiting) {
      _landedSwapWaiting = false;
      final check = _checkLanded;
      if (check != null) unawaited(check());
    }
    if (_bootstrapped) return;
    _bootstrapped = true;
    final services = context.read<Services>();
    _companyId = services.auth.session.value!.currentCompanyId;
    if (widget.existingId == null) {
      final vm = widget.buildVm(context, services, _companyId, null)
        // This form leaves `/x/new` once its create is saved; a Save in the
        // moment before it does must not create the record twice.
        ..leavesAfterCreate = true;
      // Files picked on a create form are copies the app owns until queued;
      // the form hands them back through this when it lets go of one. Lazy,
      // so a test's fake `Services` is only asked if a file is discarded.
      vm.discardDocumentFiles ??= (paths) =>
          services.sharedIntakeFiles.delete(paths);
      _wire(services, vm);
      setState(() {
        _vm = vm;
        _ready = true;
      });
      _startDrafts(services, vm);
    } else {
      final id = widget.existingId!;
      final seed = _seedFor(services, id);
      if (seed != null) {
        // The form on the first frame, not a spinner: the record the list
        // already shows. The stored read below decides; until it answers the
        // form takes no input.
        _seed = seed;
        _vm = widget.buildVm(context, services, _companyId, seed);
        _provisional = true;
        _ready = true;
      }
      _load(services, _companyId, id);
    }
  }

  /// The form while [_provisional]: no pointer, no focus (Tab cannot reach a
  /// field, so nothing typed can be lost if the form is rebuilt from the
  /// stored row) and the busy cursor over it. The header around it — Cancel,
  /// the close button — stays live; Save is off through `canSave`.
  ///
  /// Fixed wrappers whose values change, never ones added or dropped: a
  /// remount would cost a focused field its input connection
  /// (docs/form-fields.md).
  Widget _provisionalGuard(Widget form) => MouseRegion(
    cursor: _provisional ? SystemMouseCursors.progress : MouseCursor.defer,
    child: ExcludeFocus(
      excluding: _provisional,
      child: IgnorePointer(ignoring: _provisional, child: form),
    ),
  );

  /// Give the form's autofocus field the focus once a provisional form comes
  /// to life. Autofocus is applied once, as a field mounts, and the field
  /// mounted under the provisional [ExcludeFocus], so it never took it (a
  /// document's Name). A form rebuilt from the stored row mounts afresh and
  /// needs none of this. Only where the focus is still at rest above the
  /// form, never taken from a dialog or a field the user moved to.
  void _autofocusAfterProvisional() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final root = _formKey.currentContext as Element?;
      if (root == null) return;
      FocusNode? target;
      void visit(Element element) {
        if (target != null) return;
        // A text field asks through its `EditableText`, any other control
        // through its `Focus`.
        final widget = element.widget;
        if (widget is EditableText && widget.autofocus) {
          target = widget.focusNode;
          return;
        }
        if (widget is Focus && widget.autofocus && widget.focusNode != null) {
          target = widget.focusNode;
          return;
        }
        element.visitChildren(visit);
      }

      root.visitChildren(visit);
      final node = target;
      if (node == null || !node.canRequestFocus || node.hasFocus) return;
      final primary = FocusManager.instance.primaryFocus;
      if (primary != null && !node.ancestors.contains(primary)) return;
      node.requestFocus();
    });
  }

  /// The record the master-detail list beside this editor already rendered,
  /// as the form's first-frame seed — the same seed the record screen opens
  /// on (`EntityDetailScaffold`). Null where there is none (a deep link, a
  /// cold start, a narrow window with no list) and where a create's edits
  /// are being carried here, which only the stored read can merge.
  ///
  /// Null, too, while a one-shot hand-off is staged for this record (an "Add
  /// to invoice" draft, `Services.stageEditDraft`): `buildVm` takes it, and a
  /// seeded build that the stored row then replaced would have taken it from
  /// the build that stands. One build, from the stored row, as before.
  ///
  /// Not a repository `peek`: the seed only ever builds a form that cannot
  /// be touched, and [_load] replaces it with one built from the stored row
  /// whenever the two differ (`test/lint/peek_is_seed_only_test.dart`).
  T? _seedFor(Services services, String id) {
    if (!widget.seedFromList) return null;
    if (EntityEditScreenScaffold._carriedEdits.containsKey(
      '$_companyId|${widget.basePath}/$id',
    )) {
      return null;
    }
    final item = MasterDetailNavScope.maybeOf(context)?.itemById(id);
    if (item is! T) return null;
    final basePath = widget.basePath;
    if (basePath != null && services.hasEditDraft(basePath, id)) return null;
    return item;
  }

  Future<void> _load(
    Services services,
    String companyId,
    String existingId,
  ) async {
    final T? existing;
    try {
      existing = await widget.fetchExisting(
        context,
        services,
        companyId,
        existingId,
      );
    } catch (e, st) {
      _log.warning(
        'Reading ${widget.entityTypeName} $existingId for its editor failed',
        e,
        st,
      );
      if (!mounted) return;
      final provisional = _provisional ? _vm : null;
      if (provisional != null) {
        // Built and dropped unseen, as a replaced seed is.
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => provisional.dispose(),
        );
        _generation++;
        _formKey = GlobalKey();
      }
      setState(() {
        _provisional = false;
        _seed = null;
        _vm = null;
        _loadFailed = true;
        _ready = true;
      });
      return;
    }
    if (!mounted) return;
    final carried = EntityEditScreenScaffold._carriedEdits.remove(
      '$companyId|${widget.basePath}/$existingId',
    );
    if (existing == null) {
      _provisional = false;
      // The URL names a row that isn't in local Drift (restored deep link
      // after a DB reset, stale link, row deleted elsewhere). Building the
      // VM with null would silently open CREATE mode — a blank "New …" form
      // at an /edit URL whose save mints a duplicate record instead of
      // updating the one the user meant. Mirror SettingsEntityEditScaffold:
      // show not-found.
      setState(() {
        _notFound = true;
        _ready = true;
      });
      return;
    }
    final provisional = _provisional ? _vm : null;
    // The seeded form stands when it was built from what is stored — the
    // common case: the list's row is the stored row. Otherwise the stored row
    // wins, and the form is built again from it.
    final keep = provisional != null && _seed == existing;
    final vm = keep
        ? provisional
        : widget.buildVm(context, services, companyId, existing);
    if (provisional != null && !keep) {
      // Built and dropped unseen; its listeners go with it.
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => provisional.dispose(),
      );
      // A fresh element for the new view model, as a reload gets.
      _generation++;
      _formKey = GlobalKey();
    }
    _provisional = false;
    _seed = null;
    final carry = widget.carryEdit;
    if (carried != null &&
        carry != null &&
        DateTime.now().difference(carried.at) <
            EntityEditScreenScaffold._kCarryTtl &&
        carried.sent is T &&
        carried.edited is T) {
      final result = carry(carried.sent as T, carried.edited as T, existing);
      if (result.record != existing) vm.adoptUnsavedDraft(result.record);
      if (result.dropped.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          Notify.warning(
            context,
            context.tr('contacts_changed_while_saving_not_kept'),
          );
        });
      }
    }
    if (_takeSavedAt(existingId) case final at?) vm.noteSavedAt(at);
    _wire(services, vm);
    setState(() {
      _vm = vm;
      _ready = true;
    });
    if (keep) _autofocusAfterProvisional();
    _startDrafts(services, vm);
    _followLandedCreate(services, existingId);
    _followFailedSaves(services, existingId);
    await _hydrateFailedSync(services, companyId, existingId);
    if (!mounted || _vm == null) return;
    await hydrateUnconfirmed(
      services,
      companyId: companyId,
      entityType: widget.entityTypeName,
      entityId: existingId,
      vm: _vm!,
    );
  }

  /// Replay a prior rejection onto the VM. Reads the newest dead outbox row
  /// for this entity (if any) and pushes its `field_errors_json` **and** its
  /// `last_error` / `last_status_code` onto the VM so the form opens
  /// pre-flagged with a stated reason.
  ///
  /// It used to bail whenever `field_errors_json` was absent, i.e. for every
  /// non-422 rejection — so a permanent 4xx (the record-deleted 400, say) died
  /// in the outbox while the reopened form looked perfectly clean and the only
  /// trace was a toast the user had already dismissed.
  Future<void> _hydrateFailedSync(
    Services services,
    String companyId,
    String entityId,
  ) async {
    if (await _linkFailedCreate(services, companyId, entityId)) return;
    final row = await services.db.outboxDao.findDeadSaveForEntity(
      companyId: companyId,
      entityType: widget.entityTypeName,
      entityId: entityId,
    );
    _applyFailedRow(row, recreate: false);
  }

  /// A record whose own create failed and never landed: link that create —
  /// its own rejection, not the one on the edits that died with it — and let
  /// an edit form re-send it (`GenericEditViewModel.savesAsCreate`). Saved as
  /// an update, the edit waited forever behind the failed create. Whether it
  /// linked one.
  Future<bool> _linkFailedCreate(
    Services services,
    String companyId,
    String entityId,
  ) async {
    if (!entityId.startsWith('tmp_')) return false;
    final newestCreate = await services.db.outboxDao.findNewestCreateForEntity(
      companyId: companyId,
      entityType: widget.entityTypeName,
      entityId: entityId,
    );
    if (newestCreate?.state != 'dead') return false;
    _applyFailedRow(newestCreate, recreate: widget.existingId != null);
    return true;
  }

  void _applyFailedRow(OutboxRow? row, {required bool recreate}) {
    if (row == null || _vm == null || !mounted) return;
    var errors = const <String, List<String>>{};
    final raw = row.fieldErrorsJson;
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        errors = decoded.map(
          (k, v) => MapEntry(
            k,
            (v as List).map((e) => e.toString()).toList(growable: false),
          ),
        );
      } catch (_) {
        // Undecodable blob — fall through on the message alone.
      }
    }
    final message = outboxErrorText(context, row.lastError);
    if (errors.isEmpty && (message == null || message.isEmpty)) return;
    // Pass the dead row's entityId so the VM can stash it as recoveryTempId
    // when it's a tmp_ id — the next Save then reuses that tmp id and
    // dedupPendingMutations replaces the prior dead/pending row instead of
    // creating a duplicate.
    _vm!.applyFailedSync(
      rowId: row.id,
      errors: errors,
      entityId: row.entityId,
      message: message,
      statusCode: row.lastStatusCode,
      recreate: recreate,
    );
  }

  /// Resolve the dead row id for the current entity. Prefers the VM's
  /// cached id; falls back to a dao lookup so the right row is targeted
  /// even when a 422 landed after the form opened but before the VM
  /// learned its id — or when the cached row is gone: a save replaces the
  /// failed updates it re-sends (`dedupPendingMutations`), and a stale link
  /// left another failed save of the record, a create say, behind.
  Future<int?> _resolveDeadRowId(Services services, VM vm) async {
    final cached = vm.deadOutboxRowId;
    if (cached != null && await services.db.outboxDao.byId(cached) != null) {
      return cached;
    }
    final entityId = widget.existingId;
    if (entityId == null) return null;
    final row = await services.db.outboxDao.findDeadSaveForEntity(
      companyId: _companyId,
      entityType: widget.entityTypeName,
      entityId: entityId,
    );
    return row?.id;
  }

  /// The row a "Discard failed save" tap should abandon when the VM holds no
  /// link to one. Wider than [_resolveDeadRowId] — which stays dead-only
  /// because [_cleanupPriorDeadRow] must delete a SUPERSEDED row after a
  /// successful re-save and has no business touching one that is still queued.
  ///
  /// Discard is the other case: only a 422 kills the row, so a 5xx or a lost
  /// connection leaves the banner up over a `pending` row and the dead-only
  /// lookup found nothing — the tap cleared the banner and left the write to
  /// apply anyway. `findDiscardableForEntity` documents why `in_flight` and
  /// the non-save mutation kinds are excluded.
  Future<OutboxRow?> _findDiscardableRow(Services services, VM vm) async {
    // A create form has no record id: its rows are keyed on the temp id the
    // view model remembers from the attempt. Keyed on nothing, the lookup
    // never ran and a create the user discarded still went out.
    final entityId = widget.existingId ?? vm.recoveryTempId;
    if (entityId == null) return null;
    return services.db.outboxDao.findDiscardableForEntity(
      companyId: _companyId,
      entityType: widget.entityTypeName,
      entityId: entityId,
    );
  }

  /// Delete a prior 422's `dead` outbox row after a successful re-save (its
  /// payload is now stale) and clear the VM's failed-sync link. Shared by the
  /// plain-Save `onSaved` path and the edit-mode after-save `onSaveCleanup`
  /// path so both consume the dead row.
  ///
  /// Which rows a save supersedes is the repository's rule
  /// ([SyncRepository.supersedeDeadSave]) — a failed create that has not
  /// landed stays unless a newer create replaced it.
  Future<void> _cleanupPriorDeadRow(Services services, VM vm) async {
    // A save that went to the background and was already refused while it
    // settled: the form shows that failure, which nothing superseded.
    if (vm.lastBackgroundSaveRejected) return;
    final linked = vm.deadOutboxRowId != null;
    final priorDeadId = await _resolveDeadRowId(services, vm);
    if (priorDeadId == null && !linked) return;
    if (priorDeadId != null) await services.sync.supersedeDeadSave(priorDeadId);
    vm.clearFailedSync();
  }

  Future<void> _discardFailedSync(VM vm) async {
    final services = context.read<Services>();
    // A save held on an `unconfirmed` row discards THAT row — the newest
    // discardable one may be a later save queued behind it. It comes first:
    // it is what the banner shows, and a dead row cached when the form opened
    // may be stale (a later save replaced it) or simply not the one in view.
    final heldRowId = vm.unconfirmedIsSave ? vm.unconfirmedRowId : null;
    var rowId = heldRowId ?? vm.deadOutboxRowId;
    // A cached failed save that is gone was replaced by a later save, which
    // took its place (`dedupPendingMutations`): discard that one instead.
    if (rowId != null &&
        rowId != heldRowId &&
        await services.db.outboxDao.byId(rowId) == null) {
      rowId = null;
    }
    if (!mounted) return;
    if (rowId == null) {
      final row = await _findDiscardableRow(services, vm);
      if (row != null &&
          row.state == 'unconfirmed' &&
          widget.existingId == null) {
        // A new record's create went `unconfirmed` out of the form's sight — a
        // background retry after the failure on screen — so it may have made
        // the record. Show that instead of dropping it unseen: the banner turns
        // to Check / Resend / Discard, and the form keeps its temp id, so a
        // Save is refused rather than making the record twice.
        vm.applyUnconfirmed(
          rowId: row.id,
          isSave: true,
          message: row.lastError,
        );
        return;
      }
      rowId = row?.id;
    }
    if (rowId == null) {
      vm.clearFailedSync();
      return;
    }
    // Read before it goes: where to leave for, if the record goes with it.
    final row = await services.db.outboxDao.byId(rowId);
    if (!mounted) return;
    // On a form opened on a record the server never saw, the failed save is
    // its create, and discarding that removes the record — with anything
    // queued that needs it, an invoice made for a new client say. More than
    // dropping a save, so it asks first, as the Outbox's Discard does.
    if (row != null &&
        widget.existingId != null &&
        services.confirmActions.value &&
        await services.sync.discardDeletesUnsyncedRecord(row)) {
      if (!mounted) return;
      final ok = await showConfirmActionDialog(
        context,
        title: context.tr('discard'),
        message: context.tr('discard_unsaved_record_body'),
        destructive: true,
      );
      if (!ok || !mounted) return;
    }
    final removedLocal = await services.sync.discardFailedSave(rowId);
    vm.clearFailedSync();
    // A never-synced record just went with its create (the ghost path): on a
    // form opened on it, or a create that may already have made it — whose
    // draft, saved again, could make it twice. Leave for its list, as a
    // resent create does, marked clean first so the route's exit guard
    // doesn't ask to discard what is already gone. Not `pop`: `/x/new` is a
    // sibling route in the entity shell, with nothing to pop, and
    // `/x/:id/edit` would pop onto the deleted record's detail. A create form
    // that dropped a create the server never saw keeps its draft; embedded
    // mode has no route of its own to leave.
    if (removedLocal &&
        row != null &&
        (widget.existingId != null || rowId == heldRowId) &&
        !widget.embedded &&
        mounted) {
      vm.markSaved();
      context.go(unconfirmedRowDestination(services, row));
    }
  }

  @override
  void dispose() {
    unawaited(_landedSub?.cancel());
    unawaited(_failedSub?.cancel());
    final id = widget.existingId;
    if (id != null &&
        identical(EntityEditScreenScaffold._failureOwners[id], _failureOwner)) {
      EntityEditScreenScaffold._failureOwners.remove(id);
    }
    for (final wait in _formWaits) {
      wait.cancel();
    }
    _formWaits.clear();
    _formFocus.dispose();
    // Before the view model goes: a form still holding changes writes them
    // one last time and leaves them as a draft nobody closed.
    unawaited(_keeper?.close());
    _keeper = null;
    _vm?.dispose();
    super.dispose();
  }

  /// What every view model this screen builds is given: the answer of a
  /// save that went to the background ([_onBackgroundSaveSettled]) and the
  /// unique-number check (docs/form-fields.md § A number the server holds
  /// unique is checked before the save).
  void _wire(Services services, VM vm) {
    vm.onBackgroundSaveSettled = (outcome) =>
        _onBackgroundSaveSettled(services, vm, outcome);
    vm.translate ??= (key, [params]) => mounted ? context.tr(key, params) : key;
    vm.lookups ??= EditLookups(
      projectClientId: (projectId) async {
        final rows = await services.db.projectDao.getByIds(
          companyId: _companyId,
          ids: [projectId],
        );
        return rows.isEmpty ? null : rows.first.clientId;
      },
    );
    final type = widget.entityTypeName;
    if (vm.numberCheck == null && NumberAvailabilityRepository.checks(type)) {
      vm.numberCheck = UniqueNumberCheck(
        lookup: (field, value) async {
          try {
            return await services.numberAvailability.lookup(
              companyId: _companyId,
              entityType: type,
              field: field,
              value: value,
              recordId: widget.existingId ?? vm.recoveryTempId,
            );
          } catch (_) {
            return NumberLookup.unknown;
          }
        },
        takenMessage: (field, value) =>
            mounted ? numberTakenMessage(context, type, field, value) : value,
      );
    }
  }

  // ── Unsaved drafts ───────────────────────────────────────────────────
  //
  // docs/unsaved-edit-drafts.md. The form's unsaved changes are kept on the
  // device while it holds them; changes nobody closed are offered back when
  // the editor opens on their record, and only ever fill the form.

  EditDraftKeeper<T>? _keeper;

  /// Drafts of this editor's record that nobody closed, newest first, while
  /// the banner offers them; null once restored or discarded.
  List<EditDraftRow>? _offeredDrafts;

  /// The record as stored differs from the one the offered draft was made on.
  bool _offeredRecordChanged = false;

  /// When the offered draft was last written, in the company's format.
  String? _offeredWhen;

  /// The draft store, or null where the host has none (a test's fake
  /// `Services`).
  static EditDraftRepository? _draftsOf(Services services) {
    try {
      return services.editDrafts;
    } catch (_) {
      return null;
    }
  }

  /// Start keeping [vm]'s unsaved changes, and look for changes of this
  /// record that nobody closed. A later view model of the same editor (a
  /// stay-in-editor reload) is followed by the same keeper.
  void _startDrafts(Services services, VM vm) {
    final existing = _keeper;
    if (existing != null) {
      existing.attach(vm);
      return;
    }
    final codec = widget.draftCodec;
    if (codec == null) return;
    final repo = _draftsOf(services);
    if (repo == null) return;
    String userId;
    try {
      userId = services.auth.session.value?.userId ?? '';
    } catch (_) {
      userId = '';
    }
    final type = widget.entityTypeName;
    final noun = context.tr(type);
    final newKey = 'new_$type';
    final newNoun = context.tr(newKey);
    final isCreate = widget.existingId == null;
    final keeper = EditDraftKeeper<T>(
      repository: repo,
      codec: codec,
      companyId: _companyId,
      userId: userId,
      entityType: type,
      recordId: widget.existingId ?? '',
      route: widget.basePath ?? '',
      labelOf: (json) {
        final name = draftNameOf(json);
        if (name.isNotEmpty) return '$noun $name';
        return isCreate && newNoun != newKey ? newNoun : noun;
      },
    );
    _keeper = keeper;
    keeper.attach(vm);
    unawaited(_offerDrafts(services, repo, keeper, vm));
  }

  /// Find the drafts nobody closed for this editor's record — a new record's
  /// for a create form; for an existing one, its own and those filed under
  /// the `tmp_` id it was created under — and offer them, or restore the one
  /// the shell's notice asked for
  /// ([EntityEditScreenScaffold.requestDraftRestore]).
  Future<void> _offerDrafts(
    Services services,
    EditDraftRepository repo,
    EditDraftKeeper<T> keeper,
    VM vm,
  ) async {
    final List<EditDraftRow> rows;
    try {
      rows = await repo.orphans(
        companyId: _companyId,
        userId: keeper.userId,
        entityType: widget.entityTypeName,
      );
    } catch (e, st) {
      _log.warning('Reading unsaved drafts failed', e, st);
      return;
    }
    final existingId = widget.existingId;
    final mine = <EditDraftRow>[];
    for (final row in rows) {
      if (existingId == null) {
        if (row.recordId.isEmpty) mine.add(row);
      } else if (row.recordId == existingId) {
        mine.add(row);
      } else if (isUnsynced(row.recordId) &&
          await _resolveTempId(services, row.recordId) == existingId) {
        mine.add(row);
      }
    }
    if (!mounted || !identical(_keeper, keeper) || mine.isEmpty) return;
    final request = EntityEditScreenScaffold._restoreRequests.remove(
      '$_companyId|${widget.basePath}|${existingId ?? ''}',
    );
    final current = _vm;
    if (request != null &&
        current != null &&
        DateTime.now().difference(request.at) <
            EntityEditScreenScaffold._kCarryTtl) {
      final chosen = mine.where((r) => r.id == request.draftId).firstOrNull;
      if (chosen != null) {
        await _restoreDraft(current, [
          chosen,
          ...mine.where((r) => r.id != chosen.id),
        ]);
        return;
      }
    }
    setState(() {
      _offeredDrafts = mine;
      _offeredRecordChanged = _recordChangedSince(mine.first, vm);
      _offeredWhen = _draftTime(services, mine.first);
    });
  }

  /// Whether the record the form opened on differs, on the wire, from the
  /// one [row] was made on — changed by the server or another device since.
  bool _recordChangedSince(EditDraftRow row, VM vm) {
    final codec = widget.draftCodec;
    final base = row.baseJson;
    final original = vm.original;
    if (codec == null || base == null || original == null) return false;
    try {
      final then = Map<String, dynamic>.of(
        jsonDecode(base) as Map<String, dynamic>,
      )..remove('id');
      final now = Map<String, dynamic>.of(
        jsonDecode(jsonEncode(codec.toJson(original))) as Map<String, dynamic>,
      )..remove('id');
      return !const DeepCollectionEquality().equals(then, now);
    } catch (_) {
      return false;
    }
  }

  /// When [row] was last written, in the company's format; null while the
  /// formatter is not ready.
  String? _draftTime(Services services, EditDraftRow row) {
    try {
      final formatter = services.formatterIfReady(_companyId);
      if (formatter == null) return null;
      return formatter.date(
        DateTime.fromMillisecondsSinceEpoch(
          row.updatedAt,
          isUtc: true,
        ).toIso8601String(),
        showTime: true,
        showSeconds: false,
      );
    } catch (_) {
      return null;
    }
  }

  /// The real id a `tmp_` id became, or null.
  static Future<String?> _resolveTempId(Services services, String id) async {
    try {
      return await services.db.idRemapDao.resolveAnyType(id);
    } catch (_) {
      return null;
    }
  }

  /// [json] with every `tmp_` id that has since landed replaced by its real
  /// id — a draft can name a client or project created offline, whose
  /// create has gone through since it was written.
  static Future<Object?> _resolveTempIds(Services services, Object? json) {
    final resolved = <String, String?>{};
    Future<Object?> walk(Object? value) async {
      if (value is String && isUnsynced(value)) {
        if (!resolved.containsKey(value)) {
          resolved[value] = await _resolveTempId(services, value);
        }
        return resolved[value] ?? value;
      }
      if (value is Map) {
        return <String, dynamic>{
          for (final entry in value.entries)
            entry.key as String: await walk(entry.value),
        };
      }
      if (value is List) return [for (final item in value) await walk(item)];
      return value;
    }

    return walk(json);
  }

  /// Put the first of [drafts] in the form — laid over the record as stored
  /// (only the fields the user changed, `carryEdit`), or whole on a new
  /// record's form — unsaved, and drop the older ones. The editor goes on
  /// writing the restored draft's row. The form is rebuilt on it, as after a
  /// reload, so no field keeps a value seeded before.
  Future<void> _restoreDraft(VM vm, List<EditDraftRow> drafts) async {
    final services = context.read<Services>();
    final codec = widget.draftCodec;
    final keeper = _keeper;
    final repo = _draftsOf(services);
    if (codec == null || keeper == null || repo == null || drafts.isEmpty) {
      return;
    }
    final row = drafts.first;
    final T edited;
    final T? base;
    try {
      edited = codec.fromJson(
        await _resolveTempIds(services, jsonDecode(row.draftJson))
            as Map<String, dynamic>,
      );
      final baseJson = row.baseJson;
      base = baseJson == null
          ? null
          : codec.fromJson(
              await _resolveTempIds(services, jsonDecode(baseJson))
                  as Map<String, dynamic>,
            );
    } catch (e, st) {
      _log.warning('Reading an unsaved ${widget.entityTypeName} draft', e, st);
      if (mounted) {
        Notify.error(context, context.tr('an_error_occurred'), error: e);
      }
      return;
    }
    if (!mounted || !identical(_vm, vm) || !identical(_keeper, keeper)) return;
    var record = edited;
    var dropped = const <String>{};
    final carry = widget.carryEdit;
    if (!vm.isCreate && carry != null) {
      // Over what the form holds now: the stored record, or the stored record
      // plus whatever the user typed before choosing Restore. A draft filed
      // under the record's `tmp_` id (its create form's) has no base: what it
      // holds beyond the stored record is the user's.
      final current = vm.draft;
      final carried = carry(base ?? current, edited, current);
      record = carried.record;
      dropped = carried.dropped;
    }
    var adopted = false;
    try {
      adopted = await repo.adopt(
        companyId: _companyId,
        id: row.id,
        owner: keeper.owner,
      );
      final older = [for (final d in drafts.skip(1)) d.id];
      if (older.isNotEmpty) {
        await repo.discard(companyId: _companyId, ids: older);
      }
    } catch (e, st) {
      _log.warning('Taking over an unsaved draft failed', e, st);
    }
    if (!mounted || !identical(_vm, vm) || !identical(_keeper, keeper)) return;
    if (adopted) keeper.takeRow(row.id);
    vm.restoreUnsavedDraft(record);
    setState(() {
      _offeredDrafts = null;
      _generation++;
      _formKey = GlobalKey();
    });
    Notify.info(context, context.tr('unsaved_draft_restored'));
    if (dropped.isNotEmpty) {
      Notify.warning(context, context.tr('unsaved_draft_contacts_not_kept'));
    }
  }

  /// Delete [drafts] — asked first while Confirm actions is on: they are the
  /// only copy of what was typed.
  Future<void> _discardDrafts(List<EditDraftRow> drafts) async {
    final services = context.read<Services>();
    var confirm = true;
    try {
      confirm = services.confirmActions.value;
    } catch (_) {
      // A host without the preference asks, as the default does.
    }
    if (confirm) {
      final ok = await showConfirmActionDialog(
        context,
        title: context.tr('discard'),
        message: context.tr('unsaved_draft_discard_body'),
        destructive: true,
      );
      if (!ok || !mounted) return;
    }
    setState(() => _offeredDrafts = null);
    final repo = _draftsOf(services);
    if (repo == null) return;
    try {
      await repo.discard(
        companyId: _companyId,
        ids: [for (final d in drafts) d.id],
      );
    } catch (e, st) {
      _log.warning('Discarding unsaved drafts failed', e, st);
    }
  }

  /// A save that went to the background has its answer, and the form that
  /// made it is still on screen (docs/after-saving.md § Save never waits for
  /// the server). A rejection is already on the view model, inline and in
  /// the banner, as an awaited one would be; what is left is what the
  /// awaited save's caller did with it.
  Future<void> _onBackgroundSaveSettled(
    Services services,
    VM vm,
    SyncRowOutcome outcome,
  ) async {
    if (!mounted) return;
    // A rejection was applied to [vm]; only the form still showing it says
    // more. A success reloads whatever the form holds now.
    if (outcome != SyncRowOutcome.success && !identical(_vm, vm)) return;
    switch (outcome) {
      case SyncRowOutcome.success:
        // The stored copy is the server's now: what it set — a number,
        // totals, ids — reaches the form as after an awaited save. A form
        // the user went on editing keeps their edit (the reload checks).
        final existingId = widget.existingId;
        if (existingId == null || vm.isSaving || widget.onSaved != null) {
          return;
        }
        // Before the plain Save's own after-save step: that step reads the
        // answer itself ([_afterPlainSave]).
        if (!_afterSaveRan.contains(vm)) return;
        await _reloadInTurn(services, existingId, noteFocus: true);
      case SyncRowOutcome.serverError:
        // Named, like the shell's late-failure toast (docs/sync.md § A
        // failure names its record, once): the answer may come well after
        // the Save, while the user is busy elsewhere on the form. No action:
        // the form is right here, its banner and Save are the way on — never
        // the Outbox.
        final rowId = vm.failedAttemptRowId;
        final row = rowId == null
            ? null
            : await services.db.outboxDao.byId(rowId);
        final type = row == null
            ? null
            : services.entityRegistry.byWireName(row.entityType)?.type;
        String? record;
        if (row != null && type != null && mounted) {
          record = await failedRecordLabel(
            db: services.db,
            registry: services.entityRegistry,
            tr: (key, [params]) => mounted ? context.tr(key, params) : key,
            type: type,
            companyId: row.companyId,
            entityId: row.entityId,
            payloadLabel: SyncRepository.recordLabelOf(row),
          );
        }
        if (!mounted) return;
        Notify.error(
          context,
          failedChangeTitle(
            (key, [params]) => context.tr(key, params),
            kind: null,
            record: record,
          ),
          detail: vm.submitError,
        );
        final existingId = widget.existingId;
        if (existingId != null && !vm.savesAsCreate) {
          await _linkFailedCreate(services, _companyId, existingId);
        }
      case SyncRowOutcome.discarded:
        Notify.warning(context, context.tr('save_discarded_before_sent'));
      case SyncRowOutcome.validationFailed:
      case SyncRowOutcome.unconfirmed:
      case SyncRowOutcome.timeout:
        break;
    }
  }

  StreamSubscription<Object?>? _landedSub;

  /// [_followLandedCreate]'s check, kept so a move it could not make while
  /// the editor was out of sight is made when it comes back.
  Future<void> Function()? _checkLanded;

  /// A create landed while this editor was out of sight.
  bool _landedSwapWaiting = false;

  /// Whether this editor is the screen the user is on: its route the top one
  /// in its navigator, and its branch the shown one — `StatefulShellRoute.
  /// indexedStack` keeps every visited branch mounted behind `TickerMode`.
  /// Registers both as dependencies, so [didChangeDependencies] runs again
  /// when either changes.
  bool _onStage() =>
      TickerMode.valuesOf(context).enabled &&
      (ModalRoute.isCurrentOf(context) ?? true);

  /// Has focus while anything in the form does — a field, or a picker whose
  /// popover is open (the popover keeps its field focused).
  final FocusNode _formFocus = FocusNode(
    debugLabel: 'entity-edit-form',
    skipTraversal: true,
    canRequestFocus: false,
  );

  /// A dialog, sheet or page is open over this editor, in its own navigator
  /// or in the app's: a date's calendar, Add Items. It has taken the focus
  /// from the form, and its answer goes to the form that opened it. Not so in
  /// a branch the user has left, which nothing covers.
  bool _covered() =>
      TickerMode.valuesOf(context).enabled && !isInFront(context);

  /// How long the form is left alone once what covered it has closed: the
  /// answer may be worked on before it is put in (Add Items reads the tasks'
  /// dates first).
  static const _kAnswerTime = Duration(milliseconds: 500);

  final Set<_FormWait> _formWaits = {};

  /// Runs [then] once the form can be rebuilt without taking anything from
  /// under the user's hands: nothing covers it and, with [blurred], focus has
  /// left it. Asked each time the focus moves, which a dialog's opening and
  /// closing both do.
  void _whenFormIsFree({required bool blurred, required VoidCallback then}) {
    final wait = _FormWait();
    void ask() {
      if (!mounted) return;
      if (_covered()) {
        wait.covered = true;
        wait.timer?.cancel();
        return;
      }
      // From its closing, whatever has the focus: a form at rest gets it back
      // at once (`FocusOwnerKeeper`), so a blur is over before this is.
      if (wait.covered) {
        wait.covered = false;
        wait.timer?.cancel();
        wait.timer = Timer(_kAnswerTime, ask);
        return;
      }
      if (wait.timer?.isActive ?? false) return;
      if (blurred && _formFocus.hasFocus) return;
      wait.cancel();
      _formWaits.remove(wait);
      then();
    }

    wait.listener = ask;
    _formWaits.add(wait);
    FocusManager.instance.addListener(ask);
    if (_covered()) wait.covered = true;
  }

  bool _awaitingBlur = false;

  /// Runs [then] once, the next time focus leaves the form for something
  /// other than a dialog over it.
  void _awaitFormBlur(Future<void> Function() then) {
    if (_awaitingBlur) return;
    _awaitingBlur = true;
    _whenFormIsFree(
      blurred: true,
      then: () {
        _awaitingBlur = false;
        unawaited(then());
      },
    );
  }

  /// The time a record was saved, on its way to the editor this one moves to:
  /// `/x/new` to `/x/<id>/edit`, and a `tmp_` id to the real one. One at a
  /// time, for the next editor only.
  static ({String key, DateTime at})? _movingSavedAt;

  String _savedAtKey(String id) => '$_companyId|${widget.basePath}/$id';

  void _carrySavedAt(String id, DateTime at) =>
      _movingSavedAt = (key: _savedAtKey(id), at: at);

  DateTime? _takeSavedAt(String id) {
    final moving = _movingSavedAt;
    _movingSavedAt = null;
    return moving?.key == _savedAtKey(id) ? moving?.at : null;
  }

  /// An editor opened on a `tmp_` id — a new record saved a moment ago,
  /// whose create the outbox is still sending — moves to the record's real
  /// id once it lands, if the form holds no edit: there it reads the
  /// server's copy (the number it assigned) and loses the "not synced yet"
  /// strip. A form with an edit stays (docs/after-saving.md § Save never
  /// waits for the server).
  ///
  /// Moving or not, the form stands on the server's copy from the landing on
  /// ([_rebaseOnLanded]): a form that stayed — an edit in it, a field
  /// focused, out of sight — kept the copy it opened on, so its next Save
  /// sent back blanks the server had filled (the terms, wiped), and a PDF
  /// from it asked for the `tmp_` id (invoiceninja/app#246).
  ///
  /// Asked once now (the create may have landed while the editor opened) and
  /// again whenever a row of this entity lands ([SyncRepository.landed], an
  /// in-memory stream), each time a one-shot `id_remap` read — not a Drift
  /// watch, whose timers a widget test cannot settle.
  ///
  /// Only while the editor's branch is shown: `go` from a branch the
  /// user has left switched back to it, so a create landing minutes later
  /// pulled the user out of Clients into the invoice they had saved. Out of
  /// sight, the move waits until the editor is shown again.
  void _followLandedCreate(Services services, String existingId) {
    if (!isUnsynced(existingId) ||
        widget.basePath == null ||
        widget.onSaved != null) {
      return;
    }
    Future<void> check() async {
      final String? realId;
      try {
        realId = await services.db.idRemapDao.resolveAnyType(existingId);
      } catch (_) {
        return;
      }
      if (realId == null || !mounted || _vm == null) return;
      // A save in progress: its own landing asks again.
      if (_vm!.isSaving) return;
      await _rebaseOnLanded(services, _vm!, existingId, realId);
      final vm = _vm;
      if (!mounted || vm == null) return;
      if (vm.isDirty || vm.isSaving) return;
      if (!TickerMode.valuesOf(context).enabled) {
        _landedSwapWaiting = true;
        return;
      }
      // Not under the user's hands: a field being typed in, a picker's
      // popover open over it (which keeps its field focused) or a dialog it
      // opened would be torn down mid-gesture. Asked again once focus leaves
      // the form.
      if (_formFocus.hasFocus || _covered()) {
        _awaitFormBlur(check);
        return;
      }
      unawaited(_landedSub?.cancel());
      _landedSub = null;
      _checkLanded = null;
      if (vm.savedAt case final at?) _carrySavedAt(realId, at);
      context.go(
        editorPathAfterCreate(
          basePath: widget.basePath!,
          id: realId,
          isFullView:
              routerStateOf(context).uri.queryParameters['view'] == 'full',
        ),
        // The same form on the same record, now under its real id: no
        // transition (`paneRoutePage`).
        extra: kLandedCreateSwap,
      );
    }

    _checkLanded = check;
    try {
      _landedSub = services.sync.landed
          .where((m) => m.entityType == widget.entityTypeName)
          .listen((_) => unawaited(check()), onError: (Object _) {});
    } catch (_) {
      // A host without a sync engine (a test's fake): nothing lands.
    }
    unawaited(check());
  }

  /// Put [vm] — a form opened on the `tmp_` copy of a record whose create
  /// has landed as [realId] — on the server's copy, in place: its original
  /// becomes the stored record, and an edit in it is carried over that
  /// record by the screen's [EntityEditScreenScaffold.carryEdit], which lays
  /// only what the user changed over it. Its next Save then updates the real
  /// record without sending back what the server filled in on create (the
  /// number, default terms and footer, invitation keys), and an action from
  /// it acts on the real id.
  ///
  /// Nothing is rebuilt: the user may be typing, or have a picker open. A
  /// field shows what it showed until the form moves to the real id or is
  /// reloaded after its next Save. Once only; a screen without `carryEdit`
  /// keeps the copy it opened on, as before.
  Future<void> _rebaseOnLanded(
    Services services,
    VM vm,
    String existingId,
    String realId,
  ) async {
    final carry = widget.carryEdit;
    final opened = vm.original;
    if (carry == null || opened == null) return;
    if (widget.entityIdOf(opened) != existingId) return;
    // A save of it still out holds an edit the stored copy lacks; its
    // landing reloads the form from the server ([_onBackgroundSaveSettled]).
    if (vm.hasSaveInBackground) return;
    final T? stored;
    try {
      // A `tmp_` id reads the record under the id it landed as.
      stored = await widget.fetchExisting(
        context,
        services,
        _companyId,
        existingId,
      );
    } catch (_) {
      return;
    }
    if (!mounted || stored == null || !identical(_vm, vm)) return;
    if (vm.isSaving || vm.hasSaveInBackground) return;
    if (!identical(vm.original, opened)) return;
    if (widget.entityIdOf(stored) != realId) return;
    final edited = vm.isDirty ? vm.draft : null;
    vm.adoptSavedRecord(stored);
    if (edited == null) return;
    final result = carry(opened, edited, stored);
    if (result.record != stored) vm.adoptUnsavedDraft(result.record);
    if (result.dropped.isNotEmpty) {
      Notify.warning(
        context,
        context.tr('contacts_changed_while_saving_not_kept'),
      );
    }
  }

  StreamSubscription<SyncEvent>? _failedSub;
  bool Function()? _failureOwner;

  /// An editor on a record that has never synced shows a later failure of
  /// its saves — the create's 422 most of all — as the form that made the
  /// save would have. A new record's Save moves its form here while the
  /// create is still out, and the form that awaited it is gone; this one read
  /// the outbox only as it opened, before the answer, so the rejection reached
  /// nothing but the shell's toast, whose View opened this same editor.
  /// While it is on screen the shell leaves the notice to it
  /// ([EntityEditScreenScaffold.showsFailuresOf]).
  void _followFailedSaves(Services services, String existingId) {
    if (!isUnsynced(existingId) || _failedSub != null) return;
    final owner = _failureOwner = () => mounted && _vm != null && _onStage();
    EntityEditScreenScaffold._failureOwners[existingId] = owner;
    try {
      _failedSub = services.sync.events
          .where(
            (e) =>
                (e is ValidationFailedEvent || e is DeadEvent) &&
                e.entityId == existingId,
          )
          .listen((_) {
            if (!mounted || _vm == null) return;
            unawaited(_hydrateFailedSync(services, _companyId, existingId));
          }, onError: (Object _) {});
    } catch (_) {
      // A host without a sync engine (a test's fake): nothing fails.
    }
  }

  /// Read the record again after [_loadFailed], behind the spinner a load
  /// with no seed shows.
  void _retryLoad() {
    setState(() {
      _loadFailed = false;
      _ready = false;
    });
    _load(context.read<Services>(), _companyId, widget.existingId!);
  }

  @override
  Widget build(BuildContext context) {
    if (_notFound) {
      final body = EmptyState(
        icon: Icons.search_off_outlined,
        title: context.tr('not_found'),
      );
      if (widget.embedded) return body;
      return Scaffold(
        appBar: AppBar(title: Text(widget.titleWhileLoading(context))),
        body: body,
      );
    }
    if (_loadFailed) {
      final body = EmptyState(
        icon: Icons.error_outline,
        title: context.tr('an_error_occurred'),
        action: FilledButton.tonal(
          // Centred: constrain the width, or the theme's full-width default
          // stretches it edge to edge.
          style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
          onPressed: _retryLoad,
          child: Text(context.tr('retry')),
        ),
      );
      if (widget.embedded) return body;
      return Scaffold(
        appBar: AppBar(title: Text(widget.titleWhileLoading(context))),
        body: body,
      );
    }
    if (!_ready || _vm == null) {
      // Embedded mode skips the Scaffold even on the loading state so
      // the parent shell's chrome doesn't briefly disappear before the
      // form renders.
      if (widget.embedded) {
        return const Center(child: CircularProgressIndicator());
      }
      return Scaffold(
        appBar: AppBar(title: Text(widget.titleWhileLoading(context))),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    final vm = _vm!;
    // Rebuild the whole scaffold when the VM notifies. `canSave` (below) and
    // `EntityEditScaffold`'s `PopScope.canPop` are both plain values read at
    // build time; this State has no other listener on the VM, so without this
    // they froze at their first-ready value. That left Save permanently
    // disabled on every screen whose `canSave` depends on `vm.isDirty`
    // (Expense Category and Payment Link could not be created OR edited at
    // all), and made the back-swipe / predictive-back discard guard dead code.
    // The sibling settings scaffolds already do exactly this.
    return Focus(
      focusNode: _formFocus,
      child: KeyedSubtree(
        key: ValueKey(_generation),
        child: KeyedSubtree(
          key: _formKey,
          child: ListenableBuilder(
            listenable: vm,
            builder: (context, _) => _scaffold(context, vm),
          ),
        ),
      ),
    );
  }

  /// The place of [target] under [root], as [_verticalScrollViews] writes
  /// one, or null when it isn't under it.
  static String? _pathOf(Element root, Element target) {
    String? found;
    void visit(Element element, String path) {
      var index = 0;
      element.visitChildren((child) {
        if (found != null) return;
        final childPath = '$path/${child.widget.runtimeType}#${index++}';
        if (identical(child, target)) {
          found = childPath;
          return;
        }
        visit(child, childPath);
      });
    }

    visit(root, '');
    return found;
  }

  /// The element at [path] under [root], or null.
  static Element? _elementAt(Element root, String path) {
    Element? found;
    void visit(Element element, String at) {
      var index = 0;
      element.visitChildren((child) {
        if (found != null) return;
        final childPath = '$at/${child.widget.runtimeType}#${index++}';
        if (childPath == path) {
          found = child;
        } else if (path.startsWith('$childPath/')) {
          visit(child, childPath);
        }
      });
    }

    visit(root, '');
    return found;
  }

  /// Give the focus back to the field that had it when the save began — the
  /// save took it away to commit the field. On the same form, that node; on
  /// a reloaded one, the focus node at the same place in the new tree, a few
  /// frames given for it to build (docs/after-saving.md).
  void _refocus(FocusNode? node, {String? path, int frames = 10}) {
    if (path == null) {
      final context = node?.context;
      if (node != null &&
          context != null &&
          context.mounted &&
          node.canRequestFocus) {
        node.requestFocus();
      }
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final root = _formKey.currentContext as Element?;
      final element = root == null ? null : _elementAt(root, path);
      // The node the field hands its `Focus` (a text field always does). Read
      // off the widget, not looked up: `Focus.of` from here would make the
      // element depend on its own scope.
      final target = element?.widget;
      final found = target is Focus ? target.focusNode : null;
      if (found != null && found.canRequestFocus) {
        found.requestFocus();
      } else if (frames > 0) {
        _refocus(null, path: path, frames: frames - 1);
        WidgetsBinding.instance.scheduleFrame();
      }
    });
  }

  /// Every vertical scroll view under [root] that is scrolled, keyed by its
  /// place in the tree: the widget type and child index of each element on
  /// the way down. A reload rebuilds the same tree, so the same scroll view
  /// gets the same path — whatever else comes and goes beside it (a PDF
  /// pane's loading state, a multi-line field), which matching by count or
  /// order could not survive.
  static Map<String, ScrollPosition> _verticalScrollViews(BuildContext? root) {
    final out = <String, ScrollPosition>{};
    if (root == null) return out;
    // Only the form's own scroll views: the outermost vertical ones, and none
    // inside a text field — a multi-line field's offset could otherwise land
    // on another field when a sibling comes or goes.
    void visit(Element element, String path) {
      var index = 0;
      element.visitChildren((child) {
        final childPath = '$path/${child.widget.runtimeType}#${index++}';
        if (child.widget is EditableText) return;
        if (child is StatefulElement && child.state is ScrollableState) {
          final position = (child.state as ScrollableState).position;
          if (position.axis == Axis.vertical) {
            if (position.hasPixels) out[childPath] = position;
            return;
          }
        }
        visit(child, childPath);
      });
    }

    visit(root as Element, '');
    return out;
  }

  static Map<String, double> _verticalScrollOffsets(BuildContext? root) => {
    for (final MapEntry(:key, value: position) in _verticalScrollViews(
      root,
    ).entries)
      if (position.pixels != 0) key: position.pixels,
  };

  /// Put the remounted form's scroll views back where they were, each matched
  /// by its path ([_verticalScrollViews]). Content that arrives a few frames
  /// late (a stream, a fetch) would clamp the jump short, so an offset past
  /// the current extent waits a few frames for it before settling for the end.
  void _restoreScrollOffsets(Map<String, double> offsets, {int frames = 10}) {
    if (offsets.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final views = _verticalScrollViews(_formKey.currentContext);
      final pending = <String, double>{};
      for (final MapEntry(:key, value: offset) in offsets.entries) {
        final position = views[key];
        if (position == null || !position.hasContentDimensions) {
          if (frames > 0) pending[key] = offset;
          continue;
        }
        if (offset > position.maxScrollExtent && frames > 0) {
          pending[key] = offset;
          continue;
        }
        position.jumpTo(
          offset.clamp(position.minScrollExtent, position.maxScrollExtent),
        );
      }
      if (pending.isNotEmpty) {
        _restoreScrollOffsets(pending, frames: frames - 1);
        WidgetsBinding.instance.scheduleFrame();
      }
    });
  }

  /// Leave for the record, as every save did before "After Saving".
  void _leaveForRecord(BuildContext context, VM vm, T saved) =>
      goAfterEntitySave(
        context,
        isCreate: vm.isCreate,
        basePath: widget.basePath!,
        savedId: widget.entityIdOf(saved),
      );

  /// After a plain Save: stay in the editor when "After Saving" says so and
  /// the record may be edited still, else go to the record.
  Future<void> _afterPlainSave(BuildContext context, VM vm, T saved) async {
    final viewsNew = widget.viewsNewRecord && widget.existingId == null;
    if (viewsNew || !staysInEditorAfterSave(context)) {
      _leaveForRecord(context, vm, saved);
      return;
    }
    final services = context.read<Services>();
    final mayStay = widget.canKeepEditing;
    if (mayStay != null &&
        !await mayStay(context, services, _companyId, saved)) {
      if (context.mounted) _leaveForRecord(context, vm, saved);
      return;
    }
    if (!context.mounted) return;
    final existingId = widget.existingId;
    if (existingId != null) {
      vm.noteSavedAt(DateTime.now());
      // An edit made while the save was out is still only in this form,
      // which stays dirty with it: a reload would throw it away.
      if (vm.editedDuringSave) {
        _refocus(focusAtSaveOf(vm));
        return;
      }
      // A save that went to the background stored exactly what it sent, so
      // there is nothing to read back yet: the form rebases on that draft
      // and stays, keeping the view model that watches the row — whose
      // landing reloads the server's copy ([_onBackgroundSaveSettled]).
      // An answer that came already (while the save settled) is read here:
      // a success reloads now, a rejection is on the form.
      if (vm.lastSaveWentToBackground) {
        _afterSaveRan.add(vm);
        final sent = vm.lastSentDraft;
        if (vm.hasSaveInBackground && sent != null) {
          vm.adoptSavedRecord(sent);
        } else if (vm.lastBackgroundOutcome == SyncRowOutcome.success) {
          await _reloadInTurn(services, existingId);
          return;
        }
        _refocus(focusAtSaveOf(vm));
        return;
      }
      if (!await _reloadInTurn(services, existingId) && context.mounted) {
        _leaveForRecord(context, vm, saved);
      }
      return;
    }
    // A new record: its editor is `/x/<id>/edit`, under the real id once the
    // create has landed (online, the save waited for it) and under its
    // `tmp_` id otherwise — an editor that follows the swap like a record
    // screen does. Staying on `/x/new` would make a second record on the
    // next Save, and restore a blank form after a restart.
    final savedId = widget.entityIdOf(saved);
    if (savedId.isEmpty) {
      _leaveForRecord(context, vm, saved);
      return;
    }
    final id = isUnsynced(savedId)
        ? await services.db.idRemapDao.resolveAnyType(savedId) ?? savedId
        : savedId;
    if (!context.mounted) return;
    final sent = vm.lastSentDraft;
    if (vm.editedDuringSave && widget.carryEdit != null && sent != null) {
      final carried = EntityEditScreenScaffold._carriedEdits
        ..removeWhere(
          (_, c) =>
              DateTime.now().difference(c.at) >=
              EntityEditScreenScaffold._kCarryTtl,
        );
      carried['$_companyId|${widget.basePath}/$id'] = (
        sent: sent,
        edited: vm.draft,
        at: DateTime.now(),
      );
    }
    _carrySavedAt(id, DateTime.now());
    context.go(
      editorPathAfterCreate(
        basePath: widget.basePath!,
        id: id,
        isFullView:
            routerStateOf(context).uri.queryParameters['view'] == 'full',
      ),
    );
  }

  /// Whether [stored] is [draft] on the wire: the same record, and nothing
  /// its `toApiJson` carries differs. Read through the screen's [carryEdit],
  /// which compares exactly that and hands back the stored record itself when
  /// nothing changed (`carryChangedFields`); a screen without one never
  /// matches, and keeps the rebuild.
  bool _sameOnTheWire(T stored, T draft) {
    final carry = widget.carryEdit;
    if (carry == null) return false;
    if (widget.entityIdOf(stored) != widget.entityIdOf(draft)) return false;
    final carried = carry(stored, draft, stored);
    return identical(carried.record, stored) && carried.dropped.isEmpty;
  }

  Future<bool>? _reloadInFlight;

  /// View models whose plain Save went to the background and has run its
  /// after-save step, so a landing's reload is theirs to make
  /// ([_onBackgroundSaveSettled]); before it, [_afterPlainSave] reads the
  /// answer instead.
  final Set<GenericEditViewModel<T>> _afterSaveRan = {};

  /// [_reloadAfterSave] of whichever view model the form holds when its turn
  /// comes, one reload at a time: a plain Save's reload (of the local copy,
  /// when the save went to the background) and the one its landing makes
  /// (of the server's copy) would otherwise race, and the older read could
  /// swap in last. [noteFocus]: give the focus back to where the user is
  /// now, not where they were when they saved.
  Future<bool> _reloadInTurn(
    Services services,
    String existingId, {
    bool noteFocus = false,
  }) {
    final prior = _reloadInFlight;
    final next = () async {
      if (prior != null) await prior.catchError((Object _) => false);
      final current = _vm;
      if (!mounted || current == null) return true;
      if (noteFocus) {
        noteFocusAtSave(current, FocusManager.instance.primaryFocus);
      }
      return _reloadAfterSave(services, current, existingId);
    }();
    _reloadInFlight = next;
    return next;
  }

  /// Swap in a view model built from the stored record — the server's copy
  /// once an online save landed, which carries what the server set (totals,
  /// the number, invitation keys), so the next Save never sends the draft it
  /// replaced. False when the record can't be read back.
  Future<bool> _reloadAfterSave(
    Services services,
    VM old,
    String existingId,
  ) async {
    final fresh = await widget.fetchExisting(
      context,
      services,
      _companyId,
      existingId,
    );
    if (!mounted || fresh == null) return false;
    // Another reload swapped the form meanwhile: it holds the stored record.
    if (!identical(_vm, old)) return true;
    // An edit typed since the save came back (while the record was read):
    // this form holds it, dirty, and a reload would throw it away.
    if (old.isDirty) {
      _refocus(focusAtSaveOf(old));
      return true;
    }
    // The common case: the server kept the record as the form sent it. On
    // the wire the stored copy is the draft, so no field could be showing a
    // stale value — rebase the view model on it and keep the form, instead
    // of tearing down and rebuilding it (a 50-line invoice's whole table).
    if (_sameOnTheWire(fresh, old.draft)) {
      old.adoptSavedRecord(fresh);
      _refocus(focusAtSaveOf(old));
      await _hydrateFailedSync(services, _companyId, existingId);
      if (!mounted || !identical(_vm, old)) return true;
      await hydrateUnconfirmed(
        services,
        companyId: _companyId,
        entityType: widget.entityTypeName,
        entityId: existingId,
        vm: old,
      );
      return true;
    }
    // A calendar or Add Items is open over the form: its answer is for the
    // form that opened it. Read again once it has closed.
    if (_covered()) {
      final free = Completer<void>();
      _whenFormIsFree(blurred: false, then: free.complete);
      await free.future;
      if (!mounted || !identical(_vm, old)) return true;
      return _reloadAfterSave(services, old, existingId);
    }
    final next = (widget.reloadVm ?? widget.buildVm)(
      context,
      services,
      _companyId,
      fresh,
    );
    next.formUiState.addAll(old.formUiState);
    if (old.savedAt case final at?) next.noteSavedAt(at);
    _wire(services, next);
    _keeper?.attach(next);
    final offsets = _verticalScrollOffsets(_formKey.currentContext);
    final root = _formKey.currentContext as Element?;
    final focused = focusAtSaveOf(old)?.context;
    final focusPath = root == null || focused == null || !focused.mounted
        ? null
        : _pathOf(root, focused as Element);
    setState(() {
      _vm = next;
      _generation++;
      _formKey = GlobalKey();
    });
    _restoreScrollOffsets(offsets);
    if (focusPath != null) _refocus(null, path: focusPath);
    // After the frame that unmounts the form bound to it.
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    await _hydrateFailedSync(services, _companyId, existingId);
    if (!mounted || !identical(_vm, next)) return true;
    await hydrateUnconfirmed(
      services,
      companyId: _companyId,
      entityType: widget.entityTypeName,
      entityId: existingId,
      vm: next,
    );
    return true;
  }

  Widget _scaffold(BuildContext context, VM vm) {
    final canSave = !_provisional && (widget.canSave?.call(vm) ?? !vm.isSaving);
    return EntityEditScaffold<T>(
      vm: vm,
      canSave: canSave,
      // A provisional form's actions (Mark Sent, Email, Clone, ⌘P) would run
      // on the list's copy, which may be older than the stored one.
      actionsEnabled: !_provisional,
      embedded: widget.embedded,
      savesInBackground: true,
      actionsBuilder: widget.actionsBuilder == null
          ? null
          : (ctx, onTap, saveButton) =>
                widget.actionsBuilder!(ctx, vm, onTap, saveButton),
      saveParamFor: widget.saveParamFor,
      confirmSaveParam: widget.confirmSaveParam,
      confirmSave: widget.confirmSave == null
          ? null
          : (ctx) => widget.confirmSave!(ctx, vm),
      onAfterSaveAction: widget.onAfterSaveAction,
      onAfterSaveActionOnCreate: widget.onAfterSaveActionOnCreate,
      printAction: widget.printAction,
      titleBuilder: (ctx) => widget.titleBuilder(ctx, vm),
      titleTrailing: widget.titleTrailingBuilder == null
          ? null
          : (ctx) =>
                widget.titleTrailingBuilder!(ctx, vm) ??
                const SizedBox.shrink(),
      bodyBuilder: (ctx) => _provisionalGuard(widget.bodyBuilder(ctx, vm)),
      topBanner: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Persistent "this record hasn't synced" strip when editing an
          // offline-created (`tmp_`) record — renders nothing otherwise.
          SyncFirstBanner(entityId: widget.existingId),
          // Unsaved changes found for this record that nobody closed —
          // offered back, never applied on their own.
          if (_offeredDrafts case final drafts? when drafts.isNotEmpty)
            RecoveredDraftBanner(
              when: _offeredWhen,
              recordChanged: _offeredRecordChanged,
              onRestore: () => unawaited(_restoreDraft(vm, drafts)),
              onDiscard: () => unawaited(_discardDrafts(drafts)),
            ),
          // Builder so the retry closure resolves the `FormSaveScope` that
          // `EntityEditScaffold` installs *below* this method's context —
          // re-submitting through the scope reuses the one save path (unfocus
          // + flush hooks + dead-row relink) instead of forking a second one.
          Builder(
            builder: (bannerContext) => SaveFailedBanner(
              vm: vm,
              onDiscard: () => _discardFailedSync(vm),
              onRetry: () async =>
                  FormSaveScope.maybeOf(bannerContext)?.trySubmit(),
              presentFieldErrors: widget.presentFieldErrors,
            ),
          ),
          if (widget.bannerBuilder case final banner?) banner(context, vm),
        ],
      ),
      resetToEmpty: () => widget.resetToEmpty(vm),
      onSaveRejected: () async {
        // Fresh 422 landed — re-link to the new dead row so a subsequent
        // Discard tap targets *this* failure, not the prior cached id. A new
        // record's draft has no id; its row is under the attempt's temp id.
        final services = context.read<Services>();
        final draftId = widget.entityIdOf(vm.draft);
        await _hydrateFailedSync(
          services,
          _companyId,
          draftId.isNotEmpty ? draftId : (vm.recoveryTempId ?? ''),
        );
      },
      onSaveFailed: () async {
        // The record's create can fail after the form opened: its edits then
        // die waiting on it, and saving another only queues one more that
        // can't go. From then on the form sends the create again, as one
        // opened after the create failed does.
        final existingId = widget.existingId;
        if (existingId == null || vm.savesAsCreate) return;
        await _linkFailedCreate(
          context.read<Services>(),
          _companyId,
          existingId,
        );
      },
      onSaved: (ctx, saved) async {
        // A fresh save queued a new outbox row; the prior dead row's
        // payload is stale. Delete it so the Outbox screen doesn't keep
        // showing the failure indefinitely.
        await _cleanupPriorDeadRow(ctx.read<Services>(), vm);
        if (!ctx.mounted) return;
        if (widget.continueAfterSave?.call(ctx, vm) ?? false) return;
        final onSaved = widget.onSaved;
        if (onSaved != null) {
          await onSaved(ctx, vm, saved);
        } else {
          await _afterPlainSave(ctx, vm, saved);
        }
      },
      // A save an action made finishes the job: it goes to the record
      // whatever "After Saving" says.
      onSavedByAction: (ctx, saved) async {
        await _cleanupPriorDeadRow(ctx.read<Services>(), vm);
        if (!ctx.mounted) return;
        if (widget.continueAfterSave?.call(ctx, vm) ?? false) return;
        final onSaved = widget.onSaved;
        if (onSaved != null) {
          await onSaved(ctx, vm, saved);
        } else {
          _leaveForRecord(ctx, vm, saved);
        }
      },
      // The edit-mode after-save action path bypasses onSaved (the action owns
      // navigation), so run the same dead-row cleanup there too.
      onSaveCleanup: () => _cleanupPriorDeadRow(context.read<Services>(), vm),
    );
  }
}

/// An edit on its way from a create form to the record's editor — see
/// [EntityEditScreenScaffold._carriedEdits].
typedef _CarriedEdit = ({Object? sent, Object? edited, DateTime at});

/// The inline error for a [value] in [field] another record of [entityType]
/// already holds — the server's own words where Transifex has them
/// ("Invoice number already taken"), else the app's.
String numberTakenMessage(
  BuildContext context,
  String entityType,
  String field,
  String value,
) {
  if (field == 'id_number') return context.tr('id_number_already_taken');
  return switch (entityType) {
    'invoice' => context.tr('invoice_number_taken'),
    'quote' => context.tr('quote_number_taken'),
    'credit' => context.tr('credit_number_taken'),
    'expense' => context.tr('expense_number_taken'),
    'recurring_invoice' => context.tr('recurring_invoice_number_taken', {
      'number': value,
    }),
    _ => context.tr('number_already_taken'),
  };
}

/// What names the record in a draft's wire [json] — its number, its name, a
/// product's key — or `''`; for the label a draft is offered under
/// (docs/unsaved-edit-drafts.md).
String draftNameOf(Map<String, dynamic> json) {
  for (final key in const ['number', 'name', 'product_key']) {
    final value = json[key];
    if (value is String && value.trim().isNotEmpty) return value.trim();
  }
  return '';
}
