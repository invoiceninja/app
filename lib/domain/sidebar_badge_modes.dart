/// What the count badge next to a sidebar row actually counts.
///
/// The rail has always shown one number per entity — "every row we have
/// cached". Issue #9 asked for that number to become a *choice*: a user who
/// lives in the app all day wants the sidebar to read like an email inbox,
/// where a number means "work waiting for you", not "size of the archive".
///
/// So every sidebar row picks a **mode** from the list declared here, stored
/// device-locally by `SidebarBadgeModeController`. Every mode is answerable
/// from columns already denormalized into Drift — the badge never issues a
/// network call.
///
/// Two ids are universal: [kBadgeModeTotal] (every active row) and
/// [kBadgeModeNone], which hides the badge entirely.
///
/// **The default is actionable, not total** ([defaultBadgeModeFor]): a fresh
/// install badges only Invoices (overdue), Quotes (expired) and Payments
/// (unapplied) — the three counts that are work waiting — and every other row
/// shows none. A number on every row read as the size of the archive, which is
/// the very thing #9 set out to stop.
library;

import 'package:admin/domain/entity_type.dart';

/// Colour weight of a badge. Maps to `InTheme` tokens in the widget layer —
/// deliberately an enum here so this file stays free of a UI import.
///
/// The tones mirror the language the status pills already use, so a red
/// sidebar badge reads the same as a red status pill: [danger] is
/// `overdue`/`overdueSoft`, [warning] is `warning`/`warningSoft` (what the
/// products list already uses for low stock), [muted] is `draft`/`draftSoft`,
/// and [neutral] keeps the badge exactly as it renders today.
enum SidebarBadgeTone { neutral, warning, danger, muted }

/// One selectable counter for a sidebar row.
class SidebarBadgeMode {
  const SidebarBadgeMode(
    this.id, {
    required this.labelKey,
    this.tone = SidebarBadgeTone.neutral,
    this.requiresInventoryTracking = false,
    this.requiresBankAccount = false,
  });

  /// Persisted token. **Never rename a shipped id** — it's what lands in
  /// `DevicePrefKeys.sidebarBadgeModes`. Renaming orphans the user's choice
  /// (the controller drops unknown ids back to [kBadgeModeTotal], so it
  /// degrades quietly rather than crashing, but the setting is still lost).
  final String id;

  /// Localization key for the picker label and the badge tooltip. Named (and
  /// spelled out even when it matches [id]) because the settings-search
  /// consistency test scans source for literal `labelKey: '…'` occurrences —
  /// that scan is what lets "overdue" in settings search find this feature.
  final String labelKey;

  final SidebarBadgeTone tone;

  /// Only the two product stock modes set this — on-hand stock is meaningless
  /// when the company has `track_inventory` off, so both pickers drop these
  /// modes for such a company. A plain flag rather than a general
  /// `bool Function(Company)` because exactly one gate exists; generalize when
  /// a second one shows up.
  final bool requiresInventoryTracking;

  /// Only Expenses' [kBadgeModeReview] sets this: the review inbox pairs
  /// receipts with transactions, so for a company with no active bank account
  /// both pickers drop it, and its default falls back to no badge.
  final bool requiresBankAccount;
}

/// Count every active row — what the badge did before modes existed, and the
/// default until the actionable defaults ([defaultBadgeModeFor]) replaced it.
const String kBadgeModeTotal = 'total';

/// Hide the badge on this row.
const String kBadgeModeNone = 'none';

/// Rows assigned to the signed-in user. Offered on every entity that carries
/// an assignment; the DAOs that have no `assigned_user_id` column (tasks,
/// expenses) read it out of the payload JSON instead.
const String kBadgeModeAssignedToMe = 'assigned_to_me';

/// Tasks booked ahead — a time-log entry that has not started yet.
///
/// Named rather than spelled out because four places have to agree on it: the
/// mode below, its status-tab spec, `TaskDao.badgeModePredicate`, and the list
/// VM's cache top-up. Three of them agreeing on a bare string is how that top-up
/// came to be unreachable.
const String kBadgeModeUpcoming = 'upcoming';

/// Expenses to review: the review inbox's cards
/// (docs/expense-review-inbox.md § The badge). **The one mode not counted by
/// a DAO predicate** — its count is `ReviewInboxController`'s, intercepted in
/// `countWatchers[EntityType.expense]`, so it has no status tab either
/// (docs/entity-lists.md § The count and the rows are one predicate).
const String kBadgeModeReview = 'review';

const SidebarBadgeMode _total = SidebarBadgeMode(
  kBadgeModeTotal,
  labelKey: 'total',
);
const SidebarBadgeMode _none = SidebarBadgeMode(
  kBadgeModeNone,
  labelKey: 'none',
);
const SidebarBadgeMode _assignedToMe = SidebarBadgeMode(
  kBadgeModeAssignedToMe,
  labelKey: 'assigned_to_me',
);

/// Fallback for any entity that declares no modes of its own — total, or
/// nothing. Every sidebar entity passes an explicit list, so in practice this
/// covers only the settings-only modules.
const List<SidebarBadgeMode> kDefaultBadgeModes = [_total, _none];

// Per-entity lists. Convention: `total` first, `none` last, the most
// actionable status right after `total` so it's the obvious pick.

const List<SidebarBadgeMode> kClientBadgeModes = [
  _total,
  SidebarBadgeMode(
    'overdue',
    labelKey: 'overdue',
    tone: SidebarBadgeTone.danger,
  ),
  // Not the generic `outstanding`: several locales translate that as the
  // invoices' word (fr_CH / fr_CA "Impayées", a feminine plural that agrees
  // with "factures"), so above the Clients list the tab read as an invoice
  // filter. The mode id stays `outstanding` — it is persisted.
  SidebarBadgeMode(
    'outstanding',
    labelKey: 'with_balance',
    tone: SidebarBadgeTone.warning,
  ),
  _assignedToMe,
  _none,
];

const List<SidebarBadgeMode> kProductBadgeModes = [
  _total,
  SidebarBadgeMode(
    'out_of_stock',
    labelKey: 'out_of_stock',
    tone: SidebarBadgeTone.danger,
    requiresInventoryTracking: true,
  ),
  SidebarBadgeMode(
    'low_stock',
    labelKey: 'low_stock',
    tone: SidebarBadgeTone.warning,
    requiresInventoryTracking: true,
  ),
  _none,
];

const List<SidebarBadgeMode> kInvoiceBadgeModes = [
  _total,
  SidebarBadgeMode(
    'overdue',
    labelKey: 'overdue',
    tone: SidebarBadgeTone.danger,
  ),
  SidebarBadgeMode(
    'unpaid',
    labelKey: 'unpaid',
    tone: SidebarBadgeTone.warning,
  ),
  SidebarBadgeMode('draft', labelKey: 'draft', tone: SidebarBadgeTone.muted),
  // Exists for the list's Paid status tab; as a rail counter it is offered
  // but nobody's default (an archive size, not work waiting).
  SidebarBadgeMode('paid', labelKey: 'paid'),
  _assignedToMe,
  _none,
];

const List<SidebarBadgeMode> kRecurringInvoiceBadgeModes = [
  _total,
  SidebarBadgeMode('active', labelKey: 'active'),
  SidebarBadgeMode('paused', labelKey: 'paused', tone: SidebarBadgeTone.muted),
  SidebarBadgeMode('draft', labelKey: 'draft', tone: SidebarBadgeTone.muted),
  _assignedToMe,
  _none,
];

const List<SidebarBadgeMode> kPaymentBadgeModes = [
  _total,
  SidebarBadgeMode(
    'unapplied',
    labelKey: 'unapplied',
    tone: SidebarBadgeTone.warning,
  ),
  SidebarBadgeMode('failed', labelKey: 'failed', tone: SidebarBadgeTone.danger),
  SidebarBadgeMode(
    'pending',
    labelKey: 'pending',
    tone: SidebarBadgeTone.muted,
  ),
  _none,
];

const List<SidebarBadgeMode> kQuoteBadgeModes = [
  _total,
  SidebarBadgeMode(
    'expired',
    labelKey: 'expired',
    tone: SidebarBadgeTone.danger,
  ),
  SidebarBadgeMode('draft', labelKey: 'draft', tone: SidebarBadgeTone.muted),
  SidebarBadgeMode('sent', labelKey: 'sent'),
  SidebarBadgeMode('approved', labelKey: 'approved'),
  // Deliberately `neutral`, not `danger`: a badge's tone is an urgency claim,
  // and a rejected quote is terminal — there is nothing to act on. The row's
  // own pill still paints it red (`QuoteStatusPill`), which is where the
  // outcome belongs. A second red bucket would also compete with `expired`
  // for the same attention on the dashboard's Invoices & Quotes strip.
  SidebarBadgeMode('rejected', labelKey: 'rejected'),
  // Neutral for the same reason as `rejected`: cancelling is terminal, so
  // there is nothing left to act on.
  SidebarBadgeMode('cancelled', labelKey: 'cancelled'),
  _assignedToMe,
  _none,
];

const List<SidebarBadgeMode> kCreditBadgeModes = [
  _total,
  SidebarBadgeMode(
    'unapplied',
    labelKey: 'unapplied',
    tone: SidebarBadgeTone.warning,
  ),
  SidebarBadgeMode('draft', labelKey: 'draft', tone: SidebarBadgeTone.muted),
  SidebarBadgeMode('sent', labelKey: 'sent'),
  _assignedToMe,
  _none,
];

const List<SidebarBadgeMode> kProjectBadgeModes = [
  _total,
  SidebarBadgeMode(
    'overdue',
    labelKey: 'overdue',
    tone: SidebarBadgeTone.danger,
  ),
  SidebarBadgeMode(
    'over_budget',
    labelKey: 'over_budget',
    tone: SidebarBadgeTone.warning,
  ),
  _assignedToMe,
  _none,
];

const List<SidebarBadgeMode> kTaskBadgeModes = [
  _total,
  // Past its due date and not yet billed (React #3380, which counts invoiced
  // tasks too — an invoiced task is finished business, not overdue work).
  SidebarBadgeMode(
    'overdue',
    labelKey: 'overdue',
    tone: SidebarBadgeTone.danger,
  ),
  // Booked work that hasn't started: a future `time_log` block with no timer
  // running (invoiceninja/app#149). Neutral, not `warning` — a count of
  // jobs on the calendar is information, not an alarm, and the row itself
  // carries the "due now" tone.
  SidebarBadgeMode(kBadgeModeUpcoming, labelKey: 'upcoming'),
  SidebarBadgeMode('running', labelKey: 'running'),
  SidebarBadgeMode(
    'uninvoiced',
    labelKey: 'uninvoiced',
    tone: SidebarBadgeTone.muted,
  ),
  _assignedToMe,
  _none,
];

const List<SidebarBadgeMode> kVendorBadgeModes = [
  _total,
  SidebarBadgeMode(
    'unpaid_expenses',
    labelKey: 'unpaid_expenses',
    tone: SidebarBadgeTone.danger,
  ),
  SidebarBadgeMode(
    'open_purchase_orders',
    labelKey: 'open_purchase_orders',
    tone: SidebarBadgeTone.warning,
  ),
  _none,
];

const List<SidebarBadgeMode> kPurchaseOrderBadgeModes = [
  _total,
  SidebarBadgeMode('draft', labelKey: 'draft', tone: SidebarBadgeTone.muted),
  SidebarBadgeMode('sent', labelKey: 'sent'),
  SidebarBadgeMode('accepted', labelKey: 'accepted'),
  _assignedToMe,
  _none,
];

const List<SidebarBadgeMode> kExpenseBadgeModes = [
  _total,
  // The default: work waiting, from the review inbox. A warning tone — a
  // badge tone, never the accent.
  SidebarBadgeMode(
    kBadgeModeReview,
    labelKey: 'review_badge_mode',
    tone: SidebarBadgeTone.warning,
    requiresBankAccount: true,
  ),
  SidebarBadgeMode('unpaid', labelKey: 'unpaid', tone: SidebarBadgeTone.danger),
  SidebarBadgeMode(
    'pending',
    labelKey: 'pending',
    tone: SidebarBadgeTone.muted,
  ),
  SidebarBadgeMode('logged', labelKey: 'logged', tone: SidebarBadgeTone.muted),
  _assignedToMe,
  _none,
];

const List<SidebarBadgeMode> kRecurringExpenseBadgeModes = [
  _total,
  SidebarBadgeMode(
    'pending',
    labelKey: 'pending',
    tone: SidebarBadgeTone.warning,
  ),
  SidebarBadgeMode('active', labelKey: 'active'),
  SidebarBadgeMode('paused', labelKey: 'paused', tone: SidebarBadgeTone.muted),
  SidebarBadgeMode('draft', labelKey: 'draft', tone: SidebarBadgeTone.muted),
  _none,
];

const List<SidebarBadgeMode> kTransactionBadgeModes = [
  _total,
  SidebarBadgeMode(
    'unmatched',
    labelKey: 'unmatched',
    tone: SidebarBadgeTone.muted,
  ),
  SidebarBadgeMode('matched', labelKey: 'matched'),
  _none,
];

/// The subset of [modes] this company can actually use: the product stock
/// counters mean nothing with inventory tracking off, and Expenses' review
/// counter nothing without an active bank account ([hasBankAccount]) —
/// offering them would be offering a counter guaranteed to read zero.
///
/// Both pickers (the row's right-click menu and the Sidebar counters settings
/// card) filter through this, so they can't disagree about what's on offer.
List<SidebarBadgeMode> availableBadgeModes(
  List<SidebarBadgeMode> modes, {
  required bool trackInventory,
  bool hasBankAccount = true,
}) {
  if (trackInventory && hasBankAccount) return modes;
  return [
    for (final m in modes)
      if ((trackInventory || !m.requiresInventoryTracking) &&
          (hasBankAccount || !m.requiresBankAccount))
        m,
  ];
}

/// The rows that badge something out of the box, and what they count. Every
/// id here must be in that entity's list (`sidebar_badge_mode_controller_test`
/// checks).
const Map<EntityType, String> _kActionableDefaults = {
  EntityType.invoice: 'overdue',
  EntityType.quote: 'expired',
  EntityType.payment: 'unapplied',
  EntityType.expense: kBadgeModeReview,
};

/// What [type]'s sidebar badge counts until the user picks something else:
/// the actionable count for Invoices (overdue), Quotes (expired), Payments
/// (unapplied) and Expenses (to review — which, for a company with no active
/// bank account, is not offered, so `modeFor(available:)` falls back to no
/// badge), [kBadgeModeNone] — no badge — for every other row.
///
/// The user's saved choice wins (`SidebarBadgeModeController.modeFor`), and
/// Reset returns every row here. Only choices that differ from this are
/// stored, so changing a default here moves every user who never picked.
String defaultBadgeModeFor(EntityType type) =>
    _kActionableDefaults[type] ?? kBadgeModeNone;

/// Every per-entity list declared above. Lets the controller and the coherence
/// test walk the whole catalog without re-listing it.
const List<List<SidebarBadgeMode>> kAllSidebarBadgeModeLists = [
  kClientBadgeModes,
  kProductBadgeModes,
  kInvoiceBadgeModes,
  kRecurringInvoiceBadgeModes,
  kPaymentBadgeModes,
  kQuoteBadgeModes,
  kCreditBadgeModes,
  kProjectBadgeModes,
  kTaskBadgeModes,
  kVendorBadgeModes,
  kPurchaseOrderBadgeModes,
  kExpenseBadgeModes,
  kRecurringExpenseBadgeModes,
  kTransactionBadgeModes,
];

/// Every mode id offered anywhere. The controller drops a stored id that isn't
/// in here, so a mode renamed or removed in a later release leaves that row on
/// its default instead of persisting a dead value.
final Set<String> kSidebarBadgeModeIds = {
  for (final list in kAllSidebarBadgeModeLists)
    for (final mode in list) mode.id,
};

/// The mode labels worth surfacing in settings search, so typing "overdue"
/// finds the Sidebar counters card — without this the feature is invisible to
/// search, because the rows render `context.tr(<variable>)` rather than a
/// literal the catalog's source scan can see.
///
/// **A curated subset, deliberately.** The generic status words every billing
/// doc shares — `total`, `none`, `active`, `sent`, `draft`, `paused`,
/// `pending`, `failed`, `approved`, `expired`, `accepted`, `logged`,
/// `running`, `matched` — are left out. Including them would pad every
/// search for those words with a dozen-plus one-word rows all pointing at the
/// same page, and nobody searches settings for "Sent" hoping to find a sidebar
/// counter. What's here is the vocabulary someone would actually type when
/// looking for *this* feature.
///
/// Hand-written because `kSettingsSearchCatalog` is `const`; a test asserts
/// every entry is still a real mode `labelKey`.
const List<String> kSidebarBadgeModeSearchKeys = [
  'assigned_to_me',
  'overdue',
  'with_balance',
  'out_of_stock',
  'low_stock',
  'over_budget',
  'unapplied',
  'unpaid',
  'unpaid_expenses',
  'open_purchase_orders',
  'uninvoiced',
  'unmatched',
  'review_badge_mode',
];
