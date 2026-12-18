import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:logging/logging.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';

import 'package:admin/data/models/domain/bank_transaction.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/value/currency.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/expenses/bank_link_claims.dart';
import 'package:admin/domain/expenses/duplicate_expenses.dart';
import 'package:admin/domain/expenses/review_dismissals.dart';
import 'package:admin/domain/expenses/review_inbox.dart';

final _log = Logger('ReviewInboxController');

/// How the app provides [controller]: as `ReviewInboxController?`, with no
/// listener of its own. A `ChangeNotifierProvider` would listen from the
/// first read for the app's life, and the controller watches Drift while
/// anything listens. Readers `read` it and listen through a
/// `ListenableBuilder` that goes with them.
SingleChildWidget reviewInboxProvider(
  ReviewInboxController controller, {
  Widget? child,
}) => InheritedProvider<ReviewInboxController?>.value(
  value: controller,
  child: child,
);

/// A company's currency and the statics' currencies, for the matcher and the
/// cards' copy.
typedef ReviewCompanyContext = ({
  String currencyId,
  Map<String, Currency> currencies,
});

/// What the review inbox reads, so the controller stays testable without
/// Drift. `DriftReviewInboxSource` is the app's.
abstract interface class ReviewInboxSource {
  /// Live withdrawals dated on or after [from].
  Stream<List<BankTransaction>> watchTransactions(String companyId, Date from);

  /// Live expenses dated on or after [from].
  Stream<List<Expense>> watchExpenses(String companyId, Date from);

  /// [ids], whatever their state or date.
  Stream<List<Expense>> watchExpensesByIds(String companyId, Set<String> ids);

  /// What the queued bank changes claim (`bankLinkClaimsOf`).
  Stream<BankLinkClaims> watchClaims(String companyId);

  /// Expenses with a receipt upload still queued.
  Stream<Set<String>> watchUploadingExpenseIds(String companyId);

  /// The company's active vendors.
  Stream<List<({String id, String name})>> watchVendors(String companyId);

  /// The company's active bank accounts (archived and deleted ones are gone).
  Stream<List<({String id, String name})>> watchBankAccounts(String companyId);

  /// Whether the company has an active expense category.
  Stream<bool> watchHasCategories(String companyId);

  Future<ReviewCompanyContext> companyContext(String companyId);

  /// R1's duplicates among [expenses] (`ExpenseRepository.olderDuplicates`).
  Future<Map<String, DuplicateMatch>> duplicates({
    required String companyId,
    required List<Expense> expenses,
    required String companyCurrencyId,
    required String keptBothJson,
  });

  /// `tmp_` ids to the real ids their creates got (`id_remap`).
  Future<Map<String, String>> resolveTempIds(Set<String> ids);

  Future<bool> isOnline();

  /// The store's generation (`AppDatabase.dataGeneration`): bumped by a wipe.
  int get dataGeneration;

  /// The coverage fetches: what the server holds in the window, paged into
  /// Drift.
  Future<void> fetchTransactions(String companyId, Date from, Date to);
  Future<void> fetchExpenses(String companyId, Date from, Date to);
}

/// Who may see which cards (docs/expense-review-inbox.md § The inbox screen
/// and its controller).
typedef ReviewInboxGates = ({bool enabled, bool bankCards});

/// The inbox at all: the Expenses module and `view_expense`. Bank cards
/// also: the Transactions module (bit 256), `view_bank_transaction`, and
/// admin or `edit_bank_transaction` — narrower than the server's link
/// (which also takes `create`), because Undo's unlink needs `edit`.
ReviewInboxGates reviewInboxGates(AuthCompany? me) {
  if (me == null ||
      !me.moduleEnabled(EntityType.expense) ||
      !me.can('view_expense')) {
    return (enabled: false, bankCards: false);
  }
  return (
    enabled: true,
    bankCards:
        me.moduleEnabled(EntityType.transaction) &&
        me.can('view_bank_transaction') &&
        // `can` grants an admin every token.
        me.can('edit_bank_transaction'),
  );
}

/// Where the coverage fetches stand for the active company.
enum ReviewCoverage {
  /// Not asked yet this session.
  idle,

  /// Paging what the server holds in the window into Drift.
  checking,

  /// Done: what the device shows is all there is.
  done,

  /// Not started: the device is offline.
  offline,

  /// Started and failed (a server error, a company switch mid-way).
  failed,
}

/// The expense review inbox's one computation (docs/expense-review-inbox.md
/// § The inbox screen and its controller): for the active company it watches
/// what Drift holds in the review window, runs the matcher
/// ([reviewCards]) and keeps the [cards], for the inbox screen and the
/// Expenses list's Review button (and, later, the badge and the dashboard
/// card).
///
/// * **Only while someone listens.** The Drift watches start with the first
///   listener and stop with the last, so a session that never shows a
///   reader pays nothing.
/// * **Debounced.** A burst of emissions (a page load, a sync) is one run,
///   [debounce] after the last; a run overtaken by a newer emission is
///   dropped.
/// * **Coverage** ([ensureCoverage]) — the two server fetches that make the
///   window complete — runs once per session per company, and only when the
///   screen asks: a badge never issues a network call.
/// * **Dismissals** ("Not a pair", "No receipt needed") live in
///   `DevicePrefKeys.reviewDismissals`, read through `id_remap` so one made
///   on a `tmp_` record survives its create.
class ReviewInboxController extends ChangeNotifier {
  ReviewInboxController({
    required ValueListenable<AuthSession?> session,
    required ReviewInboxSource source,
    required ValueListenable<String> dismissals,
    required Future<void> Function(String json) saveDismissals,
    ValueListenable<String>? duplicatesKept,
    Date Function()? today,
    this.debounce = const Duration(milliseconds: 300),
    this.windowDays = kReviewWindowDays,
  }) : _session = session,
       _source = source,
       _dismissals = dismissals,
       _saveDismissals = saveDismissals,
       _duplicatesKept = duplicatesKept,
       _today = today ?? Date.today {
    session.addListener(_onSession);
    dismissals.addListener(_schedule);
    duplicatesKept?.addListener(_schedule);
    _onSession();
  }

  final ValueListenable<AuthSession?> _session;
  final ReviewInboxSource _source;
  final ValueListenable<String> _dismissals;
  final Future<void> Function(String json) _saveDismissals;
  final ValueListenable<String>? _duplicatesKept;
  final Date Function() _today;

  /// How long the inputs must stay put before the matcher runs.
  final Duration debounce;

  /// The window, in days back from today.
  final int windowDays;

  String _userId = '';
  String _companyId = '';
  ReviewInboxGates _gates = (enabled: false, bankCards: false);
  bool _active = false;
  bool _disposed = false;

  final List<StreamSubscription<Object?>> _subs = [];
  StreamSubscription<List<Expense>>? _linkedSub;
  Set<String> _linkedIds = const {};
  Timer? _timer;
  int _run = 0;

  // The latest of each input, and which have not emitted yet.
  final Set<String> _waiting = {};
  List<BankTransaction> _transactions = const [];
  List<Expense> _windowExpenses = const [];
  List<Expense> _linkedExpenses = const [];
  BankLinkClaims _claims = BankLinkClaims.none;
  Set<String> _uploading = const {};
  List<({String id, String name})> _vendors = const [];
  List<({String id, String name})> _accounts = const [];
  bool _hasCategories = false;

  List<ReviewCard> _cards = const [];
  bool _ran = false;
  bool _runFailed = false;
  Map<String, Currency> _currencies = const {};
  String _companyCurrencyId = '';

  /// Coverage per `user|company`, for this session.
  final Map<String, ReviewCoverage> _coverage = {};

  /// The active company, the one [cards] belong to.
  String get companyId => _companyId;

  /// Signed in, with the Expenses module and `view_expense`.
  bool get enabled => _gates.enabled;

  /// Whether transaction cards are shown ([reviewInboxGates]).
  bool get bankCards => _gates.bankCards;

  /// Every card, in the matcher's order.
  List<ReviewCard> get cards => _cards;

  /// How many cards there are.
  int get count => _cards.length;

  /// How many cards of each kind; a kind with none is absent.
  Map<ReviewCardKind, int> get counts {
    final out = <ReviewCardKind, int>{};
    for (final c in _cards) {
      out[c.kind] = (out[c.kind] ?? 0) + 1;
    }
    return out;
  }

  /// Whether the matcher has run for this company since it was watched.
  bool get ready => _ran;

  /// The last run failed (a read threw): the screen offers [retry].
  bool get runFailed => _runFailed;

  /// Whether the Drift watches are running (someone listens).
  @visibleForTesting
  bool get watching => _active;

  /// Runs the matcher again, and asks for the coverage again if it did not
  /// finish.
  void retry() {
    _runFailed = false;
    notifyListeners();
    _schedule();
    unawaited(ensureCoverage());
  }

  /// Where the coverage fetches stand for the active company.
  ReviewCoverage get coverage => _coverage[_coverageKey] ?? ReviewCoverage.idle;

  /// Still working something out: the first run, or the coverage fetches.
  /// The screen never says "All caught up" while this is true.
  bool get checking =>
      (_active && _gates.enabled && !_ran && !_runFailed) ||
      coverage == ReviewCoverage.checking;

  /// The statics' currencies and the company's, as of the last run.
  Map<String, Currency> get currencies => _currencies;
  String get companyCurrencyId => _companyCurrencyId;

  /// The active vendors' names by id.
  Map<String, String> get vendorNames => {
    for (final v in _vendors) v.id: v.name,
  };

  /// The active bank accounts' names by id.
  Map<String, String> get bankAccountNames => {
    for (final a in _accounts) a.id: a.name,
  };

  /// Per user, company and store generation: a wipe or reset in the same
  /// session leaves nothing the fetches vouched for.
  String get _coverageKey => '$_userId|$_companyId|${_source.dataGeneration}';

  // ── Listeners ────────────────────────────────────────────────────────

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    _syncActive();
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!_disposed) _syncActive();
  }

  void _syncActive() {
    final want = hasListeners && _gates.enabled;
    if (want == _active) return;
    _active = want;
    if (want) {
      _subscribe();
    } else {
      _unsubscribe();
    }
  }

  void _onSession() {
    if (_disposed) return;
    final s = _session.value;
    final userId = s?.userId ?? '';
    final companyId = s?.currentCompanyId ?? '';
    final gates = userId.isEmpty || companyId.isEmpty
        ? (enabled: false, bankCards: false)
        : reviewInboxGates(s?.currentCompany);
    if (userId == _userId && companyId == _companyId && gates == _gates) {
      return;
    }
    // Another person: what this session fetched vouches for nothing.
    if (userId != _userId) _coverage.clear();
    _userId = userId;
    _companyId = companyId;
    _gates = gates;
    _cards = const [];
    _ran = false;
    _runFailed = false;
    if (_active) _unsubscribe();
    _active = false;
    _syncActive();
    notifyListeners();
  }

  // ── Watches ──────────────────────────────────────────────────────────

  void _subscribe() {
    final companyId = _companyId;
    final from = _today().addDays(-windowDays);
    // An expense counts while the bank may still post its payment.
    final expensesFrom = from.addDays(-kPairDaysAfter);
    _waiting.addAll(const [
      'transactions',
      'expenses',
      'claims',
      'uploads',
      'vendors',
      'accounts',
      'categories',
    ]);
    void watch<T>(String name, Stream<T> stream, void Function(T) take) {
      _subs.add(
        stream.listen(
          (value) {
            if (_disposed || companyId != _companyId) return;
            take(value);
            _waiting.remove(name);
            _schedule();
          },
          onError: (Object e, StackTrace st) {
            _log.fine('review inbox watch $name failed', e, st);
            _waiting.remove(name);
            _schedule();
          },
        ),
      );
    }

    watch(
      'transactions',
      _gates.bankCards
          ? _source.watchTransactions(companyId, from)
          : Stream.value(const <BankTransaction>[]),
      (rows) {
        _transactions = rows;
        _watchLinked(companyId);
      },
    );
    watch(
      'expenses',
      _source.watchExpenses(companyId, expensesFrom),
      (rows) => _windowExpenses = rows,
    );
    watch(
      'claims',
      _source.watchClaims(companyId),
      (claims) => _claims = claims,
    );
    watch(
      'uploads',
      _source.watchUploadingExpenseIds(companyId),
      (ids) => _uploading = ids,
    );
    watch(
      'vendors',
      _source.watchVendors(companyId),
      (rows) => _vendors = rows,
    );
    watch(
      'accounts',
      _source.watchBankAccounts(companyId),
      (rows) => _accounts = rows,
    );
    watch(
      'categories',
      _source.watchHasCategories(companyId),
      (has) => _hasCategories = has,
    );
  }

  /// The expenses the window's converted transactions name, wherever they
  /// are dated: whether one holds a receipt decides a "needs a receipt" card.
  void _watchLinked(String companyId) {
    final ids = {
      for (final t in _transactions) ...t.linkedExpenseIds,
    }.where((id) => id.isNotEmpty).toSet();
    if (setEquals(ids, _linkedIds)) return;
    _linkedIds = ids;
    unawaited(_linkedSub?.cancel());
    _linkedExpenses = const [];
    if (ids.isEmpty) {
      _linkedSub = null;
      return;
    }
    _linkedSub = _source.watchExpensesByIds(companyId, ids).listen(
      (rows) {
        if (_disposed || companyId != _companyId) return;
        _linkedExpenses = rows;
        _schedule();
      },
      onError: (Object e, StackTrace st) =>
          _log.fine('review inbox linked watch failed', e, st),
    );
  }

  void _unsubscribe() {
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    _subs.clear();
    unawaited(_linkedSub?.cancel());
    _linkedSub = null;
    _linkedIds = const {};
    _linkedExpenses = const [];
    _waiting.clear();
    _timer?.cancel();
    _timer = null;
    // A run on its way answers for inputs no longer watched.
    _run++;
  }

  // ── Runs ─────────────────────────────────────────────────────────────

  void _schedule() {
    if (_disposed || !_active || _waiting.isNotEmpty) return;
    // A run still on its way is stale now: its answer is dropped.
    _run++;
    _timer?.cancel();
    _timer = Timer(debounce, () {
      _timer = null;
      unawaited(_runNow());
    });
  }

  Future<void> _runNow() async {
    if (_disposed || !_active) return;
    final run = _run;
    final companyId = _companyId;
    try {
      final context = await _source.companyContext(companyId);
      final byId = {
        for (final e in _linkedExpenses) e.id: e,
        for (final e in _windowExpenses) e.id: e,
      };
      final duplicates = await _source.duplicates(
        companyId: companyId,
        expenses: _windowExpenses,
        companyCurrencyId: context.currencyId,
        keptBothJson: _duplicatesKept?.value ?? '',
      );
      final dismissed = await _dismissedFor(companyId);
      if (_disposed || run != _run || companyId != _companyId) return;
      final cards = reviewCards(
        ReviewInputs(
          transactions: _transactions,
          expenses: byId.values.toList(growable: false),
          today: _today(),
          companyCurrencyId: context.currencyId,
          currencies: context.currencies,
          vendors: _vendors,
          claims: _claims,
          duplicates: duplicates,
          dismissed: dismissed,
          withUploads: _uploading,
          activeBankAccountIds: {for (final a in _accounts) a.id},
          hasCategories: _hasCategories,
          windowDays: windowDays,
          bankCards: _gates.bankCards,
        ),
      );
      _currencies = context.currencies;
      _companyCurrencyId = context.currencyId;
      _cards = List.unmodifiable(cards);
      _ran = true;
      _runFailed = false;
      notifyListeners();
    } catch (e, st) {
      // Inputs read again at the next emission; the cards stand meanwhile,
      // and the screen offers Retry rather than checking for ever.
      _log.warning('review inbox run failed', e, st);
      if (_disposed || run != _run || companyId != _companyId) return;
      _runFailed = true;
      notifyListeners();
    }
  }

  /// The dismissed keys, each `tmp_` id read as the real one it became.
  Future<Set<String>> _dismissedFor(String companyId) async {
    final json = _dismissals.value;
    final temps = reviewDismissalTempIds(json, companyId);
    final remap = temps.isEmpty
        ? const <String, String>{}
        : await _source.resolveTempIds(temps);
    return reviewDismissalsRemapped(json, companyId, remap);
  }

  // ── Coverage ─────────────────────────────────────────────────────────

  /// Pages what the server holds in the window into Drift — the
  /// transactions (when [bankCards]) and the unlinked expenses — once per
  /// session per company. Only the inbox screen calls this. A failed or
  /// offline try is forgotten, so the next opening asks again.
  Future<void> ensureCoverage() async {
    if (_disposed || !_gates.enabled) return;
    final key = _coverageKey;
    final state = _coverage[key];
    if (state == ReviewCoverage.done || state == ReviewCoverage.checking) {
      return;
    }
    final companyId = _companyId;
    final bank = _gates.bankCards;
    _coverage[key] = ReviewCoverage.checking;
    // Told after a yield: the inbox screen asks from `initState`, while its
    // ancestors build, and a listener there may not rebuild synchronously.
    await Future<void>.value();
    if (_disposed) return;
    notifyListeners();
    var next = ReviewCoverage.done;
    try {
      if (!await _source.isOnline()) {
        next = ReviewCoverage.offline;
      } else {
        final today = _today();
        final from = today.addDays(-windowDays);
        await Future.wait([
          if (bank) _source.fetchTransactions(companyId, from, today),
          _source.fetchExpenses(
            companyId,
            from.addDays(-kPairDaysAfter),
            today,
          ),
        ]);
      }
    } catch (e, st) {
      _log.fine('review inbox coverage failed', e, st);
      next = ReviewCoverage.failed;
    }
    if (_disposed) return;
    _coverage[key] = next;
    notifyListeners();
  }

  // ── Dismissals ───────────────────────────────────────────────────────

  /// Dismisses the card [key] ("Not a pair", "No receipt needed") in
  /// [companyId] (the active one by default). The card leaves at once; the
  /// next run agrees.
  Future<void> dismiss(String key, {String? companyId}) {
    final company = companyId ?? _companyId;
    if (company == _companyId) {
      final before = _cards.length;
      _cards = List.unmodifiable(_cards.where((c) => c.key != key));
      if (_cards.length != before) notifyListeners();
    }
    return _saveDismissals(
      recordReviewDismissal(_dismissals.value, company, key),
    );
  }

  /// Takes a dismissal in [companyId] back (its toast's Undo, which passes
  /// the company it was made in: another may be open by then).
  Future<void> undismiss(String key, {String? companyId}) => _saveDismissals(
    forgetReviewDismissal(_dismissals.value, companyId ?? _companyId, key),
  );

  @override
  void dispose() {
    _disposed = true;
    _session.removeListener(_onSession);
    _dismissals.removeListener(_schedule);
    _duplicatesKept?.removeListener(_schedule);
    _unsubscribe();
    super.dispose();
  }
}
