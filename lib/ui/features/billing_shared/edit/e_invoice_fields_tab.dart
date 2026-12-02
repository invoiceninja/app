import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/example_hint.dart';
import 'package:admin/ui/core/widgets/field_label.dart';
import 'package:admin/ui/core/widgets/form_save_scope.dart';
import 'package:admin/ui/features/dashboard/widgets/card_shell.dart';
import 'package:admin/ui/features/billing_shared/view_models/billing_doc_edit_view_model.dart';

/// Marks an [EInvoiceFieldsTab] that is a narrow editor's own tab, so its
/// fields go in the shared card like every other tab body's
/// (docs/form-fields.md § An edit screen's fields sit in the shared card).
/// The wide editor shows the same body as a sub-tab inside its notes card,
/// where a second card would be a card in a card — so it is not marked
/// there. `BillingDocEditLayout` wraps the narrow tab; the documents' own
/// wrappers build the tab body unchanged.
class EInvoiceTabInCard extends InheritedWidget {
  const EInvoiceTabInCard({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<EInvoiceTabInCard>() != null;

  @override
  bool updateShouldNotify(EInvoiceTabInCard oldWidget) => false;
}

/// Which billing-doc type owns this tab. Drives the small per-entity
/// branches: only credits show the billing-reference [leading] card, and
/// only recurring invoices carry the service period here — a React-style
/// pipe-delimited `Invoice.InvoicePeriod.0.Description` template.
enum EInvoiceEntityKind { invoice, credit, recurringInvoice }

/// Reusable e-invoice (PEPPOL/UBL) edit tab, shared by invoice / credit /
/// recurring-invoice edit layouts.
///
/// `eInvoice` is an open-ended `Map<String, dynamic>` on the wire rather
/// than a typed model. This surfaces an optional [leading] card (credit
/// billing reference), a recurring invoice's period template, and the
/// document-type read-out (F1 / R1 / R2 for Verifactu — only
/// invoices carry that today via their `backup` map). The generic
/// [GenericBillingDocEditViewModel] owns `eInvoiceOf` / `setEInvoiceField`
/// / `setEInvoicePath`, so every billing-doc type works through the same
/// path with only the [entityKind] branch. An invoice's or credit's date of
/// service is not here: it is on the Details card for every company, e-invoice
/// or not (`BillingServiceDatesField`, invoiceninja/app#224).
class EInvoiceFieldsTab<T> extends StatelessWidget {
  const EInvoiceFieldsTab({
    required this.vm,
    required this.entityKind,
    this.documentType,
    this.leading,
    super.key,
  });

  final GenericBillingDocEditViewModel<T> vm;

  final EInvoiceEntityKind entityKind;

  /// Optional Verifactu document-type chip (invoice-only today). Null hides
  /// the chip — credit / recurring don't carry a `backup` map.
  final String? documentType;

  /// Optional card rendered at the top of the tab (the credit
  /// billing-reference picker). Null for invoice / recurring.
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final fields = _fields(context);
    // lint: allow-keep-alives its form fields keep their state scrolled away
    return ListView(
      // On a wide editor this sits in the fixed-height notes card on a page
      // that scrolls; a primary list would claim every drag even when the
      // form fits (docs/rich-text-editing.md, the `primary: false` heading).
      primary: false,
      padding: EdgeInsets.all(InSpacing.lg(context)),
      children: EInvoiceTabInCard.of(context)
          ? [
              DashboardCardShell(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: fields,
                ),
              ),
            ]
          : fields,
    );
  }

  List<Widget> _fields(BuildContext context) {
    final tokens = context.inTheme;
    final docType = documentType;
    // In the card the document-type read-out takes the field fill, not a
    // second white box with a border.
    final inCard = EInvoiceTabInCard.of(context);
    return [
      if (docType != null && docType.isNotEmpty)
        Container(
          margin: EdgeInsets.only(bottom: InSpacing.md(context)),
          padding: EdgeInsets.all(InSpacing.md(context)),
          decoration: BoxDecoration(
            border: Border.all(color: tokens.border),
            borderRadius: BorderRadius.circular(InRadii.r2),
            color: inCard ? tokens.surfaceAlt : tokens.surface,
          ),
          child: Row(
            children: [
              Icon(Icons.qr_code_2_outlined, size: 18, color: tokens.ink3),
              const SizedBox(width: 8),
              Text(
                context.tr('document_type'),
                style: TextStyle(color: tokens.ink3, fontSize: 12),
              ),
              const SizedBox(width: 8),
              Text(
                docType,
                style: TextStyle(
                  color: tokens.ink,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      if (leading != null) ...[
        leading!,
        SizedBox(height: InSpacing.lg(context)),
      ],
      // An invoice's or credit's date of service is on the Details card
      // (`BillingServiceDatesField`, #224); a recurring invoice's period is a
      // template each generated invoice works out, so it stays here.
      if (entityKind == EInvoiceEntityKind.recurringInvoice) ...[
        _RecurringPeriodFields<T>(vm: vm),
        SizedBox(height: InSpacing.lg(context)),
      ],
      Text(
        context.tr('einvoice_help'),
        style: TextStyle(color: tokens.ink3, fontSize: 12),
      ),
    ];
  }
}

/// A recurring invoice's service period: two relative date phrases, stored
/// as `Invoice.InvoicePeriod.0.Description` = `"<start>|<end>"`.
///
/// `RecurringInvoiceToInvoiceFactory::transformEInvoice` splits that on `|`,
/// applies each half (comma-separated steps) to "now" in the client's
/// timezone with PHP's `DateTime::modify`, and stores the dates on the
/// generated invoice — so "first day of last month" / "last day of last
/// month" bills last month on every cycle. React edits the same string as two
/// free-text boxes. A fixed date is a valid phrase too, but repeats on every
/// invoice; date pickers here used to write only that.
///
/// Only a complete pair is written: `modify('')` throws on PHP 8.3, and the
/// store request does not validate `e_invoice`, so a saved `"start|"` would
/// stop every cycle from generating its invoice. A half-filled pair waits in
/// the flat keys (`invoice_period_start` / `_end`, which nothing on the server
/// reads), as it did before; both are cleared once the pair is complete.
class _RecurringPeriodFields<T> extends StatefulWidget {
  const _RecurringPeriodFields({super.key, required this.vm});

  final GenericBillingDocEditViewModel<T> vm;

  @override
  State<_RecurringPeriodFields<T>> createState() =>
      _RecurringPeriodFieldsState<T>();
}

class _RecurringPeriodFieldsState<T> extends State<_RecurringPeriodFields<T>> {
  static const _path = <Object>['Invoice', 'InvoicePeriod', 0, 'Description'];
  static const _flatStart = 'invoice_period_start';
  static const _flatEnd = 'invoice_period_end';

  late final TextEditingController _start;
  late final TextEditingController _end;

  @override
  void initState() {
    super.initState();
    final (start, end) = _read();
    _start = TextEditingController(text: start);
    _end = TextEditingController(text: end);
  }

  @override
  void didUpdateWidget(_RecurringPeriodFields<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A draft replaced underneath (a reset, a reload into a new view model)
    // wins over the boxes; the user's own typing round-trips and never does.
    final (start, end) = _read();
    if (start != _start.text.trim()) _start.text = start;
    if (end != _end.text.trim()) _end.text = end;
  }

  (String, String) _read() {
    final vm = widget.vm;
    final desc = vm.readEInvoicePath(vm.draft, _path);
    if (desc is String && desc.isNotEmpty) {
      final parts = desc.split('|');
      return (parts[0], parts.length > 1 ? parts.sublist(1).join('|') : '');
    }
    final flat = vm.eInvoiceOf(vm.draft);
    String flatOf(String key) =>
        flat?[key] is String ? flat![key] as String : '';
    return (flatOf(_flatStart), flatOf(_flatEnd));
  }

  void _write() {
    final vm = widget.vm;
    final start = _start.text.trim();
    final end = _end.text.trim();
    final complete = start.isNotEmpty && end.isNotEmpty;
    vm.setEInvoicePath(_path, complete ? '$start|$end' : null);
    vm.setEInvoiceField(_flatStart, complete || start.isEmpty ? null : start);
    vm.setEInvoiceField(_flatEnd, complete || end.isEmpty ? null : end);
  }

  @override
  void dispose() {
    _start.dispose();
    _end.dispose();
    super.dispose();
  }

  Widget _field(
    BuildContext context,
    TextEditingController controller,
    String labelKey,
    String example,
    String errorKey,
  ) {
    final scope = FormSaveScope.maybeOf(context);
    return LabeledField(
      label: context.tr(labelKey),
      child: TextField(
        controller: controller,
        decoration: InputDecoration(
          labelText: context.tr(labelKey),
          hintText: exampleHint(context, example),
          // The keys `ValidInvoiceScheme` answers a bad phrase under.
          errorText: widget.vm.fieldErrorFor(errorKey),
        ),
        autocorrect: false,
        textInputAction: TextInputAction.done,
        onChanged: (_) => _write(),
        onSubmitted: (_) => scope?.trySubmit(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // The phrases are PHP's, so English in every locale.
        _field(
          context,
          _start,
          'start_date',
          'first day of last month',
          'e_invoice.InvoicePeriod.Description.0.StartDate',
        ),
        SizedBox(height: InSpacing.md(context)),
        _field(
          context,
          _end,
          'end_date',
          'last day of last month',
          'e_invoice.InvoicePeriod.Description.0.EndDate',
        ),
        SizedBox(height: InSpacing.sm),
        Text(
          context.tr('recurring_service_period_help'),
          style: TextStyle(color: context.inTheme.ink3, fontSize: 12),
        ),
      ],
    );
  }
}
