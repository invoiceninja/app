import 'package:admin/domain/assistant/assistant_clone.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/domain/assistant/assistant_transcript.dart';
import 'package:admin/domain/assistant/result_projector.dart';

/// Runs a change the user approved (docs/ai-assistant.md § Writes): the
/// app's guard re-checks it, the server logs it (`/writes`), MCP runs it
/// with the user's token, and the lists refresh. Never throws: a failure is
/// an outcome.
///
/// [card] is what the approved card showed: a bulk change sends only the
/// invoices it showed going ahead, still as it showed them, and a create
/// adds the defaults it showed; a bulk card that was never read is refused.
/// [expectedTotal] is a create card's total, which the receipt checks the
/// saved one against.
typedef AssistantWriteRunner =
    Future<AssistantWriteOutcome> Function(
      AssistantPendingWrite write, {
      AssistantCardData? card,
      String? expectedTotal,
    });

enum AssistantWriteStatus {
  /// The server confirmed the change (for a bulk action, for at least one
  /// record; [AssistantWriteOutcome.skipped] lists the rest).
  done,

  /// Nothing was changed: the guard or the server refused it before it ran,
  /// or the server answered with an error.
  notDone,

  /// The request may have reached the server and its answer was lost; the
  /// app re-reads to settle it, and never retries on its own.
  unknown,
}

/// What became of an approved change.
class AssistantWriteOutcome {
  const AssistantWriteOutcome({
    required this.status,
    required this.modelText,
    this.reasonKey,
    this.recordIds = const [],
    this.skipped = const {},
    this.createdIds = const [],
    this.unknownIds = const [],
    this.numbers = const {},
    this.serverMessage,
    this.createdAmount,
    this.expectedAmount,
  });

  final AssistantWriteStatus status;

  /// English, for the `tool_result` the model reads.
  final String modelText;

  /// Why it was not done, as a copy-deck key (`assistant_unsynced`, ...),
  /// for the receipt.
  final String? reasonKey;

  /// The records changed (the invoices marked paid or emailed, the document
  /// created).
  final List<String> recordIds;

  /// Records left out, each with its copy-deck reason key.
  final Map<String, String> skipped;

  /// Records the change created as a side effect (the payments a mark paid
  /// recorded), for the receipt's chips.
  final List<String> createdIds;

  /// Records whose result could not be confirmed.
  final List<String> unknownIds;

  /// A changed record's number as it read after the change, by id: a draft
  /// marked sent may get its number only then.
  final Map<String, String> numbers;

  /// The server's own words when it refused the change.
  final String? serverMessage;

  /// A created document's total as the server saved it, and the total the
  /// card showed when that differs (the receipt says so).
  final String? createdAmount;
  final String? expectedAmount;

  AssistantToolResult resultFor(String toolUseId) => AssistantToolResult(
    toolUseId: toolUseId,
    content: modelText,
    isError: status != AssistantWriteStatus.done,
  );
}

/// The result the model reads when the user declines a change.
const String kAssistantDeclined = 'The user declined. Nothing changed.';

/// The result the model reads when the user opened the change in the
/// editor instead: nothing is saved until they save it there.
String assistantOpenedInEditor(AssistantDoc doc) =>
    'The user opened this in the ${doc.type} editor to finish it; it is not '
    'saved yet.';

/// What a card shows besides the change itself, read when it is proposed:
/// the bulk plan from a fresh read, and the clients involved (refreshed from
/// the server first, then read from this device's records).
class AssistantCardData {
  const AssistantCardData({
    this.plan,
    this.clients = const {},
    this.create,
    this.clone,
    this.receiptClientIds = const {},
    this.blockedKey,
  });

  /// Why the change can't be approved at all (no permission, its module is
  /// off), as a copy-deck key.
  final String? blockedKey;
  final AssistantBulkPlan? plan;
  final Map<String, AssistantClientInfo> clients;

  /// What the server applies to a new document for its client (a copy's
  /// too: the client of the invoice it copies).
  final AssistantCreateDefaults? create;

  /// A duplicate: the invoice it copies, and the copy it sends.
  final AssistantClonePlan? clone;

  /// Clients whose settings email a payment receipt when an invoice is
  /// marked paid (`send_email_on_mark_paid`).
  final Set<String> receiptClientIds;

  /// Those of them approving it emails a receipt: one of their invoices goes
  /// ahead.
  Set<String> get receiptClients => {
    for (final r in plan?.rows ?? const <AssistantPlanRow>[])
      if (r.isSent && receiptClientIds.contains(r.invoice.clientId))
        r.invoice.clientId,
  };
}

/// What a new document gets on save that the model's request doesn't say
/// (`BaseRepository::alternativeSave`, `InvoiceItemSum`), so the card shows
/// the one the server will save — and Edit in form opens the same one.
class AssistantCreateDefaults {
  const AssistantCreateDefaults({
    this.clientName,
    this.clientCurrencyId,
    this.inclusiveTaxes = false,
    this.clientNotes = '',
    this.taxTiers = const [],
    this.taxExempt = false,
    this.autoTaxes = false,
    this.updatesProducts = false,
    this.unconvertedPrices = false,
    this.foreignCurrency = false,
    this.numberWhenSent = false,
    this.validDays,
    this.clientDeleted = false,
  });

  final String? clientName;
  final String? clientCurrencyId;

  /// The client's cascade (client → group → company).
  final bool inclusiveTaxes;

  /// The client's own public notes, which the server puts over the
  /// request's.
  final String clientNotes;

  /// The company's default taxes for this client, as the app's own New
  /// Invoice and New Quote add them (the server adds none): (name, rate) per
  /// tier.
  final List<(String, String)> taxTiers;

  /// The server zeroes every tax of a tax-exempt client's document.
  final bool taxExempt;

  /// The company calculates taxes on save, replacing the lines' own.
  final bool autoTaxes;

  /// Saving updates the price and description of each line's product.
  final bool updatesProducts;

  /// The client is billed in another currency and the company converts
  /// product prices, which the assistant does not do.
  final bool unconvertedPrices;

  /// The client is billed in another currency than the company's: the
  /// server then updates no products from the document.
  final bool foreignCurrency;

  /// The document's number is assigned when it is sent, not on save.
  final bool numberWhenSent;

  /// A quote only: the days past its date the server sets a blank
  /// valid-until to, when it is sent (`MarkSent`, the `valid_until` setting);
  /// null where the setting is blank, and it then never expires.
  final int? validDays;
  final bool clientDeleted;

  /// The default tiers as `tax_nameN` / `tax_rateN` request data.
  Map<String, Object?> get taxData => {
    for (final (i, (name, rate)) in taxTiers.indexed) ...{
      'tax_name${i + 1}': name,
      'tax_rate${i + 1}': num.tryParse(rate) ?? 0,
    },
  };
}

/// Loads a proposed change's [AssistantCardData].
typedef AssistantCardLoader =
    Future<AssistantCardData> Function(AssistantPendingWrite write);
