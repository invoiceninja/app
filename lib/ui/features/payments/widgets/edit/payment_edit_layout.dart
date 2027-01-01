import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/enabled_modules.dart';
import 'package:admin/data/models/domain/payment.dart';
import 'package:admin/data/repositories/client_settings_cascade.dart';
import 'package:admin/data/models/value/currency.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/entity_tags_field.dart';
import 'package:admin/ui/core/widgets/field_label.dart';
import 'package:admin/ui/core/widgets/form_field_pair.dart';
import 'package:admin/ui/core/widgets/locked_entity_field_row.dart';
import 'package:admin/ui/features/dashboard/widgets/card_shell.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/edit/entity_custom_fields_section.dart';
import 'package:admin/ui/core/edit/create_autofocus.dart';
import 'package:admin/ui/core/widgets/centered_form_column.dart';
import 'package:admin/ui/core/widgets/in_date_field.dart';
import 'package:admin/ui/core/widgets/last_used_marker.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/core/widgets/form_save_scope.dart';
import 'package:admin/ui/core/widgets/searchable_dropdown_field.dart';
import 'package:admin/ui/features/expense_categories/widgets/expense_category_picker_field.dart';
import 'package:admin/ui/features/payments/view_models/payment_edit_view_model.dart';
import 'package:admin/ui/core/widgets/formatter_host_mixin.dart';
import 'package:admin/ui/features/payments/widgets/edit/payment_allocations_footer.dart';
import 'package:admin/ui/features/payments/widgets/edit/payment_allocations_section.dart';
import 'package:admin/ui/features/payments/widgets/edit/payment_apply_invoices.dart';
import 'package:admin/ui/features/payments/widgets/edit/payment_invoice_picker.dart';
import 'package:admin/ui/features/payments/widgets/payment_type_picker_field.dart';
import 'package:admin/ui/features/payments/widgets/detail/payment_detail_allocations_tab.dart';
import 'package:admin/ui/features/payments/widgets/payment_applied_to.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/ui/core/edit/create_form_documents.dart';
import 'package:admin/ui/features/billing_shared/email/recipient_email_fix.dart';
import 'package:admin/ui/features/clients/widgets/client_picker_field_with_create.dart';
import 'package:admin/ui/core/fold_geometry.dart';

/// Edit + create form body for a Payment. Two-column on wide widths
/// (Expanded main + 360 px sidebar @ 1000 px), single centered column (≤820 px)
/// on narrow — and narrow is what it usually gets: the editor opens in a
/// 440–560 px slide-over panel. Main column: Received from (client, or an
/// invoice while no client is chosen), Details (amount | currency, date |
/// type, number | transaction reference), the create-only Apply to invoices
/// table + credits + Applied / Unapplied (above Details once a client is
/// chosen), Tags, and the create-only Email receipt switch. Sidebar:
/// Currency conversion, Notes, Documents, Custom fields.
/// docs/entering-a-payment.md has the rules.
///
/// Currency / Payment Type use [SearchableDropdownField] per CLAUDE.md
/// § Forms — long-list bindings the user shouldn't have to memorize ids for;
/// Client is the server-searching `ClientPickerFieldWithCreate`, as in
/// `expense_edit_identity_section.dart`. Gateway is intentionally absent: it's set by the payment
/// processor, not user-editable (matches the React + legacy Flutter apps);
/// the detail screen surfaces it read-only.
class PaymentEditLayout extends StatefulWidget {
  const PaymentEditLayout({super.key, required this.vm});

  final PaymentEditViewModel vm;

  @override
  State<PaymentEditLayout> createState() => _PaymentEditLayoutState();
}

class _PaymentEditLayoutState extends State<PaymentEditLayout>
    with FormatterHostMixin {
  static const double _sidebarWidth = 360;

  /// The Amount field's, held here so the Client field can hand it the caret.
  final FocusNode _amountFocus = FocusNode();

  @override
  void dispose() {
    _amountFocus.dispose();
    super.dispose();
  }

  /// A client picked with Enter moves the caret on to a still-empty Amount, so
  /// a payment can be entered without the mouse (invoiceninja/app#276). After
  /// the frame: the pick moves the Details card below the client's invoices.
  void _focusAmountAfterPick() {
    if (!createAutofocus(vm.isCreate) ||
        vm.draft.clientId.isEmpty ||
        vm.draft.amount != Decimal.zero ||
        vm.draft.paymentables.isNotEmpty) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _amountFocus.requestFocus();
    });
  }

  @override
  void initState() {
    super.initState();
    // Load once; cached in `formatter` on this State so currency strings
    // can render `$1,234.50` instead of raw `Decimal.toString()`.
    loadFormatter(context.read<Services>(), widget.vm.companyId);
  }

  PaymentEditViewModel get vm => widget.vm;

  bool get _useComma => formatter?.settings.useCommaAsDecimalPlace ?? false;

  /// Effective currency for the money shown in the allocations editor.
  ///
  /// `draft.currencyId` alone is not enough: it is seeded only by the client
  /// dropdown's `onChanged`, so every other entry path — "Enter payment" from
  /// an invoice, "Apply credit", a restored deep link — arrives with it empty
  /// and the rows rendered in the COMPANY currency. Resolve from the client
  /// instead (client → group → company, `watchEffectiveClientCurrency`), and
  /// let an explicit pick in the currency dropdown win over it.
  Stream<String>? _clientCurrency;
  String? _clientCurrencyFor;

  Stream<String> _effectiveCurrencyStream(String clientId) {
    if (_clientCurrency != null && _clientCurrencyFor == clientId) {
      return _clientCurrency!;
    }
    final services = context.read<Services>();
    _clientCurrencyFor = clientId;
    return _clientCurrency = watchEffectiveClientCurrency(
      clients: services.clients,
      groups: services.groupSettings,
      companyId: vm.companyId,
      clientId: clientId,
    );
  }

  @override
  Widget build(BuildContext context) {
    // NO inner FormSaveScope here: this layout is the bodyBuilder of
    // EntityEditScreenScaffold, which already wraps the body in a
    // FormSaveScope wired to its own _onSave (navigation + success toast +
    // busy guard). An inner scope shadowed that (FormSaveScope.maybeOf returns
    // the NEAREST), so Enter called a bare vm.save() with no nav/toast and a
    // follow-up Save click created a DUPLICATE payment. Let the scaffold own it.
    return ListenableBuilder(
      listenable: vm,
      builder: (context, _) => LayoutBuilder(
        builder: (context, constraints) {
          final twoCol =
              constraints.maxWidth >= Breakpoints.entityFormMultiColumn;
          return SingleChildScrollView(
            padding: EdgeInsets.all(InSpacing.lg(context)),
            child: twoCol
                ? _wide(context)
                : CenteredFormColumn(child: _narrow(context)),
          );
        },
      ),
    );
  }

  Widget _wide(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: _mainColumn(context)),
        SizedBox(width: InSpacing.md(context)),
        SizedBox(width: _sidebarWidth, child: _sidebarColumn(context)),
      ],
    );
  }

  Widget _narrow(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _mainColumn(context),
        SizedBox(height: InSpacing.lg(context)),
        _sidebarColumn(context),
      ],
    );
  }

  Widget _mainColumn(BuildContext context) {
    // On a new payment with a client chosen, the invoices come straight
    // after the client — picking them is the next step, and on a phone the
    // Details card pushed them a screen down (invoiceninja/app#213). Until a
    // client is chosen the Received from card's invoice picker is that step,
    // so the Applied / Unapplied footer stays below Details. The two blocks
    // are keyed so the move reorders them instead of remounting Details'
    // fields.
    final applyBlock = vm.isCreate ? _applyBlock(context) : null;
    final applyFirst = applyBlock != null && vm.draft.clientId.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _ReceivedFromSection(
          vm: vm,
          formatter: formatter,
          onClientPickedWithEnter: _focusAmountAfterPick,
        ),
        // A saved payment's invoices and credits, each the way into its
        // record: on a desktop Save keeps the editor open, so without it the
        // invoice a payment just paid was a search away (beta feedback,
        // 2026-12-05).
        if (!vm.isCreate && paymentAllocationsOf(vm.draft).isNotEmpty) ...[
          SizedBox(height: InSpacing.lg(context)),
          KeyedSubtree(
            key: const ValueKey('payment-applied-to'),
            child: _Section(
              title: context.tr('invoices'),
              children: [
                PaymentAppliedToList(
                  payment: vm.draft,
                  companyId: vm.companyId,
                  formatter: formatter,
                ),
              ],
            ),
          ),
        ],
        if (applyFirst) ...[
          SizedBox(height: InSpacing.lg(context)),
          applyBlock,
        ],
        SizedBox(height: InSpacing.lg(context)),
        KeyedSubtree(
          key: const ValueKey('payment-details'),
          child: _DetailsSection(
            vm: vm,
            amountFocus: _amountFocus,
            useCommaAsDecimalPlace: _useComma,
            formatter: formatter,
            clientCurrency: _effectiveCurrencyStream(vm.draft.clientId),
          ),
        ),
        if (applyBlock != null && !applyFirst) ...[
          SizedBox(height: InSpacing.lg(context)),
          applyBlock,
        ],
        SizedBox(height: InSpacing.lg(context)),
        DashboardCardShell(
          title: context.tr('tags'),
          child: EntityTagsField(
            entityType: 'payment',
            selectedIds: vm.draft.tagIds,
            onChanged: vm.setTagIds,
          ),
        ),
        // A new payment's receipt goes with the create; an existing one's is
        // the action bar's Send Email (see `PaymentActions.editScreenItemsFor`).
        if (vm.isCreate) ...[
          SizedBox(height: InSpacing.lg(context)),
          PaymentEmailReceiptSwitch(vm: vm),
        ],
      ],
    );
  }

  /// The create-only Apply to invoices table, credits and Applied /
  /// Unapplied footer — placed by [_mainColumn].
  Widget _applyBlock(BuildContext context) {
    return KeyedSubtree(
      key: const ValueKey('payment-apply'),
      child: StreamBuilder<String>(
        stream: _effectiveCurrencyStream(vm.draft.clientId),
        builder: (context, snap) {
          final currencyId = vm.draft.currencyId.isNotEmpty
              ? vm.draft.currencyId
              : (snap.data ?? '');
          final hasClient = vm.draft.clientId.isNotEmpty;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Until a client is chosen the Received from card's invoice
              // picker is the way in; then its open invoices, ticked.
              if (hasClient) ...[
                PaymentApplyInvoicesSection(
                  vm: vm,
                  formatter: formatter,
                  currencyId: currencyId,
                ),
                SizedBox(height: InSpacing.lg(context)),
                _CreditsSectionGate(
                  vm: vm,
                  formatter: formatter,
                  currencyId: currencyId,
                ),
                SizedBox(height: InSpacing.md(context)),
              ],
              PaymentAllocationsFooter(
                vm: vm,
                formatter: formatter,
                currencyId: currencyId,
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _sidebarColumn(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        PaymentCurrencyConversionSection(vm: vm, formatter: formatter),
        SizedBox(height: InSpacing.lg(context)),
        _NotesSection(vm: vm),
        SizedBox(height: InSpacing.lg(context)),
        _CustomFieldsSection(vm: vm, formatter: formatter),
        if (vm.showsDocuments) FormDocumentsCard(vm: vm),
      ],
    );
  }
}

/// Who paid: the Client, and — on a new payment with none chosen yet — the
/// invoice picker beneath it, which fills the client from the invoice
/// (React's "client *or* invoice"). Once a client is chosen the Apply to
/// invoices table takes over: it lists that client's invoices with the
/// picked one ticked.
class _ReceivedFromSection extends StatelessWidget {
  const _ReceivedFromSection({
    required this.vm,
    required this.formatter,
    required this.onClientPickedWithEnter,
  });
  final PaymentEditViewModel vm;
  final Formatter? formatter;
  final VoidCallback onClientPickedWithEnter;

  @override
  Widget build(BuildContext context) {
    return _Section(
      title: context.tr('received_from'),
      children: [
        _ClientPicker(vm: vm, onPickedWithEnter: onClientPickedWithEnter),
        if (vm.isCreate && vm.draft.clientId.isEmpty) ...[
          const _OrDivider(),
          PaymentInvoicePicker(vm: vm, formatter: formatter),
        ],
      ],
    );
  }
}

/// The payment itself, two fields to a row so it fits the slide-over panel
/// the editor opens in: Amount | Currency, Date | Number (a saved payment
/// only), Type | Transaction reference.
class _DetailsSection extends StatelessWidget {
  const _DetailsSection({
    required this.vm,
    required this.amountFocus,
    required this.useCommaAsDecimalPlace,
    required this.formatter,
    required this.clientCurrency,
  });
  final PaymentEditViewModel vm;
  final FocusNode amountFocus;
  final bool useCommaAsDecimalPlace;
  final Formatter? formatter;
  final Stream<String> clientCurrency;

  @override
  Widget build(BuildContext context) {
    return _Section(
      title: context.tr('details'),
      children: [
        // Controller-based so the auto-sync from allocations
        // (`PaymentEditViewModel.replacePaymentables`) actually updates
        // the visible text. `TextFormField(initialValue: …)` only consumes
        // its seed on first build, which would freeze this field at zero
        // while `draft.amount` drifts upward as the user picks invoices.
        FormFieldPair(
          left: _AmountField(
            vm: vm,
            focusNode: amountFocus,
            useCommaAsDecimalPlace: useCommaAsDecimalPlace,
          ),
          right: _CurrencyPicker(
            vm: vm,
            formatter: formatter,
            clientCurrency: clientCurrency,
          ),
        ),
        // Number only on a saved payment, beside its date: a new one gets the
        // next number from the server, and React and v1 show no Number field
        // on create either. Date keeps the left slot either way, so nothing
        // that may hold focus moves when a create becomes an edit.
        FormFieldPair(
          left: InDateField(
            labelText: context.tr('date'),
            value: vm.draft.date?.toDateTime(),
            formatter: formatter,
            onChanged: (dt) =>
                vm.setDate(dt == null ? null : Date(dt.year, dt.month, dt.day)),
          ),
          right: vm.isCreate
              ? const SizedBox.shrink()
              : LabeledField(
                  label: context.tr('number'),
                  child: TextFormField(
                    initialValue: vm.draft.number,
                    decoration: InputDecoration(
                      labelText: context.tr('number'),
                      errorText: vm.fieldErrorFor('number'),
                    ),
                    onChanged: vm.setNumber,
                    autocorrect: false,
                  ),
                ),
        ),
        // The type and its reference side by side, and one after the other
        // on a phone, never split by another field (invoiceninja/app#248).
        FormFieldPair(
          left: _PaymentTypePicker(vm: vm),
          right: LabeledField(
            label: context.tr('transaction_reference'),
            child: TextFormField(
              initialValue: vm.draft.transactionReference,
              decoration: InputDecoration(
                labelText: context.tr('transaction_reference'),
              ),
              onChanged: vm.setTransactionReference,
              autocorrect: false,
            ),
          ),
        ),
        if (vm.offersFee)
          FormFieldPair(
            left: LabeledField(
              label: context.tr('payment_fee'),
              child: TextFormField(
                initialValue: vm.feeInput,
                decoration: InputDecoration(
                  labelText: context.tr('payment_fee'),
                  helperText: context.tr('payment_fee_help'),
                  helperMaxLines: 2,
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: vm.setFee,
                textInputAction: TextInputAction.done,
                onFieldSubmitted: (_) =>
                    FormSaveScope.maybeOf(context)?.trySubmit(),
              ),
            ),
            right: vm.fee > Decimal.zero
                ? ExpenseCategoryPickerField(
                    companyId: vm.companyId,
                    selectedId: vm.feeCategoryId,
                    onChanged: (c) => vm.setFeeCategoryId(c?.id ?? ''),
                  )
                : const SizedBox.shrink(),
          ),
      ],
    );
  }
}

class _NotesSection extends StatelessWidget {
  const _NotesSection({required this.vm});
  final PaymentEditViewModel vm;

  @override
  Widget build(BuildContext context) {
    return _Section(
      title: context.tr('notes'),
      children: [
        LabeledField(
          label: context.tr('private_notes'),
          child: TextFormField(
            textCapitalization: TextCapitalization.sentences,
            initialValue: vm.draft.privateNotes,
            decoration: InputDecoration(
              labelText: context.tr('private_notes'),
              // Who reads it — the client never sees a payment's notes.
              helperText: context.tr('private_notes_hint'),
            ),
            maxLines: 4,
            onChanged: vm.setPrivateNotes,
          ),
        ),
      ],
    );
  }
}

class _CustomFieldsSection extends StatelessWidget {
  const _CustomFieldsSection({required this.vm, required this.formatter});
  final PaymentEditViewModel vm;
  final Formatter? formatter;

  @override
  Widget build(BuildContext context) {
    // Type-aware, gated by the company's configured `payment1..4` labels —
    // self-collapses (renders nothing) when no slots are configured.
    return EntityCustomFieldsSection(
      keyPrefix: 'payment',
      companyId: vm.companyId,
      formatter: formatter,
      cardTitle: context.tr('custom_fields'),
      gapBelow: InSpacing.lg(context),
      values: [
        vm.draft.customValue1,
        vm.draft.customValue2,
        vm.draft.customValue3,
        vm.draft.customValue4,
      ],
      onChanged: [
        vm.setCustomValue1,
        vm.setCustomValue2,
        vm.setCustomValue3,
        vm.setCustomValue4,
      ],
    );
  }
}

/// The payment's Client.
///
/// **Frozen once the payment exists**, like the Amount field below —
/// `UpdatePaymentRequest` pins it (`'client_id' => ['sometimes','bail',
/// Rule::in([$this->payment->client_id])]`), and the invoices and credits a
/// payment is applied to are validated against that same client. A changed
/// client 422s into a dead outbox row the user can only discard
/// (invoiceninja/app#158).
///
/// Payment is the one locked host with no Clone action, so it gets the plain
/// copy rather than the one that names Clone as the way out.
class _ClientPicker extends StatefulWidget {
  const _ClientPicker({required this.vm, required this.onPickedWithEnter});
  final PaymentEditViewModel vm;
  final VoidCallback onPickedWithEnter;

  @override
  State<_ClientPicker> createState() => _ClientPickerState();
}

/// The shared server-searching client field (`ClientPickerFieldWithCreate`),
/// as on every other form. It used to be a [SearchableDropdownField] over a
/// `watchPage(loadedPages: 100)` built inside `build` — under the form's
/// `ListenableBuilder`, so every keystroke in Amount, Number or Notes made a
/// new stream and re-read and re-decoded up to 5,000 clients (a slow laptop
/// with a large account felt it; docs/pickers.md).
class _ClientPickerState extends State<_ClientPicker> {
  /// Bumped when the user backs out of a change: the field commits its pick
  /// before telling us, so a declined switch remounts it, which re-reads the
  /// client the payment still holds. The remounted field takes focus back —
  /// the old one had it, and the dialog's return can't restore it to a
  /// disposed node.
  int _generation = 0;

  /// A new payment that opened with no client puts the caret here
  /// (invoiceninja/app#250); one opened on a client (New Payment from the
  /// client's page) starts at the Amount instead — [_AmountField].
  late final bool _focusOnOpen =
      createAutofocus(vm.isCreate) && vm.draft.clientId.isEmpty;

  PaymentEditViewModel get vm => widget.vm;

  @override
  Widget build(BuildContext context) {
    if (!vm.isCreate) {
      return LockedClientFieldRow(
        clientId: vm.draft.clientId,
        helperText: context.tr('locked_after_save'),
        errorText: vm.fieldErrorFor('client_id'),
      );
    }
    return ClientPickerFieldWithCreate(
      key: ValueKey('payment-client-$_generation'),
      companyId: vm.companyId,
      selectedClientId: vm.draft.clientId,
      label: context.tr('client'),
      errorText: vm.fieldErrorFor('client_id'),
      onSelected: (c) => _onClientChanged(context, c),
      autofocus: _generation > 0 || _focusOnOpen,
      onPickedWithEnter: widget.onPickedWithEnter,
    );
  }

  Future<void> _onClientChanged(BuildContext context, Client? next) async {
    final nextId = next?.id ?? '';
    if (nextId == vm.draft.clientId) return;
    // If the user has already allocated paymentables, switching client
    // would orphan them. Confirm first.
    if (vm.draft.paymentables.isNotEmpty) {
      final ok = await showDialog<bool>(
        context: context,
        anchorPoint: foldAnchorPoint(context),
        builder: (ctx) => AlertDialog(
          title: Text(ctx.tr('change_client')),
          content: Text(ctx.tr('change_client_clears_allocations')),
          actions: [
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(64, 40),
                  ),
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: Text(ctx.tr('cancel')),
                ),
                const SizedBox(width: 8),
                PrimaryDialogAction(
                  label: ctx.tr('continue_label'),
                  onPressed: () => Navigator.of(ctx).pop(true),
                ),
              ],
            ),
          ],
        ),
      );
      if (ok != true) {
        if (mounted) setState(() => _generation++);
        return;
      }
      vm.switchClient(
        nextId,
        clientCurrencyId: next?.currencyId ?? '',
        clearAllocations: true,
      );
    } else {
      // The currency follows the client (`switchClient`).
      vm.switchClient(nextId, clientCurrencyId: next?.currencyId ?? '');
    }
  }
}

/// "or", between the Client and Invoice pickers.
class _OrDivider extends StatelessWidget {
  const _OrDivider();

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(child: Divider(color: tokens.border)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(
              context.tr('or'),
              style: TextStyle(fontSize: 12, color: tokens.ink3),
            ),
          ),
          Expanded(child: Divider(color: tokens.border)),
        ],
      ),
    );
  }
}

/// Blank until the user or the client names a currency; the empty field then
/// says the one the payment is in — the client's, its group's or the
/// company's — as its placeholder, like an expense's (`ExpenseCurrencyPicker`).
class _CurrencyPicker extends StatelessWidget {
  const _CurrencyPicker({
    required this.vm,
    required this.formatter,
    required this.clientCurrency,
  });
  final PaymentEditViewModel vm;
  final Formatter? formatter;

  /// The client's own or its group's currency id; empty for the company's.
  final Stream<String> clientCurrency;

  @override
  Widget build(BuildContext context) {
    final services = context.read<Services>();
    final currencies = services.statics.currencies.values.toList()
      ..sort((a, b) => a.code.compareTo(b.code));
    Currency? selected;
    for (final c in currencies) {
      if (c.id == vm.draft.currencyId) {
        selected = c;
        break;
      }
    }
    String label(Currency c) => '${c.code} · ${c.name}';
    return StreamBuilder<String>(
      stream: clientCurrency,
      builder: (context, snap) {
        // Nothing until the client's is known: the company's would flash.
        final resolved = snap.data;
        final inherited = resolved == null
            ? null
            : services.statics.currencies[resolved.isNotEmpty
                  ? resolved
                  : formatter?.settings.currencyId ?? ''];
        return SearchableDropdownField<Currency>(
          label: context.tr('currency'),
          items: currencies,
          initialValue: selected,
          displayString: label,
          idOf: (c) => c.id,
          onChanged: (c) => vm.setCurrencyId(c?.id ?? ''),
          hintText: inherited == null ? null : label(inherited),
          errorText: vm.fieldErrorFor('currency_id'),
        );
      },
    );
  }
}

class _PaymentTypePicker extends StatelessWidget {
  const _PaymentTypePicker({required this.vm});
  final PaymentEditViewModel vm;

  @override
  Widget build(BuildContext context) {
    return PaymentTypePickerField(
      companyId: vm.companyId,
      label: context.tr('type'),
      selectedId: vm.draft.typeId,
      onChanged: vm.setTypeId,
      errorText: vm.fieldErrorFor('type_id'),
      helper: vm.typeSeedSource == PaymentTypeSeedSource.lastPayment
          ? const LastPaymentTypeMarker()
          : null,
    );
  }
}

/// "Last used for this client", under a new payment's Type when it was taken
/// from the client's last payment rather than the Default Payment Type — the
/// one case where the value would otherwise be a surprise
/// (docs/payment-types.md).
class LastPaymentTypeMarker extends StatelessWidget {
  const LastPaymentTypeMarker({super.key});

  @override
  Widget build(BuildContext context) =>
      const LastUsedMarker('last_used_for_this_client');
}

/// Optional currency-conversion sub-form, behind a "Convert currency" toggle:
/// an exchange-currency picker, the rate, and the converted amount — either
/// of the last two can be typed, and the other follows. The payment stores
/// only the rate (there is no foreign-amount field), so a typed converted
/// amount is turned into the rate that produces it
/// ([PaymentEditViewModel.setConvertedAmount]), as React and v1 do.
///
/// Open from the start when the payment already converts (a currency, or a
/// rate other than 1 — the server sets both for a client billed in another
/// currency) or the company asks for it on every manual payment
/// (`convert_payment_currency`, Settings → Online Payments, v1 parity);
/// otherwise until the user flips the switch.
class PaymentCurrencyConversionSection extends StatefulWidget {
  const PaymentCurrencyConversionSection({
    super.key,
    required this.vm,
    required this.formatter,
  });
  final PaymentEditViewModel vm;
  final Formatter? formatter;

  @override
  State<PaymentCurrencyConversionSection> createState() =>
      _PaymentCurrencyConversionSectionState();
}

class _PaymentCurrencyConversionSectionState
    extends State<PaymentCurrencyConversionSection> {
  /// The user's own choice; null until they flip the switch.
  bool? _toggled;
  late final Stream<Company?> _company = context
      .read<Services>()
      .company
      .watchCompany(widget.vm.companyId);

  PaymentEditViewModel get vm => widget.vm;

  /// Whether the payment converted when the section opened. Read once, not
  /// live: on a payment with a rate but no exchange currency, typing the rate
  /// through `1` (on the way to `1.08`) would otherwise make it read as "not
  /// converting" and unmount the field being typed in.
  late final bool _openedConverting = () {
    final rate = vm.draft.exchangeRate;
    return vm.draft.exchangeCurrencyId.isNotEmpty ||
        (rate != Decimal.one && rate != Decimal.zero);
  }();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Company?>(
      stream: _company,
      builder: (context, snap) => _build(
        context,
        enabled:
            _toggled ??
            (_openedConverting ||
                (vm.isCreate && (snap.data?.convertPaymentCurrency ?? false))),
      ),
    );
  }

  Widget _build(BuildContext context, {required bool enabled}) {
    final services = context.read<Services>();
    final currencies = services.statics.currencies.values.toList()
      ..sort((a, b) => a.code.compareTo(b.code));
    Currency? selected;
    for (final c in currencies) {
      if (c.id == vm.draft.exchangeCurrencyId) {
        selected = c;
        break;
      }
    }
    final useComma = widget.formatter?.settings.useCommaAsDecimalPlace ?? false;

    return _Section(
      title: context.tr('currency_conversion'),
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(context.tr('convert_currency')),
          value: enabled,
          onChanged: (v) {
            setState(() => _toggled = v);
            // Clearing the foreign currency + resetting the rate keeps the
            // wire payload single-currency when the user turns this off.
            if (!v) {
              vm.setExchangeCurrencyId('');
              vm.setExchangeRate('1');
            }
          },
        ),
        if (enabled) ...[
          const SizedBox(height: 12),
          SearchableDropdownField<Currency>(
            label: context.tr('exchange_currency'),
            items: currencies,
            initialValue: selected,
            displayString: (c) => '${c.code} · ${c.name}',
            idOf: (c) => c.id,
            onChanged: (c) {
              vm.setExchangeCurrencyId(c?.id ?? '');
              // Seed the rate from the two currencies' base (vs-USD) rates so
              // the user doesn't have to look it up (React parity). Leaves the
              // rate untouched when it can't be resolved.
              if (c != null) {
                final rate = crossCurrencyRate(
                  services.statics.currencies,
                  fromExpenseCurrencyId: vm.draft.currencyId,
                  toInvoiceCurrencyId: c.id,
                );
                if (rate != null) vm.setExchangeRate(rate.toString());
              }
            },
            errorText: vm.fieldErrorFor('exchange_currency_id'),
          ),
          // Focus-aware so typing a decimal rate (e.g. `1.08`) isn't reseeded
          // mid-keystroke; still updates when the currency-pick auto-seeds it
          // or a typed converted amount sets it.
          _RateField(vm: vm, useCommaAsDecimalPlace: useComma),
          _ConvertedAmountField(
            vm: vm,
            formatter: widget.formatter,
            currency: selected,
            useCommaAsDecimalPlace: useComma,
          ),
        ],
      ],
    );
  }
}

/// The converted amount — `amount × rate` in the exchange currency — as an
/// input. Typing it sets the rate ([PaymentEditViewModel.setConvertedAmount]);
/// while it is not focused it follows the amount and the rate. Blank while
/// nothing is converted yet (no currency, rate 1), as in v1, so the form
/// doesn't present the unconverted amount as a conversion; disabled while the
/// amount is zero, since no rate turns zero into anything.
class _ConvertedAmountField extends StatefulWidget {
  const _ConvertedAmountField({
    required this.vm,
    required this.formatter,
    required this.currency,
    required this.useCommaAsDecimalPlace,
  });
  final PaymentEditViewModel vm;
  final Formatter? formatter;
  final Currency? currency;
  final bool useCommaAsDecimalPlace;

  @override
  State<_ConvertedAmountField> createState() => _ConvertedAmountFieldState();
}

class _ConvertedAmountFieldState extends State<_ConvertedAmountField> {
  late final TextEditingController _controller = TextEditingController(
    text: _seed(),
  );
  final FocusNode _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    widget.vm.addListener(_onVmChanged);
    _focusNode.addListener(_onFocusChanged);
  }

  String _seed() {
    final draft = widget.vm.draft;
    if (draft.exchangeCurrencyId.isEmpty &&
        draft.effectiveExchangeRate == Decimal.one) {
      return '';
    }
    final converted = draft.amount * draft.effectiveExchangeRate;
    final f = widget.formatter;
    if (f != null) {
      return f.inputMoney(converted, currencyId: draft.exchangeCurrencyId);
    }
    final precision = widget.currency?.precision ?? 2;
    return decimalInputText(converted.round(scale: precision));
  }

  void _reseed() {
    final next = _seed();
    if (_controller.text == next) return;
    _controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
  }

  // Never under the user's cursor; the typed figure is what they meant.
  void _onVmChanged() {
    if (!_focusNode.hasFocus) _reseed();
  }

  // Leaving the field shows what the payment now holds — the typed figure,
  // tidied to the currency's precision — or, when the entry set nothing (a
  // blank, a zero), the figure the rate still gives.
  void _onFocusChanged() {
    if (!_focusNode.hasFocus) _reseed();
  }

  @override
  void dispose() {
    widget.vm.removeListener(_onVmChanged);
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final code = widget.currency?.code ?? '';
    return LabeledField(
      label: context.tr('converted_amount'),
      child: TextFormField(
        controller: _controller,
        focusNode: _focusNode,
        enabled: widget.vm.draft.amount != Decimal.zero,
        decoration: InputDecoration(
          labelText: context.tr('converted_amount'),
          suffixText: code.isEmpty ? null : code,
        ),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        onChanged: widget.vm.setConvertedAmount,
        // Enter saves, like every single-line field under the screen's scope.
        textInputAction: TextInputAction.done,
        onFieldSubmitted: (_) => FormSaveScope.maybeOf(context)?.trySubmit(),
      ),
    );
  }
}

/// A new payment's "Email payment receipt to the client" switch — the only
/// way a receipt goes with the create (the action bar's Send Email is left
/// off the new-payment form, or a switched-on receipt went twice). Seeded
/// from `client_manual_payment_notification`
/// (`seedPaymentReceiptDefault`).
///
/// Switching it on checks the client's primary contact has an address — the
/// receipt goes nowhere otherwise (invoiceninja/ui#3400) — and offers to add
/// one; declined, it stays off.
class PaymentEmailReceiptSwitch extends StatelessWidget {
  const PaymentEmailReceiptSwitch({super.key, required this.vm});
  final PaymentEditViewModel vm;

  Future<void> _onChanged(BuildContext context, bool on) async {
    final clientId = vm.draft.clientId;
    if (on && clientId.isNotEmpty) {
      final ok = await ensureRecipientEmail(
        context,
        context.read<Services>(),
        companyId: vm.companyId,
        clientId: clientId,
        invitations: null,
      );
      if (!ok || vm.isDisposed) return;
    }
    vm.sendEmail = on;
  }

  @override
  Widget build(BuildContext context) {
    // The shared card, with the tile's own padding standing in for the
    // card's; clipped so the tile's hover and splash keep the corners.
    return DashboardCardShell(
      padding: EdgeInsets.zero,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(InRadii.r3),
        child: SwitchListTile(
          contentPadding: EdgeInsetsDirectional.symmetric(
            horizontal: InSpacing.lg(context),
          ),
          title: Text(context.tr('email_receipt')),
          value: vm.sendEmail,
          onChanged: (v) => _onChanged(context, v),
        ),
      ),
    );
  }
}

/// One of the form's cards: the shared edit-form card
/// ([DashboardCardShell]), the one every other edit screen's fields sit in.
/// It used to be a hand-drawn twin with its own title size, padding and no
/// shadow.
class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return DashboardCardShell(
      title: title,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    );
  }
}

class _CreditsSectionGate extends StatefulWidget {
  const _CreditsSectionGate({
    required this.vm,
    required this.formatter,
    required this.currencyId,
  });
  final PaymentEditViewModel vm;
  final Formatter? formatter;
  final String? currencyId;

  @override
  State<_CreditsSectionGate> createState() => _CreditsSectionGateState();
}

class _CreditsSectionGateState extends State<_CreditsSectionGate> {
  // Memoize the company watch — without this the StreamBuilder cancels +
  // resubscribes on every parent rebuild (every amount keystroke flows
  // through `vm.notifyListeners()` and rebuilds this whole subtree).
  Stream<Company?>? _stream;

  Stream<Company?> _resolveStream(BuildContext context) {
    if (_stream != null) return _stream!;
    final services = context.read<Services>();
    return _stream = services.company.watchCompany(widget.vm.companyId);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Company?>(
      stream: _resolveStream(context),
      builder: (context, snapshot) {
        final company = snapshot.data;
        if (company == null) return const SizedBox.shrink();
        if (!isModuleEnabled(company.enabledModules, EnabledModule.credits)) {
          return const SizedBox.shrink();
        }
        return PaymentAllocationsSection(
          kind: AllocationKind.credit,
          paymentables: widget.vm.draft.paymentables,
          clientId: widget.vm.draft.clientId,
          // See the invoices section above: never `draft.amount` directly.
          paymentAmount: widget.vm.autoFillCap,
          onChanged: widget.vm.replacePaymentables,
          formatter: widget.formatter,
          currencyId: widget.currencyId,
          // Invoices section owns the "select a client first" hint — keep
          // the credits side silent to avoid the duplicate prompt.
          showClientFirstHint: false,
        );
      },
    );
  }
}

/// Controller-backed top-form Amount input. Re-seeds from `vm.draft.amount`
/// when the external value drifts (auto-sync from allocations) without
/// stealing the user's cursor or wiping mid-keystroke text.
class _AmountField extends StatefulWidget {
  const _AmountField({
    required this.vm,
    required this.focusNode,
    required this.useCommaAsDecimalPlace,
  });
  final PaymentEditViewModel vm;

  /// The layout's, so it outlives this field.
  final FocusNode focusNode;
  final bool useCommaAsDecimalPlace;

  @override
  State<_AmountField> createState() => _AmountFieldState();
}

class _AmountFieldState extends State<_AmountField> {
  late final TextEditingController _controller;
  FocusNode get _focusNode => widget.focusNode;

  /// The first field still to fill on a new payment that opened on a client
  /// and no amount (invoiceninja/app#250): the Client picker takes the caret
  /// only when it is blank. Read once, as the field mounts.
  late final bool _autofocus =
      createAutofocus(widget.vm.isCreate) &&
      widget.vm.draft.clientId.isNotEmpty &&
      widget.vm.draft.amount == Decimal.zero;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: decimalInputText(widget.vm.draft.amount),
    );
    widget.vm.addListener(_onVmChanged);
    _focusNode.addListener(_onFocusChanged);
  }

  /// An amount cleared and left follows the invoices again: their sum is what
  /// the server would take it as.
  void _onFocusChanged() {
    if (!_focusNode.hasFocus && _controller.text.trim().isEmpty) {
      widget.vm.followAppliedAmount();
    }
  }

  void _onVmChanged() {
    // Don't fight the user's typing — only re-seed when the external
    // Decimal differs from what's parsed in the field AND the field isn't
    // focused, unless the amount still follows the ticked invoices, which a
    // caret resting here must not stop. Compare on Decimal value so
    // trailing-zero variants ("100" vs "100.00") don't trigger a needless
    // reseed.
    if (_focusNode.hasFocus && widget.vm.isAmountDirty) return;
    final external = widget.vm.draft.amount;
    final typed =
        parseDecimal(
          _controller.text,
          useCommaAsDecimalPlace: widget.useCommaAsDecimalPlace,
        ) ??
        Decimal.zero;
    if (typed == external) return;
    final next = decimalInputText(external);
    _controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
  }

  @override
  void dispose() {
    widget.vm.removeListener(_onVmChanged);
    _focusNode.removeListener(_onFocusChanged);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The server ignores `amount` on PUT /payments/{id} (it is derived from
    // the payment's applications); React greys the field out on edit for the
    // same reason. Leaving it editable let users "change" the amount, get a
    // success toast, and watch the value snap back on the next sync.
    final locked = !widget.vm.isCreate;
    return LabeledField(
      label: context.tr('amount'),
      child: TextFormField(
        controller: _controller,
        focusNode: _focusNode,
        autofocus: _autofocus,
        enabled: !locked,
        decoration: InputDecoration(labelText: context.tr('amount')),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        onChanged: widget.vm.setAmount,
        // Enter saves, like every single-line field under the screen's scope.
        textInputAction: TextInputAction.done,
        onFieldSubmitted: (_) => FormSaveScope.maybeOf(context)?.trySubmit(),
      ),
    );
  }
}

/// Controller-backed exchange-rate input. Mirrors [_AmountField]: re-seeds from
/// `vm.draft.exchangeRate` when the external value drifts (e.g. the auto-rate
/// seed after picking an exchange currency) but never while focused — so a
/// decimal rate like `1.08` isn't clobbered mid-keystroke by the round-trip
/// through `parseDecimal` / `decimalInputText`.
class _RateField extends StatefulWidget {
  const _RateField({required this.vm, required this.useCommaAsDecimalPlace});
  final PaymentEditViewModel vm;
  final bool useCommaAsDecimalPlace;

  @override
  State<_RateField> createState() => _RateFieldState();
}

class _RateFieldState extends State<_RateField> {
  late final TextEditingController _controller;
  final FocusNode _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: decimalInputText(widget.vm.draft.exchangeRate),
    );
    widget.vm.addListener(_onVmChanged);
  }

  void _onVmChanged() {
    if (_focusNode.hasFocus) return;
    final external = widget.vm.draft.exchangeRate;
    final typed =
        parseDecimal(
          _controller.text,
          useCommaAsDecimalPlace: widget.useCommaAsDecimalPlace,
        ) ??
        Decimal.one;
    if (typed == external) return;
    final next = decimalInputText(external);
    _controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
  }

  @override
  void dispose() {
    widget.vm.removeListener(_onVmChanged);
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LabeledField(
      label: context.tr('exchange_rate'),
      child: TextFormField(
        controller: _controller,
        focusNode: _focusNode,
        decoration: InputDecoration(
          labelText: context.tr('exchange_rate'),
          errorText: widget.vm.fieldErrorFor('exchange_rate'),
        ),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        onChanged: widget.vm.setExchangeRate,
        // Enter saves, like every single-line field under the screen's scope.
        textInputAction: TextInputAction.done,
        onFieldSubmitted: (_) => FormSaveScope.maybeOf(context)?.trySubmit(),
      ),
    );
  }
}
