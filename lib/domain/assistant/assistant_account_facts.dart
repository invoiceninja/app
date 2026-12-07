import 'package:decimal/decimal.dart';

import 'package:admin/domain/assistant/assistant_device_records.dart';
import 'package:admin/domain/entity_type.dart';

/// Some records, counted and added up: "3 invoices, $9,840".
class AssistantTally {
  const AssistantTally(this.count, {this.amounts = const {}, this.onlyId});

  static const none = AssistantTally(0);

  final int count;

  /// By currency id ('' is the company's), never added across them; empty
  /// where they have none, or this device can't tell every one's currency.
  final Map<String, Decimal> amounts;

  /// The one record's id, where there is one.
  final String? onlyId;
}

/// What `review_account` found out on this device, of what this user may see:
/// a list they have no way to isn't in [sees], and what it would say is empty.
class AssistantAccountFacts {
  const AssistantAccountFacts({
    required this.sees,
    this.synced = const {},
    this.setup,
    this.overdue = AssistantTally.none,
    this.drafts = AssistantTally.none,
    this.undelivered = AssistantTally.none,
    this.ofDeletedClients = AssistantTally.none,
    this.deletedClientIds = const {},
    this.failedPayments = AssistantTally.none,
    this.unapplied = AssistantTally.none,
    this.unusedCredits = AssistantTally.none,
    this.expiringQuotes = AssistantTally.none,
    this.expiredQuotes = AssistantTally.none,
    this.pausedRecurring = AssistantTally.none,
    this.endingRecurring = AssistantTally.none,
    this.uninvoicedTasks = AssistantTally.none,
    this.uninvoicedExpenses = AssistantTally.none,
    this.clientsWithoutEmail = const [],
    this.unsynced = 0,
    this.invoices = 0,
    this.deletedClientsOwe = false,
    this.archivedClientsOwe = false,
    this.archivedClients = false,
    this.dismissed = const {},
  });

  /// The lists this user has: their module is on and they may look.
  final Set<EntityType> sees;

  /// The lists this device holds all of.
  final Set<EntityType> synced;

  /// How the company is set up; null for someone who can't change it.
  final AssistantSetupFacts? setup;

  final AssistantTally overdue;
  final AssistantTally drafts;

  /// Unpaid invoices whose email bounced.
  final AssistantTally undelivered;
  final AssistantTally ofDeletedClients;
  final Set<String> deletedClientIds;
  final AssistantTally failedPayments;

  /// Payments not applied to anything, and credits not used, of clients who
  /// still owe something.
  final AssistantTally unapplied;
  final AssistantTally unusedCredits;

  /// Quotes nobody answered: their last day is this week, or has just passed.
  final AssistantTally expiringQuotes;
  final AssistantTally expiredQuotes;
  final AssistantTally pausedRecurring;

  /// Active schedules with one invoice left.
  final AssistantTally endingRecurring;
  final AssistantTally uninvoicedTasks;
  final AssistantTally uninvoicedExpenses;

  /// By name, those with a balance ([owes]) or a draft.
  final List<({String id, String name, bool owes})> clientsWithoutEmail;

  /// A deleted client has a balance, or an archived one: a Sync brings in
  /// neither one's records, so finding none of them here proves nothing.
  final bool deletedClientsOwe;
  final bool archivedClientsOwe;

  /// There is an archived client, who may have what no balance tells of.
  final bool archivedClients;

  /// What the user said is not for them, by id.
  final Set<String> dismissed;

  /// Changes made here that the server refused, or may not have got.
  final int unsynced;

  /// The invoices on this device.
  final int invoices;

  /// Whether this device holds every record the review looked through, and
  /// how many invoices it looked at; null for someone who has none to look at.
  AssistantCoverage? coverageOf(Set<EntityType> read) =>
      sees.contains(EntityType.invoice)
      ? AssistantCoverage(checked: invoices, complete: synced.containsAll(read))
      : null;
}

/// How the company is set up, for someone who can change it.
class AssistantSetupFacts {
  const AssistantSetupFacts({
    this.remindersOn = true,
    this.gateways = 1,
    this.liveGateways = 1,
    this.hasLogo = true,
    this.hasAddress = true,
    this.chargesTax = false,
    this.hasTaxNumber = true,
    this.bankConnections = 0,
    this.lostBankConnections = 0,
  });

  /// An overdue invoice is emailed about by itself: reminders are on, at least
  /// one is set up, and the plan sends them. The company's own; a client or a
  /// group can differ.
  final bool remindersOn;

  /// Payment gateways, and those that are not in test mode.
  final int gateways;
  final int liveGateways;
  final bool hasLogo;
  final bool hasAddress;
  final bool chargesTax;

  /// A VAT or ID number.
  final bool hasTaxNumber;

  /// Banks connected, and those whose connection has stopped.
  final int bankConnections;
  final int lostBankConnections;
}

/// What `feature_usage` found out: how this account is used, and what for.
/// Null is not known, and nothing is suggested of what isn't.
class AssistantUsageFacts {
  const AssistantUsageFacts({
    this.creates = const {},
    this.sees = const {},
    this.isAdmin = false,
    this.billed = 0,
    this.cancelled = 0,
    this.manualPayments = 0,
    this.overdue = 0,
    this.projects = 0,
    this.peppolBusinesses = 0,
    this.billedAlike,
    this.gateways = 1,
    this.remindersOn = true,
    this.canConnectBanks = false,
    this.canSendEInvoices = false,
    this.hasQuotes,
    this.hasExpenses,
    this.hasTasks,
    this.hasBankAccounts = false,
    this.dismissed = const {},
  });

  /// The records this user may create, and the lists they have.
  final Set<EntityType> creates;
  final Set<EntityType> sees;
  final bool isAdmin;

  /// Invoices sent in the last three months, and cancelled in the last six.
  final int billed;
  final int cancelled;

  /// Payments typed in over the last three months.
  final int manualPayments;
  final int overdue;
  final int projects;

  /// Clients that are businesses in a country on the Peppol network.
  final int peppolBusinesses;

  /// A client billed the same amount by hand, month after month.
  final ({String name, String ownName, int months})? billedAlike;

  final int gateways;
  final bool remindersOn;

  /// The server can connect to banks.
  final bool canConnectBanks;

  /// E-invoicing is off, in a country on the Peppol network.
  final bool canSendEInvoices;

  final bool hasBankAccounts;
  final bool? hasQuotes;
  final bool? hasExpenses;
  final bool? hasTasks;

  /// What the user said is not for them, by id.
  final Set<String> dismissed;
}
