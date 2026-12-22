/// The expense review inbox's cards (docs/expense-review-inbox.md § The
/// matcher): every expense or transaction that needs a person, each with why.
/// A leaf: pure Dart over what the device holds, so the controller can run it
/// off the UI isolate and the benchmark can time it.
///
/// * **Pairs** — an expense (with a receipt or not: linking one that has
///   none is still the bookkeeping done) and a withdrawal that look like one
///   purchase: the bank date from a day before to five days after the
///   receipt, and the same amount in the same currency (exact), or a tip of
///   5–30% (same currency), or a conversion within 3% (another currency). A
///   near pair needs the vendor to agree; an exact one doesn't, but a rule's
///   vendor that disagrees rules it out. Greedy by score, so each transaction
///   and expense is used once; the runner-up is kept.
/// * **A transaction that needs a receipt** — converted to an expense that
///   has no receipt.
/// * **A transaction that needs an expense** — a withdrawal nothing pairs.
/// * **A receipt that needs details** — no vendor, no amount, or (when the
///   company has categories) no category.
/// * **A duplicate** — R1's rule, which wins: such an expense is never paired
///   or asked for details.
///
/// Amounts compare on `grossAmount`, and by multiplication only.
library;

import 'package:decimal/decimal.dart';

import 'package:admin/data/models/domain/bank_transaction.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/value/currency.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/expenses/expense_split.dart';
import 'package:admin/domain/expenses/bank_link_claims.dart';
import 'package:admin/domain/expenses/duplicate_expenses.dart';
import 'package:admin/domain/expenses/vendor_matcher.dart';

/// The default review window, in days back from today.
const int kReviewWindowDays = 60;

/// "Show older" widens the window to this.
const int kReviewWideWindowDays = 365;

/// The bank may post a payment this many days before the receipt's date…
const int kPairDaysBefore = 1;

/// …and this many after.
const int kPairDaysAfter = 5;

/// A tip: the bank charged this much more than the receipt, in percent.
const int kTipMinPercent = 5;
const int kTipMaxPercent = 30;

/// A conversion agrees within this many percent of the bank amount.
const int kCurrencyTolerancePercent = 3;

/// Processor prefixes a card statement puts before the merchant's name.
final RegExp _processorPrefix = RegExp(
  r'^\s*(SQ\s*\*|TST\s*\*|PAYPAL\s*\*|SP\s+|SQU\*|ZETTLE_\*|IZ\s*\*)\s*',
  caseSensitive: false,
);

/// [description] without a card processor's prefix (`SQ *BLUE BTL` →
/// `BLUE BTL`).
String merchantOf(String description) =>
    description.replaceFirst(_processorPrefix, '').trim();

enum ReviewCardKind {
  pair,
  transactionNeedsReceipt,
  transactionNeedsExpense,
  receiptNeedsDetails,
  duplicate,
}

/// The kind a `?kind=` query names (`ReviewCardKind.name`), or null for an
/// absent or unknown one — the inbox then opens on All.
ReviewCardKind? reviewCardKindFromQuery(String? value) {
  for (final k in ReviewCardKind.values) {
    if (k.name == value) return k;
  }
  return null;
}

enum PairKind { exact, tip, currency }

/// Where a pair's vendor agreement came from, for the reason line.
enum VendorAgreement {
  /// No vendor compared, or none on one side.
  none,

  /// The transaction's own vendor (set by a bank rule).
  rule,

  /// The transaction's description names the expense's vendor.
  description,
}

/// What a card's copy needs: never a sentence, so the screen translates.
class ReviewReason {
  const ReviewReason({
    this.daysApart = 0,
    this.vendor = VendorAgreement.none,
    this.bankName = '',
    this.extra,
    this.extraPercent,
    this.rate,
  });

  /// The bank date minus the receipt date, in days (−1 … 5).
  final int daysApart;
  final VendorAgreement vendor;

  /// The transaction's description, for "the bank calls it …".
  final String bankName;

  /// A tip: how much more the bank charged, and as a whole percent.
  final Decimal? extra;
  final int? extraPercent;

  /// A currency pair: the rate the amounts agree at (expense → bank).
  final Decimal? rate;
}

/// One card. Only the fields of its [kind] are set.
class ReviewCard {
  const ReviewCard._({
    required this.kind,
    required this.key,
    required this.date,
    this.pairKind,
    this.transaction,
    this.expense,
    this.reason = const ReviewReason(),
    this.score = 0,
    this.otherMatches = 0,
    this.runnerUp,
    this.duplicate,
    this.missing = const {},
  });

  final ReviewCardKind kind;

  /// Stable across runs: what focus, selection and dismissal hang on.
  final String key;

  /// The date it sorts by: the transaction's, else the expense's.
  final Date? date;
  final PairKind? pairKind;
  final BankTransaction? transaction;
  final Expense? expense;
  final ReviewReason reason;
  final int score;

  /// How many other expenses would also pair with this transaction.
  final int otherMatches;

  /// The best of them.
  final Expense? runnerUp;

  /// A duplicate card's older expense.
  final DuplicateMatch? duplicate;

  /// A details card: which of `vendor`, `amount`, `category` are missing.
  final Set<String> missing;

  /// An exact, same-currency pair: the only kind the bulk confirm takes.
  bool get confirmsInBulk => pairKind == PairKind.exact;
}

/// What the matcher reads. Everything is already on the device.
class ReviewInputs {
  const ReviewInputs({
    required this.transactions,
    required this.expenses,
    required this.today,
    required this.companyCurrencyId,
    this.currencies = const {},
    this.vendors = const [],
    this.claims = BankLinkClaims.none,
    this.duplicates = const {},
    this.dismissed = const {},
    this.withUploads = const {},
    this.activeBankAccountIds,
    this.hasCategories = false,
    this.windowDays = kReviewWindowDays,
    this.bankCards = true,
  });

  final List<BankTransaction> transactions;
  final List<Expense> expenses;
  final Date today;
  final String companyCurrencyId;
  final Map<String, Currency> currencies;

  /// The company's active vendors, for [matchVendor].
  final List<({String id, String name})> vendors;

  /// What queued bank changes have spoken for.
  final BankLinkClaims claims;

  /// R1's duplicates, by the newer expense's id (`olderDuplicatesAmong`).
  final Map<String, DuplicateMatch> duplicates;

  /// Dismissed card keys ([pairKey], [needsReceiptKey]).
  final Set<String> dismissed;

  /// Expenses with a receipt upload still queued: they have a receipt.
  final Set<String> withUploads;

  /// The active bank accounts; null counts every one.
  final Set<String>? activeBankAccountIds;
  final bool hasCategories;
  final int windowDays;

  /// False without the Transactions module or the permission to link: only
  /// receipt and duplicate cards.
  final bool bankCards;
}

String pairKey(String transactionId, String expenseId) =>
    'pair:$transactionId|$expenseId';
String needsReceiptKey(String transactionId) => 'receipt:$transactionId';
String needsExpenseKey(String transactionId) => 'expense:$transactionId';
String detailsKey(String expenseId) => 'details:$expenseId';
String duplicateKey(String expenseId) => 'duplicate:$expenseId';

/// Whether [e] has a receipt: a file other than the mailbox's email body, or
/// one still uploading.
bool hasReceipt(Expense e, Set<String> withUploads) =>
    receiptDocumentsOf(e).isNotEmpty || withUploads.contains(e.id);

/// The cards for [inputs]: exact pairs, then near pairs, then the rest, each
/// newest first.
List<ReviewCard> reviewCards(ReviewInputs inputs) {
  final from = inputs.today.addDays(-inputs.windowDays);
  bool inWindow(Date? d) => d != null && d.compareTo(from) >= 0;
  final company = inputs.companyCurrencyId;
  String currencyOf(String id) => id.isEmpty ? company : id;

  final byId = {for (final e in inputs.expenses) e.id: e};
  // Every expense a transaction on the device names is taken, whatever that
  // transaction's state.
  final named = <String>{
    for (final t in inputs.transactions) ...t.linkedExpenseIds,
  };
  final claims = inputs.claims;

  bool liveAccount(BankTransaction t) =>
      inputs.activeBankAccountIds == null ||
      inputs.activeBankAccountIds!.contains(t.bankAccountId);
  bool liveWithdrawal(BankTransaction t) =>
      t.isWithdrawal &&
      !t.isDeleted &&
      t.archivedAt == null &&
      t.amount > Decimal.zero &&
      liveAccount(t) &&
      !claims.transactionIds.contains(t.id) &&
      inWindow(t.date);

  final openLines = <BankTransaction>[];
  final convertedLines = <BankTransaction>[];
  if (inputs.bankCards) {
    for (final t in inputs.transactions) {
      if (!liveWithdrawal(t)) continue;
      if (t.isConverted || t.linkedExpenseIds.isNotEmpty) {
        convertedLines.add(t);
      } else if (t.isUnmatched || t.isMatched) {
        openLines.add(t);
      }
    }
  }

  final freeExpenses = <Expense>[
    for (final e in inputs.expenses)
      if (!e.isDeleted &&
          e.archivedAt == null &&
          e.transactionId.isEmpty &&
          !named.contains(e.id) &&
          !claims.expenseIds.contains(e.id) &&
          !inputs.duplicates.containsKey(e.id) &&
          e.grossAmount > Decimal.zero &&
          e.date != null &&
          inWindow(e.date!.addDays(kPairDaysAfter)))
        e,
  ];

  // ── Pairs ────────────────────────────────────────────────────────────
  // Each line's vendor once: the rule's, else the one its description names.
  final lineVendor = <String, (String, VendorAgreement)>{};
  final matcher = openLines.isEmpty ? null : VendorMatcher(inputs.vendors);
  for (final t in openLines) {
    if (t.vendorId.isNotEmpty) {
      lineVendor[t.id] = (t.vendorId, VendorAgreement.rule);
    } else {
      final v = matcher!.match(merchantOf(t.description));
      if (v != null) lineVendor[t.id] = (v, VendorAgreement.description);
    }
  }
  // Exact candidates by (day, currency, amount), near ones by (vendor, day),
  // so each expense looks only at its pair window. Days are whole-day
  // numbers, computed once.
  final lineDay = {for (final t in openLines) t.id: _dayNumber(t.date!)};
  final exactIndex = <(int, String, String), List<BankTransaction>>{};
  final byVendorDay = <(String, int), List<BankTransaction>>{};
  for (final t in openLines) {
    final day = lineDay[t.id]!;
    (exactIndex[(day, currencyOf(t.currencyId), t.amount.toString())] ??= [])
        .add(t);
    final v = lineVendor[t.id];
    if (v != null) (byVendorDay[(v.$1, day)] ??= []).add(t);
  }

  final candidates = <_Pair>[];
  for (final e in freeExpenses) {
    final eCurrency = currencyOf(e.currencyId);
    // At the currency's own precision: an exclusive tax rounds to two
    // places whatever the currency, and the bank charges ¥1,079 for a
    // ¥999 + 8% receipt whose gross reads 1,078.92.
    final gross = e.grossAmount.round(
      scale: inputs.currencies[eCurrency]?.precision ?? 2,
    );
    final grossKey = gross.toString();
    final eDay = _dayNumber(e.date!);
    final seen = <String>{};
    void consider(BankTransaction t, int days) {
      if (!seen.add(t.id)) return;
      if (inputs.dismissed.contains(pairKey(t.id, e.id))) return;
      final v = lineVendor[t.id];
      final ruleDisagrees =
          v != null &&
          v.$2 == VendorAgreement.rule &&
          e.vendorId.isNotEmpty &&
          v.$1 != e.vendorId;
      if (ruleDisagrees) return;
      final agrees = v != null && e.vendorId.isNotEmpty && v.$1 == e.vendorId;
      final vendor = agrees ? v.$2 : VendorAgreement.none;
      final tCurrency = currencyOf(t.currencyId);
      PairKind? kind;
      Decimal? extra;
      int? extraPercent;
      Decimal? rate;
      if (tCurrency == eCurrency) {
        if (t.amount == gross) {
          kind = PairKind.exact;
        } else if (agrees &&
            t.amount * Decimal.fromInt(100) >=
                gross * Decimal.fromInt(100 + kTipMinPercent) &&
            t.amount * Decimal.fromInt(100) <=
                gross * Decimal.fromInt(100 + kTipMaxPercent)) {
          kind = PairKind.tip;
          extra = t.amount - gross;
          extraPercent = ((extra * Decimal.fromInt(100)) / gross)
              .toDecimal(scaleOnInfinitePrecision: 4)
              .round()
              .toBigInt()
              .toInt();
        }
      } else if (agrees) {
        rate = _rateFor(e, eCurrency, tCurrency, inputs.currencies);
        if (rate != null && rate > Decimal.zero) {
          final diff = (gross * rate - t.amount).abs();
          if (diff * Decimal.fromInt(100) <=
              t.amount * Decimal.fromInt(kCurrencyTolerancePercent)) {
            kind = PairKind.currency;
          }
        }
      }
      if (kind == null) return;
      // A part of a split receipt is paid with the others, in one payment:
      // "with a tip" would raise it to the whole receipt.
      if (kind != PairKind.exact && SplitPartNote.of(e) != null) return;
      final score =
          (kind == PairKind.exact ? 300 : 200) +
          (agrees ? 50 : 0) -
          5 * days.abs();
      candidates.add(
        _Pair(
          t,
          e,
          kind,
          score,
          ReviewReason(
            daysApart: days,
            vendor: vendor,
            bankName: t.description,
            extra: extra,
            extraPercent: extraPercent,
            rate: rate,
          ),
        ),
      );
    }

    for (var d = -kPairDaysBefore; d <= kPairDaysAfter; d++) {
      for (final t
          in exactIndex[(eDay + d, eCurrency, grossKey)] ??
              const <BankTransaction>[]) {
        consider(t, d);
      }
      if (e.vendorId.isNotEmpty) {
        for (final t
            in byVendorDay[(e.vendorId, eDay + d)] ??
                const <BankTransaction>[]) {
          consider(t, d);
        }
      }
    }
  }
  candidates.sort(_Pair.compare);
  final usedLines = <String>{};
  final usedExpenses = <String>{};
  final chosen = <_Pair>[];
  for (final p in candidates) {
    if (usedLines.contains(p.t.id) || usedExpenses.contains(p.e.id)) continue;
    usedLines.add(p.t.id);
    usedExpenses.add(p.e.id);
    chosen.add(p);
  }
  final byLine = <String, List<_Pair>>{};
  for (final p in candidates) {
    (byLine[p.t.id] ??= []).add(p);
  }

  final cards = <ReviewCard>[];
  for (final p in chosen) {
    final others = [
      for (final o in byLine[p.t.id]!)
        if (o.e.id != p.e.id && !usedExpenses.contains(o.e.id)) o,
    ];
    cards.add(
      ReviewCard._(
        kind: ReviewCardKind.pair,
        key: pairKey(p.t.id, p.e.id),
        date: p.t.date,
        pairKind: p.kind,
        transaction: p.t,
        expense: p.e,
        reason: p.reason,
        score: p.score,
        otherMatches: others.length,
        runnerUp: others.isEmpty ? null : others.first.e,
      ),
    );
  }

  // ── The rest ─────────────────────────────────────────────────────────
  final rest = <ReviewCard>[];
  for (final t in openLines) {
    if (usedLines.contains(t.id)) continue;
    rest.add(
      ReviewCard._(
        kind: ReviewCardKind.transactionNeedsExpense,
        key: needsExpenseKey(t.id),
        date: t.date,
        transaction: t,
      ),
    );
  }
  for (final t in convertedLines) {
    if (inputs.dismissed.contains(needsReceiptKey(t.id))) continue;
    final linked = [
      for (final id in t.linkedExpenseIds)
        // A deleted one is as good as gone: the server unlinked it, and the
        // device learns so at the next refresh.
        if (byId[id] case final e? when !e.isDeleted) e,
    ];
    // Only what the device can see: an expense it doesn't hold may well
    // have its receipt.
    if (linked.isEmpty || linked.length != t.linkedExpenseIds.length) continue;
    if (linked.any((e) => hasReceipt(e, inputs.withUploads))) continue;
    rest.add(
      ReviewCard._(
        kind: ReviewCardKind.transactionNeedsReceipt,
        key: needsReceiptKey(t.id),
        date: t.date,
        transaction: t,
        expense: linked.first,
      ),
    );
  }
  for (final e in inputs.expenses) {
    if (e.isDeleted || e.archivedAt != null || !inWindow(e.date)) continue;
    final dup = inputs.duplicates[e.id];
    if (dup != null) {
      rest.add(
        ReviewCard._(
          kind: ReviewCardKind.duplicate,
          key: duplicateKey(e.id),
          date: e.date,
          expense: e,
          duplicate: dup,
        ),
      );
      continue;
    }
    if (!hasReceipt(e, inputs.withUploads) || usedExpenses.contains(e.id)) {
      continue;
    }
    final missing = {
      if (e.vendorId.isEmpty) 'vendor',
      if (e.grossAmount <= Decimal.zero) 'amount',
      if (inputs.hasCategories && e.categoryId.isEmpty) 'category',
    };
    if (missing.isEmpty) continue;
    rest.add(
      ReviewCard._(
        kind: ReviewCardKind.receiptNeedsDetails,
        key: detailsKey(e.id),
        date: e.date,
        expense: e,
        missing: missing,
      ),
    );
  }

  int newestFirst(ReviewCard a, ReviewCard b) {
    final byDate = (b.date ?? const Date(0, 1, 1)).compareTo(
      a.date ?? const Date(0, 1, 1),
    );
    return byDate != 0 ? byDate : a.key.compareTo(b.key);
  }

  final exact = cards.where((c) => c.pairKind == PairKind.exact).toList()
    ..sort(newestFirst);
  final near = cards.where((c) => c.pairKind != PairKind.exact).toList()
    ..sort(newestFirst);
  rest.sort(newestFirst);
  return [...exact, ...near, ...rest];
}

/// [d] as a whole-day number, for day arithmetic without building dates.
int _dayNumber(Date d) =>
    DateTime.utc(d.year, d.month, d.day).millisecondsSinceEpoch ~/
    Duration.millisecondsPerDay;

/// The rate from the expense's currency to the transaction's: the expense's
/// own when it converts to that currency, else the two currencies' rates.
Decimal? _rateFor(
  Expense e,
  String eCurrency,
  String tCurrency,
  Map<String, Currency> currencies,
) {
  if (e.exchangeRate != Decimal.zero &&
      e.exchangeRate != Decimal.one &&
      e.invoiceCurrencyId == tCurrency) {
    return e.exchangeRate;
  }
  return crossCurrencyRate(
    currencies,
    fromExpenseCurrencyId: eCurrency,
    toInvoiceCurrencyId: tCurrency,
  );
}

class _Pair {
  _Pair(this.t, this.e, this.kind, this.score, this.reason);

  final BankTransaction t;
  final Expense e;
  final PairKind kind;
  final int score;
  final ReviewReason reason;

  /// Best first; ties to the newer transaction, then by ids, so a run is
  /// stable.
  static int compare(_Pair a, _Pair b) {
    final s = b.score.compareTo(a.score);
    if (s != 0) return s;
    final d = b.t.date!.compareTo(a.t.date!);
    if (d != 0) return d;
    final t = a.t.id.compareTo(b.t.id);
    return t != 0 ? t : a.e.id.compareTo(b.e.id);
  }
}
