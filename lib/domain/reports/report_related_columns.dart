/// Columns a report can add from the record its rows belong to — the
/// client of a payment, the vendor of an expense — beyond the ones the
/// server returns by default.
///
/// The server already answers them: every export falls back to
/// `Decorator::transform` for a key outside its own map, and the
/// `ClientDecorator` / `ContactDecorator` / `VendorDecorator` read the row's
/// client, primary contact or vendor. `BaseExport::buildHeader` labels each
/// one ("Client City") — but a vendor's custom field only by its slot
/// ("Vendor Custom Value 1"), which [withCustomFieldLabels] fixes. React
/// offers the same per report (`useReports.ts` `custom_columns`).
///
/// The lists mirror `BaseExport::$client_report_keys` and
/// `$vendor_report_keys`. Left out on purpose:
/// * `client.assigned_user` — `ClientDecorator::assigned_user` prints the
///   client's *creator*, so it would show the wrong person;
/// * the vendor contact (`vendor_contact.*`) — `VendorContactDecorator`
///   reads only `$entity->contacts`, which neither an expense nor a purchase
///   order has, so every row is blank (and `contact.*` there falls through
///   to the client's contact when the record has a client).
///
/// **Payments also offers the invoices a payment was applied to**, as React
/// does (`custom_columns: ['client', 'invoice', 'payment']`, its
/// `invoice-map.ts`). They are not like the rest: `invoice.number` (or
/// `credit.number`) switches `PaymentExport` to a row per applied invoice
/// or credit (`APPLIED_TRIGGER_KEYS`, server 5.13.23), each repeating the
/// payment's own figures and filling `payment.applied_date` /
/// `applied_amount` / `applied_refunded` from that one application. So the
/// report declares a [ReportRowSplit], which keeps three things true:
/// * every invoice column travels with `invoice.number` ([withTrigger]) —
///   without it `InvoiceDecorator` answers from the payment's *first*
///   invoice only, on one row;
/// * while the rows are split, the payment's own quantities count once per
///   payment ([withRowSplitGrain], by `ReportRow.recordId`), as the server's
///   own grouped file counts them (`groupingIdentityForColumn`);
/// * the three applied columns, which a plain run returns blank on every
///   row, are taken out until the rows are split, and offered here instead.
/// A row for an applied credit has its invoice cells blank and its applied
/// amount set to the credit used — the server writes that row whenever the
/// rows are split, whatever is asked for.
/// Left out of the invoice map on purpose (probed on the demo, 2026-12-17):
/// * `invoice.subtotal` — the invoice has no such attribute, so every row
///   is blank;
/// * the location fields React lists with it (`location.*`) —
///   `LocationDecorator` reads `$payment->location`, which a payment does
///   not have, so every row is blank;
/// * `credit.number` and every other `credit.*` — React does not offer
///   them on Payments, and the report matches React's set. (It is still a
///   trigger in [kReportRowSplits]: a result that carries it is split.)
library;

import 'package:admin/data/models/domain/report_preview.dart';
import 'package:admin/domain/reports/report_column_types.dart';

/// One column a report can add.
class ReportRelatedColumn {
  const ReportRelatedColumn(
    this.id,
    this.labelKey, {
    this.customFieldSlot,
    this.ofRow = false,
  });

  /// The server's report key, e.g. `client.city`.
  final String id;

  /// Translation key for the field's name, read under its group's heading.
  final String labelKey;

  /// The company custom-field slot (`client1`, `vendor3`) this column
  /// shows, or null. A slot the company has not configured is not offered:
  /// every row would be blank.
  final String? customFieldSlot;

  /// Whether the figure is the row's own and adds up — the amount of one
  /// application of a payment — where every other related column repeats
  /// its record's value and is never totalled
  /// ([withRelatedColumnsUntotalled]).
  final bool ofRow;
}

/// The columns of one related record, under one heading.
class ReportRelatedColumnGroup {
  const ReportRelatedColumnGroup(
    this.labelKey,
    this.columns, {
    this.splitsRows = false,
  });

  /// Translation key for the heading — `client`, `contact`, `vendor`.
  final String labelKey;
  final List<ReportRelatedColumn> columns;

  /// Whether these columns need the report's [ReportRowSplit] — offered
  /// only on a server that splits the rows.
  final bool splitsRows;
}

/// How a report's rows multiply when a related record's column is asked
/// for: the Payments report becomes a row per applied invoice or credit.
class ReportRowSplit {
  const ReportRowSplit({
    required this.triggerId,
    required this.otherTriggerIds,
    required this.linkColumnIds,
    required this.shownWithTrigger,
    required this.linkPrefixes,
    required this.recordPrefix,
    required this.since,
  });

  /// The key that makes the server split the rows, and the one the app
  /// sends with any column that needs them split.
  final String triggerId;

  /// Further keys that split the rows by themselves.
  final Set<String> otherTriggerIds;

  /// Columns of the row's own entity that belong to one link (the amount of
  /// one application): blank on every row until the rows are split.
  final Set<String> linkColumnIds;

  /// Of [linkColumnIds], the ones put on the table the moment the rows
  /// split: the server sends them all then, asked for or not, and the amount
  /// applied is what tells two rows of one payment apart.
  final Set<String> shownWithTrigger;

  /// Prefixes of the linked records' columns (`invoice.`).
  final List<String> linkPrefixes;

  /// Prefix of the record's own columns (`payment.`), whose quantities
  /// repeat on each of its rows once they are split.
  final String recordPrefix;

  /// The first server version that splits the rows.
  final String since;

  bool _isTrigger(String id) => id == triggerId || otherTriggerIds.contains(id);

  /// Whether [id] is a column of one link rather than of the record.
  bool isOfLink(String id) =>
      linkColumnIds.contains(id) || linkPrefixes.any(id.startsWith);

  /// Whether a result with [columnIds] is a row per link.
  bool isSplit(Iterable<String> columnIds) => columnIds.any(_isTrigger);

  /// [keys] with [triggerId] put in front of the first column that needs
  /// the rows split, when none of them splits the rows already. An invoice's
  /// amount asked for without its number is answered from the payment's
  /// first invoice alone.
  List<String> withTrigger(List<String> keys) {
    if (isSplit(keys)) return keys;
    final at = keys.indexWhere(isOfLink);
    if (at < 0) return keys;
    return [...keys.sublist(0, at), triggerId, ...keys.sublist(at)];
  }
}

/// Report identifier → how its rows split.
const Map<String, ReportRowSplit> kReportRowSplits = {
  'payment': ReportRowSplit(
    triggerId: 'invoice.number',
    otherTriggerIds: {'credit.number'},
    linkColumnIds: {
      'payment.applied_date',
      'payment.applied_amount',
      'payment.applied_refunded',
    },
    shownWithTrigger: {'payment.applied_amount'},
    linkPrefixes: ['invoice.', 'credit.'],
    recordPrefix: 'payment.',
    since: '5.13.23',
  ),
};

/// How [report]'s rows split, or null when they never do.
ReportRowSplit? reportRowSplit(String report) => kReportRowSplits[report];

/// Whether [preview], a result of [report], holds several rows per record —
/// a payment once for each invoice it was applied to.
bool reportRowsAreSplit(ReportPreview preview, String report) =>
    reportRowSplit(report)?.isSplit(preview.columns.map((c) => c.identifier)) ??
    false;

/// [preview] read at the grain its columns put it in ([ReportRowSplit]).
///
/// Split, every quantity of the record itself — the payment's amount,
/// applied and refunded — becomes [ReportAggregation.oncePerRecord]: it
/// repeats on each of the payment's rows and is counted by
/// `ReportRow.recordId`. The link's own columns still add up, and the
/// trigger's header loses the word the server says twice ("Invoice Invoice
/// Number"). Not split, the link's own columns are taken out: the server
/// returns them by default and leaves every row blank.
ReportPreview withRowSplitGrain(ReportPreview preview, String report) {
  final split = reportRowSplit(report);
  if (split == null) return preview;
  final columns = preview.columns;
  if (!split.isSplit(columns.map((c) => c.identifier))) {
    final keep = [
      for (var i = 0; i < columns.length; i++)
        if (!split.linkColumnIds.contains(columns[i].identifier)) i,
    ];
    if (keep.length == columns.length) return preview;
    return ReportPreview(
      columns: [for (final i in keep) columns[i]],
      rows: [
        for (final row in preview.rows)
          row.copyWith(
            cells: [
              for (final i in keep)
                if (i < row.cells.length) row.cells[i],
            ],
          ),
      ],
    );
  }
  return ReportPreview(
    columns: [
      for (final column in columns)
        if (column.aggregation == null &&
            column.identifier.startsWith(split.recordPrefix) &&
            !split.isOfLink(column.identifier) &&
            column.effectiveAggregation == ReportAggregation.sum)
          column.copyWith(aggregation: ReportAggregation.oncePerRecord)
        else if (column.identifier == split.triggerId)
          column.copyWith(
            displayLabel: _withoutDoubledWord(column.displayLabel),
          )
        else
          column,
    ],
    rows: preview.rows,
  );
}

/// "Invoice Invoice Number" → "Invoice Number": `buildHeader` puts the
/// record's name in front of a label that already starts with it.
String _withoutDoubledWord(String label) {
  final words = label.split(' ');
  if (words.length > 2 && words[0] == words[1]) {
    return words.skip(1).join(' ');
  }
  return label;
}

List<ReportRelatedColumn> _customFields(String prefix, String slot) => [
  for (var n = 1; n <= 4; n++)
    ReportRelatedColumn(
      '$prefix.custom_value$n',
      'custom_value$n',
      customFieldSlot: '$slot$n',
    ),
];

/// A client's money figures, which are in the client's currency. A cell is
/// shown in its *row's* currency, so they are offered only where that is the
/// client's: a billing document's (`client.currency_id` is in its default
/// set) or a payment's (`payment.currency`, the client's). The task report
/// has no currency column — every row is the company's — and an expense's
/// is its own, so there a euro client's balance would read as dollars.
const List<ReportRelatedColumn> _clientFigures = [
  ReportRelatedColumn('client.balance', 'balance'),
  ReportRelatedColumn('client.paid_to_date', 'paid_to_date'),
  ReportRelatedColumn('client.credit_balance', 'credit_balance'),
  ReportRelatedColumn('client.payment_balance', 'payment_balance'),
];

ReportRelatedColumnGroup _clientGroup({
  required bool figures,
}) => ReportRelatedColumnGroup('client', [
  const ReportRelatedColumn('client.name', 'name'),
  const ReportRelatedColumn('client.number', 'number'),
  const ReportRelatedColumn('client.user', 'user'),
  if (figures) ..._clientFigures,
  const ReportRelatedColumn('client.currency_id', 'currency'),
  const ReportRelatedColumn('client.phone', 'phone'),
  const ReportRelatedColumn('client.website', 'website'),
  const ReportRelatedColumn('client.vat_number', 'vat_number'),
  const ReportRelatedColumn('client.id_number', 'id_number'),
  const ReportRelatedColumn('client.address1', 'address1'),
  const ReportRelatedColumn('client.address2', 'address2'),
  const ReportRelatedColumn('client.city', 'city'),
  const ReportRelatedColumn('client.state', 'state'),
  const ReportRelatedColumn('client.postal_code', 'postal_code'),
  const ReportRelatedColumn('client.country_id', 'country'),
  const ReportRelatedColumn('client.shipping_address1', 'shipping_address1'),
  const ReportRelatedColumn('client.shipping_address2', 'shipping_address2'),
  const ReportRelatedColumn('client.shipping_city', 'shipping_city'),
  const ReportRelatedColumn('client.shipping_state', 'shipping_state'),
  const ReportRelatedColumn(
    'client.shipping_postal_code',
    'shipping_postal_code',
  ),
  const ReportRelatedColumn('client.shipping_country_id', 'shipping_country'),
  const ReportRelatedColumn('client.industry_id', 'industry'),
  const ReportRelatedColumn('client.size_id', 'size'),
  const ReportRelatedColumn('client.classification', 'classification'),
  const ReportRelatedColumn('client.payment_terms', 'payment_terms'),
  const ReportRelatedColumn('client.public_notes', 'public_notes'),
  const ReportRelatedColumn('client.private_notes', 'private_notes'),
  const ReportRelatedColumn('client.tags', 'tags'),
  ..._customFields('client', 'client'),
]);

final ReportRelatedColumnGroup _client = _clientGroup(figures: true);
final ReportRelatedColumnGroup _clientNoFigures = _clientGroup(figures: false);

final ReportRelatedColumnGroup _contact = ReportRelatedColumnGroup('contact', [
  const ReportRelatedColumn('contact.first_name', 'first_name'),
  const ReportRelatedColumn('contact.last_name', 'last_name'),
  const ReportRelatedColumn('contact.email', 'email'),
  const ReportRelatedColumn('contact.phone', 'phone'),
  ..._customFields('contact', 'contact'),
]);

final ReportRelatedColumnGroup _vendor = ReportRelatedColumnGroup('vendor', [
  const ReportRelatedColumn('vendor.name', 'name'),
  const ReportRelatedColumn('vendor.number', 'number'),
  const ReportRelatedColumn('vendor.currency', 'currency'),
  const ReportRelatedColumn('vendor.phone', 'phone'),
  const ReportRelatedColumn('vendor.website', 'website'),
  const ReportRelatedColumn('vendor.vat_number', 'vat_number'),
  const ReportRelatedColumn('vendor.id_number', 'id_number'),
  const ReportRelatedColumn('vendor.address1', 'address1'),
  const ReportRelatedColumn('vendor.address2', 'address2'),
  const ReportRelatedColumn('vendor.city', 'city'),
  const ReportRelatedColumn('vendor.state', 'state'),
  const ReportRelatedColumn('vendor.postal_code', 'postal_code'),
  const ReportRelatedColumn('vendor.country_id', 'country'),
  const ReportRelatedColumn('vendor.classification', 'classification'),
  const ReportRelatedColumn('vendor.public_notes', 'public_notes'),
  const ReportRelatedColumn('vendor.private_notes', 'private_notes'),
  const ReportRelatedColumn('vendor.tags', 'tags'),
  ..._customFields('vendor', 'vendor'),
]);

/// The invoice one row of a split payment was applied to.
/// Mirrors React's `invoice-map.ts`; what is left out, and why, is in the
/// library comment. The three applied figures come first: with the number,
/// they are what the reader came for.
final ReportRelatedColumnGroup _appliedInvoice = ReportRelatedColumnGroup(
  'invoice',
  [
    const ReportRelatedColumn('invoice.number', 'invoice_number'),
    const ReportRelatedColumn(
      'payment.applied_amount',
      'applied_amount',
      ofRow: true,
    ),
    const ReportRelatedColumn('payment.applied_date', 'applied_date'),
    const ReportRelatedColumn(
      'payment.applied_refunded',
      'applied_refunded',
      ofRow: true,
    ),
    const ReportRelatedColumn('invoice.amount', 'amount'),
    const ReportRelatedColumn('invoice.balance', 'balance'),
    const ReportRelatedColumn('invoice.paid_to_date', 'paid_to_date'),
    const ReportRelatedColumn('invoice.discount', 'discount'),
    const ReportRelatedColumn('invoice.po_number', 'po_number'),
    const ReportRelatedColumn('invoice.date', 'date'),
    const ReportRelatedColumn('invoice.due_date', 'due_date'),
    const ReportRelatedColumn('invoice.status', 'status'),
    const ReportRelatedColumn('invoice.public_notes', 'public_notes'),
    const ReportRelatedColumn('invoice.private_notes', 'private_notes'),
    const ReportRelatedColumn('invoice.terms', 'terms'),
    const ReportRelatedColumn('invoice.footer', 'footer'),
    const ReportRelatedColumn(
      'invoice.uses_inclusive_taxes',
      'uses_inclusive_taxes',
    ),
    const ReportRelatedColumn(
      'invoice.is_amount_discount',
      'is_amount_discount',
    ),
    const ReportRelatedColumn('invoice.partial', 'partial'),
    const ReportRelatedColumn('invoice.partial_due_date', 'partial_due_date'),
    ..._customFields('invoice', 'invoice'),
    for (var n = 1; n <= 4; n++)
      ReportRelatedColumn(
        'invoice.custom_surcharge$n',
        'surcharge',
        customFieldSlot: 'surcharge$n',
      ),
    const ReportRelatedColumn('invoice.exchange_rate', 'exchange_rate'),
    const ReportRelatedColumn('invoice.total_taxes', 'tax_amount'),
    const ReportRelatedColumn('invoice.assigned_user_id', 'assigned_user'),
    const ReportRelatedColumn('invoice.user_id', 'user'),
    const ReportRelatedColumn('invoice.recurring_id', 'recurring_invoice'),
    const ReportRelatedColumn('invoice.auto_bill_enabled', 'auto_bill'),
    for (var n = 1; n <= 3; n++) ...[
      ReportRelatedColumn('invoice.tax_name$n', 'tax_name$n'),
      ReportRelatedColumn('invoice.tax_rate$n', 'tax_rate$n'),
    ],
    const ReportRelatedColumn('invoice.tags', 'tags'),
  ],
  splitsRows: true,
);

/// A related column offered to the reader: [labelKey] to translate, or the
/// company's own [label] for a custom field.
class ReportRelatedOffer {
  const ReportRelatedOffer({
    required this.id,
    required this.labelKey,
    this.label,
  });

  final String id;
  final String labelKey;
  final String? label;
}

/// The columns of one related record still on offer, under [labelKey].
class ReportRelatedOfferGroup {
  const ReportRelatedOfferGroup({
    required this.labelKey,
    required this.columns,
  });

  final String labelKey;
  final List<ReportRelatedOffer> columns;
}

/// Report identifier → the related records whose columns it can add. Only
/// server reports: one built on the device has no server to ask.
final Map<String, List<ReportRelatedColumnGroup>> kReportRelatedColumns = {
  'invoice': [_client, _contact],
  'invoice_item': [_client, _contact],
  'quote': [_client, _contact],
  'quote_item': [_client, _contact],
  'credit': [_client, _contact],
  'recurring_invoice': [_client, _contact],
  'recurring_invoice_item': [_client, _contact],
  'payment': [_appliedInvoice, _client, _contact],
  'task': [_clientNoFigures, _contact],
  // No client contact: `ContactDecorator` falls through to the *vendor's*
  // contact on an expense with no client, under a "Contact" heading.
  'expense': [_vendor, _clientNoFigures],
  'purchase_order': [_vendor],
  'purchase_order_item': [_vendor],
};

/// The groups [report] can add columns from; empty when it can add none.
List<ReportRelatedColumnGroup> reportRelatedColumnGroups(String report) =>
    kReportRelatedColumns[report] ?? const [];

/// Custom-field column id → its company slot, for the columns [report] can
/// add (`client.custom_value2` → `client2`).
Map<String, String> reportRelatedCustomFieldSlots(String report) => {
  for (final group in reportRelatedColumnGroups(report))
    for (final column in group.columns)
      if (column.customFieldSlot case final slot?) column.id: slot,
};

/// Every column id [report] can add.
Set<String> reportRelatedColumnIds(String report) => {
  for (final group in reportRelatedColumnGroups(report))
    for (final column in group.columns) column.id,
};

/// The columns [report] can add that repeat their record's value on each of
/// its rows — every one but a figure of the row itself
/// ([ReportRelatedColumn.ofRow]). What [withRelatedColumnsUntotalled] takes.
Set<String> reportRelatedRepeatedIds(String report) => {
  for (final group in reportRelatedColumnGroups(report))
    for (final column in group.columns)
      if (!column.ofRow) column.id,
};

/// [preview] with every quantity column of a related record — a client's
/// balance on the payment report — shown per row and never totalled.
///
/// The figure is the client's, so it repeats on each of the client's rows:
/// summed, a client with ten payments counts its balance ten times. It is
/// not once per *row record* either ([ReportAggregation.oncePerRecord]) —
/// the record is the payment, not the client. An explicit aggregation
/// already on a column is left alone.
ReportPreview withRelatedColumnsUntotalled(
  ReportPreview preview,
  Set<String> relatedIds,
) {
  if (relatedIds.isEmpty) return preview;
  var touched = false;
  final columns = [
    for (final column in preview.columns)
      if (column.aggregation == null &&
          relatedIds.contains(column.identifier) &&
          column.effectiveAggregation != ReportAggregation.none)
        () {
          touched = true;
          return column.copyWith(aggregation: ReportAggregation.none);
        }()
      else
        column,
  ];
  if (!touched) return preview;
  return ReportPreview(columns: columns, rows: preview.rows);
}

/// [preview] with each related custom-field column headed by the label the
/// company gave it ([labels], by slot). The server does this for a client's
/// and a contact's fields, but heads a vendor's by its slot ("Vendor Custom
/// Value 1"), so the picker said "Region" and the table did not.
ReportPreview withCustomFieldLabels(
  ReportPreview preview,
  Map<String, String> slotsById,
  Map<String, String> labels,
) {
  if (slotsById.isEmpty || labels.isEmpty) return preview;
  var touched = false;
  final columns = [
    for (final column in preview.columns)
      if (labels[slotsById[column.identifier]] case final label?
          when label.isNotEmpty && label != column.displayLabel)
        () {
          touched = true;
          return column.copyWith(displayLabel: label);
        }()
      else
        column,
  ];
  if (!touched) return preview;
  return ReportPreview(columns: columns, rows: preview.rows);
}
