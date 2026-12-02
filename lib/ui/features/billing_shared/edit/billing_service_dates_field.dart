import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/billing/service_dates.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/field_action_button.dart';
import 'package:admin/ui/core/widgets/in_date_field.dart';
import 'package:admin/ui/features/billing_shared/view_models/billing_doc_edit_view_model.dart';
import 'package:admin/utils/formatting.dart';

/// The date of service on an invoice or credit: one From / To pair under the
/// document's dates (invoiceninja/app#224). One date is the delivery date,
/// two different dates the service period — [ServiceDates] owns that mapping
/// and the `e_invoice` paths it writes.
///
/// German VAT law (and the EU's) wants it on every invoice, paper ones too,
/// so it no longer lives on the E-Invoice tab, which only a company filing
/// e-invoices sees. On the narrow Details tab of a company that doesn't file
/// them ([collapsible]) it starts as an "Add date of service" link, like "Add
/// deposit", and is open from the first frame when the document already has
/// a date; the desktop dates card always shows it, as it does the deposit.
///
/// The pair is held here as typed, not re-read from the draft: a lone To
/// is stored as the delivery date and would read back as From, so re-reading
/// would move the date the user just entered into the other box. The draft is
/// re-adopted only when it stops matching what this pair stores (a discard,
/// a reload).
class BillingServiceDatesField<T> extends StatefulWidget {
  const BillingServiceDatesField({
    super.key,
    required this.vm,
    required this.collapsible,
    this.formatter,
  });

  final GenericBillingDocEditViewModel<T> vm;

  /// Whether an empty pair may start as the "Add date of service" link: the
  /// narrow layout, for a company that doesn't file e-invoices.
  final bool collapsible;

  final Formatter? formatter;

  @override
  State<BillingServiceDatesField<T>> createState() =>
      _BillingServiceDatesFieldState<T>();
}

class _BillingServiceDatesFieldState<T>
    extends State<BillingServiceDatesField<T>> {
  ServiceDates _dates = ServiceDates.empty;
  bool _open = false;

  ServiceDates get _stored =>
      readServiceDates(widget.vm.eInvoiceOf(widget.vm.draft));

  @override
  void initState() {
    super.initState();
    _dates = _stored;
    // Open once there is a date, and never collapsed again: clearing both
    // dates mid-edit must not tear the focused field down (the "Add deposit"
    // rule beside it).
    _open = !_dates.isEmpty;
  }

  void _commit(ServiceDates dates) {
    setState(() {
      _dates = dates;
      _open = true;
    });
    final vm = widget.vm;
    for (final (path, value) in serviceDateWrites(dates)) {
      vm.setEInvoicePath(path, value);
    }
    for (final key in kLegacyServiceDateKeys) {
      if (vm.eInvoiceOf(vm.draft)?.containsKey(key) ?? false) {
        vm.setEInvoiceField(key, null);
      }
    }
  }

  Date? _dateOf(DateTime? d) => d == null ? null : Date(d.year, d.month, d.day);

  @override
  Widget build(BuildContext context) {
    final stored = _stored;
    if (stored != _dates.normalized) _dates = stored;

    if (!_open && widget.collapsible && _dates.isEmpty) {
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: FieldActionButton(
          icon: Icons.add,
          label: context.tr('add_service_date'),
          onPressed: () => setState(() => _open = true),
        ),
      );
    }

    return Row(
      // Top-aligned: an error under Until grows it downward without moving
      // From.
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: InDateField(
            key: const ValueKey('service-date-from'),
            value: _dates.from?.toDateTime(),
            formatter: widget.formatter,
            onChanged: (d) =>
                _commit(ServiceDates(from: _dateOf(d), to: _dates.to)),
            labelText: context.tr('service_date'),
            // A rejected save's errors, under the keys `ValidInvoiceScheme`
            // answers with (`e_invoice.` + the path below `Invoice`, but
            // `e_invoice.Invoice.` + the path for anything not a period).
            errorText:
                widget.vm.fieldErrorFor(
                  'e_invoice.InvoicePeriod.0.StartDate',
                ) ??
                widget.vm.fieldErrorFor(
                  'e_invoice.Invoice.Delivery.0.ActualDeliveryDate',
                ),
            clearable: true,
          ),
        ),
        SizedBox(width: InSpacing.md(context)),
        Expanded(
          child: InDateField(
            key: const ValueKey('service-date-to'),
            value: _dates.to?.toDateTime(),
            formatter: widget.formatter,
            onChanged: (d) =>
                _commit(ServiceDates(from: _dates.from, to: _dateOf(d))),
            labelText: context.tr('service_date_to'),
            errorText: _dates.isReversed
                ? context.tr('service_period_reversed')
                : widget.vm.fieldErrorFor('e_invoice.InvoicePeriod.0.EndDate'),
            clearable: true,
          ),
        ),
      ],
    );
  }
}
