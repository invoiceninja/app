/// Recurring invoices (`create_recurring_invoice`, `make_invoice_recurring`,
/// docs/ai-assistant.md § Confirm cards): a schedule saved as a draft, which
/// the user starts from its own screen.
///
/// Nothing sent from here can start one, send one or charge a card. The server
/// saves a new one as a draft (`RecurringInvoiceFactory`) and its cron takes
/// only active ones, so what would make it otherwise is never sent: no
/// `start` or `send_now`, a number of cycles that is never zero (zero saves as
/// completed, which a later edit makes active), and `auto_bill` always `off`
/// (left out, the client's own setting decides). `checkMcpFloor` holds every
/// request to that. Pure: the runner reads, this decides.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:admin/data/models/domain/recurring_invoice_status.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_clone.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/domain/recurring_frequency.dart';

/// Each frequency's id, by what the model calls it (`monthly`): the app's own
/// name for it, less its prefix.
final Map<String, String> kAssistantFrequencies = {
  for (final id in kRecurringFrequencyOrdered) assistantFrequency(id)!: id,
};

/// What the model calls the frequency [id]; null for one this app doesn't know.
String? assistantFrequency(Object? id) =>
    kRecurringFrequencyLabelKey['$id']?.substring('freq_'.length);

/// The status of a recurring invoice row; one with none left to make is
/// completed, whatever it was saved as.
RecurringInvoiceStatus assistantRecurringStatus(
  Object? statusId,
  Object? remainingCycles,
) {
  final status = RecurringInvoiceStatus.fromWire('${statusId ?? ''}');
  return status != RecurringInvoiceStatus.draft && '$remainingCycles' == '0'
      ? RecurringInvoiceStatus.completed
      : status;
}

/// The most invoices one may be set to make.
const int kAssistantMaxCycles = 500;

/// The server's "for ever", and its "by the client's terms".
const int _endless = -1;
const String _terms = 'terms';

/// The keys of a recurring invoice's request that say when: each is always
/// sent, and [checkAssistantSchedule] says with what.
const Set<String> kAssistantScheduleKeys = {
  'frequency_id',
  'next_send_date',
  'remaining_cycles',
  'due_date_days',
  'auto_bill',
};

/// When a recurring invoice makes its invoices.
class AssistantSchedule {
  const AssistantSchedule({
    required this.frequencyId,
    this.first,
    this.count,
    this.dueDay,
  });

  /// The model's own words for one, checked. [needsFirst]: the day of the first
  /// invoice is never left to the app. [today] is this device's day.
  factory AssistantSchedule.read(
    AssistantToolArgs a, {
    required bool needsFirst,
    Date? today,
  }) {
    final frequency = a.optionalEnum(
      'frequency',
      kAssistantFrequencies.keys.toSet(),
    );
    if (frequency == null) throw a.invalid('frequency is required.');
    final first = a.optionalDate('first_send_date');
    if (first == null && needsFirst) {
      throw a.invalid(
        'first_send_date is required: ask when the first invoice should go '
        'out.',
      );
    }
    if (first != null && today != null && first.compareTo(today.toIso()) < 0) {
      throw a.invalid('first_send_date is in the past.');
    }
    return AssistantSchedule(
      frequencyId: kAssistantFrequencies[frequency]!,
      first: Date.tryParse(first),
      count: _whole(a, 'count', max: kAssistantMaxCycles),
      dueDay: _whole(a, 'due_day', max: 31),
    );
  }

  /// The one a request's [data] holds.
  factory AssistantSchedule.of(Map<String, Object?> data) {
    final count = data['remaining_cycles'];
    return AssistantSchedule(
      frequencyId: '${data['frequency_id'] ?? ''}',
      first: Date.tryParse('${data['next_send_date'] ?? ''}'),
      count: count is int && count > 0 ? count : null,
      dueDay: int.tryParse('${data['due_date_days'] ?? ''}'),
    );
  }

  static int? _whole(AssistantToolArgs a, String key, {required int max}) {
    final v = a.optionalNumber(key, min: 1, max: max);
    if (v == null) return null;
    if (v != v.roundToDouble()) throw a.invalid('$key must be a whole number.');
    return v.toInt();
  }

  final String frequencyId;

  /// The first invoice's day; null until the card says which.
  final Date? first;

  /// How many it makes in all; null for no end.
  final int? count;

  /// The day of the month each falls due (31: the last); null for the client's
  /// terms.
  final int? dueDay;

  AssistantSchedule startingOn(Date date) => AssistantSchedule(
    frequencyId: frequencyId,
    first: date,
    count: count,
    dueDay: dueDay,
  );

  /// The [n] invoices after the first, or as many as there are, one step at a
  /// time, as the server takes them: the 31st stays on the 28th once February
  /// made it that.
  List<Date> then(int n) {
    final out = <Date>[];
    final most = count == null ? n : math.min(n, count! - 1);
    var last = first;
    while (last != null && out.length < most) {
      last = nextSendAfter(last, frequencyId, 1);
      if (last != null) out.add(last);
    }
    return out;
  }

  /// What a request says of it.
  Map<String, Object?> get data => {
    'frequency_id': frequencyId,
    'next_send_date': first?.toIso(),
    'remaining_cycles': count ?? _endless,
    'due_date_days': dueDay == null ? _terms : '$dueDay',
    'auto_bill': 'off',
  };

  /// Whether its first day is over.
  bool isPast(Date today) => (first?.compareTo(today) ?? 0) < 0;
}

/// Why [data], a recurring invoice to save, is not one that only the user can
/// start; null when it is.
String? checkAssistantSchedule(Map<String, Object?> data) {
  if (!kRecurringFrequencyLabelKey.containsKey(data['frequency_id'])) {
    return 'frequency_id must be 1 to 12.';
  }
  if (!assistantIsDate(data['next_send_date'])) {
    return 'next_send_date must be YYYY-MM-DD.';
  }
  final cycles = data['remaining_cycles'];
  if (cycles is! int ||
      (cycles != _endless && (cycles < 1 || cycles > kAssistantMaxCycles))) {
    return 'remaining_cycles must be -1, or 1 to $kAssistantMaxCycles.';
  }
  final due = data['due_date_days'];
  final day = due is String && '${int.tryParse(due)}' == due
      ? int.parse(due)
      : 0;
  if (due != _terms && (day < 1 || day > 31)) {
    return 'due_date_days must be terms, or 1 to 31.';
  }
  return data['auto_bill'] == 'off' ? null : 'auto_bill must be off.';
}

const Map<String, int> _days = {
  kRecurringFrequencyDaily: 1,
  kRecurringFrequencyWeekly: 7,
  kRecurringFrequencyTwoWeeks: 14,
  kRecurringFrequencyFourWeeks: 28,
};

const Map<String, int> _months = {
  kRecurringFrequencyMonthly: 1,
  kRecurringFrequencyTwoMonths: 2,
  kRecurringFrequencyThreeMonths: 3,
  kRecurringFrequencyFourMonths: 4,
  kRecurringFrequencySixMonths: 6,
  kRecurringFrequencyAnnually: 12,
  kRecurringFrequencyTwoYears: 24,
  kRecurringFrequencyThreeYears: 36,
};

/// The day an invoice dated [date] is made again: one period after it, or as
/// many as it takes to be [today] or later. Each is told from [date] itself, so
/// one of the 31st is the 31st wherever there is one.
Date assistantFirstAfter(Date date, String frequencyId, Date today) {
  for (var n = 1; ; n++) {
    final Date next;
    if (_days[frequencyId] case final days?) {
      next = date.addDays(days * n);
    } else {
      final month = date.month + (_months[frequencyId] ?? 1) * n;
      final last = DateTime.utc(date.year, month + 1, 0);
      next = Date(last.year, last.month, math.min(date.day, last.day));
    }
    if (next.compareTo(today) >= 0) return next;
  }
}

/// A recurring invoice a client already has.
typedef AssistantRecurringRef = ({
  String id,
  String number,
  String frequencyId,
});

/// What a recurring invoice's card shows besides the lines of a new one: when
/// it goes out, what the client already has, and for an invoice made recurring
/// ([source]) what is saved.
class AssistantRecurringPlan {
  const AssistantRecurringPlan({
    required this.schedule,
    this.existing = const [],
    this.source,
    this.data = const {},
    this.withoutFees,
    this.skipReasonKey,
    this.clientArchived = false,
    this.contacts,
  });

  /// One made from an invoice that isn't there.
  factory AssistantRecurringPlan.notFound(
    String invoiceId,
    AssistantSchedule schedule,
  ) => AssistantRecurringPlan(
    schedule: schedule,
    source: AssistantDocFacts.fromJson({'id': invoiceId}),
    skipReasonKey: 'assistant_skip_not_found',
  );

  final AssistantSchedule schedule;

  /// The client's other ones, but for those that are over.
  final List<AssistantRecurringRef> existing;

  /// The invoice made recurring (unchanged by it); null for a new one.
  final AssistantDocFacts? source;

  /// The `recurring_invoices.store` data of [source]'s, less when.
  final Map<String, Object?> data;

  /// [source] as read, with only the lines that are kept, where a fee is left
  /// out of them: its total is then not the invoice's own.
  final Map<String, Object?>? withoutFees;

  /// Why it can't be saved, as a copy-deck key; null when it can.
  final String? skipReasonKey;

  /// Nothing is made for an archived client, started or not
  /// (`RecurringInvoicesCron`).
  final bool clientArchived;

  /// The client's contacts; null where they couldn't be read.
  final List<AssistantContact>? contacts;

  bool get isSkipped => skipReasonKey != null;

  /// Why it can't be approved, whoever asks, as a copy-deck key.
  String? get blockedKey =>
      clientArchived ? 'assistant_recurring_client_archived' : null;

  /// Whether an invoice it makes reaches anyone by email: those invited who
  /// have an address and can be sent to. A new one invites the contacts who get
  /// emails (`CreateRecurringInvitations`); true where they aren't known.
  bool get emailsSomeone {
    final known = contacts;
    if (known == null) return true;
    final invited = {
      for (final i in data['invitations'] as List? ?? const [])
        if (i is Map) '${i['client_contact_id']}',
    };
    return known.any(
      (c) =>
          c.canReceive &&
          (invited.isEmpty ? c.sendEmail && !c.ccOnly : invited.contains(c.id)),
    );
  }

  /// Whether a line says which month or year it is for, which every invoice
  /// would then say. [months] are the names to look for, however they are
  /// capitalized; in lower case, not those too short to be sure of ("dec") nor
  /// the ones that are English words ("you may march").
  bool namesAPeriod(Iterable<String> months) {
    final names = {
      for (final m in months)
        if (m.isNotEmpty) ...{
          m,
          m.toUpperCase(),
          m[0].toUpperCase() + m.substring(1),
          if (m.length > 4 && m != 'March') m.toLowerCase(),
        },
    };
    final period = RegExp(
      '(?<![\\p{L}\\p{N}])'
      '(?:20[0-9]{2}|${names.map(RegExp.escape).join('|')})'
      '(?![\\p{L}\\p{N}])',
      unicode: true,
    );
    return (data['line_items'] as List? ?? const []).any(
      (line) =>
          line is Map &&
          period.hasMatch(
            '${line['notes'] ?? ''}\n${line['product_key'] ?? ''}',
          ),
    );
  }

  int get lineCount => (data['line_items'] as List? ?? const []).length;

  /// The call that saves [source]'s, dated [date].
  McpCall callOn(Date? date) => McpCall(
    tool: AssistantDoc.recurringInvoice.path,
    operation: 'store',
    data: {...data, 'date': ?date?.toIso(), ...schedule.data},
  );

  /// Whether [other] would save the same one.
  bool savesAs(AssistantRecurringPlan other) =>
      source?.id == other.source?.id &&
      jsonEncode(callOn(null).data) == jsonEncode(other.callOn(null).data);
}

/// The days a client's recurring invoices are dated after the day they are set
/// for: none, unless the hour they are sent at ([sendTime], the
/// `entity_send_time` setting) falls on another. The last one is ten seconds
/// before midnight, after which comes the server's next hourly run; none at all
/// is midnight in UTC, the evening before to the west of it ([offset], the
/// client's) (`Client::scheduledDateTimeUtc`, `SendRecurring`).
int assistantSendShift(Object? sendTime, Duration? offset) {
  if (sendTime == null) return 0;
  return switch (int.tryParse('$sendTime') ?? 0) {
    24 => 1,
    0 when offset != null && offset.isNegative => -1,
    _ => 0,
  };
}

/// The line types that were that one invoice's alone: gateway fees, which the
/// server leaves out too (`CleanLineItems::cleanFeeItems`), and late fees
/// (`ReminderJob`), which it would bill every time.
const Set<String> _feeTypes = {'3', '4', '5'};

/// The plan for making [invoice] (an `invoices.show` `data`) recurring on
/// [schedule], as of [today].
AssistantRecurringPlan planRecurring(
  Map<String, Object?> invoice,
  AssistantSchedule schedule, {
  required Date today,
  List<AssistantRecurringRef> existing = const [],
  bool clientArchived = false,
  List<AssistantContact>? contacts,
}) {
  final source = AssistantDocFacts.fromJson(invoice);
  bool isFee(Object? line) =>
      line is Map && _feeTypes.contains('${line['type_id'] ?? ''}');
  final lines = invoice['line_items'] as List? ?? const [];
  final kept = {
    ...invoice,
    'line_items': [
      for (final line in lines)
        if (!isFee(line)) line,
    ],
  };
  return AssistantRecurringPlan(
    schedule: schedule.first != null
        ? schedule
        : schedule.startingOn(
            assistantFirstAfter(
              source.date ?? today,
              schedule.frequencyId,
              today,
            ),
          ),
    existing: existing,
    clientArchived: clientArchived,
    contacts: contacts,
    source: source,
    data: assistantCloneData(kept),
    withoutFees: lines.any(isFee) ? kept : null,
    skipReasonKey: source.isDeleted ? 'assistant_skip_deleted' : null,
  );
}
