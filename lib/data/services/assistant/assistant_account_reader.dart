import 'dart:convert';

import 'package:decimal/decimal.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/db/dao/list_totals_query.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_account_facts.dart';
import 'package:admin/domain/assistant/assistant_device_records.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/sidebar_badge_modes.dart';

/// What the AI assistant's account review reads from this device
/// (docs/ai-assistant.md § The account review): counts and sums, one query a
/// list, never a page of records. Only of the lists the user has; how the
/// company is set up is the caller's to add.
class AssistantAccountReader {
  AssistantAccountReader(this._db, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _now;

  /// A draft, a worked task or an expense is left alone this long before it is
  /// called forgotten.
  static const Duration _kForgotten = Duration(days: 7);

  /// A quote that lapses within this many days is about to; a payment that
  /// failed, or a quote that lapsed, longer ago than these is history.
  static const int _kSoonDays = 7;
  static const int _kFailedDays = 30;
  static const int _kLapsedDays = 60;

  int get _forgottenBefore =>
      _now().subtract(_kForgotten).millisecondsSinceEpoch ~/ 1000;

  Date get _today {
    final now = _now();
    return Date(now.year, now.month, now.day);
  }

  /// The facts of the account review, for a user who [sees] these lists.
  /// [taskRate] says the company has an hourly rate of its own, [dismissed]
  /// what the user said is not for them.
  Future<AssistantAccountFacts> review(
    String companyId, {
    required Set<EntityType> sees,
    AssistantSetupFacts? setup,
    bool taskRate = true,
    Set<String> dismissed = const {},
  }) async {
    final today = _today;
    final before = _forgottenBefore;
    Future<RecordSums> of(
      EntityType type,
      Future<RecordSums> Function() read,
    ) async => sees.contains(type) ? await read() : RecordSums.none;

    final invoices = _db.invoiceDao;
    final recurring = _db.recurringInvoiceDao;
    final payments = _db.paymentDao;
    // At once: each is one query on the database's own isolate.
    final sums = await Future.wait([
      of(
        EntityType.invoice,
        () => invoices.sumOverdue(companyId: companyId, today: today),
      ),
      of(
        EntityType.invoice,
        () => invoices.sumDrafts(companyId: companyId, createdBefore: before),
      ),
      of(
        EntityType.invoice,
        () => invoices.sumUndelivered(companyId: companyId),
      ),
      of(
        EntityType.invoice,
        () => invoices.sumOfDeletedClients(companyId: companyId),
      ),
      of(
        EntityType.payment,
        () => payments.sumFailed(
          companyId: companyId,
          since: today.addDays(-_kFailedDays),
        ),
      ),
      of(EntityType.payment, () => payments.sumUnapplied(companyId: companyId)),
      of(
        EntityType.credit,
        () => _db.creditDao.sumOfOwing(companyId: companyId),
      ),
      of(
        EntityType.quote,
        () => _db.quoteDao.sumUnanswered(
          companyId: companyId,
          from: today,
          to: today.addDays(_kSoonDays),
        ),
      ),
      of(
        EntityType.quote,
        () => _db.quoteDao.sumUnanswered(
          companyId: companyId,
          from: today.addDays(-_kLapsedDays),
          to: today.addDays(-1),
        ),
      ),
      of(
        EntityType.recurringInvoice,
        () => recurring.sumPaused(companyId: companyId),
      ),
      of(
        EntityType.recurringInvoice,
        () => recurring.sumEnding(companyId: companyId),
      ),
      of(
        EntityType.expense,
        () => _db.expenseDao.sumToInvoice(
          companyId: companyId,
          createdBefore: before,
        ),
      ),
    ]);
    final [
      overdue,
      drafts,
      undelivered,
      ofDeleted,
      failed,
      unapplied,
      credits,
      expiring,
      expired,
      paused,
      ending,
      expenses,
    ] = sums;
    final tasks = sees.contains(EntityType.task)
        ? await _db.taskDao.uninvoicedWork(
            companyId: companyId,
            workedBefore: before,
            companyRate: taskRate,
          )
        : (count: 0, onlyId: null);
    final home = await _companyCurrency(companyId);
    AssistantTally tally(RecordSums sums, {bool amounts = true}) =>
        _tally(sums, home: home, amounts: amounts);
    final seesClients = sees.contains(EntityType.client);
    final hidden = await _db.clientDao.hiddenClients(companyId: companyId);
    return AssistantAccountFacts(
      sees: sees,
      setup: setup,
      dismissed: dismissed,
      deletedClientsOwe: hidden.deletedOwe,
      archivedClientsOwe: hidden.archivedOwe,
      archivedClients: hidden.archived,
      synced: await _synced(companyId),
      overdue: tally(overdue),
      drafts: tally(drafts),
      undelivered: tally(undelivered),
      ofDeletedClients: tally(ofDeleted),
      deletedClientIds: ofDeleted.count == 0
          ? const {}
          : await invoices.deletedClientIds(companyId: companyId),
      failedPayments: tally(failed),
      unapplied: tally(unapplied),
      unusedCredits: tally(credits),
      expiringQuotes: tally(expiring),
      expiredQuotes: tally(expired),
      // What a schedule bills is per cycle, and cycles differ.
      pausedRecurring: tally(paused, amounts: false),
      endingRecurring: tally(ending, amounts: false),
      uninvoicedExpenses: tally(expenses),
      uninvoicedTasks: AssistantTally(tasks.count, onlyId: tasks.onlyId),
      clientsWithoutEmail: seesClients
          ? await _db.clientDao.withoutEmail(companyId: companyId)
          : const [],
      unsynced: await _db.outboxDao
          .watchAttentionCount(companyId: companyId)
          .first,
      invoices: await _invoiceCount(companyId),
    );
  }

  /// The facts of the feature check, for a user who [sees] these lists and
  /// [creates] these records. [serverCount] asks the server how many of a
  /// record there are, where this device holds none and may not hold them all;
  /// null when it can't be told.
  Future<AssistantUsageFacts> usage(
    String companyId, {
    required Set<EntityType> sees,
    required Set<EntityType> creates,
    required Future<int?> Function(EntityType type, Map<String, String> filters)
    serverCount,
    bool isAdmin = false,
    bool remindersOn = true,
    bool canConnectBanks = false,
    bool canSendEInvoices = false,
    Set<String> peppolCountries = const {},
    Set<String> dismissed = const {},
  }) async {
    final today = _today;
    final synced = await _synced(companyId);
    // What a suggestion rests on first: the server is asked only about what
    // one could be made of.
    final recent = await _db.invoiceDao.countSince(
      companyId: companyId,
      since: today.addDays(-90),
    );
    final half = await _db.invoiceDao.countSince(
      companyId: companyId,
      since: today.addDays(-180),
    );
    final projects = sees.contains(EntityType.project)
        ? await _db.projectDao
              .watchBadgeCount(companyId: companyId, modeId: kBadgeModeTotal)
              .first
        : 0;

    // What this device can say of each by itself, and which are left to ask.
    final known = <EntityType, bool>{};
    final ask = <EntityType>[];
    for (final (type, worth) in [
      (EntityType.quote, half.cancelled > 1),
      (EntityType.expense, recent.billed > 0),
      (EntityType.task, projects > 0),
    ]) {
      if (!worth || !creates.contains(type)) continue;
      if (await _held(companyId, type) > 0) {
        known[type] = true;
      } else if (synced.contains(type)) {
        known[type] = false;
      } else {
        ask.add(type);
      }
    }
    Future<void> count(EntityType type) async {
      final count = await serverCount(type, const {
        'status': 'active,archived,deleted',
      });
      if (count != null) known[type] = count > 0;
    }

    // All at once: the user is waiting.
    final (banks, alike, _) = await (
      // They come with the company.
      _db.bankAccountDao.watchActiveCount(companyId: companyId).first,
      creates.contains(EntityType.recurringInvoice)
          ? _billedAlike(
              companyId,
              today,
              synced,
              serverCount,
              most: _kMostRequests - ask.length,
            )
          : Future<({String name, String ownName, int months})?>.value(),
      Future.wait([for (final type in ask) count(type)]),
    ).wait;

    return AssistantUsageFacts(
      sees: sees,
      creates: creates,
      isAdmin: isAdmin,
      billed: recent.billed,
      cancelled: half.cancelled,
      manualPayments: await _db.paymentDao.countManual(
        companyId: companyId,
        since: today.addDays(-90),
      ),
      overdue: (await _db.invoiceDao.sumOverdue(
        companyId: companyId,
        today: today,
      )).count,
      projects: projects,
      peppolBusinesses: canSendEInvoices
          ? await _db.clientDao.countBusinessesIn(
              companyId: companyId,
              countryIds: peppolCountries,
            )
          : 0,
      billedAlike: alike,
      gateways: await _db.companyGatewayDao
          .watchActiveCount(companyId: companyId)
          .first,
      remindersOn: remindersOn,
      canConnectBanks: canConnectBanks,
      canSendEInvoices: canSendEInvoices,
      hasQuotes: known[EntityType.quote],
      hasExpenses: known[EntityType.expense],
      hasTasks: known[EntityType.task],
      hasBankAccounts: banks > 0,
      dismissed: dismissed,
    );
  }

  /// How much of the invoices an answer rests on: how many there are here, and
  /// whether that is all.
  Future<AssistantCoverage> invoiceCoverage(String companyId) async =>
      AssistantCoverage(
        checked: await _invoiceCount(companyId),
        complete: (await _synced(companyId)).contains(EntityType.invoice),
      );

  /// The requests the feature check makes at most.
  static const int _kMostRequests = 4;

  /// The client billed the same for the most of the last six calendar months
  /// (this one among them), with no schedule to do it; [most] of them may be
  /// asked after.
  Future<({String name, String ownName, int months})?> _billedAlike(
    String companyId,
    Date today,
    Set<EntityType> synced,
    Future<int?> Function(EntityType, Map<String, String>) serverCount, {
    required int most,
  }) async {
    final from = DateTime.utc(today.year, today.month - 5);
    final found = await _db.invoiceDao.billedAlike(
      companyId: companyId,
      since: Date(from.year, from.month, 1),
      until: today,
      months: 3,
      limit: most,
    );
    final clients = {
      for (final c in await _db.clientDao.getByIds(
        companyId: companyId,
        ids: [for (final f in found) f.clientId],
      ))
        c.id: c,
    };
    // The device may not hold the schedule: the server knows.
    final schedules = synced.contains(EntityType.recurringInvoice)
        ? [for (final _ in found) 0]
        : await Future.wait([
            for (final f in found)
              serverCount(EntityType.recurringInvoice, {
                'client_id': f.clientId,
                'client_status': 'active,paused',
              }),
          ]);
    for (final (i, f) in found.indexed) {
      final client = clients[f.clientId];
      // One that can't be told isn't suggested.
      if (client == null || schedules[i] != 0) continue;
      return (
        name: client.displayName.isEmpty ? client.name : client.displayName,
        ownName: client.name,
        months: f.months,
      );
    }
    return null;
  }

  Future<int> _invoiceCount(String companyId) => _db.invoiceDao
      .watchBadgeCount(companyId: companyId, modeId: kBadgeModeTotal)
      .first;

  /// How many of a record this device holds, in any state but deleted.
  Future<int> _held(String companyId, EntityType type) => switch (type) {
    EntityType.quote => _db.quoteDao.watchCount(companyId: companyId).first,
    EntityType.expense => _db.expenseDao.watchCount(companyId: companyId).first,
    EntityType.task => _db.taskDao.watchCount(companyId: companyId).first,
    _ => throw ArgumentError.value(type),
  };

  /// The lists a Sync has walked to the end.
  Future<Set<EntityType>> _synced(String companyId) async {
    final names = await _db.syncStateDao.fullySynced(companyId: companyId);
    return {
      for (final e in _syncNames.entries)
        if (names.contains(e.value)) e.key,
    };
  }

  /// What each list's sync is filed under (`entityTypeName`).
  static const _syncNames = {
    EntityType.invoice: 'invoice',
    EntityType.client: 'client',
    EntityType.payment: 'payment',
    EntityType.credit: 'credit',
    EntityType.quote: 'quote',
    EntityType.recurringInvoice: 'recurring_invoice',
    EntityType.task: 'task',
    EntityType.expense: 'expense',
  };

  /// The company's own currency, '' where it isn't known.
  Future<String> _companyCurrency(String companyId) async {
    final row = await _db.companiesDao.byId(companyId);
    return row == null || row.settings.isEmpty
        ? ''
        : CompanyFormatSettings.fromCompanyJson(
            jsonDecode(row.settings) as Map<String, dynamic>,
          ).currencyId;
  }

  /// [home] is the company's currency, which '' stands for: some records name
  /// it and some don't, and it is one amount either way.
  static AssistantTally _tally(
    RecordSums sums, {
    required String home,
    bool amounts = true,
  }) {
    final totals = <String, Decimal>{};
    for (final e in sums.byCurrency.entries) {
      final id = e.key == home ? '' : e.key ?? '';
      totals[id] = (totals[id] ?? Decimal.zero) + e.value.total;
    }
    return AssistantTally(
      sums.count,
      onlyId: sums.onlyId,
      // Part of the money said as if it were all of it would be a lie.
      amounts: !amounts || sums.byCurrency.containsKey(null)
          ? const {}
          : {
              for (final e
                  in (totals.entries.toList()
                    ..sort((a, b) => b.value.compareTo(a.value))))
                if (e.value > Decimal.zero) e.key: e.value,
            },
    );
  }
}
