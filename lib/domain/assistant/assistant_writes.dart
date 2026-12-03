import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/domain/assistant/assistant_transcript.dart';
import 'package:admin/domain/assistant/result_projector.dart';

/// Runs a change the user approved (docs/ai-assistant.md § Writes): the
/// app's guard re-checks it, the server logs it (`/writes`), MCP runs it
/// with the user's token, and the lists refresh. Never throws: a failure is
/// an outcome.
///
/// [approvedIds] are the invoices the approved bulk card showed as going
/// ahead: nothing outside them is ever sent. Null for a create, and for a
/// bulk card whose invoices could not be read (which is refused).
typedef AssistantWriteRunner =
    Future<AssistantWriteOutcome> Function(
      AssistantPendingWrite write, {
      List<String>? approvedIds,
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
    this.serverMessage,
  });

  final AssistantWriteStatus status;

  /// English, for the `tool_result` the model reads.
  final String modelText;

  /// Why it was not done, as a copy-deck key (`assistant_unsynced`, ...),
  /// for the receipt.
  final String? reasonKey;

  /// The records changed (the invoices marked paid or emailed, the invoice
  /// created).
  final List<String> recordIds;

  /// Records left out, each with its copy-deck reason key.
  final Map<String, String> skipped;

  /// Records the change created as a side effect (the payments a mark paid
  /// recorded), for the receipt's chips.
  final List<String> createdIds;

  /// Records whose result could not be confirmed.
  final List<String> unknownIds;

  /// The server's own words when it refused the change.
  final String? serverMessage;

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
const String kAssistantOpenedInEditor =
    'The user opened this in the invoice editor to finish it; it is not '
    'saved yet.';

/// What a card shows besides the change itself, read when it is proposed:
/// the bulk plan from a fresh read, and the clients involved (name and
/// currency, from this device's records).
class AssistantCardData {
  const AssistantCardData({
    this.plan,
    this.clients = const {},
    this.inclusiveTaxes = false,
    this.clientNotes = '',
    this.contacts = const {},
  });
  final AssistantBulkPlan? plan;
  final Map<String, AssistantClientInfo> clients;

  /// The clients' contacts, for an email card's recipients.
  final Map<String, List<AssistantContact>> contacts;

  /// A create card's client: its inclusive-tax mode (client → group →
  /// company), and its own public notes, which the server puts over the
  /// request's.
  final bool inclusiveTaxes;
  final String clientNotes;
}

/// Loads a proposed change's [AssistantCardData].
typedef AssistantCardLoader =
    Future<AssistantCardData> Function(AssistantPendingWrite write);
