import 'package:decimal/decimal.dart';

/// A record the assistant names: its type (`kAssistantRecordTypes`) and id.
typedef AssistantRecordRef = ({String type, String id});

/// A record as this device holds it: what a link to it reads, and what the
/// empty chat's starters need to know about the one on screen.
class AssistantRecordInfo {
  const AssistantRecordInfo({
    required this.label,
    this.clientName = '',
    this.overdue = false,
    this.running = false,
    this.billed = false,
  });

  /// "0042 · Acme" (an invoice, a quote, a payment, an expense or a task),
  /// "Acme", a product's key; empty when the device holds nothing to call it by.
  final String label;

  /// Its client's own name (its own, for a client), never a contact's: a
  /// starter that says it is sent.
  final String clientName;

  /// An invoice past due today.
  final bool overdue;

  /// A task whose timer is on, and one on an invoice.
  final bool running;
  final bool billed;
}

/// What is past due on this device in one currency.
class AssistantOverdueTotal {
  const AssistantOverdueTotal({
    required this.currencyId,
    required this.count,
    required this.total,
  });

  /// Empty for the company's own currency; null for the invoices whose
  /// currency this device can't tell (they may not even share one).
  final String? currencyId;
  final int count;
  final Decimal total;
}

/// What an answer worked out on this device covers
/// (docs/ai-assistant.md § Device coverage).
class AssistantCoverage {
  const AssistantCoverage({required this.checked, required this.complete});

  /// The invoices on this device the answer looked at.
  final int checked;

  /// A Sync has walked every list it reads to the end, so the device holds
  /// every record.
  final bool complete;
}
