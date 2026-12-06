/// The cards the assistant's changes are approved on, as data
/// (docs/ai-assistant-design.md § The card spec): one entry per write tool,
/// one widget (`AssistantWriteCardView`) for all of them. A new change is an
/// entry here and its strings, never a widget.
library;

import 'package:material_ui/material_ui.dart' show IconData, Icons;

import 'package:admin/domain/assistant/assistant_writes.dart';

/// Whom a change affects and whether it can be taken back. The card's footer
/// says it in the same words on every card, and [outward] is never approved
/// from the composer.
enum AssistantRiskTier {
  /// T1: changes only this account, and can be undone (a draft, an archive).
  internal,

  /// T2: changes balances (a payment, an invoice marked sent).
  books,

  /// T3: a client receives it (an email). It can't be unsent.
  outward,
}

/// What a card lists between its effect line and its notes.
enum AssistantCardBody {
  /// The records a bulk change touches, skipped ones greyed with the reason
  /// (`AssistantCardData.plan`).
  rows,

  /// A new document's lines and totals, from the request's `line_items`.
  lines,

  /// Label and value pairs from the request ([AssistantCardSpec.fields]).
  fields,

  /// Its own widget, for a change none of the above describes
  /// (`kAssistantCustomBodies`).
  custom,
}

/// Which of a record's amounts its row shows.
enum AssistantRowAmount {
  total,

  /// What is still owed.
  balance,

  /// What marking it paid records: the balance, or a draft's total (its
  /// balance is zero until it is sent).
  payable,
}

/// How a receipt takes the change back.
enum AssistantCardUndo {
  /// A Delete draft button: the change saved one new draft.
  deleteDraft,

  /// A sentence ([AssistantCardSpec.undoKey]).
  sentence,

  /// It can't be.
  none,
}

/// The records a card is about.
class AssistantCardRecord {
  const AssistantCardRecord({
    required this.path,
    required this.labelKey,
    required this.countOneKey,
    required this.countManyKey,
    this.unknownCreateKey = '',
    this.totalDiffersKey = '',
  });

  /// Its in-app route (`invoices`), which the receipt's links open.
  final String path;

  /// What one with no number is called.
  final String labelKey;
  final String countOneKey;
  final String countManyKey;

  /// Said when a new one may or may not have been saved (`:client`), and
  /// when it was saved with another total than its card showed (`:amount`);
  /// needed where [AssistantCardSpec.undo] deletes a new draft.
  final String unknownCreateKey;
  final String totalDiffersKey;
}

const AssistantCardRecord kAssistantInvoiceRecord = AssistantCardRecord(
  path: 'invoices',
  labelKey: 'invoice',
  countOneKey: 'assistant_invoice_count_one',
  countManyKey: 'assistant_invoice_count',
  unknownCreateKey: 'assistant_unknown_create',
  totalDiffersKey: 'assistant_total_differs',
);

const AssistantCardRecord kAssistantQuoteRecord = AssistantCardRecord(
  path: 'quotes',
  labelKey: 'quote',
  countOneKey: 'assistant_quote_count_one',
  countManyKey: 'assistant_quote_count',
  unknownCreateKey: 'assistant_unknown_create_quote',
  totalDiffersKey: 'assistant_total_differs_quote',
);

enum AssistantFieldFormat { text, money, date }

/// One label and value of a [AssistantCardBody.fields] card; a blank value
/// shows no row.
class AssistantCardField {
  const AssistantCardField(
    this.labelKey,
    this.path, {
    this.format = AssistantFieldFormat.text,
  });

  final String labelKey;

  /// Where the request's data holds it ([assistantFieldValue]).
  final String path;
  final AssistantFieldFormat format;
}

/// The value at [path] in a request's [data] (`contacts.0.email`), as text;
/// empty where there is none.
String assistantFieldValue(Map<String, Object?> data, String path) {
  Object? value = data;
  for (final key in path.split('.')) {
    final index = int.tryParse(key) ?? -1;
    value = switch (value) {
      final Map<Object?, Object?> map => map[key],
      final List<Object?> list when index >= 0 && index < list.length =>
        list[index],
      _ => null,
    };
  }
  return value == null || value is Map || value is List ? '' : '$value';
}

class AssistantCardSpec {
  const AssistantCardSpec({
    required this.icon,
    required this.tier,
    required this.body,
    required this.titleKey,
    required this.effectKey,
    required this.primaryOneKey,
    this.primaryManyKey,
    required this.doneKey,
    this.undo = AssistantCardUndo.none,
    this.undoKey,
    this.record = kAssistantInvoiceRecord,
    this.editsInForm = false,
    this.rowAmount = AssistantRowAmount.total,
    this.totalsRows = false,
    this.draftNoteKey,
    this.unnumberedNoteKey,
    this.subjectPath,
    this.fields = const [],
  });

  final IconData icon;

  /// The change's own tier; one card's is [assistantCardTier].
  final AssistantRiskTier tier;
  final AssistantCardBody body;

  /// The action's name ("Mark paid").
  final String titleKey;

  /// What it does, in the present tense ("Records a payment for each
  /// balance").
  final String effectKey;

  /// The button: the verb, and for more than one record its `:count`.
  final String primaryOneKey;
  final String? primaryManyKey;

  /// The receipt's headline, past tense; `:records` is the count ("2
  /// invoices").
  final String doneKey;

  final AssistantCardUndo undo;

  /// How to reverse it, completing "To undo: …" in the card's footer (T2)
  /// and on its receipt.
  final String? undoKey;

  final AssistantCardRecord record;

  /// Offers Edit in form ([AssistantCardBody.lines]).
  final bool editsInForm;

  // AssistantCardBody.rows.

  final AssistantRowAmount rowAmount;

  /// Adds up the rows, per currency.
  final bool totalsRows;

  /// Said under a draft's row: what the change also does to it.
  final String? draftNoteKey;

  /// Said under a row whose record has no number yet.
  final String? unnumberedNoteKey;

  // AssistantCardBody.fields.

  /// Where the request names the record: the card's bold line.
  final String? subjectPath;
  final List<AssistantCardField> fields;
}

/// Every change's card, by its write tool (`assistant_card_spec_test` holds
/// it to the app's write tools).
const Map<String, AssistantCardSpec> kAssistantCardSpecs = {
  'create_invoice': AssistantCardSpec(
    icon: Icons.note_add_outlined,
    tier: AssistantRiskTier.internal,
    body: AssistantCardBody.lines,
    titleKey: 'assistant_create_invoice',
    effectKey: 'assistant_create_invoice_effect',
    primaryOneKey: 'assistant_create_invoice',
    doneKey: 'assistant_created_invoice',
    undo: AssistantCardUndo.deleteDraft,
    editsInForm: true,
  ),
  'mark_invoices_paid': AssistantCardSpec(
    icon: Icons.payments_outlined,
    tier: AssistantRiskTier.books,
    body: AssistantCardBody.rows,
    titleKey: 'assistant_mark_paid_one',
    effectKey: 'assistant_mark_paid_sub',
    primaryOneKey: 'assistant_mark_paid_one',
    primaryManyKey: 'assistant_mark_paid_many',
    doneKey: 'assistant_mark_invoices_paid_done',
    undo: AssistantCardUndo.sentence,
    undoKey: 'assistant_mark_invoices_paid_undo',
    rowAmount: AssistantRowAmount.payable,
    totalsRows: true,
    draftNoteKey: 'assistant_marks_sent',
  ),
  'email_invoices': AssistantCardSpec(
    icon: Icons.mail_outline,
    tier: AssistantRiskTier.outward,
    body: AssistantCardBody.rows,
    titleKey: 'email',
    effectKey: 'assistant_email_sub',
    primaryOneKey: 'assistant_send_one',
    primaryManyKey: 'assistant_send_many',
    doneKey: 'assistant_email_invoices_done',
    draftNoteKey: 'assistant_marks_sent',
  ),
  'send_invoice_reminders': AssistantCardSpec(
    icon: Icons.notifications_active_outlined,
    tier: AssistantRiskTier.outward,
    body: AssistantCardBody.rows,
    // Until it is known which reminder: then that one's own name ("Second
    // Reminder").
    titleKey: 'send_reminders',
    effectKey: 'assistant_remind_sub',
    primaryOneKey: 'assistant_remind_one',
    primaryManyKey: 'assistant_remind_many',
    doneKey: 'assistant_send_invoice_reminders_done',
    rowAmount: AssistantRowAmount.balance,
  ),
  'mark_invoices_sent': AssistantCardSpec(
    icon: Icons.mark_email_read_outlined,
    tier: AssistantRiskTier.books,
    body: AssistantCardBody.rows,
    titleKey: 'assistant_mark_sent_one',
    effectKey: 'assistant_mark_invoices_sent_effect',
    primaryOneKey: 'assistant_mark_sent_one',
    primaryManyKey: 'assistant_mark_sent_many',
    doneKey: 'assistant_mark_invoices_sent_done',
    undo: AssistantCardUndo.sentence,
    undoKey: 'assistant_mark_invoices_sent_undo',
    totalsRows: true,
    unnumberedNoteKey: 'assistant_number_when_sent',
  ),
  'clone_invoice': AssistantCardSpec(
    icon: Icons.copy_outlined,
    tier: AssistantRiskTier.internal,
    body: AssistantCardBody.custom,
    titleKey: 'assistant_duplicate_invoice',
    effectKey: 'assistant_clone_invoice_effect',
    primaryOneKey: 'assistant_duplicate_invoice',
    doneKey: 'assistant_duplicated',
    undo: AssistantCardUndo.deleteDraft,
  ),
  'create_quote': AssistantCardSpec(
    icon: Icons.request_quote_outlined,
    tier: AssistantRiskTier.internal,
    body: AssistantCardBody.lines,
    titleKey: 'assistant_create_quote',
    effectKey: 'assistant_create_invoice_effect',
    primaryOneKey: 'assistant_create_quote',
    doneKey: 'assistant_created_quote',
    undo: AssistantCardUndo.deleteDraft,
    record: kAssistantQuoteRecord,
    editsInForm: true,
  ),
};

/// The tier of one card: its change's own, unless what the card read ([data])
/// says a client receives something too (a mark paid that emails a receipt).
/// The card's footer, the icon and the chord on its button, and the
/// composer's chord all follow this.
AssistantRiskTier assistantCardTier(
  AssistantCardSpec spec,
  AssistantCardData? data,
) => data != null && data.receiptClients.isNotEmpty
    ? AssistantRiskTier.outward
    : spec.tier;

/// Whether Cmd/Ctrl+Enter in the composer may approve [tool]'s card: never
/// what a client receives (its own button, or the chord on the focused card),
/// nor a change that has no card.
bool assistantComposerApproves(String tool, AssistantCardData? data) {
  final spec = kAssistantCardSpecs[tool];
  return spec != null &&
      assistantCardTier(spec, data) != AssistantRiskTier.outward;
}
