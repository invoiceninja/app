/// Recording a payment the user received (`enter_payment`, docs/ai-assistant.md
/// § Writes): what its card shows and a run sends, decided from a fresh read of
/// the client, the invoices it pays and that day's payments.
///
/// One payment is one change, so nothing is left out of it: an invoice that
/// can't take its part stops the whole of it, since leaving that one out would
/// quietly leave its money unapplied. Pure: the runner reads, this decides.
library;

import 'dart:convert';

import 'package:decimal/decimal.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';

/// What this device knows that a payment needs: the client's currency, its
/// usual payment type, and what the company's settings allow.
class AssistantPaymentDefaults {
  const AssistantPaymentDefaults({
    this.currencyCode,
    this.decimals,
    this.typeId = '',
    this.typeNames = const {},
    this.allowsUnapplied = true,
    this.receiptToAll = false,
    this.archivesInvoices = false,
    this.queuedAmounts = const [],
  });

  /// The client's currency (`EUR`); null where this device can't tell.
  final String? currencyCode;

  /// How many decimals that has; null where this device can't tell.
  final int? decimals;

  /// The client's Default Payment Type (client → group → company), as the
  /// server's own mark paid uses; empty for none.
  final String typeId;

  /// The server's name for each payment type, by id.
  final Map<String, String> typeNames;

  /// Manual Overpayments (`enable_applying_payments`): off, the app's own form
  /// saves no payment with money left over.
  final bool allowsUnapplied;

  /// A receipt goes to every contact of the invoice it paid
  /// (`payment_email_all_contacts`); null where this device can't tell.
  final bool? receiptToAll;

  /// The server archives an invoice once it is paid (`auto_archive_invoice`).
  final bool archivesInvoices;

  /// The amounts of this client's payments of that day still waiting on this
  /// device to be sent.
  final List<Decimal> queuedAmounts;
}

/// An invoice a payment pays, and how much of it.
class AssistantPaymentLine {
  const AssistantPaymentLine({
    required this.invoiceId,
    required this.amount,
    this.invoice,
    this.problemKey,
  });

  final String invoiceId;
  final Decimal amount;

  /// As read now; null when it wasn't found.
  final AssistantDocFacts? invoice;

  /// Why it can't be paid this, as a copy-deck key.
  final String? problemKey;

  Decimal get balance => _money(invoice?.balance);

  /// What it still owes after.
  Decimal get left => balance - amount;
}

class AssistantPaymentPlan {
  const AssistantPaymentPlan({
    required this.clientId,
    required this.amount,
    required this.date,
    required this.lines,
    this.typeId = '',
    this.typeName = '',
    this.reference = '',
    this.emailsReceipt = false,
    this.recipients,
    this.cc = const [],
    this.duplicates = const {},
    this.archives = false,
    this.problemKey,
    required this.data,
  });

  final String clientId;
  final Decimal amount;
  final Date date;
  final List<AssistantPaymentLine> lines;

  /// Empty for a payment of no stated type; [typeName] is the server's name.
  final String typeId;
  final String typeName;
  final String reference;

  /// The client is emailed a receipt, to [recipients] (null where they can't
  /// be told) and [cc].
  final bool emailsReceipt;
  final List<AssistantContact>? recipients;
  final List<AssistantContact> cc;

  /// Payments of the same client, amount and day already there, by id
  /// ([kQueuedPayment] for one waiting on this device).
  final Set<String> duplicates;

  /// The server archives an invoice it pays in full.
  final bool archives;

  /// Why it can't be recorded, as a copy-deck key; null when it can.
  final String? problemKey;

  /// The `payments.store` data, exactly as sent.
  final Map<String, Object?> data;

  bool get isBlocked => problemKey != null;

  Decimal get applied => lines.fold(Decimal.zero, (sum, l) => sum + l.amount);

  /// What of it pays no invoice: the server keeps it on the payment.
  Decimal get unapplied => amount - applied;

  /// The call a run sends.
  McpCall get call =>
      McpCall(tool: AssistantDoc.payment.path, operation: 'store', data: data);

  /// The invoices that read otherwise than on [approved], the card the user
  /// saw, each with what it owes now.
  Map<String, String> balancesChangedSince(AssistantPaymentPlan approved) {
    final then = {for (final l in approved.lines) l.invoiceId: l.invoice};
    return {
      for (final l in lines)
        if (l.invoice case final now?)
          if (then[l.invoiceId] case final was
              when was == null ||
                  was.statusId != now.statusId ||
                  _money(was.balance) != _money(now.balance) ||
                  _money(was.amount) != _money(now.amount))
            l.invoiceId: now.balance,
    };
  }

  /// A payment like this one was recorded since [approved] was shown.
  bool recordedSince(AssistantPaymentPlan approved) =>
      duplicates.difference(approved.duplicates).isNotEmpty;

  /// Whether this would send what [approved] showed, to the same people.
  bool sendsAs(AssistantPaymentPlan approved) =>
      jsonEncode(data) == jsonEncode(approved.data) &&
      _who(this) == _who(approved);

  static String _who(AssistantPaymentPlan p) => !p.emailsReceipt
      ? ''
      : '${p.recipients?.map((c) => c.email).toList()} '
            '${p.cc.map((c) => c.email).toList()}';

  /// Whether [row], a payment as the server lists it, is the one this would
  /// make: the same client, amount, day, type and reference, entered by hand by
  /// [userId], paying the same invoices the same amounts. How a payment whose
  /// answer was lost is told from any other.
  bool made(Map<Object?, Object?> row, {String? userId}) {
    final paid = <String, Decimal>{
      for (final p in row['paymentables'] as List? ?? const [])
        if (p is Map) '${p['invoice_id'] ?? ''}': _money(p['amount']),
    };
    return row['is_deleted'] != true &&
        row['is_manual'] == true &&
        '${row['client_id']}' == clientId &&
        '${row['date']}' == date.toIso() &&
        '${row['type_id'] ?? ''}' == typeId &&
        '${row['transaction_reference'] ?? ''}' == reference &&
        _money(row['amount']) == amount &&
        (userId == null || '${row['user_id']}' == userId) &&
        paid.length == lines.length &&
        lines.every((l) => paid[l.invoiceId] == l.amount);
  }

  /// Why the card couldn't be approved, for the model.
  String get problemText => [
    for (final l in lines)
      if (l.problemKey case final key?)
        'invoice ${l.invoice?.number ?? l.invoiceId} '
            '(${_english(key, balance: l.invoice?.balance)})',
    if (lines.every((l) => l.problemKey == null) && problemKey != null)
      _english(problemKey!),
  ].join(', ');

  static String _english(String key, {String? balance}) => switch (key) {
    'assistant_skip_not_found' => 'not found',
    'assistant_skip_no_view' => 'the user is not allowed to see it',
    'assistant_payment_other_client' => "another client's",
    'assistant_skip_deleted' => 'deleted',
    'assistant_payment_draft' =>
      'a draft: it must be sent or marked sent before it is paid',
    'assistant_skip_paid' => 'already paid',
    'assistant_skip_cancelled' => 'cancelled',
    'assistant_skip_reversed' => 'reversed',
    'assistant_payment_over_balance' => 'owes only $balance',
    'assistant_unsynced' => 'it has unsynced changes on this device',
    'assistant_open_editor' => 'it is open in an editor',
    'assistant_client_archived' => 'the client is deleted',
    'assistant_client_missing' =>
      'the client was not found: look it up again with find_clients',
    'assistant_amount_decimals' =>
      'an amount has more decimals than its currency: ask the user for the '
          'exact amount',
    'assistant_skip_client_hidden' =>
      'the user is not allowed to see the client',
    'assistant_payment_currency' =>
      "the money is not in the client's currency: the user records it on the "
          'payments screen',
    'assistant_payment_currency_unknown' =>
      "the client's currency is not known on this device",
    'assistant_payment_unapplied_off' =>
      'the company allows no payment of more than the invoices it pays',
    'assistant_receipt_no_recipient' =>
      'nobody to email the receipt to; leave email_receipt out',
    _ => 'it can not be recorded',
  };
}

/// [AssistantPaymentPlan.duplicates]' name for a payment on this device that
/// hasn't been sent yet.
const String kQueuedPayment = 'queued';

/// The plan for recording the payment [data] (the mapped request) asks for,
/// dated [date] where it doesn't say.
///
/// [invoices] are those it pays, as read now, less the [hidden] ones the user
/// may not see; [sameDay] the client's payments of that day; [currency] what
/// the user said the money came in.
AssistantPaymentPlan planPayment(
  Map<String, Object?> data, {
  required Date date,
  required Map<String, AssistantDocFacts> invoices,
  required AssistantPlanChecks checks,
  required AssistantPaymentDefaults defaults,
  List<AssistantContact>? contacts,
  Set<String> hidden = const {},
  bool clientDeleted = false,
  bool clientHidden = false,
  bool clientMissing = false,
  List<Map<Object?, Object?>> sameDay = const [],
  String? currency,
}) {
  final clientId = '${data['client_id']}';
  final amount = _money(data['amount']);
  final lines = <AssistantPaymentLine>[];
  for (final entry in data['invoices'] as List? ?? const []) {
    final id = '${(entry as Map)['invoice_id']}';
    final invoice = invoices[id];
    final part = _money(entry['amount']);
    lines.add(
      AssistantPaymentLine(
        invoiceId: id,
        amount: part,
        invoice: invoice,
        problemKey: invoice == null
            ? (hidden.contains(id)
                  ? 'assistant_skip_no_view'
                  : 'assistant_skip_not_found')
            : _problem(invoice, part, clientId, checks),
      ),
    );
  }
  final own = '${data['type_id'] ?? ''}';
  final typeId = own.isNotEmpty ? own : defaults.typeId;
  final emailsReceipt = data['email_receipt'] == 'true';
  // Whom a receipt goes to, by the same rule as one sent on its own.
  final receipt = AssistantDocFacts.fromJson({'client_id': clientId})
      .withContacts(
        assistantReceiptContacts(
          contacts ?? const [],
          toAll: defaults.receiptToAll ?? false,
          invited: [for (final l in lines) l.invoice?.contactIds],
        ),
      );
  final known = {clientId: ?contacts};
  final recipients = defaults.receiptToAll == null
      ? null
      : assistantRecipients(receipt, known);
  final total = lines.fold(Decimal.zero, (sum, l) => sum + l.amount);
  // The card would show it rounded, and the server save it as it is. What an
  // invoice still owes is the server's own figure, however fine.
  bool tooFine(Decimal amount) =>
      defaults.decimals != null && amount.scale > defaults.decimals!;
  final finerThanCurrency =
      lines.any((l) => tooFine(l.amount) && l.amount != l.balance) ||
      (tooFine(amount) && amount != total);
  final code = defaults.currencyCode;
  final said = currency?.trim().toUpperCase() ?? '';
  return AssistantPaymentPlan(
    clientId: clientId,
    amount: amount,
    date: date,
    lines: lines,
    typeId: typeId,
    typeName: defaults.typeNames[typeId] ?? '',
    reference: '${data['transaction_reference'] ?? ''}',
    emailsReceipt: emailsReceipt,
    recipients: recipients,
    cc: assistantCc(receipt, known),
    duplicates: {
      for (final p in sameDay)
        if (p['is_deleted'] != true &&
            !const {'2', '3'}.contains('${p['status_id']}') &&
            '${p['client_id']}' == clientId &&
            '${p['date']}' == date.toIso() &&
            _money(p['amount']) == amount)
          '${p['id']}',
      if (defaults.queuedAmounts.contains(amount)) kQueuedPayment,
    },
    archives:
        defaults.archivesInvoices &&
        lines.any((l) => l.problemKey == null && l.left == Decimal.zero),
    problemKey: clientMissing
        ? 'assistant_client_missing'
        : clientHidden
        ? 'assistant_skip_client_hidden'
        : clientDeleted
        ? 'assistant_client_archived'
        : code == null
        ? 'assistant_payment_currency_unknown'
        : said.isNotEmpty && said != code.toUpperCase()
        ? 'assistant_payment_currency'
        : lines.any((l) => l.problemKey != null)
        ? 'assistant_payment_invoices'
        : finerThanCurrency
        ? 'assistant_amount_decimals'
        : !defaults.allowsUnapplied && total < amount
        ? 'assistant_payment_unapplied_off'
        : emailsReceipt && recipients != null && recipients.isEmpty
        ? 'assistant_receipt_no_recipient'
        : null,
    data: {
      ...data,
      'date': date.toIso(),
      if (typeId.isNotEmpty) 'type_id': typeId,
    },
  );
}

/// Why [invoice] can't be paid [part] of this payment: the server's rules
/// (`StorePaymentRequest`, `Invoice::isPayable`), but for a draft, which it
/// would mark sent (and where e-invoices are filed, without filing it).
String? _problem(
  AssistantDocFacts invoice,
  Decimal part,
  String clientId,
  AssistantPlanChecks checks,
) {
  if (invoice.clientId != clientId) return 'assistant_payment_other_client';
  if (invoice.isDeleted) return 'assistant_skip_deleted';
  if (invoice.isDraft) return 'assistant_payment_draft';
  if (invoice.statusId == 5) return 'assistant_skip_cancelled';
  if (invoice.statusId == 6) return 'assistant_skip_reversed';
  final balance = _money(invoice.balance);
  if (invoice.statusId < 2 || invoice.statusId > 3 || balance <= Decimal.zero) {
    return 'assistant_skip_paid';
  }
  if (part > balance) return 'assistant_payment_over_balance';
  if (checks.unsynced.contains(invoice.id)) return 'assistant_unsynced';
  if (checks.openInEditor.contains(invoice.id)) return 'assistant_open_editor';
  return null;
}

Decimal _money(Object? value) =>
    Decimal.tryParse('${value ?? ''}') ?? Decimal.zero;
