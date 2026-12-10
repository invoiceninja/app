/// The cards the assistant's changes are approved on, as data
/// (docs/ai-assistant-design.md § The card spec): one entry per write tool,
/// one widget (`AssistantWriteCardView`) for all of them. A new change is an
/// entry here and its strings, never a widget.
library;

import 'package:material_ui/material_ui.dart' show IconData, Icons;

import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';

/// Whom a change affects and whether it can be taken back. The card's footer
/// says it in the same words on every card, and [outward] is never approved
/// from the composer.
enum AssistantRiskTier {
  /// T1: changes only this account, and can be undone (a draft, an archive).
  internal,

  /// T2: changes balances (a payment, an invoice marked sent), or what a
  /// client can see, and isn't simply taken back.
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

  /// An Undo button: what was archived is restored, and the other way around.
  inverse,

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
    this.draftKey = '',
    this.unknownCreateKey = '',
    this.totalDiffersKey = '',
    this.nothingLeftKey = 'assistant_nothing_left_any',
    this.unreadKey = 'assistant_card_unread_any',
    this.unknownKey = 'assistant_unknown_any',
    this.recipientsUnknownKey = 'assistant_recipients_unknown_any',
  });

  /// Its in-app route (`invoices`), which the receipt's links open.
  final String path;

  /// What one with no number is called.
  final String labelKey;
  final String countOneKey;
  final String countManyKey;

  /// What a new draft with no number yet is called, where one is saved.
  final String draftKey;

  /// Said when a new one may or may not have been saved (`:client`), and
  /// when it was saved with another total than its card showed (`:amount`);
  /// needed where a change saves one.
  final String unknownCreateKey;
  final String totalDiffersKey;

  /// A change to several: every one was skipped; they couldn't be read; it
  /// may or may not have been made; an email's recipients couldn't be read.
  /// Words true of any record, unless it has its own.
  final String nothingLeftKey;
  final String unreadKey;
  final String unknownKey;
  final String recipientsUnknownKey;
}

const AssistantCardRecord kAssistantInvoiceRecord = AssistantCardRecord(
  path: 'invoices',
  labelKey: 'invoice',
  countOneKey: 'assistant_invoice_count_one',
  countManyKey: 'assistant_invoice_count',
  draftKey: 'assistant_draft_invoice',
  unknownCreateKey: 'assistant_unknown_create',
  totalDiffersKey: 'assistant_total_differs',
  nothingLeftKey: 'assistant_nothing_left',
  unreadKey: 'assistant_card_unread',
  unknownKey: 'assistant_unknown',
  recipientsUnknownKey: 'assistant_recipients_unknown',
);

const AssistantCardRecord kAssistantQuoteRecord = AssistantCardRecord(
  path: 'quotes',
  labelKey: 'quote',
  countOneKey: 'assistant_quote_count_one',
  countManyKey: 'assistant_quote_count',
  draftKey: 'assistant_draft_quote',
  unknownCreateKey: 'assistant_unknown_create_quote',
  totalDiffersKey: 'assistant_total_differs_quote',
);

const AssistantCardRecord kAssistantRecurringRecord = AssistantCardRecord(
  path: 'recurring_invoices',
  labelKey: 'recurring_invoice',
  countOneKey: 'assistant_recurring_count_one',
  countManyKey: 'assistant_recurring_count',
  draftKey: 'assistant_draft_recurring',
  unknownCreateKey: 'assistant_unknown_create_recurring',
  totalDiffersKey: 'assistant_total_differs_recurring',
);

const AssistantCardRecord kAssistantPaymentRecord = AssistantCardRecord(
  path: 'payments',
  labelKey: 'payment',
  countOneKey: 'assistant_payment_count_one',
  countManyKey: 'assistant_payment_count',
  unknownCreateKey: 'assistant_unknown_create_payment',
  totalDiffersKey: 'assistant_total_differs_payment',
  recipientsUnknownKey: 'assistant_receipt_recipients_unknown',
);

const AssistantCardRecord kAssistantClientRecord = AssistantCardRecord(
  path: 'clients',
  labelKey: 'client',
  countOneKey: 'assistant_client_count_one',
  countManyKey: 'assistant_client_count',
  unknownCreateKey: 'assistant_unknown_create_client',
);

const AssistantCardRecord kAssistantProductRecord = AssistantCardRecord(
  path: 'products',
  labelKey: 'product',
  countOneKey: 'assistant_product_count_one',
  countManyKey: 'assistant_product_count',
  unknownCreateKey: 'assistant_unknown_create_product',
);

const AssistantCardRecord kAssistantVendorRecord = AssistantCardRecord(
  path: 'vendors',
  labelKey: 'vendor',
  countOneKey: 'assistant_vendor_count_one',
  countManyKey: 'assistant_vendor_count',
  unknownCreateKey: 'assistant_unknown_create_vendor',
);

const AssistantCardRecord kAssistantExpenseRecord = AssistantCardRecord(
  path: 'expenses',
  labelKey: 'expense',
  countOneKey: 'assistant_expense_count_one',
  countManyKey: 'assistant_expense_count',
  unknownCreateKey: 'assistant_unknown_create_expense',
);

const AssistantCardRecord kAssistantTaskRecord = AssistantCardRecord(
  path: 'tasks',
  labelKey: 'task',
  countOneKey: 'assistant_task_count_one',
  countManyKey: 'assistant_task_count',
  unknownCreateKey: 'assistant_unknown_create_task',
);

const AssistantCardRecord kAssistantProjectRecord = AssistantCardRecord(
  path: 'projects',
  labelKey: 'project',
  countOneKey: 'assistant_project_count_one',
  countManyKey: 'assistant_project_count',
  unknownCreateKey: 'assistant_unknown_create_project',
);

/// The words for some of [doc].
AssistantCardRecord assistantCardRecord(AssistantDoc doc) => switch (doc) {
  AssistantDoc.invoice => kAssistantInvoiceRecord,
  AssistantDoc.quote => kAssistantQuoteRecord,
  AssistantDoc.recurringInvoice => kAssistantRecurringRecord,
  AssistantDoc.payment => kAssistantPaymentRecord,
  AssistantDoc.client => kAssistantClientRecord,
  AssistantDoc.product => kAssistantProductRecord,
  AssistantDoc.vendor => kAssistantVendorRecord,
  AssistantDoc.expense => kAssistantExpenseRecord,
  AssistantDoc.task => kAssistantTaskRecord,
  AssistantDoc.project => kAssistantProjectRecord,
};

enum AssistantFieldFormat {
  /// Words, in their own direction.
  text,

  /// An email, a phone number, a code: never turned.
  code,
  money,

  /// An amount to all its decimals: a price can be finer than its currency.
  unitPrice,
  number,
  date,

  /// A name and a rate (`tax1`).
  tax,

  /// Yes; no row where it isn't.
  yes,

  /// Days to pay in.
  terms,

  /// A payment type's id and name.
  paymentType,

  /// Time worked: the moments it began and stopped (`start` and `end`, in
  /// seconds), and how long that is.
  worked,

  /// That a timer starts; no row where none does.
  timer,
}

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
    this.nextKey,
    this.undo = AssistantCardUndo.none,
    this.undoKey,
    this.undoArchivedKey,
    this.riskKey,
    this.riskManyKey,
    this.record = kAssistantInvoiceRecord,
    this.editsInForm = false,
    this.rowAmount = AssistantRowAmount.total,
    this.totalsRows = false,
    this.draftNoteKey,
    this.unnumberedNoteKey,
    this.datesQuotes = false,
    this.makesInvoices = false,
    this.startsReminders = false,
    this.subjectPath,
    this.fields = const [],
    this.similarKey,
  });

  /// This, for the [record] a change of every type is made to, whose count is
  /// part of its button's words ("Archive 2 clients").
  AssistantCardSpec forRecord(AssistantCardRecord record) => AssistantCardSpec(
    icon: icon,
    tier: tier,
    body: body,
    titleKey: titleKey,
    effectKey: effectKey,
    primaryOneKey: primaryOneKey,
    primaryManyKey: primaryManyKey,
    doneKey: doneKey,
    undo: undo,
    undoKey: undoKey,
    riskKey: riskKey,
    record: record,
    rowAmount: rowAmount,
  );

  final IconData icon;

  /// The change's own tier; one card's is [assistantCardTier].
  final AssistantRiskTier tier;
  final AssistantCardBody body;

  /// The action's name ("Mark paid").
  final String titleKey;

  /// What it does, in the present tense ("Records a payment for each
  /// balance").
  final String effectKey;

  /// The button: the verb, and for more than one record its `:count` (or, in
  /// words, `:records`).
  final String primaryOneKey;
  final String? primaryManyKey;

  /// The receipt's headline, past tense; `:records` is the count ("2
  /// invoices").
  final String doneKey;

  /// Said on the receipt: what is left for the user to do themselves.
  final String? nextKey;

  final AssistantCardUndo undo;

  /// How to reverse it, completing "To undo: …" in the card's footer (T2,
  /// and a T1 with no button for it) and on its receipt.
  final String? undoKey;

  /// The same, where what it changes is archived, or is by it.
  final String? undoArchivedKey;

  /// The footer's words (`:undo` in them) where its tier's aren't true of it:
  /// a quote marked sent changes no balance; and for several clients.
  final String? riskKey;
  final String? riskManyKey;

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

  /// Sends drafts of quotes: each draft's row says until when it is then
  /// valid, which the server may only set as it is sent.
  final bool datesQuotes;

  /// Saves a new draft invoice for each row: the card says how it is dated,
  /// and what else saving it changes.
  final bool makesInvoices;

  /// Marks its records sent: from then on the reminder schedule emails their
  /// clients, where the settings turn it on.
  final bool startsReminders;

  // AssistantCardBody.fields.

  /// Where the request names the record: the card's bold line.
  final String? subjectPath;
  final List<AssistantCardField> fields;

  /// Said of the records like it that are already there, which the card links.
  final String? similarKey;
}

const _taxFields = [
  AssistantCardField('tax', 'tax1', format: AssistantFieldFormat.tax),
  AssistantCardField('tax', 'tax2', format: AssistantFieldFormat.tax),
  AssistantCardField('tax', 'tax3', format: AssistantFieldFormat.tax),
];

/// A client's and a vendor's.
const _contactFields = [
  AssistantCardField('contact', 'contact'),
  AssistantCardField('email', 'email', format: AssistantFieldFormat.code),
  AssistantCardField('phone', 'phone', format: AssistantFieldFormat.code),
  AssistantCardField('address', 'address'),
  AssistantCardField('country', 'country'),
  AssistantCardField(
    'vat_number',
    'vat_number',
    format: AssistantFieldFormat.code,
  ),
  AssistantCardField('currency', 'currency'),
];

/// Every change's card, by its write tool (`assistant_card_spec_test` holds
/// it to the app's write tools).
const Map<String, AssistantCardSpec> kAssistantCardSpecs = {
  'create_invoice': AssistantCardSpec(
    icon: Icons.note_add_outlined,
    tier: AssistantRiskTier.internal,
    body: AssistantCardBody.lines,
    titleKey: 'assistant_create_invoice',
    effectKey: 'assistant_create_invoice_effect',
    primaryOneKey: 'assistant_save_draft',
    doneKey: 'assistant_saved_invoice_draft',
    nextKey: 'assistant_draft_not_sent',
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
    titleKey: 'assistant_fix_remind',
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
    startsReminders: true,
    unnumberedNoteKey: 'assistant_number_on_send',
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
    primaryOneKey: 'assistant_save_draft',
    doneKey: 'assistant_saved_quote_draft',
    nextKey: 'assistant_draft_not_sent',
    undo: AssistantCardUndo.deleteDraft,
    record: kAssistantQuoteRecord,
    editsInForm: true,
  ),
  'email_quotes': AssistantCardSpec(
    icon: Icons.mail_outline,
    tier: AssistantRiskTier.outward,
    body: AssistantCardBody.rows,
    titleKey: 'email',
    effectKey: 'assistant_email_quotes_effect',
    primaryOneKey: 'assistant_send_one',
    primaryManyKey: 'assistant_email_quotes_primary_many',
    doneKey: 'assistant_email_invoices_done',
    record: kAssistantQuoteRecord,
    draftNoteKey: 'assistant_marks_quote_sent',
    unnumberedNoteKey: 'assistant_number_on_send',
    datesQuotes: true,
  ),
  'mark_quotes_sent': AssistantCardSpec(
    icon: Icons.mark_email_read_outlined,
    tier: AssistantRiskTier.books,
    body: AssistantCardBody.rows,
    titleKey: 'assistant_mark_sent_one',
    effectKey: 'assistant_mark_quotes_sent_effect',
    primaryOneKey: 'assistant_mark_sent_one',
    primaryManyKey: 'assistant_mark_quotes_sent_primary_many',
    doneKey: 'assistant_mark_invoices_sent_done',
    undo: AssistantCardUndo.sentence,
    undoKey: 'assistant_mark_quotes_sent_undo',
    riskKey: 'assistant_mark_quotes_sent_risk',
    riskManyKey: 'assistant_mark_quotes_sent_risk_many',
    record: kAssistantQuoteRecord,
    totalsRows: true,
    startsReminders: true,
    unnumberedNoteKey: 'assistant_number_on_send',
    datesQuotes: true,
  ),
  // T2, though it saves drafts and sends nothing: the client's portal shows a
  // converted quote as approved and opens its invoice, which can be paid there
  // while it is still a draft (`ShowInvoiceRequest`, `Invoice::isPayable`).
  'convert_quotes': AssistantCardSpec(
    icon: Icons.receipt_long_outlined,
    tier: AssistantRiskTier.books,
    body: AssistantCardBody.rows,
    titleKey: 'convert_to_invoice',
    effectKey: 'assistant_convert_quotes_effect',
    primaryOneKey: 'assistant_next_convert_it',
    primaryManyKey: 'assistant_convert_quotes_primary_many',
    doneKey: 'assistant_convert_quotes_done',
    undo: AssistantCardUndo.sentence,
    undoKey: 'assistant_convert_quotes_undo',
    undoArchivedKey: 'assistant_convert_quotes_undo_sent',
    riskKey: 'assistant_convert_quotes_risk',
    riskManyKey: 'assistant_convert_quotes_risk_many',
    record: kAssistantQuoteRecord,
    totalsRows: true,
    makesInvoices: true,
  ),
  // Starting it is the user's own, from its screen: nothing here is sent or
  // charged.
  'create_recurring_invoice': AssistantCardSpec(
    icon: Icons.event_repeat_outlined,
    tier: AssistantRiskTier.internal,
    body: AssistantCardBody.lines,
    titleKey: 'assistant_recurring_title',
    effectKey: 'assistant_recurring_effect',
    primaryOneKey: 'assistant_save_draft',
    doneKey: 'assistant_recurring_done',
    nextKey: 'assistant_recurring_start',
    undo: AssistantCardUndo.deleteDraft,
    record: kAssistantRecurringRecord,
    editsInForm: true,
    similarKey: 'assistant_recurring_exists',
  ),
  'make_invoice_recurring': AssistantCardSpec(
    icon: Icons.event_repeat_outlined,
    tier: AssistantRiskTier.internal,
    body: AssistantCardBody.custom,
    titleKey: 'assistant_recurring_title',
    effectKey: 'assistant_recurring_effect',
    primaryOneKey: 'assistant_save_draft',
    doneKey: 'assistant_recurring_done',
    nextKey: 'assistant_recurring_start',
    undo: AssistantCardUndo.deleteDraft,
    record: kAssistantRecurringRecord,
    similarKey: 'assistant_recurring_exists',
  ),
  // Outward where it emails a receipt ([assistantCardTier]).
  'enter_payment': AssistantCardSpec(
    icon: Icons.payments_outlined,
    tier: AssistantRiskTier.books,
    body: AssistantCardBody.custom,
    titleKey: 'enter_payment',
    effectKey: 'assistant_enter_payment_effect',
    primaryOneKey: 'enter_payment',
    doneKey: 'assistant_enter_payment_done',
    undo: AssistantCardUndo.sentence,
    undoKey: 'assistant_payment_undo',
    record: kAssistantPaymentRecord,
  ),
  'email_payment_receipts': AssistantCardSpec(
    icon: Icons.mail_outline,
    tier: AssistantRiskTier.outward,
    body: AssistantCardBody.rows,
    titleKey: 'assistant_receipts_one',
    effectKey: 'assistant_receipts_effect',
    primaryOneKey: 'assistant_receipts_one',
    primaryManyKey: 'assistant_receipts_many',
    doneKey: 'assistant_receipts_done',
    record: kAssistantPaymentRecord,
  ),
  'create_client': AssistantCardSpec(
    icon: Icons.person_add_alt_outlined,
    tier: AssistantRiskTier.internal,
    body: AssistantCardBody.fields,
    titleKey: 'create_client',
    effectKey: 'assistant_create_client_effect',
    primaryOneKey: 'create_client',
    doneKey: 'assistant_create_client_done',
    undo: AssistantCardUndo.sentence,
    undoKey: 'assistant_create_client_undo',
    record: kAssistantClientRecord,
    editsInForm: true,
    subjectPath: 'name',
    similarKey: 'assistant_similar_client',
    fields: [
      ..._contactFields,
      AssistantCardField(
        'payment_terms',
        'payment_terms',
        format: AssistantFieldFormat.terms,
      ),
    ],
  ),
  'create_product': AssistantCardSpec(
    icon: Icons.inventory_2_outlined,
    tier: AssistantRiskTier.internal,
    body: AssistantCardBody.fields,
    titleKey: 'create_product',
    effectKey: 'assistant_create_product_effect',
    primaryOneKey: 'create_product',
    doneKey: 'assistant_create_product_done',
    undo: AssistantCardUndo.sentence,
    undoKey: 'assistant_create_product_undo',
    record: kAssistantProductRecord,
    editsInForm: true,
    subjectPath: 'product_key',
    similarKey: 'assistant_similar_product',
    fields: [
      AssistantCardField(
        'price',
        'price',
        format: AssistantFieldFormat.unitPrice,
      ),
      AssistantCardField(
        'cost',
        'cost',
        format: AssistantFieldFormat.unitPrice,
      ),
      AssistantCardField(
        'default_quantity',
        'quantity',
        format: AssistantFieldFormat.number,
      ),
      ..._taxFields,
      AssistantCardField('description', 'notes'),
    ],
  ),
  'create_vendor': AssistantCardSpec(
    icon: Icons.store_outlined,
    tier: AssistantRiskTier.internal,
    body: AssistantCardBody.fields,
    titleKey: 'create_vendor',
    effectKey: 'assistant_create_vendor_effect',
    primaryOneKey: 'create_vendor',
    doneKey: 'assistant_create_vendor_done',
    undo: AssistantCardUndo.sentence,
    undoKey: 'assistant_create_vendor_undo',
    record: kAssistantVendorRecord,
    editsInForm: true,
    subjectPath: 'name',
    similarKey: 'assistant_similar_vendor',
    fields: _contactFields,
  ),
  'create_expense': AssistantCardSpec(
    icon: Icons.receipt_outlined,
    tier: AssistantRiskTier.internal,
    body: AssistantCardBody.fields,
    titleKey: 'create_expense',
    effectKey: 'assistant_create_expense_effect',
    primaryOneKey: 'create_expense',
    doneKey: 'assistant_create_expense_done',
    undo: AssistantCardUndo.sentence,
    undoKey: 'assistant_create_expense_undo',
    record: kAssistantExpenseRecord,
    editsInForm: true,
    subjectPath: 'name',
    similarKey: 'assistant_similar_expense',
    fields: [
      AssistantCardField(
        'amount',
        'amount',
        format: AssistantFieldFormat.money,
      ),
      ..._taxFields,
      AssistantCardField('total', 'total', format: AssistantFieldFormat.money),
      AssistantCardField('date', 'date', format: AssistantFieldFormat.date),
      AssistantCardField('vendor', 'vendor'),
      AssistantCardField('category', 'category'),
      AssistantCardField('client', 'client'),
      AssistantCardField('project', 'project'),
      AssistantCardField(
        'should_be_invoiced',
        'should_be_invoiced',
        format: AssistantFieldFormat.yes,
      ),
      AssistantCardField(
        'payment_date',
        'payment_date',
        format: AssistantFieldFormat.date,
      ),
      AssistantCardField(
        'payment_type',
        'payment_type',
        format: AssistantFieldFormat.paymentType,
      ),
      AssistantCardField('transaction_reference', 'transaction_reference'),
      AssistantCardField('description', 'public_notes'),
    ],
  ),
  'create_task': AssistantCardSpec(
    icon: Icons.add_task_outlined,
    tier: AssistantRiskTier.internal,
    body: AssistantCardBody.fields,
    titleKey: 'create_task',
    effectKey: 'assistant_create_task_effect',
    primaryOneKey: 'create_task',
    doneKey: 'assistant_create_task_done',
    undo: AssistantCardUndo.sentence,
    undoKey: 'assistant_create_task_undo',
    record: kAssistantTaskRecord,
    editsInForm: true,
    subjectPath: 'name',
    similarKey: 'assistant_similar_task',
    fields: [
      AssistantCardField('client', 'client'),
      AssistantCardField('project', 'project'),
      AssistantCardField('time', 'time', format: AssistantFieldFormat.worked),
      AssistantCardField('timer', 'timer', format: AssistantFieldFormat.timer),
      AssistantCardField(
        'rate',
        'rate',
        format: AssistantFieldFormat.unitPrice,
      ),
      AssistantCardField('status', 'status'),
      AssistantCardField('assigned_to', 'assigned_to'),
      AssistantCardField(
        'due_date',
        'due_date',
        format: AssistantFieldFormat.date,
      ),
    ],
  ),
  'start_tasks': AssistantCardSpec(
    icon: Icons.play_circle_outline,
    tier: AssistantRiskTier.internal,
    body: AssistantCardBody.rows,
    titleKey: 'assistant_start_tasks_one',
    effectKey: 'assistant_start_tasks_effect',
    primaryOneKey: 'assistant_start_tasks_one',
    primaryManyKey: 'assistant_start_tasks_many',
    doneKey: 'assistant_start_tasks_done',
    undo: AssistantCardUndo.sentence,
    undoKey: 'assistant_start_tasks_undo',
    record: kAssistantTaskRecord,
  ),
  'stop_tasks': AssistantCardSpec(
    icon: Icons.stop_circle_outlined,
    tier: AssistantRiskTier.internal,
    body: AssistantCardBody.rows,
    titleKey: 'assistant_stop_tasks_one',
    effectKey: 'assistant_stop_tasks_effect',
    primaryOneKey: 'assistant_stop_tasks_one',
    primaryManyKey: 'assistant_stop_tasks_many',
    doneKey: 'assistant_stop_tasks_done',
    undo: AssistantCardUndo.sentence,
    undoKey: 'assistant_stop_tasks_undo',
    record: kAssistantTaskRecord,
  ),
  'create_project': AssistantCardSpec(
    icon: Icons.create_new_folder_outlined,
    tier: AssistantRiskTier.internal,
    body: AssistantCardBody.fields,
    titleKey: 'create_project',
    effectKey: 'assistant_create_project_effect',
    primaryOneKey: 'create_project',
    doneKey: 'assistant_create_project_done',
    undo: AssistantCardUndo.sentence,
    undoKey: 'assistant_create_project_undo',
    record: kAssistantProjectRecord,
    editsInForm: true,
    subjectPath: 'name',
    similarKey: 'assistant_similar_project',
    fields: [
      AssistantCardField('client', 'client'),
      AssistantCardField(
        'due_date',
        'due_date',
        format: AssistantFieldFormat.date,
      ),
      AssistantCardField(
        'budgeted_hours',
        'budgeted_hours',
        format: AssistantFieldFormat.number,
      ),
      AssistantCardField(
        'task_rate',
        'task_rate',
        format: AssistantFieldFormat.unitPrice,
      ),
      AssistantCardField('private_notes', 'private_notes'),
    ],
  ),
  // T2, though it saves a draft and sends nothing: a client whose portal lists
  // tasks opens the invoice of a billed one there, and can pay it while it is
  // still a draft (`TasksTable`, `Invoice::isPayable`).
  'invoice_project': AssistantCardSpec(
    icon: Icons.receipt_long_outlined,
    tier: AssistantRiskTier.books,
    body: AssistantCardBody.lines,
    titleKey: 'invoice_project',
    effectKey: 'assistant_invoice_project_effect',
    primaryOneKey: 'assistant_create_invoice',
    doneKey: 'assistant_saved_invoice_draft',
    nextKey: 'assistant_draft_not_sent',
    undo: AssistantCardUndo.deleteDraft,
    undoKey: 'assistant_invoice_project_undo',
    riskKey: 'assistant_invoice_project_risk',
  ),
  // Of any type: whose, and so its words, are in the call
  // ([assistantSpecOf]).
  'archive_records': AssistantCardSpec(
    icon: Icons.archive_outlined,
    tier: AssistantRiskTier.internal,
    body: AssistantCardBody.rows,
    titleKey: 'archive',
    effectKey: 'assistant_archive_effect',
    primaryOneKey: 'archive',
    primaryManyKey: 'assistant_archive_many',
    doneKey: 'assistant_archive_done',
    undo: AssistantCardUndo.inverse,
    record: _anyRecord,
  ),
  'restore_records': AssistantCardSpec(
    icon: Icons.unarchive_outlined,
    tier: AssistantRiskTier.internal,
    body: AssistantCardBody.rows,
    titleKey: 'restore',
    effectKey: 'assistant_restore_effect',
    primaryOneKey: 'restore',
    primaryManyKey: 'assistant_restore_many',
    doneKey: 'assistant_restore_done',
    undo: AssistantCardUndo.inverse,
    record: _anyRecord,
  ),
};

const AssistantCardRecord _anyRecord = kAssistantClientRecord;

/// The card of a change: its tool's, in the words of the records it changes.
AssistantCardSpec? assistantSpecOf(String tool, McpCall call) {
  final spec = kAssistantCardSpecs[tool];
  if (spec == null || !kAssistantArchiveTools.containsKey(tool)) return spec;
  final doc = AssistantDoc.ofTool(call.tool);
  return doc == null ? null : spec.forRecord(assistantCardRecord(doc));
}

/// The tier of one card: its change's own, unless what the card read ([data])
/// says a client receives something too (a mark paid, or a payment recorded,
/// that emails a receipt).
/// The card's footer, the icon and the chord on its button, and the
/// composer's chord all follow this.
AssistantRiskTier assistantCardTier(
  AssistantCardSpec spec,
  AssistantCardData? data,
) => data != null && data.receiptClients.isNotEmpty
    ? AssistantRiskTier.outward
    : spec.tier;

/// How one card's change is reversed, by what the card read ([data]).
String? assistantUndoKey(AssistantCardSpec spec, AssistantCardData? data) {
  final archived =
      data?.plan?.rows.any(
        (r) =>
            r.isSent &&
            (r.record.isArchived ||
                (data.defaults[r.record.clientId]?.archivesQuotes ?? false)),
      ) ??
      false;
  return archived ? spec.undoArchivedKey ?? spec.undoKey : spec.undoKey;
}

/// How many clients one card's change reaches.
int assistantCardClients(AssistantCardData? data) {
  final plan = data?.plan;
  return {
    for (final r in plan?.rows ?? const <AssistantPlanRow>[])
      if (r.isSent)
        plan!.doc == AssistantDoc.client ? r.record.id : r.record.clientId,
  }.length;
}

/// Whether [tool] only saves a new draft, which its button says.
bool assistantSavesDraft(String tool) =>
    tool == 'create_invoice' || tool == 'create_quote';

/// Whether Cmd/Ctrl+Enter in the composer may approve [tool]'s card: never
/// what a client receives (its own button, or the chord on the focused card),
/// nor a change that has no card.
bool assistantComposerApproves(String tool, AssistantCardData? data) {
  final spec = kAssistantCardSpecs[tool];
  return spec != null &&
      assistantCardTier(spec, data) != AssistantRiskTier.outward;
}
