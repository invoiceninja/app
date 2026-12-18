import 'package:material_ui/material_ui.dart';

import 'package:admin/l10n/localization.dart';

/// The words for a recurring invoice's `due_date_days`, shared by the record
/// screen's Due Date row and the edit screen's picker so the two never drift.
///
/// The picker offers what React offers — `terms` and day `1`..`31` — but the
/// server also writes `on_receipt` (a recurring invoice made from a payment,
/// `UpdateInvoicePayment`), which `RecurringInvoice::calculateDueDate` reads
/// as "due the day it is sent": Due on Receipt, never the raw value.
/// Anything else unknown is shown as stored.
String recurringDueDateDaysLabel(BuildContext context, String value) =>
    switch (value) {
      'terms' => context.tr('use_payment_terms'),
      'on_receipt' => context.tr('due_on_receipt'),
      '1' => context.tr('first_day_of_the_month'),
      '31' => context.tr('last_day_of_the_month'),
      _ =>
        int.tryParse(value) != null
            ? context.tr('day_count', {'count': value})
            : value,
    };
