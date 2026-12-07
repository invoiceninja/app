import 'package:decimal/decimal.dart';

import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/models/api/quote_api_model.dart';
import 'package:admin/data/models/domain/billing/billing_doc_fields.dart';
import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/data/models/domain/billing/line_item_type.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/domain/quote.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_device_records.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/billing/billing_doc_totals.dart';
import 'package:admin/domain/billing/totals_calculator.dart';

/// A step of how a document comes to its total, in the order they are taken.
enum AssistantStepKind {
  /// The lines at their full price, and what their own discounts take off.
  items,
  itemDiscounts,

  /// Lines the app or the server added: a gateway's fee, a late fee.
  gatewayFee,
  lateFee,

  /// The document's own discount.
  discount,
  tax,

  /// A tax the prices already hold: shown, never added.
  includedTax,
  surcharge,

  /// What the server's total has besides: a cent or so of rounding, or more.
  rounding,
  adjustment,
  total,
  paid,

  /// What else is between what was paid and what is owed.
  settled,
  balance;

  /// It moves the running sum.
  bool get adds => switch (this) {
    includedTax || total || balance => false,
    _ => true,
  };

  /// It is what the sum has come to.
  bool get isSum => this == total || this == balance;
}

class AssistantStep {
  const AssistantStep(this.kind, this.amount, {this.label = '', this.rate});

  final AssistantStepKind kind;

  /// What it adds (less than zero for what it takes off), or comes to.
  final Decimal amount;

  /// Its own name: a tax's, a surcharge's. '' for the kind's.
  final String label;

  /// The percentage it is, where it is one.
  final Decimal? rate;
}

/// What became of the document, where that decides what is owed.
enum AssistantBreakdownNote { draft, cancelled, reversed, deleted }

/// How a document comes to its total, and what is owed of it
/// (`explain_invoice`, `explain_quote`): worked out by the app's own totals
/// code over a fresh read. **The server's total is the total**: where the two
/// differ, the difference is a step of its own, in plain sight.
class AssistantBreakdownAnswer extends AssistantAnswer {
  AssistantBreakdownAnswer({
    required this.doc,
    required this.id,
    required this.number,
    required this.steps,
    required this.lines,
    required this.precision,
    this.isAmountDiscount = false,
    this.clientName = '',
    this.clientLabel = '',
    this.currencyId,
    this.currencyKnown = true,
    this.note,
    this.deposit,
    this.depositDue,
  });

  /// Reads the body of `invoices.show` or `quotes.show`. [precision] is the
  /// decimals of its currency; [surcharges] what the company calls its four.
  factory AssistantBreakdownAnswer.read(
    AssistantDoc doc,
    Map<String, dynamic> json, {
    required int precision,
    List<String> surcharges = const [],
    String clientName = '',
    String clientLabel = '',
    String? currencyId,
    bool currencyKnown = true,
  }) {
    // Only what is read of it: an empty object comes back through MCP as a
    // list, which the rest of the record's model doesn't expect.
    final read = {
      for (final key in _kRead)
        if (json[key] != null) key: json[key],
      'line_items': [
        for (final line in json['line_items'] as List? ?? const [])
          if (line is Map)
            {
              for (final key in _kReadOfLine)
                if (line[key] != null) key: line[key],
            },
      ],
    };
    final invoice = doc == AssistantDoc.invoice
        ? Invoice.fromApi(InvoiceApi.fromJson(read))
        : null;
    final BillingDocPartialFields fields =
        invoice ?? Quote.fromApi(QuoteApi.fromJson(read));
    // A quote is an offer: nothing is owed on it.
    final AssistantBreakdownNote? note = invoice == null
        ? null
        : invoice.isDeleted
        ? AssistantBreakdownNote.deleted
        : invoice.isCancelled
        ? AssistantBreakdownNote.cancelled
        : invoice.isReversed
        ? AssistantBreakdownNote.reversed
        : invoice.isDraft
        ? AssistantBreakdownNote.draft
        : null;
    final owed = invoice != null && note == null;
    final hasDeposit =
        owed &&
        invoice.partial > Decimal.zero &&
        invoice.balance > Decimal.zero;
    return AssistantBreakdownAnswer(
      doc: doc,
      id: fields.id,
      number: fields.number,
      steps: assistantSteps(
        fields,
        precision,
        surcharges: surcharges,
        taxes: Decimal.tryParse('${json['total_taxes']}'),
        paid: invoice?.paidToDate,
        owed: owed,
      ),
      lines: fields.lineItems,
      precision: precision,
      isAmountDiscount: fields.isAmountDiscount,
      clientName: clientName,
      clientLabel: clientLabel,
      currencyId: currencyId,
      currencyKnown: currencyKnown,
      note: note,
      deposit: hasDeposit ? invoice.partial : null,
      depositDue: hasDeposit ? invoice.partialDueDate : null,
    );
  }

  static const String kKind = 'breakdown';

  final AssistantDoc doc;
  final String id;
  final String number;

  @override
  Set<AssistantRecordRef> get records => {(type: doc.type, id: id)};
  final List<AssistantStep> steps;

  /// As on the document, the optional ones of a quote among them.
  final List<LineItem> lines;

  final int precision;
  final bool isAmountDiscount;

  /// The client's own name, which the model may read, and what this user's
  /// screen calls it.
  final String clientName;
  final String clientLabel;

  /// Null is the company's; not [currencyKnown] where the device can't tell,
  /// and the figures are then drawn without one.
  final String? currencyId;
  final bool currencyKnown;

  final AssistantBreakdownNote? note;

  /// Asked for first, and by when.
  final Decimal? deposit;
  final Date? depositDue;

  /// The lines are open: kept with the answer, whose reply can scroll away and
  /// come back.
  bool showsLines = false;

  Decimal amountOf(AssistantStepKind kind) =>
      [
        for (final s in steps)
          if (s.kind == kind) s.amount,
      ].firstOrNull ??
      Decimal.zero;

  bool has(AssistantStepKind kind) => steps.any((s) => s.kind == kind);

  /// What a line comes to, as it counts towards [steps].
  Decimal lineTotal(LineItem line) => computeLineTotal(
    line,
    isAmountDiscount: isAmountDiscount,
    precision: precision,
  ).round(scale: precision);

  @override
  String get kind => kKind;

  @override
  bool get isEmpty => false;

  static const int _kModelLines = 15;

  // The steps first: they are the answer, and what doesn't fit is cut from the
  // end. Of a line only what the document's own read gives the model, and never
  // what was typed on it.
  @override
  List<Map<String, Object?>> get modelRows => [
    for (final s in steps)
      {
        'step': switch (s.kind) {
          AssistantStepKind.includedTax => 'tax already in the prices',
          AssistantStepKind.itemDiscounts => 'discounts on the items',
          AssistantStepKind.gatewayFee => 'payment fee',
          AssistantStepKind.lateFee => 'late fee',
          AssistantStepKind.adjustment ||
          AssistantStepKind.settled => 'other adjustment',
          final kind => kind.name,
        },
        // A tax's name; never a surcharge's, the company's own words.
        if (s.label.isNotEmpty && s.kind != AssistantStepKind.surcharge)
          'name': s.label,
        if (s.rate case final rate?) 'percent': rate.toString(),
        'amount': s.amount.toString(),
      },
    for (final line in lines.take(_kModelLines))
      {
        'step': line.isOptional ? 'optional item, not counted' : 'item',
        if (line.productKey.isNotEmpty) 'name': line.productKey,
        'quantity': line.quantity.toString(),
        'price': line.cost.toString(),
        if (line.discount != Decimal.zero)
          'discount': isAmountDiscount
              ? line.discount.toString()
              : '${line.discount}%',
        'amount': lineTotal(line).toString(),
      },
  ];

  @override
  Map<String, Object?> get modelMeta => {
    'document': doc.type,
    if (number.isNotEmpty) 'number': number,
    if (clientName.isNotEmpty) 'client': clientName,
    if (currencyId case final id? when currencyKnown && id.isNotEmpty)
      'currency_id': id,
    if (deposit case final deposit?) 'deposit_due_first': deposit.toString(),
    if (depositDue case final due?) 'deposit_due_date': due.toIso(),
    if (_modelNote.isNotEmpty) 'note': _modelNote,
  };

  String get _modelNote => [
    ?switch (note) {
      AssistantBreakdownNote.draft =>
        'It is a draft: not sent, so nothing is owed on it yet.',
      AssistantBreakdownNote.cancelled =>
        'It is cancelled, so nothing more is owed on it.',
      AssistantBreakdownNote.reversed =>
        'It was reversed, so nothing is owed on it.',
      AssistantBreakdownNote.deleted => 'It is deleted.',
      null => null,
    },
    if (has(AssistantStepKind.adjustment))
      'The other adjustment is a difference between the saved total and what '
          'its items, discounts, taxes and surcharges come to; the app can not '
          'tell why.',
    if (lines.length > _kModelLines)
      'You were given the first $_kModelLines of its ${lines.length} items.',
  ].join(' ');
}

const _kRead = [
  ...['id', 'number', 'status_id', 'client_id', 'is_deleted'],
  ...['amount', 'balance', 'paid_to_date', 'partial', 'partial_due_date'],
  ...['discount', 'is_amount_discount', 'uses_inclusive_taxes'],
  ...['tax_name1', 'tax_name2', 'tax_name3'],
  ...['tax_rate1', 'tax_rate2', 'tax_rate3'],
  ...['custom_surcharge1', 'custom_surcharge2'],
  ...['custom_surcharge3', 'custom_surcharge4'],
  ...['custom_surcharge_tax1', 'custom_surcharge_tax2'],
  ...['custom_surcharge_tax3', 'custom_surcharge_tax4'],
];

const _kReadOfLine = [
  ...['product_key', 'notes', 'cost', 'quantity', 'discount', 'type_id'],
  ...['tax_name1', 'tax_name2', 'tax_name3'],
  ...['tax_rate1', 'tax_rate2', 'tax_rate3', 'is_optional'],
];

/// The steps from [doc]'s lines to its total and, where money is [owed], on to
/// its balance. Each is rounded as it is shown, so that the ones that add
/// always come to the total on the screen. [taxes] is what the server says they
/// come to.
List<AssistantStep> assistantSteps(
  BillingDocPartialFields doc,
  int precision, {
  List<String> surcharges = const [],
  Decimal? taxes,
  Decimal? paid,
  bool owed = false,
}) {
  Decimal shown(Decimal value) => value.round(scale: precision);
  final input = doc.totalsInput;
  final totals = computeTotals(input, precision);

  var gross = Decimal.zero, net = Decimal.zero;
  var gateway = Decimal.zero, late = Decimal.zero;
  for (final line in input.lineItems) {
    final total = shown(
      computeLineTotal(
        line,
        isAmountDiscount: input.isAmountDiscount,
        precision: precision,
      ),
    );
    switch (line.typeId) {
      case LineItemType.unpaidFee || LineItemType.paidFee:
        gateway += total;
      case LineItemType.lateFee:
        late += total;
      default:
        net += total;
        gross += shown(
          computeLineTotal(
            line.copyWith(discount: Decimal.zero),
            isAmountDiscount: input.isAmountDiscount,
            precision: precision,
          ),
        );
    }
  }

  final discount = shown(computeDiscount(input, precision));
  final rates = _taxRates(input);
  final taxKind = input.usesInclusiveTaxes
      ? AssistantStepKind.includedTax
      : AssistantStepKind.tax;
  var taxSteps = [
    for (final MapEntry(key: name, value: amount)
        in totals.taxBreakdown.entries)
      if (amount != Decimal.zero)
        AssistantStep(taxKind, shown(amount), label: name, rate: rates[name]),
  ];
  // The server taxes surcharges the app's own sums leave alone
  // (`applyTaxedSurchargeTaxes`): its figure is then the tax, by no name.
  // [taxes] an old document was never given is no reason to doubt steps that
  // come to its total.
  final small = Decimal.fromInt(5).shift(-precision);
  final ownTaxes = taxSteps.fold(Decimal.zero, (sum, s) => sum + s.amount);
  final taxed = taxes == null ? ownTaxes : shown(taxes);
  if ((taxed - ownTaxes).abs() > small &&
      (input.usesInclusiveTaxes ||
          (doc.amount - shown(totals.total)).abs() > small)) {
    taxSteps = [if (taxed != Decimal.zero) AssistantStep(taxKind, taxed)];
  }
  final steps = <AssistantStep>[
    AssistantStep(AssistantStepKind.items, gross),
    if (net != gross)
      AssistantStep(AssistantStepKind.itemDiscounts, net - gross),
    if (gateway != Decimal.zero)
      AssistantStep(AssistantStepKind.gatewayFee, gateway),
    if (late != Decimal.zero) AssistantStep(AssistantStepKind.lateFee, late),
    if (discount != Decimal.zero)
      AssistantStep(
        AssistantStepKind.discount,
        -discount,
        rate: input.isAmountDiscount ? null : input.discount,
      ),
    ...taxSteps,
    for (final (i, amount) in [
      doc.customSurcharge1,
      doc.customSurcharge2,
      doc.customSurcharge3,
      doc.customSurcharge4,
    ].indexed)
      if (amount != Decimal.zero)
        AssistantStep(
          AssistantStepKind.surcharge,
          shown(amount),
          label: surcharges.elementAtOrNull(i) ?? '',
        ),
  ];

  // A little of it is rounding (a Swiss invoice to the nearest 0.05, a cent
  // here and there); more is something the app has no name for.
  void settle(Decimal target, AssistantStepKind more) {
    final sum = steps.fold(
      Decimal.zero,
      (sum, s) => s.kind.adds ? sum + s.amount : sum,
    );
    final gap = target - sum;
    if (gap == Decimal.zero) return;
    steps.add(
      AssistantStep(
        gap.abs() <= small ? AssistantStepKind.rounding : more,
        gap,
      ),
    );
  }

  final total = shown(doc.amount);
  settle(total, AssistantStepKind.adjustment);
  steps.add(AssistantStep(AssistantStepKind.total, total));
  if (!owed) return steps;

  final balance = shown(doc.balance);
  if (paid != null && paid != Decimal.zero) {
    steps.add(AssistantStep(AssistantStepKind.paid, -shown(paid)));
  }
  settle(balance, AssistantStepKind.settled);
  if (balance != total || steps.last.kind != AssistantStepKind.total) {
    steps.add(AssistantStep(AssistantStepKind.balance, balance));
  }
  return steps;
}

/// The percentage each tax is, by its name; none for a name that stands for
/// two.
Map<String, Decimal> _taxRates(BillingTotalsInput input) {
  final rates = <String, Set<Decimal>>{};
  void add(String name, Decimal rate) {
    if (rate != Decimal.zero) (rates[name] ??= {}).add(rate);
  }

  add(input.taxName1, input.taxRate1);
  add(input.taxName2, input.taxRate2);
  add(input.taxName3, input.taxRate3);
  for (final line in input.lineItems) {
    add(line.taxName1, line.taxRate1);
    add(line.taxName2, line.taxRate2);
    add(line.taxName3, line.taxRate3);
  }
  return {
    for (final e in rates.entries)
      if (e.value.length == 1) e.key: e.value.single,
  };
}
