import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_clone.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_payment.dart';
import 'package:admin/domain/assistant/assistant_project_invoice.dart';
import 'package:admin/domain/assistant/assistant_record.dart';
import 'package:admin/domain/assistant/assistant_recurring.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/domain/assistant/assistant_transcript.dart';
import 'package:admin/domain/assistant/result_projector.dart';

/// Runs a change the user approved (docs/ai-assistant.md § Writes): the
/// app's guard re-checks it, the server logs it (`/writes`), MCP runs it
/// with the user's token, and the lists refresh. Never throws: a failure is
/// an outcome.
///
/// [card] is what the approved card showed: a bulk change sends only the
/// records it showed going ahead, still as it showed them, and a create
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

/// A record a change made out of one it changed: the invoice a quote became.
class AssistantCreatedRecord {
  const AssistantCreatedRecord(
    this.doc,
    this.id, {
    this.number = '',
    this.amount,
    this.expectedAmount,
  });

  final AssistantDoc doc;
  final String id;

  /// Empty while it has none, or where it couldn't be read.
  final String number;

  /// Its total as saved, and the total the card showed when that differs.
  final String? amount;
  final String? expectedAmount;
}

/// What became of an approved change.
class AssistantWriteOutcome {
  const AssistantWriteOutcome({
    required this.status,
    required this.modelText,
    this.reasonKey,
    this.recordIds = const [],
    this.skipped = const {},
    this.created = const {},
    this.unknownIds = const [],
    this.numbers = const {},
    this.invoiceIds = const [],
    this.balances = const {},
    this.times = const {},
    this.touched = const {},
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

  /// The records changed (the invoices marked paid, the quotes converted), or
  /// the document created.
  final List<String> recordIds;

  /// Records left out, each with its copy-deck reason key.
  final Map<String, String> skipped;

  /// What each changed record became, by its id: the invoice a quote was
  /// converted to, which the receipt links in its place. (Ids of two record
  /// types can be equal, so these are never among [recordIds].)
  final Map<String, AssistantCreatedRecord> created;

  /// Records whose result could not be confirmed.
  final List<String> unknownIds;

  /// A changed record's number as it read after the change, by id: a draft
  /// marked sent may get its number only then.
  final Map<String, String> numbers;

  /// The invoices a payment paid.
  final List<String> invoiceIds;

  /// Why a payment wasn't recorded: the invoices whose balance changed since
  /// its card was read, each with what it owes now.
  final Map<String, String> balances;

  /// How long each timer that was stopped had run, as the server saved it.
  final Map<String, Duration> times;

  /// Other records it changed, to refresh: the tasks and expenses billed.
  final Map<AssistantDoc, List<String>> touched;

  /// The server's own words when it refused the change.
  final String? serverMessage;

  /// A created document's total as the server saved it, and the total the
  /// card showed when that differs (the receipt says so).
  final String? createdAmount;
  final String? expectedAmount;

  /// This, which also changed [others].
  AssistantWriteOutcome withTouched(Map<AssistantDoc, List<String>> others) =>
      AssistantWriteOutcome(
        status: status,
        modelText: modelText,
        reasonKey: reasonKey,
        recordIds: recordIds,
        skipped: skipped,
        created: created,
        unknownIds: unknownIds,
        numbers: numbers,
        invoiceIds: invoiceIds,
        balances: balances,
        times: times,
        touched: others,
        serverMessage: serverMessage,
        createdAmount: createdAmount,
        expectedAmount: expectedAmount,
      );

  AssistantToolResult resultFor(String toolUseId) => AssistantToolResult(
    toolUseId: toolUseId,
    content: modelText,
    isError: status != AssistantWriteStatus.done,
  );
}

/// What taking an archive or a restore back came to: the records it was taken
/// back for, and why each of the others was left, as a copy-deck key.
typedef AssistantUndone = ({List<String> ids, Map<String, String> left});

/// The result the model reads when the user declines a change.
const String kAssistantDeclined = 'The user declined. Nothing changed.';

/// Why a recurring invoice isn't saved for an archived client, for the model.
const String kAssistantClientArchived =
    'the client is archived, and a recurring invoice makes nothing for one: '
    'restore it first (restore_records), if the user wants that';

/// The result the model reads when the user opened the change in the
/// editor instead: nothing is saved until they save it there.
String assistantOpenedInEditor(AssistantDoc doc) =>
    'The user opened this in the ${doc.one} editor to finish it; it is not '
    'saved yet.';

/// What a card shows besides the change itself, read when it is proposed:
/// the bulk plan from a fresh read, and the clients involved (refreshed from
/// the server first, then read from this device's records).
class AssistantCardData {
  const AssistantCardData({
    this.remindersOff = false,
    this.plan,
    this.clients = const {},
    this.defaults = const {},
    this.create,
    this.clone,
    this.recurring,
    this.payment,
    this.record,
    this.project,
    this.receiptClientIds = const {},
    this.blockedKey,
    this.date,
  });

  /// Why the change can't be approved at all (no permission, its module is
  /// off), as a copy-deck key.
  /// A reminder card's: the company sends none by itself, which its receipt
  /// can say how to change.
  final bool remindersOff;

  final String? blockedKey;

  /// The day a new invoice or quote is dated where the request doesn't say:
  /// the one its card shows, however long after it is approved.
  final Date? date;
  final AssistantBulkPlan? plan;
  final Map<String, AssistantClientInfo> clients;

  /// For a change to quotes, or marking invoices sent or paid, what the server
  /// applies when it does, by client ([AssistantCreateDefaults]).
  final Map<String, AssistantCreateDefaults> defaults;

  /// What the server applies to a new document for its client (a copy's
  /// too: the client of the invoice it copies).
  final AssistantCreateDefaults? create;

  /// A duplicate: the invoice it copies, and the copy it sends.
  final AssistantClonePlan? clone;

  /// A recurring invoice: when it goes out, and for an invoice made recurring
  /// what it saves.
  final AssistantRecurringPlan? recurring;

  /// A payment to record: what it pays, and what it sends.
  final AssistantPaymentPlan? payment;

  /// A client, a product, a vendor, an expense, a task or a project to add:
  /// what it sends.
  final AssistantRecordPlan? record;

  /// A project to bill: the invoice it saves.
  final AssistantProjectInvoicePlan? project;

  /// Clients whose settings email a payment receipt when an invoice is
  /// marked paid (`send_email_on_mark_paid`).
  final Set<String> receiptClientIds;

  /// Those approving it emails a receipt: one of their invoices goes ahead, or
  /// the payment says so.
  Set<String> get receiptClients => {
    if (payment case final p? when p.emailsReceipt && !p.isBlocked) p.clientId,
    for (final r in plan?.rows ?? const <AssistantPlanRow>[])
      if (r.isSent && receiptClientIds.contains(r.record.clientId))
        r.record.clientId,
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
    this.rappenRounding = false,
    this.clientNotes = '',
    this.taxTiers = const [],
    this.taxExempt = false,
    this.autoTaxes = false,
    this.updatesProducts = false,
    this.tracksStock = false,
    this.unconvertedPrices = false,
    this.foreignCurrency = false,
    this.numberWhenSent = false,
    this.validDays,
    this.archivesQuotes = false,
    this.archivesInvoices = false,
    this.clientDeleted = false,
    this.invoiceReminders = false,
    this.quoteReminders = false,
    this.portalTasks = false,
    this.emailsRecurring = true,
    this.autoBill = 'off',
    this.waitsUntilPaid = false,
    this.emailSkipped = false,
    this.sendShift = 0,
  });

  final String? clientName;
  final String? clientCurrencyId;

  /// The client's cascade (client → group → company).
  final bool inclusiveTaxes;

  /// Totals are rounded to the nearest 0.05 (`enable_rappen_rounding`).
  final bool rappenRounding;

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

  /// Saving an invoice, a draft too, takes its products out of stock
  /// (`track_inventory`).
  final bool tracksStock;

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

  /// A quote only: the server archives it once it is converted
  /// (`auto_archive_quote`).
  final bool archivesQuotes;

  /// The server archives an invoice once it is paid (`auto_archive_invoice`).
  final bool archivesInvoices;
  final bool clientDeleted;

  /// The reminder schedule emails the client about an invoice, or a quote,
  /// once it is sent, however it was.
  final bool invoiceReminders;
  final bool quoteReminders;

  /// The client's portal lists their tasks, each billed one with a link to its
  /// invoice, a draft or not.
  final bool portalTasks;

  /// A recurring invoice only: once it is started each invoice is emailed to
  /// the client, rather than left as a draft (`auto_email_invoice`); and how
  /// the client's own setting would charge its saved card (`auto_bill`), which
  /// is never used here.
  final bool emailsRecurring;
  final String autoBill;

  /// None is made while the last one is unpaid, and one that fell behind goes
  /// on from the day it is made (`stop_on_unpaid_recurring`).
  final bool waitsUntilPaid;

  /// One that goes out over Peppol may not be emailed too
  /// (`skip_automatic_email_with_peppol`).
  final bool emailSkipped;

  /// The days each invoice is dated after the day it is set for, by when in the
  /// day the client's are sent ([assistantSendShift]).
  final int sendShift;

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
