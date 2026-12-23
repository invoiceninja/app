import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/domain/expenses/receipt_fill.dart';
import 'package:admin/domain/expenses/receipt_parser.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/app/env.dart';
import 'package:admin/ui/features/expenses/view_models/expense_edit_view_model.dart';
import 'package:admin/utils/bidi.dart';

/// The receipt read's cross-checks on the form (`docs/receipt-ocr.md`): the reason under a field marked to check, the taxes
/// it found but did not fill (each with Use), and the strip's one line.

String _money(BuildContext context, ExpenseEditViewModel vm, Decimal v) {
  final currencyId = vm.draft.currencyId.isEmpty ? null : vm.draft.currencyId;
  final formatter = context.read<Services>().formatterIfReady(vm.companyId);
  return formatter?.money(v, clientCurrencyId: currencyId) ?? v.toString();
}

/// A printed rate in the company's number format (`5,5 %` where it writes
/// a decimal comma). The double is for display only.
String _rate(BuildContext context, ExpenseEditViewModel vm, Decimal rate) {
  final formatter = context.read<Services>().formatterIfReady(vm.companyId);
  return formatter?.percent(rate.toDouble()) ?? '$rate%';
}

/// An offered tax as shown: "MwSt 5,5 %" in the company's number format.
/// [OfferedReceiptTax.label] is what a Use writes into the tax name, data
/// and not display.
String _offerLabel(
  BuildContext context,
  ExpenseEditViewModel vm,
  OfferedReceiptTax o,
) {
  final rate = o.tax.rate;
  return rate == null
      ? o.tax.name
      : '${o.tax.name} ${_rate(context, vm, rate)}';
}

/// The sentence saying why [field] is marked to check, or null.
String? receiptCheckReasonText(
  BuildContext context,
  ExpenseEditViewModel vm,
  ReceiptFillField field,
) {
  final check = vm.receiptCheck(field);
  if (check == null) return null;
  final scan = check.read.scan;
  final sums = check.sums;
  // Display only: each value is held left to right in an RTL sentence.
  String m(Decimal v) => _isolated(context, _money(context, vm, v));
  switch (check.reason) {
    case ReceiptCheckReason.totalsDiffer:
      final subtotal = sums?.subtotal;
      final tax = sums?.taxSum;
      final total = scan.total?.value;
      if (subtotal == null || tax == null || total == null) return null;
      return context.tr('receipt_why_totals_differ', {
        'subtotal': m(subtotal),
        'tax': m(tax),
        'sum': m(subtotal + tax),
        'total': m(total),
      });
    case ReceiptCheckReason.largestAmount:
      return context.tr('receipt_why_largest_amount');
    case ReceiptCheckReason.emptyTip:
      return context.tr('receipt_why_empty_tip');
    case ReceiptCheckReason.ambiguousDate:
      final date = scan.date;
      final other = date?.alternative;
      if (date == null || other == null) return null;
      final formatter = context.read<Services>().formatterIfReady(vm.companyId);
      String d(String iso) =>
          _isolated(context, formatter?.dateWithMonthName(iso) ?? iso);
      return context.tr('receipt_why_ambiguous_date', {
        'date': d(date.value.toIso()),
        'other': d(other.toIso()),
      });
    case ReceiptCheckReason.taxRateDiffers:
      final tax = scan.taxes.firstOrNull;
      final i = 0;
      final expected = sums?.expectedTaxes[i];
      final net = sums?.net;
      if (tax?.rate == null || tax?.amount == null || expected == null) {
        return null;
      }
      return context.tr('receipt_why_tax_rate', {
        'rate': _isolated(context, _rate(context, vm, tax!.rate!)),
        'net': net == null ? '' : m(net),
        'expected': m(expected),
        'amount': m(tax.amount!),
      });
  }
}

/// The reason line drawn under a marker, in the marker's muted ink.
class ReceiptCheckReasonLine extends StatelessWidget {
  const ReceiptCheckReasonLine({super.key, required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.only(start: 17, top: 2),
    child: Text(
      text,
      style: TextStyle(color: context.inTheme.ink3, fontSize: 12),
    ),
  );
}

/// The taxes the read found and didn't fill, one row each: "On receipt:
/// PST 7% 1.40 · Use", and why underneath.
class ReceiptOfferedTaxes extends StatelessWidget {
  const ReceiptOfferedTaxes({super.key, required this.vm});
  final ExpenseEditViewModel vm;

  @override
  Widget build(BuildContext context) {
    final offers = vm.receiptOfferedTaxes;
    if (offers.isEmpty) return const SizedBox.shrink();
    final tokens = context.inTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [for (final o in offers) _row(context, tokens, o)],
    );
  }

  Widget _row(BuildContext context, InTheme tokens, OfferedReceiptTax o) {
    final amount = _money(context, vm, o.tax.amount!);
    // Display only: an amount inside an RTL sentence keeps its sign and
    // symbol in place (docs/right-to-left-layout.md); the screen reader's
    // label below stays plain.
    final label = context.tr('receipt_on_receipt_tax', {
      'tax': _offerLabel(context, vm, o),
      'amount': _isolated(context, amount),
    });
    final expected = o.expected;
    final rate = o.tax.rate;
    final net = o.net;
    final why = expected != null && rate != null && net != null
        ? context.tr('receipt_offer_rate', {
            'rate': _isolated(context, _rate(context, vm, rate)),
            'net': _isolated(context, _money(context, vm, net)),
            'expected': _isolated(context, _money(context, vm, expected)),
          })
        : context.tr('receipt_offer_sums');
    final touch = Env.isTouchPrimary;
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Icon(
                Icons.warning_amber_rounded,
                size: 13,
                color: tokens.warning,
              ),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(color: tokens.warning, fontSize: 12),
              ),
              const SizedBox(width: 4),
              Semantics(
                label: context.tr('receipt_use_tax', {
                  'tax': '${_offerLabel(context, vm, o)} $amount',
                }),
                excludeSemantics: true,
                button: true,
                enabled: !vm.isSaving,
                onTap: vm.isSaving ? null : () => vm.useReceiptOfferedTax(o),
                child: TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: Size(
                      touch ? InSizes.touchTarget : 32,
                      touch ? InSizes.touchTarget : 28,
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    tapTargetSize: touch
                        ? MaterialTapTargetSize.padded
                        : MaterialTapTargetSize.shrinkWrap,
                    textStyle: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onPressed: vm.isSaving
                      ? null
                      : () => vm.useReceiptOfferedTax(o),
                  child: Text(context.tr('receipt_use')),
                ),
              ),
            ],
          ),
          ReceiptCheckReasonLine(text: why),
        ],
      ),
    );
  }
}

/// The strip's line about the sums: "Totals match: …", or what to look at
/// when they don't. Null when the read checked nothing it can report.
({bool ok, String text})? receiptArithmeticLine(
  BuildContext context,
  ExpenseEditViewModel vm,
) {
  final sums = vm.receiptArithmetic;
  if (sums == null) return null;
  final scan = vm.lastReceiptRead?.scan;
  final offers = vm.receiptTaxesNotFilled;
  if (sums.totalsMatch == true && offers.isEmpty) {
    final subtotal = sums.subtotal;
    final tax = sums.taxSum;
    final total = scan?.total?.value;
    if (subtotal == null || tax == null || total == null) return null;
    return (
      ok: true,
      text: context.tr('receipt_totals_match', {
        'subtotal': _isolated(context, _money(context, vm, subtotal)),
        'tax': _isolated(context, _money(context, vm, tax)),
        'total': _isolated(context, _money(context, vm, total)),
      }),
    );
  }
  final parts = <String>[
    if (vm.receiptCheck(ReceiptFillField.amount)?.reason ==
        ReceiptCheckReason.totalsDiffer)
      context.tr('receipt_check_the_amount'),
    for (final o in offers)
      context.tr('receipt_tax_not_filled', {
        'tax': _offerLabel(context, vm, o),
      }),
  ];
  if (parts.isEmpty) return null;
  return (
    ok: false,
    // Only a receipt that printed all three sums can fail them; without a
    // subtotal it is the taxes' rates that didn't add up.
    text:
        '${context.tr(sums.totalsMatch == false ? 'receipt_totals_differ' : 'receipt_taxes_differ')}: ${parts.join(', ')}',
  );
}

/// [value] (a date or an amount) held left to right inside a sentence when
/// the layout is right to left, else as it is: `tr()` output stays plain, so
/// the isolate is added at render time, and only for a visible line.
String _isolated(BuildContext context, String value) =>
    Directionality.of(context) == TextDirection.rtl ? ltrIsolate(value) : value;

/// A saved expense's receipt printed another date: "On receipt: 10 Dec
/// 2026 · Use", never filled over the date the expense holds.
class ReceiptOfferedDate extends StatelessWidget {
  const ReceiptOfferedDate({super.key, required this.vm});
  final ExpenseEditViewModel vm;

  @override
  Widget build(BuildContext context) {
    final date = vm.offeredReceiptDate;
    if (date == null) return const SizedBox.shrink();
    final tokens = context.inTheme;
    final formatter = context.read<Services>().formatterIfReady(vm.companyId);
    final shown = formatter?.date(date.toIso()) ?? date.toIso();
    final label = context.tr('receipt_on_receipt_date', {
      'date': _isolated(context, shown),
    });
    final touch = Env.isTouchPrimary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Icon(Icons.warning_amber_rounded, size: 13, color: tokens.warning),
            const SizedBox(width: 4),
            Text(label, style: TextStyle(color: tokens.warning, fontSize: 12)),
            const SizedBox(width: 4),
            Semantics(
              label: context.tr('receipt_use_date', {'date': shown}),
              excludeSemantics: true,
              button: true,
              enabled: !vm.isSaving,
              onTap: vm.isSaving ? null : vm.useOfferedReceiptDate,
              child: TextButton(
                style: TextButton.styleFrom(
                  minimumSize: Size(
                    touch ? InSizes.touchTarget : 32,
                    touch ? InSizes.touchTarget : 28,
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  tapTargetSize: touch
                      ? MaterialTapTargetSize.padded
                      : MaterialTapTargetSize.shrinkWrap,
                  textStyle: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onPressed: vm.isSaving ? null : vm.useOfferedReceiptDate,
                child: Text(context.tr('receipt_use')),
              ),
            ),
          ],
        ),
        ReceiptCheckReasonLine(text: context.tr('receipt_offer_date')),
      ],
    );
  }
}
