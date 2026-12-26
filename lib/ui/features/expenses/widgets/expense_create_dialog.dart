import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/domain/expenses/receipt_scanner.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/dialogs/discard_changes_dialog.dart';
import 'package:admin/ui/core/edit/create_form_documents.dart';
import 'package:admin/ui/core/edit/entity_edit_field.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/attachments_plan_gate.dart';
import 'package:admin/ui/core/widgets/form_save_scope.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/clients/widgets/edit/client_edit_field_pair.dart';
import 'package:admin/ui/features/dashboard/widgets/card_shell.dart';
import 'package:admin/ui/features/expenses/view_models/expense_edit_view_model.dart';
import 'package:admin/ui/features/expenses/view_models/expense_edit_wiring.dart';
import 'package:admin/ui/features/expenses/widgets/edit/expense_edit_amount_tax_section.dart';
import 'package:admin/ui/features/expenses/widgets/edit/expense_edit_identity_section.dart';
import 'package:admin/ui/features/expenses/widgets/edit/receipt_read_banner.dart';

/// The short New Expense form the Add items sheet opens, so a part bought for
/// the job goes on the invoice without leaving it
/// (docs/invoice-task-lines.md): what was paid, to whom, for what, and the
/// receipt. The client and Should be invoiced are set for the user; the
/// markup is the sheet's own.
///
/// Creates through the normal offline-first pipeline and returns the created
/// expense, with a `tmp_` id when it hasn't synced yet. Null when cancelled.
///
/// [invoiceCurrencyId] is the currency the document bills in, resolved by the
/// caller (client, then group, then company); blank is the company's.
Future<Expense?> showExpenseCreateDialog(
  BuildContext context, {
  required String companyId,
  required String clientId,
  String invoiceCurrencyId = '',
}) {
  return showDialog<Expense>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    // Typed input: a stray barrier tap must not bin it.
    barrierDismissible: false,
    builder: (_) => _ExpenseCreateDialog(
      companyId: companyId,
      clientId: clientId,
      invoiceCurrencyId: invoiceCurrencyId,
    ),
  );
}

class _ExpenseCreateDialog extends StatefulWidget {
  const _ExpenseCreateDialog({
    required this.companyId,
    required this.clientId,
    required this.invoiceCurrencyId,
  });

  final String companyId;
  final String clientId;
  final String invoiceCurrencyId;

  @override
  State<_ExpenseCreateDialog> createState() => _ExpenseCreateDialogState();
}

class _ExpenseCreateDialogState extends State<_ExpenseCreateDialog> {
  late final Services _services;
  late final ExpenseEditViewModel _vm;
  bool _wired = false;

  /// Latched once the dialog has committed to popping, so the frame between
  /// `save()` clearing `isSaving` and the pop can't take a second submit
  /// (which would create a second expense).
  bool _closing = false;

  String _companyCurrencyId = '';

  /// The fields, under one key in both presentations: a fold or a resize
  /// across [Breakpoints.wide] moves the field being typed in instead of
  /// building it again (docs/foldables.md).
  final GlobalKey _fieldsKey = GlobalKey();

  // Not `initState`: the receipt note's wording is an inherited lookup.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_wired) return;
    _wired = true;
    final services = _services = context.read<Services>();
    final companyId = widget.companyId;
    _vm = ExpenseEditViewModel(
      repo: services.expenses,
      companyId: companyId,
      useCommaAsDecimalPlace:
          services
              .formatterIfReady(companyId)
              ?.settings
              .useCommaAsDecimalPlace ??
          false,
      sync: services.sync,
      connectivity: services.connectivity,
      // Shorter than the 30 s default: this modal is blocking another form.
      onlineSaveTimeout: const Duration(seconds: 8),
      discardFiles: services.sharedIntakeFiles.delete,
      history: expenseHistoryLookup(services, companyId),
      recordFingerprints: expenseFingerprintRecorder(services, companyId),
      receiptScanner: context.read<ReceiptScanner?>(),
      receiptFillContext: expenseReceiptFillContext(
        services,
        companyId,
        Localization.of(context),
      ),
    );
    unawaited(_seed());
  }

  /// The company's Expense Settings, then what the invoice decides.
  Future<void> _seed() async {
    try {
      final company = await _services.company
          .watchCompany(widget.companyId)
          .first;
      if (_vm.isDisposed) return;
      if (company != null) {
        _companyCurrencyId = company.settings.currencyId ?? '';
        _vm.seedCompanyDefaults(company);
      }
    } catch (_) {
      // Best effort: the form works without the company's defaults.
    }
    if (_vm.isDisposed) return;
    _vm.seedForInvoice(clientId: widget.clientId);
  }

  @override
  void dispose() {
    _vm.dispose();
    super.dispose();
  }

  Future<void> _handleClose() async {
    // Also guards the system back, which reaches here through PopScope:
    // popping mid-save would "cancel" an expense already written.
    if (_vm.isSaving || _closing) return;
    if (_vm.isDirty && !await showDiscardChangesDialog(context)) return;
    if (!mounted) return;
    _closing = true;
    // A failed attempt left a local `tmp_` expense and its outbox row. The
    // user is abandoning the form, so both go.
    await _discardFailedAttempt();
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  Future<void> _save() async {
    if (_vm.isSaving || _closing) return;
    // Read before the save: a successful one clears it, and the superseded
    // row below is found by it.
    final priorTmpId = _vm.recoveryTempId;
    _vm
      // A Save before the seed landed still bills this client.
      ..seedForInvoice(clientId: widget.clientId)
      ..flushPendingEdits()
      ..convertForInvoice(
        invoiceCurrencyId: widget.invoiceCurrencyId,
        companyCurrencyId: _companyCurrencyId,
        currencies: _services.statics.currencies,
      );
    final saved = await _vm.save();
    if (!mounted) return;

    if (saved == null && _vm.lastSaveWasDiscarded) {
      Notify.warning(context, context.tr('save_discarded_before_sent'));
      return;
    }

    if (saved == null && _vm.unconfirmedRowId != null) {
      // The create may already have gone through under an id the device never
      // learned. Saving again could make a second expense, so close, hand
      // back nothing, and say where the change waits for a decision.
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
      // Field errors render inline; the toast also covers a key this short
      // form has no field for. The failed attempt is kept on purpose:
      // `recoveryTempId` makes the next Save repair it in place, and Cancel
      // bins it ([_handleClose]).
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
    await _deletePriorDeadRow(priorTmpId);
    if (!mounted) return;
    // The create may have landed inside the await, in which case Drift holds
    // the real row and the tmp id is gone; `watch` resolves one to the other.
    // Time-boxed, so a stream that never emits can't strand the dialog.
    final fresh = await _services.expenses
        .watch(companyId: widget.companyId, id: saved.id)
        .first
        .timeout(const Duration(seconds: 2), onTimeout: () => null);
    if (!mounted) return;
    Navigator.of(context).pop(fresh ?? saved);
  }

  /// Drop a superseded 422's row after a successful re-save: the row only,
  /// never the expense just saved.
  Future<void> _deletePriorDeadRow(String? tmpId) async {
    if (tmpId == null) return;
    final row = await _services.db.outboxDao.findDeadSaveForEntity(
      companyId: widget.companyId,
      entityType: 'expense',
      entityId: tmpId,
    );
    if (row == null) return;
    await _services.sync.supersedeDeadSave(row.id);
    _vm.clearFailedSync();
  }

  /// Bin a failed attempt entirely, the never-synced local expense with it.
  /// Never one that went `unconfirmed`: it may have made the expense, so it
  /// waits in the Outbox.
  Future<void> _discardFailedAttempt() async {
    final tmpId = _vm.recoveryTempId;
    if (tmpId == null) return;
    final row = await _services.db.outboxDao.findDiscardableForEntity(
      companyId: widget.companyId,
      entityType: 'expense',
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

  Widget _title(BuildContext context) => Semantics(
    header: true,
    headingLevel: 1,
    child: Text(context.tr('new_expense')),
  );

  Widget _form(BuildContext context) => FormSaveScope(
    onSubmit: _save,
    enabled: !_vm.isSaving,
    child: _fields(context),
  );

  Widget _fullscreen(BuildContext context) {
    return Dialog.fullscreen(
      child: Scaffold(
        appBar: AppBar(
          title: _title(context),
          leading: IconButton(
            icon: const Icon(Icons.close),
            tooltip: context.tr('cancel'),
            onPressed: _vm.isSaving ? null : _handleClose,
          ),
        ),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: EdgeInsets.all(InSpacing.lg(context)),
            child: _form(context),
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
      title: _title(context),
      // Tight, not a loose maximum: `AlertDialog` asks its content for an
      // intrinsic width, which the fields' `LayoutBuilder` can't answer.
      content: SizedBox(
        width: 600,
        child: SingleChildScrollView(child: _form(context)),
      ),
      actions: [_actions(context)],
    );
  }

  Widget _fields(BuildContext context) {
    final gap = SizedBox(height: InSpacing.md(context));
    return Column(
      key: _fieldsKey,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ReceiptReadBanner(vm: _vm),
        ExpenseEditAmountTaxSection(vm: _vm, inDialog: true),
        // Straight after the amount, as on the full form's single column: a
        // receipt fills what is above and below it.
        gap,
        _receipt(context),
        gap,
        DashboardCardShell(
          title: context.tr('details'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              ClientEditFieldPair(
                left: ExpenseVendorPicker(vm: _vm),
                right: ExpenseCategoryPicker(vm: _vm, manageLink: false),
              ),
              // The words the invoice line will carry.
              EntityEditField(
                label: context.tr('description'),
                initial: _vm.draft.publicNotes,
                onChanged: _vm.setPublicNotes,
                maxLines: 4,
                minLines: 2,
                textCapitalization: TextCapitalization.sentences,
                hintText: context.tr('expense_line_hint'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// The files, without the full form's "an expense for each": this form
  /// makes one.
  Widget _receipt(BuildContext context) {
    final vm = _vm;
    return DashboardCardShell(
      title: context.tr('receipt'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (vm.canReadReceipt && attachmentsAllowed(context))
            Padding(
              padding: const EdgeInsets.only(bottom: InSpacing.sm),
              child: Text(
                context.tr('receipt_fill_hint'),
                style: TextStyle(color: context.inTheme.ink3, fontSize: 13),
              ),
            ),
          CreateFormDocumentsPanel(
            vm: vm,
            receipt: (
              reading: vm.readingReceipt,
              onReadFor: (source) =>
                  vm.canReadReceipt &&
                      !vm.isReadingReceipt &&
                      !vm.receiptWasRead(source)
                  ? () => vm.readReceipt(source)
                  : null,
            ),
          ),
        ],
      ),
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
          autofocus: false,
          // The pickers take Enter to pick, so the hint would sometimes lie.
          showEnterHint: false,
          onPressed: _save,
        ),
      ],
    );
  }
}
