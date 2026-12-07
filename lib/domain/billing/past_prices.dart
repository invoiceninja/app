import 'package:decimal/decimal.dart';

import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/domain/invoice_status.dart';
import 'package:admin/data/models/value/date.dart';

/// What a client was charged for a product on one line of one invoice.
typedef PastPrice = ({
  String invoiceId,
  String number,
  Date? date,
  Decimal price,
  Decimal quantity,
});

/// What [invoices] charged for [productKey], the newest first.
///
/// Only an invoice that was sent: a draft's price is not one anybody has seen,
/// and a cancelled or reversed one was taken back. [exceptId] is the invoice
/// being edited.
List<PastPrice> pastPrices(
  Iterable<Invoice> invoices, {
  required String productKey,
  String exceptId = '',
  int limit = 10,
}) {
  final key = productKey.trim().toLowerCase();
  if (key.isEmpty) return const [];
  final charged =
      [
        for (final i in invoices)
          if (i.id != exceptId &&
              !i.isDeleted &&
              (i.statusId == InvoiceStatus.sent ||
                  i.statusId == InvoiceStatus.partial ||
                  i.statusId == InvoiceStatus.paid))
            i,
      ]..sort((a, b) {
        final byDate = (b.date?.toIso() ?? '').compareTo(a.date?.toIso() ?? '');
        return byDate != 0 ? byDate : b.createdAt.compareTo(a.createdAt);
      });
  return [
    for (final i in charged)
      for (final line in i.lineItems)
        if (line.productKey.trim().toLowerCase() == key)
          (
            invoiceId: i.id,
            number: i.number,
            date: i.date,
            price: line.cost,
            quantity: line.quantity,
          ),
  ].take(limit).toList(growable: false);
}
