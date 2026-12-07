import 'package:admin/domain/assistant/assistant_account_facts.dart';
import 'package:admin/domain/entity_type.dart';

/// Where a finding is listed.
enum AssistantFindingSection { money, setup, housekeeping, helps }

/// Whose records a Sync doesn't bring in (docs/ai-assistant.md § The account
/// review): those of the archived clients who owe something, where that is
/// what is counted, or of any archived client.
enum AssistantLeftOut { none, owing, archived }

/// Why a check that found nothing doesn't pass.
enum AssistantGap {
  /// This device may not hold every record: a Sync could tell.
  sync,

  /// Clients that are archived or deleted owe something, or there are
  /// archived ones: no Sync brings in their records.
  owing,
  archived,
}

/// What the account review looks for and, under
/// [AssistantFindingSection.helps], what could help. Its [id] is what the
/// model is told, the middle of its strings' keys, and what "Not for me" is
/// remembered by: never renamed.
enum AssistantCheck {
  // Money at risk
  overdue(
    'overdue_invoices',
    AssistantFindingSection.money,
    about: {EntityType.invoice},
    reads: {EntityType.invoice, EntityType.client},
    counted: true,
    leavesOut: AssistantLeftOut.owing,
  ),
  failedPayments(
    'failed_payments',
    AssistantFindingSection.money,
    about: {EntityType.payment},
    reads: {EntityType.payment, EntityType.invoice, EntityType.client},
    counted: true,
    leavesOut: AssistantLeftOut.owing,
  ),
  undelivered(
    'undelivered_invoices',
    AssistantFindingSection.money,
    about: {EntityType.invoice},
    reads: {EntityType.invoice},
    counted: true,
    // What became of an email is news only a fresh read of its invoice brings.
    provable: false,
  ),
  drafts(
    'old_drafts',
    AssistantFindingSection.money,
    about: {EntityType.invoice},
    reads: {EntityType.invoice, EntityType.client},
    counted: true,
    leavesOut: AssistantLeftOut.archived,
  ),
  expenses(
    'uninvoiced_expenses',
    AssistantFindingSection.money,
    about: {EntityType.expense},
    reads: {EntityType.expense, EntityType.client},
    counted: true,
    leavesOut: AssistantLeftOut.archived,
  ),
  expiringQuotes(
    'expiring_quotes',
    AssistantFindingSection.money,
    about: {EntityType.quote},
    reads: {EntityType.quote, EntityType.client},
    counted: true,
    leavesOut: AssistantLeftOut.archived,
  ),
  deletedClients(
    'deleted_client_invoices',
    AssistantFindingSection.money,
    about: {EntityType.invoice, EntityType.client},
    reads: {EntityType.invoice, EntityType.client},
    counted: true,
  ),

  // Setup
  onlinePayments('online_payments', AssistantFindingSection.setup),
  testPayments('test_payments', AssistantFindingSection.setup),
  reminders('reminders_off', AssistantFindingSection.setup),
  bankConnections(
    'bank_connections',
    AssistantFindingSection.setup,
    counted: true,
  ),
  logo('logo', AssistantFindingSection.setup),
  address('address', AssistantFindingSection.setup),
  taxNumber('tax_number', AssistantFindingSection.setup),

  // Housekeeping
  unsynced(
    'unsynced_changes',
    AssistantFindingSection.housekeeping,
    counted: true,
  ),
  tasks(
    'uninvoiced_tasks',
    AssistantFindingSection.housekeeping,
    about: {EntityType.task},
    reads: {EntityType.task},
    counted: true,
  ),
  unapplied(
    'unapplied_payments',
    AssistantFindingSection.housekeeping,
    about: {EntityType.payment},
    reads: {EntityType.payment, EntityType.invoice, EntityType.client},
    counted: true,
    leavesOut: AssistantLeftOut.owing,
  ),
  credits(
    'unused_credits',
    AssistantFindingSection.housekeeping,
    about: {EntityType.credit, EntityType.invoice},
    reads: {EntityType.credit, EntityType.invoice, EntityType.client},
    counted: true,
    leavesOut: AssistantLeftOut.owing,
  ),
  clientEmails(
    'clients_without_email',
    AssistantFindingSection.housekeeping,
    about: {EntityType.client, EntityType.invoice},
    reads: {EntityType.client, EntityType.invoice},
    counted: true,
  ),
  pausedRecurring(
    'paused_recurring',
    AssistantFindingSection.housekeeping,
    about: {EntityType.recurringInvoice},
    reads: {EntityType.recurringInvoice, EntityType.client},
    counted: true,
    leavesOut: AssistantLeftOut.archived,
  ),
  endingRecurring(
    'ending_recurring',
    AssistantFindingSection.housekeeping,
    about: {EntityType.recurringInvoice},
    reads: {EntityType.recurringInvoice, EntityType.client},
    counted: true,
    leavesOut: AssistantLeftOut.archived,
  ),
  expiredQuotes(
    'expired_quotes',
    AssistantFindingSection.housekeeping,
    about: {EntityType.quote},
    reads: {EntityType.quote, EntityType.client},
    counted: true,
    leavesOut: AssistantLeftOut.archived,
  ),

  // Could help you, the most useful first
  useOnlinePayments('use_online_payments', AssistantFindingSection.helps),
  useReminders(
    'use_reminders',
    AssistantFindingSection.helps,
    countedWhy: true,
  ),
  useRecurring('use_recurring', AssistantFindingSection.helps),
  useBankFeeds('use_bank_feeds', AssistantFindingSection.helps),
  useEInvoicing(
    'use_e_invoicing',
    AssistantFindingSection.helps,
    countedWhy: true,
  ),
  useExpenses('use_expenses', AssistantFindingSection.helps),
  useTasks('use_tasks', AssistantFindingSection.helps, countedWhy: true),
  useQuotes('use_quotes', AssistantFindingSection.helps);

  const AssistantCheck(
    this.id,
    this.section, {
    this.about = const {},
    this.reads = const {},
    this.counted = false,
    this.countedWhy = false,
    this.provable = true,
    this.leavesOut = AssistantLeftOut.none,
  });

  final String id;
  final AssistantFindingSection section;

  /// The lists it tells about: someone without one of them isn't told.
  final Set<EntityType> about;

  /// The lists it looks through: it passes only where this device holds all of
  /// each.
  final Set<EntityType> reads;

  /// Its title, or its why, is worded for one and for more.
  final bool counted;
  final bool countedWhy;

  /// Finding nothing can ever mean there is nothing.
  final bool provable;

  /// What of an archived client's it would count, and a Sync doesn't bring in.
  final AssistantLeftOut leavesOut;

  bool get isSuggestion => section == AssistantFindingSection.helps;

  /// The user can say it is not for them: how they set the company up is
  /// theirs to choose. Money at risk isn't a matter of taste, nor is something
  /// that stopped working.
  bool get isOptional =>
      isSuggestion ||
      section == AssistantFindingSection.setup &&
          this != testPayments &&
          this != bankConnections;

  /// The same thing, said by the review and as a suggestion: not for them in
  /// one is not for them in the other.
  AssistantCheck? get twin => switch (this) {
    onlinePayments => useOnlinePayments,
    useOnlinePayments => onlinePayments,
    reminders => useReminders,
    useReminders => reminders,
    _ => null,
  };

  bool isDismissed(Set<String> dismissed) =>
      isOptional && (dismissed.contains(id) || dismissed.contains(twin?.id));

  /// What it is called where it found nothing.
  String get nameKey => 'assistant_check_$id';
}

/// One thing worth doing something about, or that could help.
class AssistantFinding {
  const AssistantFinding(
    this.check, {
    this.tally = AssistantTally.none,
    this.name = '',
    this.ownName = '',
    this.others = 0,
    this.ids = const {},
    this.onTab = true,
  });

  final AssistantCheck check;
  final AssistantTally tally;

  /// Whose it is, for the screen only: a client's name.
  final String name;

  /// The client's own name, where asking about it says it: never a contact's.
  final String ownName;

  /// How many more than [name].
  final int others;

  /// The records it is about, where no list of their own shows them.
  final Set<String> ids;

  /// Every one of them is on its list's own tab; else only the whole list has
  /// them all.
  final bool onTab;

  int get count => tally.count;

  /// The copy keys of its title, and of why it matters (or what it is
  /// suggested from).
  String get titleKey =>
      'assistant_finding_${check.id}${_suffix(check.counted)}';
  String get whyKey =>
      'assistant_finding_${check.id}_why${_suffix(check.countedWhy)}';

  String _suffix(bool counted) => !counted
      ? ''
      : count == 1
      ? '_one'
      : '_many';
}

/// What a review came to.
class AssistantReview {
  const AssistantReview({
    required this.findings,
    this.passed = const [],
    this.unproven = const [],
    this.notForThem = const [],
    this.gap,
  });

  /// In the order they are listed.
  final List<AssistantFinding> findings;

  /// Found, and the user said it is not for them.
  final List<AssistantFinding> notForThem;

  /// Found nothing, and there is nothing.
  final List<AssistantCheck> passed;

  /// Found nothing, in what this device holds of it.
  final List<AssistantCheck> unproven;

  /// Why; null where nothing ever proves them.
  final AssistantGap? gap;

  /// The lists it looked through.
  static Set<EntityType> readsOf(AssistantAccountFacts f) => {
    for (final check in AssistantCheck.values)
      if (!check.isSuggestion && _applies(check, f)) ...check.reads,
  };
}

/// Looks [f] over: each check this user can be told about is a finding, or
/// passed, or (not all of what it reads is here) unproven. A check of
/// something they have no way to is none of these.
AssistantReview reviewAccount(AssistantAccountFacts f) {
  final findings = <AssistantFinding>[];
  final notForThem = <AssistantFinding>[];
  final passed = <AssistantCheck>[];
  final unproven = <AssistantCheck>[];
  for (final check in AssistantCheck.values) {
    if (check.isSuggestion || !_applies(check, f)) continue;
    final found = _find(check, f);
    if (found != null) {
      (check.isDismissed(f.dismissed) ? notForThem : findings).add(found);
    } else if (_proven(check, f)) {
      passed.add(check);
    } else {
      unproven.add(check);
    }
  }
  return AssistantReview(
    findings: findings,
    passed: passed,
    unproven: unproven,
    notForThem: notForThem,
    gap: switch (unproven.where((c) => c.provable)) {
      final gaps when gaps.isEmpty => null,
      final gaps when !gaps.every((c) => f.synced.containsAll(c.reads)) =>
        AssistantGap.sync,
      _ when f.archivedClientsOwe || f.deletedClientsOwe => AssistantGap.owing,
      _ => AssistantGap.archived,
    },
  );
}

/// Whether finding nothing means there is nothing: every list it reads is all
/// here, and no client has some of them that a Sync leaves out.
bool _proven(AssistantCheck check, AssistantAccountFacts f) =>
    check.provable &&
    f.synced.containsAll(check.reads) &&
    !(check == AssistantCheck.deletedClients && f.deletedClientsOwe) &&
    !switch (check.leavesOut) {
      AssistantLeftOut.none => false,
      AssistantLeftOut.owing => f.archivedClientsOwe,
      AssistantLeftOut.archived => f.archivedClients,
    };

/// Whether this user can be told about it.
bool _applies(AssistantCheck check, AssistantAccountFacts f) {
  if (!f.sees.containsAll(check.about)) return false;
  if (check.section != AssistantFindingSection.setup) return true;
  final setup = f.setup;
  // All of it is about what goes on an invoice, or how one is paid.
  if (setup == null || !f.sees.contains(EntityType.invoice)) return false;
  return switch (check) {
    // Off with nothing late may be how they like it: `feature_usage` says.
    AssistantCheck.reminders => setup.remindersOn || f.overdue.count > 0,
    AssistantCheck.testPayments => setup.gateways > 0,
    AssistantCheck.bankConnections => setup.bankConnections > 0,
    AssistantCheck.taxNumber => setup.chargesTax,
    _ => true,
  };
}

AssistantFinding? _find(AssistantCheck check, AssistantAccountFacts f) {
  AssistantFinding? some(AssistantTally tally, {Set<String> ids = const {}}) =>
      tally.count == 0 ? null : AssistantFinding(check, tally: tally, ids: ids);
  AssistantFinding? when(bool found) => found ? AssistantFinding(check) : null;
  final setup = f.setup ?? const AssistantSetupFacts();
  final noEmail = f.clientsWithoutEmail;
  return switch (check) {
    AssistantCheck.overdue => some(f.overdue),
    AssistantCheck.failedPayments => some(f.failedPayments),
    AssistantCheck.undelivered => some(f.undelivered),
    AssistantCheck.drafts => some(f.drafts),
    AssistantCheck.tasks => some(f.uninvoicedTasks),
    AssistantCheck.expenses => some(f.uninvoicedExpenses),
    AssistantCheck.expiringQuotes => some(f.expiringQuotes),
    AssistantCheck.deletedClients => some(
      f.ofDeletedClients,
      ids: f.deletedClientIds,
    ),
    AssistantCheck.onlinePayments => when(setup.gateways == 0),
    AssistantCheck.testPayments => when(setup.liveGateways == 0),
    AssistantCheck.reminders => when(!setup.remindersOn),
    AssistantCheck.bankConnections => some(
      AssistantTally(setup.lostBankConnections),
    ),
    AssistantCheck.logo => when(!setup.hasLogo),
    AssistantCheck.address => when(!setup.hasAddress),
    AssistantCheck.taxNumber => when(!setup.hasTaxNumber),
    AssistantCheck.unsynced => some(AssistantTally(f.unsynced)),
    AssistantCheck.unapplied => some(f.unapplied),
    AssistantCheck.credits => some(f.unusedCredits),
    AssistantCheck.clientEmails =>
      noEmail.isEmpty
          ? null
          : AssistantFinding(
              check,
              tally: AssistantTally(
                noEmail.length,
                onlyId: noEmail.length == 1 ? noEmail.single.id : null,
              ),
              name: noEmail.first.name,
              others: noEmail.length - 1,
              onTab: noEmail.every((c) => c.owes),
            ),
    AssistantCheck.pausedRecurring => some(f.pausedRecurring),
    AssistantCheck.endingRecurring => some(f.endingRecurring),
    AssistantCheck.expiredQuotes => some(f.expiredQuotes),
    _ => null,
  };
}

/// The most suggestions made at once.
const int kAssistantMaxSuggestions = 3;

/// Often enough in three months to be a habit.
const int _kRegular = 10;

/// What this account doesn't use and has use for, each from the account's own
/// records, the most useful first: nothing that is already used (or may be),
/// that is turned off, that this user can't set up, or that they said is not
/// for them.
List<AssistantFinding> suggestFeatures(AssistantUsageFacts f) {
  AssistantFinding? when(
    AssistantCheck check,
    bool useful, {
    required int count,
    String name = '',
    String ownName = '',
  }) => useful && !check.isDismissed(f.dismissed)
      ? AssistantFinding(
          check,
          tally: AssistantTally(count),
          name: name,
          ownName: ownName,
        )
      : null;

  final invoices = f.sees.contains(EntityType.invoice);
  final sends = invoices && f.billed >= _kRegular;
  final alike = f.billedAlike;
  return [
    ?when(
      AssistantCheck.useOnlinePayments,
      f.isAdmin && sends && f.gateways == 0,
      count: f.billed,
    ),
    ?when(
      AssistantCheck.useReminders,
      f.isAdmin && invoices && f.overdue > 0 && !f.remindersOn,
      count: f.overdue,
    ),
    ?when(
      AssistantCheck.useRecurring,
      invoices &&
          alike != null &&
          f.creates.contains(EntityType.recurringInvoice),
      count: alike?.months ?? 0,
      name: alike?.name ?? '',
      ownName: alike?.ownName ?? '',
    ),
    ?when(
      AssistantCheck.useBankFeeds,
      f.isAdmin &&
          f.canConnectBanks &&
          !f.hasBankAccounts &&
          f.sees.contains(EntityType.transaction) &&
          f.manualPayments >= _kRegular,
      count: f.manualPayments,
    ),
    ?when(
      AssistantCheck.useEInvoicing,
      f.isAdmin && f.canSendEInvoices && f.peppolBusinesses > 0,
      count: f.peppolBusinesses,
    ),
    ?when(
      AssistantCheck.useExpenses,
      f.creates.contains(EntityType.expense) && f.hasExpenses == false && sends,
      count: f.billed,
    ),
    ?when(
      AssistantCheck.useTasks,
      f.creates.contains(EntityType.task) &&
          f.sees.contains(EntityType.project) &&
          f.hasTasks == false &&
          f.projects > 0,
      count: f.projects,
    ),
    ?when(
      AssistantCheck.useQuotes,
      f.creates.contains(EntityType.quote) &&
          f.hasQuotes == false &&
          invoices &&
          f.cancelled > 1,
      count: f.cancelled,
    ),
  ].take(kAssistantMaxSuggestions).toList();
}
