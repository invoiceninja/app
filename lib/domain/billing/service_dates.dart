import 'package:flutter/foundation.dart';
import 'package:admin/domain/clients/vat_check.dart';

import 'package:admin/data/models/value/date.dart';

/// The date of service (or the service period) of an invoice or credit, as
/// one From / To pair (invoiceninja/app#224).
///
/// The server keeps two things in the document's `e_invoice` envelope: a
/// single delivery date (`Invoice.Delivery.0.ActualDeliveryDate`, EN 16931
/// BT-72) and a billing period (`Invoice.InvoicePeriod.0.StartDate/EndDate`,
/// BG-14). The pair maps onto them the way the standard splits them: one date
/// — only From, only To, or both the same — is the delivery date; two
/// different dates are the period. Writing one clears the other, so the
/// XML (`ZugferdEDocument::setDocumentServiceDates` prefers a period) and the
/// PDF's `$actual_delivery_date` / `$invoice_period` never disagree.
///
/// Paths are those React's invoice E-Invoice tab writes. The flat keys older
/// builds of this app wrote (`invoice_period_start`, `invoice_period_end`,
/// `actual_delivery_date`) have no server consumer; they are read as a
/// fallback and cleared on the next write.
@immutable
class ServiceDates {
  const ServiceDates({this.from, this.to});

  static const empty = ServiceDates();

  final Date? from;
  final Date? to;

  bool get isEmpty => from == null && to == null;

  /// Whether this is a period (two different dates), not a single date.
  bool get isPeriod => from != null && to != null && from != to;

  /// What [readServiceDates] returns once this pair is written: a single date
  /// always reads back as From.
  ServiceDates get normalized {
    if (isPeriod) return this;
    final single = from ?? to;
    return single == null ? empty : ServiceDates(from: single);
  }

  /// A period that ends before it starts.
  bool get isReversed => isPeriod && to!.compareTo(from!) < 0;

  @override
  bool operator ==(Object other) =>
      other is ServiceDates && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(from, to);

  @override
  String toString() => 'ServiceDates($from, $to)';
}

const kServicePeriodStartPath = <Object>[
  'Invoice',
  'InvoicePeriod',
  0,
  'StartDate',
];
const kServicePeriodEndPath = <Object>[
  'Invoice',
  'InvoicePeriod',
  0,
  'EndDate',
];
const kServiceDeliveryPath = <Object>[
  'Invoice',
  'Delivery',
  0,
  'ActualDeliveryDate',
];

/// The flat keys older builds wrote; read as a fallback, cleared on write.
const kLegacyServiceDateKeys = <String>[
  'invoice_period_start',
  'invoice_period_end',
  'actual_delivery_date',
];

/// Reads the pair out of an `e_invoice` envelope. A period wins over a
/// delivery date, as it does in the server's ZUGFeRD writer.
ServiceDates readServiceDates(Map<String, dynamic>? eInvoice) {
  if (eInvoice == null) return ServiceDates.empty;
  final start = _dateAt(eInvoice, kServicePeriodStartPath);
  final end = _dateAt(eInvoice, kServicePeriodEndPath);
  if (start != null || end != null) {
    return ServiceDates(from: start, to: end).normalized;
  }
  final delivery = _dateAt(eInvoice, kServiceDeliveryPath);
  if (delivery != null) return ServiceDates(from: delivery);
  final legacyStart = _date(eInvoice['invoice_period_start']);
  final legacyEnd = _date(eInvoice['invoice_period_end']);
  if (legacyStart != null || legacyEnd != null) {
    return ServiceDates(from: legacyStart, to: legacyEnd).normalized;
  }
  final legacyDelivery = _date(eInvoice['actual_delivery_date']);
  return legacyDelivery == null
      ? ServiceDates.empty
      : ServiceDates(from: legacyDelivery);
}

/// Whether a company is offered the date of service: one that files
/// e-invoices, or one in the EU, whose VAT law wants it on paper invoices too
/// (invoiceninja/app#224). Anyone else would only be shown two more boxes.
bool offersServiceDates({
  required bool eInvoicing,
  required String countryId,
}) => eInvoicing || kVatCheckCountryIds.contains(countryId);

/// The path writes that store [dates]: every path gets a value or null (a
/// removal), so the other encoding is always cleared.
List<(List<Object>, String?)> serviceDateWrites(ServiceDates dates) {
  final n = dates.normalized;
  return [
    (kServicePeriodStartPath, n.isPeriod ? n.from!.toIso() : null),
    (kServicePeriodEndPath, n.isPeriod ? n.to!.toIso() : null),
    (kServiceDeliveryPath, n.isPeriod ? null : n.from?.toIso()),
  ];
}

Date? _dateAt(Map<String, dynamic> root, List<Object> path) {
  dynamic node = root;
  for (final key in path) {
    if (key is int) {
      if (node is! List || key >= node.length) return null;
      node = node[key];
    } else {
      if (node is! Map) return null;
      node = node[key];
    }
  }
  return _date(node);
}

/// A stored date: an ISO string, or the `{date: …}` shape a PHP `DateTime`
/// serializes to (the server's own readers accept both).
Date? _date(Object? raw) {
  if (raw is String && raw.length >= 10) {
    return Date.tryParse(raw.substring(0, 10));
  }
  if (raw is Map && raw['date'] is String) return _date(raw['date']);
  return null;
}
