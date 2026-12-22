import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:go_router/go_router.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/shared_file_intake.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/vendor.dart';
import 'package:admin/data/models/value/currency.dart';
import 'package:admin/domain/expenses/expense_split.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/dialogs/confirm_action_dialog.dart';
import 'package:admin/ui/core/edit/entity_edit_field.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/field_action_button.dart';
import 'package:admin/ui/core/widgets/form_save_scope.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/clients/widgets/client_picker_field_with_create.dart';
import 'package:admin/ui/features/clients/widgets/edit/client_edit_field_pair.dart';
import 'package:admin/ui/features/dashboard/widgets/card_shell.dart';
import 'package:admin/ui/features/expense_categories/widgets/expense_category_picker_field.dart';
import 'package:admin/ui/features/expenses/view_models/expense_edit_view_model.dart';
import 'package:admin/ui/features/expenses/view_models/expense_split_draft.dart';
import 'package:admin/ui/features/expenses/review/review_card_view.dart'
    show isolatedValue;
import 'package:admin/ui/features/projects/widgets/project_picker_field.dart';
import 'package:admin/utils/formatting.dart';

final _log = Logger('SplitExpenseDialog');

/// New Expense's Split into expenses (docs/splitting-an-expense.md): checks
/// the form as a Save would, asks how to share it out, and creates the parts
/// in place of the one expense. Then on to the next receipt when the user
/// asked for an expense for each, else to the expense list.
Future<void> splitExpenseFromForm(
  BuildContext context,
  ExpenseEditViewModel vm,
) async {
  if (!vm.canSplit || vm.splitting) return;
  // Taken now: the card this context belongs to is rebuilt elsewhere when the
  // window crosses the form's two-column width with the dialog open.
  final services = context.read<Services>();
  final router = GoRouter.of(context);
  final toasts = Notify.capture(context);
  final l10n = Localization.of(context);
  vm.splitting = true;
  try {
    if (!await vm.validateAsSave() || !context.mounted) return;
    final formatter = await services.formatterFor(vm.companyId);
    if (!context.mounted || !vm.canSplit) return;
    final precision = formatter.precisionFor(currencyId: vm.draft.currencyId);
    final split = vm.splitDraft ??= ExpenseSplitDraft(
      whole: vm.draft,
      precision: precision,
      rateBetween: ({required from, required to}) => crossCurrencyRate(
        services.statics.currencies,
        fromExpenseCurrencyId: from,
        toInvoiceCurrencyId: to,
      ),
    );
    split.reopenOn(vm.draft, precision: precision);
    await showDialog<void>(
      context: context,
      anchorPoint: foldAnchorPoint(context),
      builder: (_) =>
          SplitExpenseDialog(vm: vm, split: split, formatter: formatter),
    );
  } finally {
    if (!vm.isDisposed) vm.splitting = false;
  }
  if (vm.isDisposed) return;
  final result = vm.takeSplitResult();
  if (result == null) return;
  final (:made, :later) = result;
  final first = made.first.id;
  toasts?.success(
    l10n?.lookup(
          made.length == 1 ? 'created_expense' : 'expense_split_created',
          {'count': '${made.length}'},
        ) ??
        '',
    action: NotifyAction(
      l10n?.lookup('view') ?? '',
      () => router.go('/expenses/$first?view=full'),
    ),
  );
  if (later.isEmpty) {
    router.go('/expenses');
    return;
  }
  services.stageCreateDraft(
    '/expenses',
    emptyExpense(),
    attachments: later.sublist(0, 1),
    laterReceipts: later.sublist(1),
  );
  router.go(SharedFileIntake.kTarget);
}

/// Shares one new expense out over several, by amount. Closing it (Back, Esc,
/// a click outside) keeps what was entered for the next time it opens; Cancel
/// drops it, asking first when there is anything to drop.
class SplitExpenseDialog extends StatefulWidget {
  const SplitExpenseDialog({
    super.key,
    required this.vm,
    required this.split,
    required this.formatter,
  });

  final ExpenseEditViewModel vm;
  final ExpenseSplitDraft split;
  final Formatter formatter;

  @override
  State<SplitExpenseDialog> createState() => _SplitExpenseDialogState();
}

class _SplitExpenseDialogState extends State<SplitExpenseDialog> {
  ExpenseSplitDraft get _split => widget.split;
  bool _creating = false;

  /// One form through the change from a phone's full screen to a window's
  /// dialog (a fold, a rotation, a resize), or its fields lose the focus.
  final _formKey = GlobalKey();

  Company? _company;
  Vendor? _vendor;
  StreamSubscription<Company?>? _companySub;
  StreamSubscription<Vendor?>? _vendorSub;

  @override
  void initState() {
    super.initState();
    final whole = _split.whole;
    if (whole.vendorId.isEmpty || whole.paymentDate == null) return;
    // Only for [_emailsVendor]: nothing else here asks for them.
    final services = context.read<Services>();
    final companyId = widget.vm.companyId;
    _companySub = services.company
        .watchCompany(companyId)
        .listen((c) => setState(() => _company = c));
    _vendorSub = services.vendors
        .watch(companyId: companyId, id: whole.vendorId)
        .listen((v) => setState(() => _vendor = v));
    unawaited(
      services.vendors
          .ensureLoaded(companyId: companyId, id: whole.vendorId)
          .then((_) {}, onError: (Object _) {}),
    );
  }

  @override
  void dispose() {
    unawaited(_companySub?.cancel());
    unawaited(_vendorSub?.cancel());
    super.dispose();
  }

  /// Whether Create has the server email the vendor more than once. One
  /// expense (the rest left out) emails once, as a plain Save does unsaid.
  bool get _emailsVendor =>
      _split.rows.length > 1 &&
      emailsPaidVendor(
        notifies: _company?.notifyVendorWhenPaid ?? false,
        expense: _split.whole,
        vendor: _vendor,
      );

  bool get _comma => widget.formatter.settings.useCommaAsDecimalPlace;

  String _money(Decimal amount) =>
      widget.formatter.money(amount, currencyId: _split.whole.currencyId);

  /// Null for an empty field.
  Decimal? _parse(String text) => text.trim().isEmpty
      ? null
      : parseDecimal(text, useCommaAsDecimalPlace: _comma) ?? Decimal.zero;

  Future<void> _create() async {
    if (_creating || !widget.vm.canSplit) return;
    // Enter, and a tap on touch, leave the field focused. What an emptied one
    // is filled with is shown before anything is created with it.
    if (_split.settle() || _split.status != ExpenseSplitStatus.ready) return;
    setState(() => _creating = true);
    final whole = _money(_split.total);
    try {
      final made = await widget.vm.createSplit(
        _split.build(
          partNote: (part, of) => context.tr('expense_split_note', {
            'part': '$part',
            'count': '$of',
            'amount': whole,
          }),
        ),
      );
      if (!mounted) return;
      if (made) {
        Navigator.of(context).pop();
        return;
      }
    } catch (e, st) {
      // Nothing was made: the parts are one transaction.
      _log.warning('Creating a split failed', e, st);
      if (mounted) Notify.error(context, context.tr('an_error_occurred'));
    }
    if (mounted) setState(() => _creating = false);
  }

  Future<void> _cancel() async {
    if (_split.touched) {
      final ok = await showConfirmActionDialog(
        context,
        title: context.tr('discard_changes'),
        destructive: true,
      );
      if (!ok || !mounted) return;
    }
    widget.vm.splitDraft = null;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_split, widget.vm]),
      builder: (context, _) {
        final narrow = MediaQuery.sizeOf(context).width < Breakpoints.wide;
        final ready =
            _split.status == ExpenseSplitStatus.ready &&
            !_creating &&
            // Not while a file shared in meanwhile is read into the form.
            widget.vm.canSplit;
        // Pinned over the buttons, so a greyed Create always has its reason in
        // view; on a phone at large text it would leave the fields no room.
        final pinStatus = !narrow || !_largeText(context);
        final form = FormSaveScope(
          key: _formKey,
          onSubmit: _create,
          enabled: ready,
          child: _form(context, withStatus: !pinStatus),
        );
        final cancel = OutlinedButton(
          style: OutlinedButton.styleFrom(minimumSize: const Size(64, 44)),
          onPressed: _creating ? null : _cancel,
          child: Text(context.tr('cancel')),
        );
        final count = _split.rows.length;
        final create = PrimaryDialogAction(
          label: count == 1
              ? context.tr('create')
              : context.tr('expense_split_create', {'count': '$count'}),
          enabled: ready,
          busy: _creating,
          // The first amount has the caret, and Enter there creates; the
          // button starts disabled, when Enter can't.
          autofocus: false,
          showEnterHint: false,
          onPressed: _create,
        );
        final title = Semantics(
          header: true,
          headingLevel: 1,
          child: Text(context.tr('expense_split_title')),
        );
        // Closing keeps the split, but not while it is being created.
        return PopScope(
          canPop: !_creating,
          child: narrow
              ? Dialog.fullscreen(
                  child: Scaffold(
                    appBar: AppBar(
                      leading: BackButton(
                        onPressed: _creating
                            ? null
                            : () => Navigator.of(context).pop(),
                      ),
                      title: title,
                    ),
                    body: SafeArea(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: SingleChildScrollView(
                              padding: EdgeInsets.all(InSpacing.lg(context)),
                              child: form,
                            ),
                          ),
                          _BottomBar(
                            status: pinStatus ? _status(context) : null,
                            cancel: cancel,
                            create: create,
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              : AlertDialog(
                  title: title,
                  content: SizedBox(
                    width: 640,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Flexible(child: SingleChildScrollView(child: form)),
                        SizedBox(height: InSpacing.md(context)),
                        _status(context),
                      ],
                    ),
                  ),
                  actions: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        cancel,
                        SizedBox(width: InSpacing.md(context)),
                        create,
                      ],
                    ),
                  ],
                ),
        );
      },
    );
  }

  Widget _form(BuildContext context, {required bool withStatus}) {
    final gap = SizedBox(height: InSpacing.md(context));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, row) in _split.rows.indexed) ...[
          _part(context, i, row),
          gap,
        ],
        if (_split.leavesOut) ...[_leftOut(context), gap],
        if (withStatus) ...[_status(context), gap],
        Wrap(
          spacing: InSpacing.sm,
          runSpacing: InSpacing.sm,
          children: [
            if (_split.canAddRow)
              FieldActionButton(
                icon: Icons.add,
                label: context.tr('expense_split_add'),
                onPressed: _split.addRow,
              ),
            if (!_split.leavesOut)
              FieldActionButton(
                icon: Icons.remove_circle_outline,
                label: context.tr('expense_split_leave_out'),
                onPressed: _split.startLeavingOut,
              ),
          ],
        ),
      ],
    );
  }

  Widget _amountField({
    required String label,
    required Decimal value,
    required ValueChanged<Decimal?> onChanged,
    bool autofocus = false,
    Widget? helper,
  }) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onFocusChange: (focused) {
      if (!focused && mounted) _split.settle();
    },
    child: EntityEditField(
      numeric: true,
      useCommaAsDecimalPlace: _comma,
      label: label,
      initial: decimalInputText(value),
      autofocus: autofocus,
      helper: helper,
      keyboardType: const TextInputType.numberWithOptions(
        decimal: true,
        signed: true,
      ),
      onChanged: (text) => onChanged(_parse(text)),
    ),
  );

  /// Says what it removes: the cards' buttons read alike without it.
  Widget _removeButton(
    BuildContext context,
    String what,
    VoidCallback onPressed,
  ) => IconButton(
    icon: const Icon(Icons.close, size: 18),
    tooltip: '${context.tr('remove')} · $what',
    onPressed: onPressed,
  );

  Widget _part(BuildContext context, int index, ExpenseSplitRow row) {
    final tiers = _split.taxTiers;
    final title = context.tr('expense_split_part', {'number': '${index + 1}'});
    final amount = _amountField(
      label: context.tr('amount'),
      value: _split.amountOf(row),
      autofocus: index == 0 && !_split.touched,
      onChanged: (v) => _split.setAmount(row, v),
    );
    final taxes = [
      for (final tier in tiers)
        _amountField(
          label: _split.taxName(tier).trim().isEmpty
              ? context.tr('tax')
              : _split.taxName(tier),
          value: _split.taxOf(row, tier) ?? Decimal.zero,
          // Which one a disabled Create is waiting for.
          helper: _split.taxMissing(row, tier)
              ? Text(
                  context.tr('required'),
                  style: TextStyle(color: context.inTheme.warningInk),
                )
              : null,
          onChanged: (v) => _split.setTax(row, tier, v),
        ),
    ];
    return DashboardCardShell(
      key: ValueKey(row.id),
      title: title,
      trailing: _split.canRemoveRow
          ? _removeButton(context, title, () => _split.removeRow(row))
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // The amount beside the one tax; two or three taxes under it.
          if (taxes.length == 1)
            ClientEditFieldPair(left: amount, right: taxes.single)
          else ...[
            amount,
            if (taxes.length > 1)
              ClientEditFieldPair(left: taxes[0], right: taxes[1]),
            if (taxes.length > 2) taxes[2],
          ],
          ExpenseCategoryPickerField(
            companyId: widget.vm.companyId,
            selectedId: row.categoryId,
            onChanged: (c) => _split.setCategory(row, c?.id ?? ''),
          ),
          ClientEditFieldPair(
            left: ClientPickerFieldWithCreate(
              companyId: widget.vm.companyId,
              selectedClientId: row.clientId,
              label: context.tr('client'),
              onSelected: (c) => _setClient(row, c),
            ),
            right: ProjectPickerField(
              companyId: widget.vm.companyId,
              clientId: row.clientId,
              selectedId: row.projectId,
              onChanged: (p) => _setProject(row, p?.id ?? '', p?.clientId),
            ),
          ),
          EntityEditField(
            label: context.tr('public_notes'),
            initial: row.publicNotes,
            onChanged: (v) => _split.setPublicNotes(row, v),
            maxLines: 3,
            minLines: 1,
            textCapitalization: TextCapitalization.sentences,
            hintText: row.shouldBeInvoiced
                ? context.tr('expense_line_hint')
                : null,
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(context.tr('should_be_invoiced')),
            value: row.shouldBeInvoiced,
            onChanged: (v) => _split.setShouldBeInvoiced(row, value: v),
          ),
          if (row.shouldBeInvoiced && widget.vm.documents.isNotEmpty)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(context.tr('expense_split_show_receipt')),
              subtitle: Text(context.tr('expense_split_show_receipt_help')),
              value: row.showReceipt,
              onChanged: (v) => _split.setShowReceipt(row, value: v),
            ),
        ],
      ),
    );
  }

  void _setClient(ExpenseSplitRow row, Client? client) => _split.setClient(
    row,
    client?.id ?? '',
    currencyId: client?.currencyId ?? '',
  );

  /// A project brings its client, as on the form: the server would move the
  /// expense to that client on save. Read first, for its currency.
  void _setProject(ExpenseSplitRow row, String projectId, String? clientId) {
    final id = clientId ?? '';
    if (id.isEmpty || id == row.clientId) {
      _split.setProject(row, projectId);
      return;
    }
    _split
      ..setClient(row, id)
      ..setProject(row, projectId);
    final services = context.read<Services>();
    unawaited(
      services.clients
          .watch(companyId: widget.vm.companyId, id: id)
          .first
          .then((client) {
            if (client != null && mounted && row.clientId == id) {
              _setClient(row, client);
            }
          })
          .catchError((Object _) {}),
    );
  }

  Widget _leftOut(BuildContext context) => DashboardCardShell(
    title: context.tr('expense_split_left_out'),
    trailing: _split.canStopLeavingOut
        ? _removeButton(
            context,
            context.tr('expense_split_left_out'),
            _split.stopLeavingOut,
          )
        : null,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _amountField(
          label: context.tr('amount'),
          value: _split.leftOut,
          onChanged: _split.setLeftOut,
        ),
        Text(
          context.tr('expense_split_left_out_help'),
          style: TextStyle(color: context.inTheme.ink3, fontSize: 13),
        ),
      ],
    ),
  );

  Widget _status(BuildContext context) {
    final tokens = context.inTheme;
    final status = _split.status;
    final ready = status == ExpenseSplitStatus.ready;
    String money(Decimal d) => isolatedValue(context, _money(d));
    final total = {'amount': money(_split.total)};
    final taxTotal = {'amount': money(_split.taxTotal)};
    final text = switch (status) {
      ExpenseSplitStatus.ready => [
        context.tr('expense_split_total', total),
        if (_split.taxTiers.isNotEmpty && _split.taxIsShared)
          context.tr('expense_split_tax_shared'),
      ].join(' '),
      ExpenseSplitStatus.amounts => context.tr('expense_split_amounts', total),
      ExpenseSplitStatus.left => context.tr('expense_split_left', {
        'amount': money(_split.difference),
      }),
      ExpenseSplitStatus.over => context.tr('expense_split_over', {
        'amount': money(_split.difference),
      }),
      ExpenseSplitStatus.taxesNeeded => context.tr(
        'expense_split_taxes',
        taxTotal,
      ),
      ExpenseSplitStatus.taxOver => context.tr('expense_split_tax_over'),
      ExpenseSplitStatus.taxLeft => context.tr(
        'expense_split_tax_left',
        taxTotal,
      ),
    };
    Widget line(IconData icon, Color color, String text) => Semantics(
      liveRegion: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: InSpacing.sm),
          Expanded(
            child: Text(text, style: TextStyle(color: tokens.ink2)),
          ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        line(
          ready ? Icons.check_circle : Icons.info_outline,
          ready ? tokens.paidInk : tokens.warningInk,
          text,
        ),
        // An email can't be taken back, so it is said before Create.
        if (_emailsVendor) ...[
          const SizedBox(height: InSpacing.sm),
          line(
            Icons.mail_outline,
            tokens.warningInk,
            context.tr('expense_split_vendor_emails'),
          ),
        ],
      ],
    );
  }
}

bool _largeText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(1) >= 1.3;

/// What the split still needs, then Cancel beside Create on a phone, one above the other when large text
/// leaves them no room.
class _BottomBar extends StatelessWidget {
  const _BottomBar({
    required this.status,
    required this.cancel,
    required this.create,
  });

  final Widget? status;

  final Widget cancel;
  final Widget create;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final stacked = _largeText(context);
    final gap = SizedBox(width: InSpacing.md(context), height: InSpacing.sm);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surface,
        border: Border(top: BorderSide(color: tokens.border)),
      ),
      child: Padding(
        padding: EdgeInsets.all(InSpacing.md(context)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (status case final status?) ...[status, gap],
            if (stacked) ...[
              create,
              gap,
              cancel,
            ] else
              Row(
                children: [
                  cancel,
                  gap,
                  Expanded(child: create),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
