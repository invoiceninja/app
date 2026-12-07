/// The records the assistant adds that are no document: a client, a product, a
/// vendor, an expense, a task, a project (docs/ai-assistant.md § Writes). One path makes them all
/// (the mapping, the floor, the card's plan, the run and its settling) over
/// one [AssistantRecordSpec] each; a new one is an entry in
/// [kAssistantRecords], its card's `AssistantCardSpec`, and the draft its form
/// opens with (`assistantRecordDraft`).
///
/// Pure: the runner reads, this decides.
library;

import 'dart:convert';

import 'package:decimal/decimal.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_task_time.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/domain/expense_tax_math.dart';

/// What a new record's input is read against.
class AssistantRecordContext {
  const AssistantRecordContext({
    this.today,
    this.codes = AssistantCodes.none,
    this.paymentTypes = AssistantPaymentTypes.none,
  });

  final Date? today;
  final AssistantCodes codes;
  final AssistantPaymentTypes paymentTypes;
}

/// Currencies and countries, by their ISO codes.
class AssistantCodes {
  /// Ids by code, whatever its case.
  AssistantCodes({
    Map<String, String> currencies = const {},
    Map<String, String> countries = const {},
  }) : _currencies = _upper(currencies),
       _countries = _upper(countries);

  const AssistantCodes._() : _currencies = const {}, _countries = const {};

  static const none = AssistantCodes._();

  final Map<String, String> _currencies;
  final Map<String, String> _countries;

  String? currencyId(String code) => _currencies[code.toUpperCase()];
  String? countryId(String code) => _countries[code.toUpperCase()];

  static Map<String, String> _upper(Map<String, String> ids) => {
    for (final e in ids.entries)
      if (e.key.isNotEmpty) e.key.toUpperCase(): e.value,
  };
}

/// What this device knows that a new record needs: the company's defaults, the
/// names of what it is saved with, and what it would be a second one of.
class AssistantRecordDefaults {
  const AssistantRecordDefaults({
    this.currencyId = '',
    this.countryId = '',
    this.currencies = const {},
    this.countries = const {},
    this.categoryNames = const {},
    this.paymentTypeNames = const {},
    this.inclusiveTaxes = false,
    this.billable = false,
    this.invoicesDocuments = false,
    this.marksPaid = false,
    this.paymentTypeId = '',
    this.emailsPaidVendors = false,
    this.unsent = const [],
  });

  /// The company's, which the server gives what names none.
  final String currencyId;
  final String countryId;

  /// Names by id, and how many decimals a currency has.
  final Map<String, ({String name, int decimals})> currencies;
  final Map<String, String> countries;

  /// The expense categories on this device: the server shows one by its id
  /// only to who made it, or an admin, though it lists them to anyone who adds
  /// expenses.
  final Map<String, String> categoryNames;

  /// The server's name for each payment type.
  final Map<String, String> paymentTypeNames;

  // The company's expense settings. The server applies none of them to an
  // expense it is sent: the app's own New Expense does, so this does too.

  /// Amounts include their taxes.
  final bool inclusiveTaxes;

  /// Marked to be invoiced.
  final bool billable;
  final bool invoicesDocuments;

  /// Marked paid, by [paymentTypeId].
  final bool marksPaid;
  final String paymentTypeId;

  /// The one it does apply: it emails the vendor of an expense saved as paid
  /// (`notify_vendor_when_paid`).
  final bool emailsPaidVendors;

  /// Records of the same kind made on this device and not sent yet, as the
  /// server would list them.
  final List<Map<Object?, Object?>> unsent;
}

/// What this device knows that a new task needs, for the client it is for.
class AssistantTaskDefaults {
  const AssistantTaskDefaults({
    this.userId = '',
    this.statuses = const {},
    this.people = const {},
    this.rate = '',
    this.currencyId = '',
    this.roundSeconds = 1,
    this.roundUp = true,
  });

  /// The user themselves.
  final String userId;

  /// The company's task statuses, and the people a task can be assigned to, by
  /// id. Only the card shows a person's name: the model has the one the user
  /// typed.
  final Map<String, String> statuses;
  final Map<String, String> people;

  /// What an hour is charged at where neither the task nor its project says;
  /// empty for nothing.
  final String rate;
  final String currencyId;

  /// How the server rounds the time it saves.
  final int roundSeconds;
  final bool roundUp;
}

/// Another record a new one names (an expense's vendor), read as its card is
/// drawn.
class AssistantRecordRefSpec {
  const AssistantRecordRefSpec(this.key, this.path, this.type, {this.from});

  /// Where the request names it (`vendor_id`).
  final String key;

  /// Its MCP tool (`vendors`), and its name (`vendor`): the path parameter,
  /// and its copy-deck label.
  final String path;
  final String type;

  /// Where a record read before it names it, for a request that doesn't: an
  /// expense's client is its project's.
  final ({String key, String field})? from;

  McpCall show(String id) =>
      McpCall(tool: path, operation: 'show', parameters: {type: id});
}

/// What the plan of a new record is made from.
class AssistantRecordInputs {
  const AssistantRecordInputs({
    required this.data,
    required this.today,
    required this.defaults,
    this.refs = const {},
    this.derived = const {},
    this.now,
    this.task = const AssistantTaskDefaults(),
  });

  /// The request, as the model asked for it.
  final Map<String, Object?> data;
  final Date today;

  /// The moment the time worked on a new task is told by.
  final DateTime? now;
  final AssistantTaskDefaults task;

  /// The keys of [data] no one asked for: what a record it names brought with
  /// it (a project's client).
  final Set<String> derived;
  final AssistantRecordDefaults defaults;

  /// The records it names, by their key in [data]; one that isn't there (not
  /// found, deleted, or not the user's to see) is absent.
  final Map<String, Map<Object?, Object?>> refs;
}

/// A new record, with its defaults filled in.
class AssistantRecordDraft {
  const AssistantRecordDraft({
    required this.name,
    required this.data,
    required this.shown,
    this.currencyId = '',
    this.notes = const [],
    this.flags = const [],
    this.startsTimer = false,
    this.problem,
  });

  /// A task whose timer starts as it is saved.
  final bool startsTimer;

  /// What to call it; empty for one with nothing to call it by.
  final String name;

  /// The `store` data, as sent.
  final Map<String, Object?> data;

  /// What its card's fields read (`AssistantCardSpec.fields`): [data], with
  /// names for ids and what the server fills in.
  final Map<String, Object?> shown;

  /// The currency of its amounts.
  final String currencyId;

  /// Neutral facts, and what surprises.
  final List<AssistantRecordRemark> notes;
  final List<AssistantRecordRemark> flags;

  /// Why it can't be saved as it is.
  final AssistantRecordProblem? problem;
}

/// Something a card says: a copy-deck key, and what fills it.
typedef AssistantRecordRemark = ({String key, Map<String, String> params});

/// Why a new record can't be saved: for the user a copy-deck key ([labelKey]
/// names the record it is about, its `:record`), for the model a sentence.
typedef AssistantRecordProblem = ({String key, String labelKey, String text});

/// A record like the one about to be added.
typedef AssistantSimilar = ({String id, String label});

/// One kind of record the assistant adds.
class AssistantRecordSpec {
  const AssistantRecordSpec({
    required this.doc,
    required this.keys,
    required this.check,
    required this.read,
    required this.draft,
    required this.lookups,
    required this.isLike,
    required this.labelOf,
    required this.made,
    this.refs = const [],
  });

  /// Its MCP tool, route, permission and module.
  final AssistantDoc doc;

  /// The floor: the keys its `store` may send, and why its values may not be
  /// sent (null when they may). `proposal` is the model's call, which the card
  /// completes before it is sent.
  final Set<String> keys;
  final String? Function(Map<String, Object?> data, {required bool proposal})
  check;

  /// The request, from what the model asked.
  final Map<String, Object?> Function(
    AssistantToolArgs args,
    AssistantRecordContext context,
  )
  read;

  /// The records it names.
  final List<AssistantRecordRefSpec> refs;

  final AssistantRecordDraft Function(AssistantRecordInputs inputs) draft;

  /// The reads that find one like it, and whether a row they list is.
  final List<McpCall> Function(Map<String, Object?> data) lookups;
  final bool Function(Map<Object?, Object?> row, Map<String, Object?> data)
  isLike;

  /// What to call a row the server lists.
  final String Function(Map<Object?, Object?> row) labelOf;

  /// Whether a row is the record sending `data` made: how one whose answer was
  /// lost is told from any other.
  final bool Function(Map<Object?, Object?> row, Map<String, Object?> data)
  made;
}

/// What the assistant adds, by the curated tool that adds it.
const Map<String, AssistantRecordSpec> kAssistantRecords = {
  'create_client': AssistantRecordSpec(
    doc: AssistantDoc.client,
    keys: {
      'name',
      'contacts',
      ..._addressKeys,
      'vat_number',
      // The currency and the payment terms, and no other setting.
      'settings',
    },
    check: _checkClient,
    read: _readClient,
    draft: _draftClient,
    lookups: _clientLookups,
    isLike: _sameContact,
    labelOf: _contactLabel,
    made: _madeContact,
  ),
  'create_product': AssistantRecordSpec(
    doc: AssistantDoc.product,
    // Never its stock, its image or its tax category.
    keys: {'product_key', 'notes', 'price', 'cost', 'quantity', ..._taxKeys},
    check: _checkProduct,
    read: _readProduct,
    draft: _draftProduct,
    lookups: _productLookups,
    isLike: _sameProduct,
    labelOf: _productLabel,
    made: _madeProduct,
  ),
  'create_vendor': AssistantRecordSpec(
    doc: AssistantDoc.vendor,
    keys: {'name', 'contacts', ..._addressKeys, 'vat_number', 'currency_id'},
    check: _checkVendor,
    read: _readVendor,
    draft: _draftVendor,
    lookups: _vendorLookups,
    isLike: _sameContact,
    labelOf: _contactLabel,
    made: _madeContact,
  ),
  'create_expense': AssistantRecordSpec(
    doc: AssistantDoc.expense,
    // Never an invoice, a bank transaction, an exchange rate (the server sets
    // it) or a number.
    keys: {
      'amount',
      'currency_id',
      'date',
      'vendor_id',
      'category_id',
      'client_id',
      'project_id',
      'should_be_invoiced',
      'invoice_documents',
      'uses_inclusive_taxes',
      ..._taxKeys,
      'payment_date',
      'payment_type_id',
      'transaction_reference',
      'public_notes',
      // Only of a proposal: whether it is paid, which the card dates.
      'paid',
    },
    check: _checkExpense,
    read: _readExpense,
    draft: _draftExpense,
    lookups: _expenseLookups,
    isLike: _sameExpense,
    labelOf: _expenseLabel,
    made: _madeExpense,
    refs: [
      AssistantRecordRefSpec('vendor_id', 'vendors', 'vendor'),
      AssistantRecordRefSpec(
        'category_id',
        'expense_categories',
        'expense_category',
      ),
      AssistantRecordRefSpec('project_id', 'projects', 'project'),
      AssistantRecordRefSpec(
        'client_id',
        'clients',
        'client',
        from: (key: 'project_id', field: 'client_id'),
      ),
    ],
  ),
  'create_task': AssistantRecordSpec(
    doc: AssistantDoc.task,
    // Never an invoice, a number, or an entry in its time log but the one time
    // the user gave.
    keys: {
      'description',
      'client_id',
      'project_id',
      'rate',
      'status_id',
      'assigned_user_id',
      'due_date',
      'time_log',
      ..._taskProposalKeys,
    },
    check: _checkTask,
    read: _readTask,
    draft: _draftTask,
    lookups: _taskLookups,
    isLike: _sameTask,
    labelOf: _taskLabel,
    made: _madeTask,
    refs: [
      AssistantRecordRefSpec('project_id', 'projects', 'project'),
      AssistantRecordRefSpec(
        'client_id',
        'clients',
        'client',
        from: (key: 'project_id', field: 'client_id'),
      ),
    ],
  ),
  'create_project': AssistantRecordSpec(
    doc: AssistantDoc.project,
    // Its notes are the team's own: the public ones are printed on invoices.
    keys: {
      'name',
      'client_id',
      'due_date',
      'budgeted_hours',
      'task_rate',
      'private_notes',
    },
    check: _checkProject,
    read: _readProject,
    draft: _draftProject,
    lookups: _projectLookups,
    isLike: _sameProject,
    labelOf: _contactLabel,
    made: _madeProject,
    refs: [AssistantRecordRefSpec('client_id', 'clients', 'client')],
  ),
};

/// The record an MCP tool (`clients`) adds; null for any other.
AssistantRecordSpec? assistantRecordOf(String path) {
  for (final spec in kAssistantRecords.values) {
    if (spec.doc.path == path) return spec;
  }
  return null;
}

/// What a new record's card shows and a run sends.
class AssistantRecordPlan {
  const AssistantRecordPlan({
    required this.doc,
    required this.draft,
    this.similar = const [],
    this.now,
  });

  final AssistantDoc doc;
  final AssistantRecordDraft draft;

  /// When the time worked on a new task was told by.
  final DateTime? now;

  /// Those like it that are already there.
  final List<AssistantSimilar> similar;

  String get name => draft.name;

  AssistantRecordProblem? get problem => draft.problem;
  bool get isBlocked => problem != null;

  /// The call a run sends; a timer it starts, starts [at] then.
  McpCall get call => callAt(DateTime.now());
  McpCall callAt(DateTime at) => McpCall(
    tool: doc.path,
    operation: 'store',
    data: {
      ...draft.data,
      if (draft.startsTimer)
        'time_log': jsonEncode([
          [at.millisecondsSinceEpoch ~/ 1000, 0, '', true],
        ]),
    },
  );

  /// Whether this would send what [approved] showed.
  bool sendsAs(AssistantRecordPlan approved) =>
      jsonEncode(draft.data) == jsonEncode(approved.draft.data);

  /// One like it was added since [approved] was shown, other than by the
  /// assistant itself ([ours], ids): those the user approved one by one.
  bool addedSince(AssistantRecordPlan approved, {Set<String> ours = const {}}) {
    final then = {for (final s in approved.similar) s.id};
    return similar.any((s) => !then.contains(s.id) && !ours.contains(s.id));
  }
}

/// The plan for [spec]'s record: its draft from [inputs], and those of [rows]
/// (what its lookups listed) and of this device's unsent ones that are like it.
AssistantRecordPlan planRecord(
  AssistantRecordSpec spec,
  AssistantRecordInputs inputs, {
  Iterable<Map<Object?, Object?>> rows = const [],
}) {
  var draft = spec.draft(inputs);
  for (final ref in spec.refs) {
    final id = inputs.data[ref.key];
    if (id == null || inputs.refs.containsKey(ref.key)) continue;
    // One the model never gave is its source's to leave out.
    final source = inputs.derived.contains(ref.key)
        ? spec.refs.firstWhere((r) => r.key == ref.from?.key)
        : null;
    draft = AssistantRecordDraft(
      name: draft.name,
      data: draft.data,
      shown: draft.shown,
      currencyId: draft.currencyId,
      problem: (
        key: 'assistant_record_missing',
        labelKey: (source ?? ref).type,
        text: source == null
            ? 'the ${ref.type.replaceAll('_', ' ')} $id was not found, is '
                  "deleted, or is not the user's to see: look it up again, or "
                  'leave it out'
            : "the ${source.type}'s ${ref.type} is deleted, or is not the "
                  "user's to see: leave the ${source.type} out",
      ),
    );
    break;
  }
  final similar = <String, AssistantSimilar>{};
  for (final row in [...rows, ...inputs.defaults.unsent]) {
    final id = '${row['id'] ?? ''}';
    if (id.isEmpty || row['is_deleted'] == true) continue;
    if (spec.isLike(row, draft.data)) {
      similar[id] = (id: id, label: spec.labelOf(row));
    }
  }
  return AssistantRecordPlan(
    doc: spec.doc,
    draft: draft,
    similar: [...similar.values],
    now: inputs.now,
  );
}

// ---------------------------------------------------------------------------
// Clients and vendors

const _addressKeys = {
  'address1',
  'address2',
  'city',
  'state',
  'postal_code',
  'country_id',
};

/// What a new contact may be given: never a portal password, a lock, or the
/// right to sign. The server emails the first one unless told otherwise.
const _contactKeys = {'first_name', 'last_name', 'email', 'phone'};

Map<String, Object?> _readClient(
  AssistantToolArgs a,
  AssistantRecordContext c,
) {
  final name = _text(a, 'name', max: 100);
  if (name == null) throw a.invalid('name is required.');
  final contact = _readContact(a);
  final currency = _readCurrency(a, c);
  final terms = a.optionalNumber('payment_terms', min: 0, max: 999);
  if (terms != null && terms != terms.roundToDouble()) {
    throw a.invalid('payment_terms must be a whole number of days.');
  }
  return {
    'name': name,
    if (contact.isNotEmpty) 'contacts': [contact],
    ..._readAddress(a, c),
    'vat_number': ?_text(a, 'vat_number', max: 50, joiners: false),
    if (currency != null || terms != null)
      'settings': {
        'currency_id': ?currency,
        if (terms != null) 'payment_terms': '${terms.toInt()}',
      },
  };
}

Map<String, Object?> _readVendor(
  AssistantToolArgs a,
  AssistantRecordContext c,
) {
  final name = _text(a, 'name', max: 100);
  // The server saves no vendor without one.
  if (name == null) throw a.invalid('name is required.');
  final contact = _readContact(a);
  return {
    'name': name,
    if (contact.isNotEmpty) 'contacts': [contact],
    ..._readAddress(a, c),
    'vat_number': ?_text(a, 'vat_number', max: 50, joiners: false),
    'currency_id': ?_readCurrency(a, c),
  };
}

Map<String, Object?> _readContact(AssistantToolArgs a) {
  final email = _text(a, 'contact_email', max: 100, joiners: false);
  if (email != null && !_email.hasMatch(email)) {
    throw a.invalid('contact_email must be one email address.');
  }
  return {
    'first_name': ?_text(a, 'contact_first_name', max: 60),
    'last_name': ?_text(a, 'contact_last_name', max: 60),
    'email': ?email,
    'phone': ?_text(a, 'phone', max: 40, joiners: false),
  };
}

Map<String, Object?> _readAddress(
  AssistantToolArgs a,
  AssistantRecordContext c,
) {
  final country = a.optionalText('country', max: 10);
  final countryId = country == null ? null : c.codes.countryId(country);
  if (country != null && countryId == null) {
    throw a.invalid('country must be a two-letter ISO code (US, DE).');
  }
  return {
    'address1': ?_text(a, 'address1', max: 100),
    'address2': ?_text(a, 'address2', max: 100),
    'city': ?_text(a, 'city', max: 100),
    'state': ?_text(a, 'state', max: 100),
    'postal_code': ?_text(a, 'postal_code', max: 20),
    'country_id': ?countryId,
  };
}

String? _readCurrency(AssistantToolArgs a, AssistantRecordContext c) {
  final code = a.optionalText('currency', max: 10);
  if (code == null) return null;
  return c.codes.currencyId(code) ??
      (throw a.invalid('currency must be a currency code (EUR).'));
}

String? _checkClient(Map<String, Object?> data, {required bool proposal}) {
  final settings = data['settings'];
  if (settings != null) {
    if (settings is! Map) return 'settings must be an object.';
    final bad = settings.keys.where(
      (k) => k != 'currency_id' && k != 'payment_terms',
    );
    if (bad.isNotEmpty) return 'Settings not allowed: ${bad.join(', ')}';
    if (settings.values.any((v) => v is! String || !_digits.hasMatch(v))) {
      return "A client's currency and terms must be numbers.";
    }
  }
  if (_str(data['name']).isEmpty) return 'A client must have a name.';
  return _checkContact(data);
}

String? _checkVendor(Map<String, Object?> data, {required bool proposal}) {
  if (_str(data['name']).isEmpty) return 'A vendor must have a name.';
  return _checkNumeric(data['currency_id'], 'currency_id') ??
      _checkContact(data);
}

/// The floor of what a client and a vendor share.
String? _checkContact(Map<String, Object?> data) {
  for (final key in ['name', 'vat_number', ..._addressKeys]) {
    if (data[key] != null && data[key] is! String) return '$key must be text.';
  }
  if (data['country_id'] != '') {
    final country = _checkNumeric(data['country_id'], 'country_id');
    if (country != null) return country;
  }
  if (!data.containsKey('contacts')) return null;
  final contacts = data['contacts'];
  if (contacts is! List || contacts.length != 1) {
    return 'A new record has one contact.';
  }
  final contact = contacts.single;
  if (contact is! Map) return 'A contact must be an object.';
  final bad = contact.keys.where((k) => !_contactKeys.contains(k));
  if (bad.isNotEmpty) return 'Contact keys not allowed: ${bad.join(', ')}';
  if (contact.values.any((v) => v is! String)) {
    return "A contact's details must be text.";
  }
  return null;
}

AssistantRecordDraft _draftClient(AssistantRecordInputs i) {
  final settings = i.data['settings'];
  return _draftContact(
    i,
    currency: settings is Map ? _str(settings['currency_id']) : '',
    terms: settings is Map ? _str(settings['payment_terms']) : '',
  );
}

AssistantRecordDraft _draftVendor(AssistantRecordInputs i) => _draftContact(
  i,
  currency: _str(i.data['currency_id']),
  // The server gives one that sends no country Afghanistan (`VendorFactory`),
  // and one that sends a blank, as its own form does, the company's.
  sendsCountry: true,
);

AssistantRecordDraft _draftContact(
  AssistantRecordInputs i, {
  required String currency,
  String terms = '',
  bool sendsCountry = false,
}) {
  final data = i.data;
  final contact = _contactOf(data);
  final name = _str(data['name']);
  final person = _join([contact['first_name'], contact['last_name']], ' ');
  // The server gives one that names neither the company's.
  final currencyId = currency.isEmpty ? i.defaults.currencyId : currency;
  final ownCountry = _str(data['country_id']);
  final countryId = ownCountry.isEmpty ? i.defaults.countryId : ownCountry;
  return AssistantRecordDraft(
    name: name,
    data: sendsCountry ? {...data, 'country_id': countryId} : data,
    shown: {
      'name': name,
      // Not twice, for a person.
      if (person != name) 'contact': person,
      'email': _str(contact['email']),
      'phone': _str(contact['phone']),
      'address': _join([
        data['address1'],
        data['address2'],
        _join([data['city'], data['state'], data['postal_code']], ' '),
      ], ', '),
      'country': i.defaults.countries[countryId] ?? '',
      'vat_number': _str(data['vat_number']),
      'currency': i.defaults.currencies[currencyId]?.name ?? '',
      'payment_terms': terms,
    },
    currencyId: currencyId,
  );
}

List<McpCall> _clientLookups(Map<String, Object?> data) =>
    _nameLookups('clients', data);

List<McpCall> _vendorLookups(Map<String, Object?> data) =>
    _nameLookups('vendors', data);

/// What finds a client or vendor like [data]: its name as it is ("H&M",
/// "L'Oréal", which its words no longer spell), the first word of it and the
/// longest (each cut short, so that one spelt otherwise further on is found
/// too), and its contact's email.
List<McpCall> _nameLookups(String tool, Map<String, Object?> data) {
  final name = _nameOf(data);
  // A letter on its own would list everyone.
  final words = [
    for (final w in assistantNameWords(name))
      if (w.runes.length > 1) w,
  ];
  final longest = words.fold('', (a, b) => b.length > a.length ? b : a);
  final email = _str(_contactOf(data)['email']);
  final parts = {
    if (words.isNotEmpty) _start(words.first),
    if (longest.isNotEmpty) _start(longest),
    if (email.isNotEmpty) email,
  };
  return [
    for (final text in {
      if (name.isNotEmpty && !parts.contains(name.toLowerCase())) name,
      ...parts,
    })
      McpCall(
        tool: tool,
        operation: 'index',
        query: {
          'filter': text,
          'status': 'active,archived',
          'sort': 'name|asc',
          'per_page': kAssistantPageSize,
        },
      ),
  ];
}

String _start(String word) =>
    word.runes.length <= 6 ? word : String.fromCharCodes(word.runes.take(6));

/// A client's or vendor's name, or its first contact's.
String _nameOf(Map<Object?, Object?> data) {
  final name = _str(data['name']);
  if (name.isNotEmpty) return name;
  final contact = _contactOf(data);
  return _join([contact['first_name'], contact['last_name']], ' ');
}

/// What to call a record the server lists that has a name rather than a number:
/// a client, a vendor, a project, a product.
String assistantRecordName(Map<Object?, Object?> row) =>
    _str(row['product_key']).isNotEmpty
    ? _str(row['product_key'])
    : _contactLabel(row);

String _contactLabel(Map<Object?, Object?> row) {
  final name = _nameOf(row);
  if (name.isNotEmpty) return name;
  final email = _str(_contactOf(row)['email']);
  return email.isNotEmpty ? email : _str(row['number']);
}

bool _sameContact(Map<Object?, Object?> row, Map<String, Object?> data) {
  if (assistantSimilarNames(_nameOf(row), _nameOf(data))) return true;
  final email = _str(_contactOf(data)['email']).toLowerCase();
  final contacts = row['contacts'];
  return email.isNotEmpty &&
      contacts is List &&
      contacts.any((c) => c is Map && _str(c['email']).toLowerCase() == email);
}

bool _madeContact(Map<Object?, Object?> row, Map<String, Object?> data) =>
    _str(row['name']) == _str(data['name']) &&
    _contactKeys.every(
      (k) => _str(_contactOf(row)[k]) == _str(_contactOf(data)[k]),
    );

/// The first contact of a client or vendor.
Map<Object?, Object?> _contactOf(Map<Object?, Object?> data) {
  final contacts = data['contacts'];
  final first = contacts is List && contacts.isNotEmpty ? contacts.first : null;
  return first is Map ? first : const {};
}

/// Words a name may have or lack and be the same one's.
const Set<String> _nameFillers = {
  ...{'a', 'ab', 'ag', 'and', 'aps', 'as', 'bv', 'co', 'company', 'corp'},
  ...{'corporation', 'gmbh', 'inc', 'incorporated', 'kft', 'kg', 'limited'},
  ...{'llc', 'llp', 'ltd', 'mr', 'mrs', 'ms', 'nv', 'of', 'oy', 'plc', 'pty'},
  ...{'sa', 'sarl', 'sas', 'sl', 'spa', 'srl', 'the', 'ug'},
};

final RegExp _notAWord = RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true);

/// The words of a name that tell it from another, in its order; all of them
/// where none does.
List<String> assistantNameWords(String name) {
  // `B.V.` and `O'Neil` are one word each.
  final words = name
      .toLowerCase()
      .replaceAll(RegExp(r"[.'’]"), '')
      .split(_notAWord)
      .where((w) => w.isNotEmpty)
      .toList();
  final own = [
    for (final w in words)
      if (!_nameFillers.contains(w)) w,
  ];
  return own.isEmpty ? words : own;
}

/// Whether two names may be one's: the same words, one with words the other
/// lacks ("Acme", "Acme Supplies Ltd"), or spelt a letter or two apart.
bool assistantSimilarNames(String a, String b) {
  final wordsA = assistantNameWords(a);
  final wordsB = assistantNameWords(b);
  if (wordsA.isEmpty || wordsB.isEmpty) return false;
  final (few, many) = wordsA.length <= wordsB.length
      ? (wordsA, wordsB)
      : (wordsB, wordsA);
  final joined = few.join();
  final other = many.join();
  if (joined == other) return true;
  if (joined.length >= 3 && few.every(many.contains)) return true;
  final shorter = joined.length < other.length ? joined.length : other.length;
  if (shorter < 5) return false;
  return _editDistance(joined, other) <= (shorter < 9 ? 1 : 2);
}

int _editDistance(String a, String b) {
  if ((a.length - b.length).abs() > 2) return 3;
  var row = [for (var j = 0; j <= b.length; j++) j];
  for (var i = 1; i <= a.length; i++) {
    final next = [i];
    for (var j = 1; j <= b.length; j++) {
      final swap = row[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1);
      final edit = (row[j] < next[j - 1] ? row[j] : next[j - 1]) + 1;
      next.add(swap < edit ? swap : edit);
    }
    row = next;
  }
  return row.last;
}

// ---------------------------------------------------------------------------
// Products

Map<String, Object?> _readProduct(
  AssistantToolArgs a,
  AssistantRecordContext c,
) {
  final key = _text(a, 'product_key', max: 150);
  if (key == null) throw a.invalid('product_key is required.');
  final price = a.optionalNumber('price', min: 0);
  if (price == null) throw a.invalid('price is required.');
  final quantity = a.optionalNumber('quantity');
  if (quantity != null && quantity <= 0) {
    throw a.invalid('quantity must be more than zero.');
  }
  return {
    'product_key': key,
    'notes': ?_text(a, 'notes', max: 2000, multiline: true),
    'price': price,
    'cost': ?a.optionalNumber('cost', min: 0),
    'quantity': ?quantity,
    ..._readTaxes(a),
  };
}

String? _checkProduct(Map<String, Object?> data, {required bool proposal}) {
  if (_str(data['product_key']).isEmpty) return 'A product must have a key.';
  for (final key in ['price', 'cost', 'quantity']) {
    final value = data[key];
    if (value == null ? key == 'price' : value is! num || value < 0) {
      return "A product's $key must be a number, not below zero.";
    }
  }
  if (data['notes'] != null && data['notes'] is! String) {
    return 'notes must be text.';
  }
  return _checkTaxes(data);
}

AssistantRecordDraft _draftProduct(AssistantRecordInputs i) =>
    AssistantRecordDraft(
      name: _str(i.data['product_key']),
      data: i.data,
      shown: {...i.data, ..._shownTaxes(i.data)},
      currencyId: i.defaults.currencyId,
    );

List<McpCall> _productLookups(Map<String, Object?> data) => [
  McpCall(
    tool: 'products',
    operation: 'index',
    query: {
      'product_key': _str(data['product_key']),
      'status': 'active,archived',
      'per_page': kAssistantPageSize,
    },
  ),
];

bool _sameProduct(Map<Object?, Object?> row, Map<String, Object?> data) =>
    _str(row['product_key']).toLowerCase() ==
    _str(data['product_key']).toLowerCase();

String _productLabel(Map<Object?, Object?> row) => _str(row['product_key']);

bool _madeProduct(Map<Object?, Object?> row, Map<String, Object?> data) =>
    _str(row['product_key']) == _str(data['product_key']) &&
    _str(row['notes']) == _str(data['notes']) &&
    _dec(row['price']) == _dec(data['price']) &&
    _dec(row['cost']) == _dec(data['cost']);

// ---------------------------------------------------------------------------
// Expenses

Map<String, Object?> _readExpense(
  AssistantToolArgs a,
  AssistantRecordContext c,
) {
  final paid = a.optionalDate('paid_date');
  // A day's grace: the user's day can be ahead.
  if (paid != null &&
      c.today != null &&
      paid.compareTo(c.today!.addDays(1).toIso()) > 0) {
    throw a.invalid('paid_date is in the future.');
  }
  final isPaid = a.optionalBool('paid');
  if (isPaid == false && paid != null) {
    throw a.invalid('paid_date goes only with an expense that is paid.');
  }
  return {
    'paid': ?isPaid,
    'amount': a.requiredMoney('amount').value,
    'currency_id': ?_readCurrency(a, c),
    'date': ?a.optionalDate('date'),
    'vendor_id': ?a.optionalId('vendor_id'),
    'category_id': ?a.optionalId('category_id'),
    'client_id': ?a.optionalId('client_id'),
    'project_id': ?a.optionalId('project_id'),
    'should_be_invoiced': ?a.optionalBool('billable'),
    ..._readTaxes(a),
    'uses_inclusive_taxes': ?a.optionalBool('tax_included'),
    'payment_date': ?paid,
    'payment_type_id': ?a.optionalPaymentType('payment_type', c.paymentTypes),
    'transaction_reference': ?_text(a, 'transaction_reference', max: 100),
    'public_notes': ?_text(a, 'description', max: 2000, multiline: true),
  };
}

String? _checkExpense(Map<String, Object?> data, {required bool proposal}) {
  final amount = data['amount'];
  if (amount is! num || !amount.isFinite || amount <= 0) {
    return "An expense's amount must be more than zero.";
  }
  for (final key in ['vendor_id', 'category_id', 'client_id', 'project_id']) {
    final id = data[key];
    if (id != null && (id is! String || !_id.hasMatch(id))) {
      return '$key must be an id.';
    }
  }
  for (final key in ['date', 'payment_date']) {
    final date = data[key];
    if (date != null && (date is! String || !_isoDate.hasMatch(date))) {
      return '$key must be YYYY-MM-DD.';
    }
  }
  for (final key in [
    'should_be_invoiced',
    'invoice_documents',
    'uses_inclusive_taxes',
  ]) {
    if (data[key] != null && data[key] is! bool) {
      return '$key must be true or false.';
    }
  }
  for (final key in ['transaction_reference', 'public_notes']) {
    if (data[key] != null && data[key] is! String) return '$key must be text.';
  }
  // What the card fills in is always stated once it is sent.
  if (!proposal) {
    if (data.containsKey('paid')) return 'paid is not sent.';
    for (final key in ['date', 'should_be_invoiced', 'uses_inclusive_taxes']) {
      if (data[key] == null) return 'An expense must state its $key.';
    }
  }
  return _checkNumeric(data['currency_id'], 'currency_id') ??
      _checkNumeric(data['payment_type_id'], 'payment_type_id') ??
      _checkTaxes(data);
}

AssistantRecordDraft _draftExpense(AssistantRecordInputs i) {
  final d = i.defaults;
  final vendor = i.refs['vendor_id'];
  final client = i.refs['client_id'];
  final project = i.refs['project_id'];
  final vendorName = vendor == null ? '' : _contactLabel(vendor);
  final clientName = client == null ? '' : _contactLabel(client);
  final category = _str(i.refs['category_id']?['name']);
  final projectClient = _str(project?['client_id']);
  final date = _str(i.data['date']).isEmpty
      ? i.today.toIso()
      : _str(i.data['date']);

  // The user's, the vendor's, the company's: as the app's own form picks it.
  final currencyId = [
    _str(i.data['currency_id']),
    _str(vendor?['currency_id']),
    d.currencyId,
  ].firstWhere((id) => id.isNotEmpty, orElse: () => '');

  final data = <String, Object?>{
    ...i.data,
    'date': date,
    if (currencyId.isNotEmpty) 'currency_id': currencyId,
    'should_be_invoiced': i.data['should_be_invoiced'] ?? d.billable,
    if (d.invoicesDocuments) 'invoice_documents': true,
    'uses_inclusive_taxes': i.data['uses_inclusive_taxes'] ?? d.inclusiveTaxes,
  };
  final saidPaid = data.remove('paid');
  if (saidPaid == false) {
    data
      ..remove('payment_type_id')
      ..remove('transaction_reference');
  } else if (saidPaid == true || d.marksPaid || data['payment_date'] != null) {
    data['payment_date'] ??= date;
    if (d.paymentTypeId.isNotEmpty) data['payment_type_id'] ??= d.paymentTypeId;
  }
  // The server emails the vendor of one saved as paid. Nothing is emailed from
  // here, so it is saved as not paid, and the card says so.
  final heldBack =
      data['payment_date'] != null &&
      d.emailsPaidVendors &&
      vendor != null &&
      _receivesEmail(vendor);
  if (heldBack) {
    data
      ..remove('payment_date')
      ..remove('payment_type_id')
      ..remove('transaction_reference');
  }

  final billable = data['should_be_invoiced'] == true;
  final clientCurrency = switch (client?['settings']) {
    final Map<Object?, Object?> settings => _str(settings['currency_id']),
    _ => '',
  };
  final taxed = data.keys.any((k) => k.startsWith('tax_name'));
  final decimals = d.currencies[currencyId]?.decimals;
  final name = vendorName.isNotEmpty ? vendorName : category;
  return AssistantRecordDraft(
    name: name,
    data: data,
    shown: {
      ...data,
      ..._shownTaxes(data),
      'name': name,
      'vendor': vendorName,
      'category': category,
      'client': clientName,
      'project': _str(project?['name']),
      if (_str(data['payment_type_id']) case final id when id.isNotEmpty)
        'payment_type': {'id': id, 'name': d.paymentTypeNames[id] ?? ''},
      if (taxed && data['uses_inclusive_taxes'] != true)
        'total': '${assistantExpenseTotal(data)}',
    },
    currencyId: currencyId,
    notes: [
      if (taxed && data['uses_inclusive_taxes'] == true)
        (key: 'assistant_expense_inclusive', params: const {}),
      if (currencyId.isNotEmpty &&
          d.currencyId.isNotEmpty &&
          currencyId != d.currencyId)
        (key: 'assistant_expense_rate', params: const {}),
    ],
    flags: [
      if (heldBack)
        (key: 'assistant_expense_unpaid', params: {'vendor': vendorName}),
      // Its line on an invoice would be the same figure in the other currency.
      if (billable && clientCurrency.isNotEmpty && clientCurrency != currencyId)
        (key: 'assistant_expense_currency', params: {'client': clientName}),
    ],
    // The server takes the project's client over the one it is sent.
    problem: project != null && projectClient != _str(i.data['client_id'])
        ? (
            key: 'assistant_expense_project',
            labelKey: 'project',
            text:
                "the project is not this client's: leave out the client or "
                'the project',
          )
        : decimals != null && _dec(data['amount']).scale > decimals
        ? (
            key: 'assistant_amount_decimals',
            labelKey: 'expense',
            text:
                'the amount has more decimals than its currency, which has '
                '$decimals: ask the user for the exact amount',
          )
        : null,
  );
}

/// Whether the server emails one of a vendor's contacts
/// (`VendorExpenseNotify`).
bool _receivesEmail(Map<Object?, Object?> vendor) =>
    vendor['contacts'] is List &&
    (vendor['contacts']! as List).any(
      (c) => c is Map && c['send_email'] == true && _str(c['email']).isNotEmpty,
    );

/// What an expense comes to with its taxes, from its wire data.
Decimal assistantExpenseTotal(Map<Object?, Object?> data) {
  final amount = _dec(data['amount']);
  if (_flag(data['uses_inclusive_taxes'])) return amount;
  var total = amount;
  for (final n in [1, 2, 3]) {
    total += _flag(data['calculate_tax_by_amount'])
        ? _dec(data['tax_amount$n'])
        : expenseTierTaxAmount(
            amount: amount,
            rate: _dec(data['tax_rate$n']),
            usesInclusiveTaxes: false,
          );
  }
  return total;
}

List<McpCall> _expenseLookups(Map<String, Object?> data) => [
  McpCall(
    tool: 'expenses',
    operation: 'index',
    query: {
      if (data['vendor_id'] case final String id) 'vendor_id': id,
      'amount': '${data['amount']}',
      'date_range': 'date,${data['date']},${data['date']} 23:59:59',
      'status': 'active,archived',
      'per_page': kAssistantPageSize,
    },
  ),
];

bool _sameExpense(Map<Object?, Object?> row, Map<String, Object?> data) {
  bool same(String key) => _str(row[key]) == _str(data[key]);
  return same('date') &&
      same('vendor_id') &&
      _dec(row['amount']) == _dec(data['amount']) &&
      // With no vendor to tell them apart: a taxi and a lunch may cost the
      // same.
      (_str(data['vendor_id']).isNotEmpty ||
          same('public_notes') ||
          (_str(data['category_id']).isNotEmpty && same('category_id')));
}

String _expenseLabel(Map<Object?, Object?> row) => _str(row['number']);

bool _madeExpense(Map<Object?, Object?> row, Map<String, Object?> data) =>
    _sameExpense(row, data) &&
    const [
      'category_id',
      'client_id',
      'project_id',
      'public_notes',
    ].every((k) => _str(row[k]) == _str(data[k]));

// ---------------------------------------------------------------------------
// Tasks

/// What a task's proposal says that its card turns into what is sent: a status
/// and a person by name, time by the clock.
const _taskProposalKeys = {'status', 'assigned_to', 'start_timer', 'time'};

Map<String, Object?> _readTask(AssistantToolArgs a, AssistantRecordContext c) {
  final description = _text(a, 'description', max: 2000, multiline: true);
  if (description == null) throw a.invalid('description is required.');
  final rate = a.optionalNumber('rate');
  // Zero is no rate to the server, which bills it at the project's, the
  // client's or the company's.
  if (rate != null && rate <= 0) {
    throw a.invalid(
      'rate must be more than zero; for time not to be billed, use billable.',
    );
  }
  final starts = a.optionalBool('start_timer') ?? false;
  final billable = a.optionalBool('billable');
  final time = readAssistantWorkedTime(a);
  if (starts && (time != null || billable == false)) {
    throw a.invalid(
      'start_timer starts a timer now: leave out the time worked and billable, '
      'or leave out start_timer.',
    );
  }
  if (time == null && !starts && billable == false) {
    throw a.invalid('billable is about time worked: give that too.');
  }
  return {
    'description': description,
    'client_id': ?a.optionalId('client_id'),
    'project_id': ?a.optionalId('project_id'),
    'rate': ?rate,
    'status': ?_text(a, 'status', max: 100),
    'assigned_to': ?_text(a, 'assigned_to', max: 100),
    'due_date': ?a.optionalDate('due_date'),
    if (starts) 'start_timer': true,
    if (time != null)
      'time': {
        'day': ?time.day?.toIso(),
        'start': ?time.start,
        'end': ?time.end,
        'minutes': ?time.minutes,
        'billable': billable ?? true,
      },
  };
}

String? _checkTask(Map<String, Object?> data, {required bool proposal}) {
  final description = data['description'];
  if (description is! String || description.trim().isEmpty) {
    return 'A task must have a description.';
  }
  for (final key in const [
    'client_id',
    'project_id',
    'status_id',
    'assigned_user_id',
  ]) {
    final id = data[key];
    if (id != null && (id is! String || !_id.hasMatch(id))) {
      return '$key must be an id.';
    }
  }
  final rate = data['rate'];
  if (rate != null && (rate is! num || !rate.isFinite || rate <= 0)) {
    return "A task's rate must be more than zero.";
  }
  final due = data['due_date'];
  if (due != null && (due is! String || !_isoDate.hasMatch(due))) {
    return 'due_date must be YYYY-MM-DD.';
  }
  if (proposal) {
    return data.containsKey('time_log') || data.containsKey('status_id')
        ? "A task's time and status are the app's to fill in."
        : null;
  }
  if (_taskProposalKeys.any(data.containsKey)) {
    return '${_taskProposalKeys.join(', ')} are not sent.';
  }
  final log = data['time_log'];
  if (log == null) return null;
  // One entry: time worked, or a timer begun.
  const refused =
      "A task's time must be one entry: [start, end, '', billable].";
  Object? entries;
  try {
    entries = log is String ? jsonDecode(log) : null;
  } on FormatException {
    return refused;
  }
  if (entries is! List || entries.length != 1) return refused;
  return switch (entries.single) {
    [final int start, final int end, '', bool _]
        when start > 0 && (end == 0 || end > start) =>
      null,
    _ => refused,
  };
}

AssistantRecordDraft _draftTask(AssistantRecordInputs i) {
  final t = i.task;
  final project = i.refs['project_id'];
  final client = i.refs['client_id'];
  final data = {
    for (final e in i.data.entries)
      if (!_taskProposalKeys.contains(e.key)) e.key: e.value,
  };
  AssistantRecordProblem? problem;

  final statusName = _str(i.data['status']);
  String? statusId;
  if (statusName.isNotEmpty) {
    statusId = _idNamed(t.statuses, statusName);
    if (statusId == null) {
      problem = (
        key: 'assistant_task_status',
        labelKey: 'status',
        text: t.statuses.isEmpty
            ? 'the task statuses are not on this device: leave status out'
            : 'there is no task status called that: it must be one of '
                  '${t.statuses.values.join(', ')}, or left out',
      );
    } else {
      data['status_id'] = statusId;
    }
  }

  final person = _str(i.data['assigned_to']);
  String? personId;
  if (person.isNotEmpty) {
    personId = person.toLowerCase() == 'me' && t.userId.isNotEmpty
        ? t.userId
        : _personNamed(t.people, person);
    if (personId == null) {
      problem ??= (
        key: 'assistant_task_person',
        labelKey: 'user',
        text:
            'no one person on the team goes by that name: ask the user for '
            'their full name, or leave assigned_to out',
      );
    } else {
      data['assigned_user_id'] = personId;
    }
  }

  final starts = i.data['start_timer'] == true;
  final notes = <AssistantRecordRemark>[];
  Map<String, Object?>? shownTime;
  if (i.data['time'] case final Map<Object?, Object?> time) {
    final worked = assistantTimeWorked((
      day: Date.tryParse(time['day'] as String?),
      start: time['start'] as String?,
      end: time['end'] as String?,
      minutes: time['minutes'] as int?,
    ), now: i.now ?? DateTime.now());
    if (worked.problem case final why?) {
      problem ??= (key: 'assistant_task_time', labelKey: 'duration', text: why);
    } else {
      final start = worked.start.millisecondsSinceEpoch ~/ 1000;
      final end = worked.end.millisecondsSinceEpoch ~/ 1000;
      final billable = time['billable'] != false;
      data['time_log'] = jsonEncode([
        [start, end, '', billable],
      ]);
      final saved = assistantRoundedEnd(
        start,
        end,
        seconds: t.roundSeconds,
        up: t.roundUp,
      );
      shownTime = {'start': start, 'end': saved};
      if (saved == start) {
        problem ??= (
          key: 'assistant_task_rounds_away',
          labelKey: 'duration',
          text:
              'the settings round that time down to nothing: say so, and that '
              'it is set in Settings > Task Settings',
        );
      } else if (saved != end) {
        notes.add((key: 'assistant_task_rounded', params: const {}));
      }
      if (!billable) {
        notes.add((key: 'assistant_task_unbillable', params: const {}));
      }
    }
  }
  if (!starts) notes.add((key: 'assistant_task_no_timer', params: const {}));

  final rate = [
    data['rate'],
    project?['task_rate'],
    t.rate,
  ].map(_dec).firstWhere((r) => r > Decimal.zero, orElse: () => Decimal.zero);
  final description = _str(data['description']);
  // The server takes the project's client over the one it is sent.
  if (project != null &&
      _str(project['client_id']) != _str(i.data['client_id'])) {
    problem ??= (
      key: 'assistant_expense_project',
      labelKey: 'project',
      text:
          "the project is not this client's: leave out the client or the "
          'project',
    );
  }
  return AssistantRecordDraft(
    name: _firstLine(description),
    data: data,
    shown: {
      'name': description,
      'client': client == null ? '' : _contactLabel(client),
      'project': _str(project?['name']),
      'time': ?shownTime,
      if (starts) 'timer': true,
      if (rate > Decimal.zero) 'rate': '$rate',
      'status': t.statuses[statusId] ?? '',
      'assigned_to': t.people[personId] ?? '',
      'due_date': _str(data['due_date']),
    },
    currencyId: t.currencyId,
    notes: notes,
    flags: [
      if (personId != null && personId != t.userId)
        (
          key: 'assistant_task_emails',
          params: {'person': t.people[personId] ?? ''},
        ),
    ],
    startsTimer: starts,
    problem: problem,
  );
}

/// The id of the one called [name]; null for none, or more than one.
String? _idNamed(Map<String, String> names, String name) {
  final wanted = name.trim().toLowerCase();
  final found = [
    for (final e in names.entries)
      if (e.value.trim().toLowerCase() == wanted) e.key,
  ];
  return found.length == 1 ? found.single : null;
}

/// The one person [name] is the name of, or a part of the name of.
String? _personNamed(Map<String, String> people, String name) {
  if (_idNamed(people, name) case final id?) return id;
  final words = assistantNameWords(name);
  final found = [
    for (final e in people.entries)
      // Never by an email, which a person with no name is called by.
      if (words.isNotEmpty &&
          !e.value.contains('@') &&
          words.every(assistantNameWords(e.value).contains))
        e.key,
  ];
  return found.length == 1 ? found.single : null;
}

String _firstLine(String text) =>
    assistantCleanText(text.split('\n').first, max: 100);

List<McpCall> _taskLookups(Map<String, Object?> data) => [
  McpCall(
    tool: 'tasks',
    operation: 'index',
    query: {
      'filter': _firstLine(_str(data['description'])).replaceAll('…', ''),
      'client_status': 'uninvoiced',
      'status': 'active',
      'sort': 'date|desc',
      'per_page': kAssistantPageSize,
    },
  ),
];

/// One of the same description, client and project, not billed yet: the user
/// may have meant that one's timer.
bool _sameTask(Map<Object?, Object?> row, Map<String, Object?> data) =>
    _str(row['description']).toLowerCase() ==
        _str(data['description']).toLowerCase() &&
    _str(row['client_id']) == _str(data['client_id']) &&
    _str(row['project_id']) == _str(data['project_id']) &&
    _str(row['invoice_id']).isEmpty;

String _taskLabel(Map<Object?, Object?> row) =>
    _join([row['number'], _firstLine(_str(row['description']))], ' · ');

bool _madeTask(Map<Object?, Object?> row, Map<String, Object?> data) {
  // When its first entry begins: its end the server rounds.
  Object? begun(Object? log) {
    if (log is! String || log.isEmpty) return null;
    try {
      return switch (jsonDecode(log)) {
        [[final Object? start, ...], ...] => start,
        _ => null,
      };
    } on FormatException {
      return null;
    }
  }

  return _str(row['description']) == _str(data['description']) &&
      _str(row['client_id']) == _str(data['client_id']) &&
      _str(row['project_id']) == _str(data['project_id']) &&
      begun(row['time_log']) == begun(data['time_log']);
}

// ---------------------------------------------------------------------------
// Projects

Map<String, Object?> _readProject(
  AssistantToolArgs a,
  AssistantRecordContext c,
) {
  final name = _text(a, 'name', max: 100);
  if (name == null) throw a.invalid('name is required.');
  return {
    'name': name,
    'client_id': a.requiredId('client_id'),
    'due_date': ?a.optionalDate('due_date'),
    'budgeted_hours': ?a.optionalNumber('budgeted_hours', min: 0, max: 100000),
    'task_rate': ?a.optionalNumber('task_rate', min: 0),
    'private_notes': ?_text(a, 'notes', max: 2000, multiline: true),
  };
}

String? _checkProject(Map<String, Object?> data, {required bool proposal}) {
  if (_str(data['name']).isEmpty) return 'A project must have a name.';
  final client = data['client_id'];
  if (client is! String || !_id.hasMatch(client)) {
    return 'A project must have a client.';
  }
  final due = data['due_date'];
  if (due != null && (due is! String || !_isoDate.hasMatch(due))) {
    return 'due_date must be YYYY-MM-DD.';
  }
  for (final key in const ['budgeted_hours', 'task_rate']) {
    final value = data[key];
    if (value != null && (value is! num || !value.isFinite || value < 0)) {
      return "A project's $key must be a number, not below zero.";
    }
  }
  if (data['private_notes'] != null && data['private_notes'] is! String) {
    return 'private_notes must be text.';
  }
  return null;
}

AssistantRecordDraft _draftProject(AssistantRecordInputs i) {
  final client = i.refs['client_id'];
  final settings = client?['settings'];
  final own = settings is Map ? _str(settings['currency_id']) : '';
  return AssistantRecordDraft(
    name: _str(i.data['name']),
    data: i.data,
    shown: {...i.data, 'client': client == null ? '' : _contactLabel(client)},
    currencyId: own.isEmpty ? i.defaults.currencyId : own,
  );
}

List<McpCall> _projectLookups(Map<String, Object?> data) => [
  McpCall(
    tool: 'projects',
    operation: 'index',
    query: {
      'client_id': _str(data['client_id']),
      'status': 'active,archived',
      'sort': 'name|asc',
      'per_page': kAssistantPageSize,
    },
  ),
];

bool _sameProject(Map<Object?, Object?> row, Map<String, Object?> data) =>
    _str(row['client_id']) == _str(data['client_id']) &&
    assistantSimilarNames(_str(row['name']), _str(data['name']));

bool _madeProject(Map<Object?, Object?> row, Map<String, Object?> data) =>
    _str(row['name']) == _str(data['name']) &&
    _str(row['client_id']) == _str(data['client_id']);

// ---------------------------------------------------------------------------
// Taxes

const _taxKeys = {
  'tax_name1',
  'tax_rate1',
  'tax_name2',
  'tax_rate2',
  'tax_name3',
  'tax_rate3',
};

Map<String, Object?> _readTaxes(AssistantToolArgs a) {
  final out = <String, Object?>{};
  for (final n in [1, 2, 3]) {
    final name = _text(a, 'tax_name$n', max: 100);
    final rate = a.optionalNumber('tax_rate$n', min: 0, max: 100);
    if ((name == null) != (rate == null)) {
      throw a.invalid('tax_name$n and tax_rate$n go together.');
    }
    if (name != null) {
      out['tax_name$n'] = name;
      out['tax_rate$n'] = rate;
    }
  }
  return out;
}

String? _checkTaxes(Map<String, Object?> data) {
  for (final n in [1, 2, 3]) {
    final name = data['tax_name$n'];
    final rate = data['tax_rate$n'];
    if ((name == null) != (rate == null)) return 'A tax has a name and a rate.';
    if (name != null && (name is! String || rate is! num || rate < 0)) {
      return 'A tax must be a name and a rate.';
    }
  }
  return null;
}

/// Each tax as a card shows it: `tax1`, its name and rate.
Map<String, Object?> _shownTaxes(Map<String, Object?> data) => {
  for (final n in [1, 2, 3])
    if (_str(data['tax_name$n']).isNotEmpty)
      'tax$n': {'name': data['tax_name$n'], 'rate': data['tax_rate$n']},
};

// ---------------------------------------------------------------------------

final RegExp _id = RegExp(r'^[A-Za-z0-9]{1,32}$');
final RegExp _digits = RegExp(r'^\d{1,4}$');
final RegExp _isoDate = RegExp(r'^\d{4}-\d{2}-\d{2}$');
final RegExp _email = RegExp(
  r'^[^\s@<>()",;:\\]+@[^\s@<>()",;:\\]+\.[^\s@.<>()",;:\\]+$',
);

/// Text the user reads on the card and the server keeps as it is: no hidden
/// characters (nor, unless [joiners], the zero-width ones some scripts spell
/// with), and no `<`, after which the server strips a name and reads anything
/// else as HTML.
String? _text(
  AssistantToolArgs a,
  String key, {
  required int max,
  bool multiline = false,
  bool joiners = true,
}) {
  final raw = a.optionalText(key, max: max, multiline: multiline);
  if (raw == null) return null;
  if (raw.contains('<')) throw a.invalid('$key must be plain text, without <.');
  final text = assistantCleanText(
    joiners ? raw : raw.replaceAll(kAssistantHiddenChars, ''),
    multiline: multiline,
    max: max,
  );
  return text.isEmpty ? null : text;
}

String? _checkNumeric(Object? value, String key) =>
    value == null || (value is String && _digits.hasMatch(value))
    ? null
    : '$key must be a number.';

String _str(Object? value) => value is String ? value.trim() : '';

bool _flag(Object? value) => value == true || value == 1 || value == '1';

Decimal _dec(Object? value) =>
    Decimal.tryParse('${value ?? ''}') ?? Decimal.zero;

String _join(List<Object?> parts, String separator) => [
  for (final p in parts)
    if (_str(p).isNotEmpty) _str(p),
].join(separator);
