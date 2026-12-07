/// Duplicating an invoice (`clone_invoice`, docs/ai-assistant.md § Writes).
///
/// The copy is saved with `invoices.store`, built here from a fresh read of
/// the invoice it copies. The server's bulk `clone_to_invoice` saves
/// nothing: `CloneInvoiceFactory` replicates the invoice without saving it,
/// and the bulk answer lists the source. So the copy is the invoice menu's
/// Clone, saved: the same client, lines, notes, terms, discount, taxes,
/// custom values, design and invited contacts; a new number, the day its card
/// shows and nothing paid. Pure: the runner reads, this decides.
library;

import 'dart:convert';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';

/// A line type the copy never carries: an unpaid gateway fee the server
/// added to the original (the copy would bill it again).
const String _unpaidFeeType = '3';

/// An expense's line: copied as a product line, as the menu's Clone does
/// (its link to the expense is not copied).
const String _expenseType = '6';

/// The `invoices.store` data that saves a copy of [source] (an
/// `invoices.show` `data`): only [kAssistantCloneKeys], each as the
/// invoice has it, and nothing empty (the server then applies its own
/// default, as for a new invoice).
Map<String, Object?> assistantCloneData(Map<String, Object?> source) {
  final out = <String, Object?>{};
  for (final key in kAssistantCloneKeys) {
    final value = source[key];
    switch (key) {
      case 'line_items':
        out[key] = [
          for (final line in value is List ? value : const [])
            if (line is Map &&
                '${line['type_id'] ?? ''}' != _unpaidFeeType &&
                // One from a quote that nobody chose: no part of the
                // invoice's total, as it would be of the copy's.
                !assistantIsOn(line['is_optional']))
              _line(line),
        ];
      case 'invitations':
        final contacts = <String>[
          for (final i in value is List ? value : const [])
            if (i is Map && '${i['client_contact_id'] ?? ''}'.isNotEmpty)
              '${i['client_contact_id']}',
        ];
        // None: the server invites the client's contacts, as for a new
        // invoice.
        if (contacts.isNotEmpty) {
          out[key] = [
            for (final id in contacts.toSet()) {'client_contact_id': id},
          ];
        }
      default:
        if (value == null || value == '') continue;
        out[key] = value;
    }
  }
  return out;
}

Map<String, Object?> _line(Map<Object?, Object?> line) {
  final out = <String, Object?>{};
  for (final key in kAssistantCloneLineKeys) {
    final value = line[key];
    if (value == null) continue;
    out[key] = value;
  }
  if ('${out['type_id'] ?? ''}' == _expenseType) out['type_id'] = '1';
  return out;
}

/// What a duplicate card shows and a run sends: the invoice it copies, as
/// read, and the copy's request data.
class AssistantClonePlan {
  const AssistantClonePlan({
    required this.source,
    required this.lineCount,
    required this.data,
    this.skipReasonKey,
  });

  /// The invoice to copy no longer exists (the server found no such
  /// record).
  factory AssistantClonePlan.notFound(String id) => AssistantClonePlan(
    source: AssistantDocFacts.fromJson({'id': id}),
    lineCount: 0,
    data: const {},
    skipReasonKey: 'assistant_skip_not_found',
  );

  /// The invoice being copied (unchanged by the copy).
  final AssistantDocFacts source;

  /// The lines the copy carries.
  final int lineCount;

  /// The `invoices.store` data, less the date.
  final Map<String, Object?> data;

  /// Why it can't be copied, as a copy-deck key; null when it can.
  final String? skipReasonKey;

  bool get isSkipped => skipReasonKey != null;

  /// The call a run sends, dated [date].
  McpCall callOn(Date? date) => McpCall(
    tool: 'invoices',
    operation: 'store',
    data: {...data, 'date': ?date?.toIso()},
  );

  /// Whether [other] would send the same copy: the invoice did not change
  /// in anything the copy carries.
  bool sameCopyAs(AssistantClonePlan other) =>
      jsonEncode(data) == jsonEncode(other.data);
}

/// The plan for copying [source] (an `invoices.show` `data`): a deleted
/// invoice is not copied, nor one the user may not create invoices for.
AssistantClonePlan planClone(
  Map<String, Object?> source, {
  required bool canCreateInvoice,
}) {
  final facts = AssistantDocFacts.fromJson(source);
  final data = assistantCloneData(source);
  return AssistantClonePlan(
    source: facts,
    lineCount: (data['line_items'] as List).length,
    data: data,
    skipReasonKey: facts.isDeleted
        ? 'assistant_skip_deleted'
        : !canCreateInvoice
        ? 'assistant_no_create_permission'
        : null,
  );
}
