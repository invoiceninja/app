import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/data/services/system_search_bridge.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/system_search/system_search_builder.dart';
import 'package:admin/domain/system_search/system_search_item.dart';
import 'package:admin/utils/perf_trace.dart';

final _log = Logger('SystemSearchIndexer');

/// How long a purge waits for the pass in flight before it sends the delete
/// anyway ([SystemSearchIndexer.purge]).
const Duration kPurgeWaitForPass = Duration(seconds: 2);

/// How often a purge that failed is tried again until it succeeds.
const Duration kPurgeRetryEvery = Duration(seconds: 30);

/// One page of one company's rows of one type, newest first.
typedef SystemSearchPageReader =
    Future<List<SystemSearchRow>> Function(
      SystemSearchKind kind,
      String companyId, {
      required int limit,
      required int offset,
    });

/// What Device Settings shows under the switch.
@immutable
class SystemSearchStatus {
  const SystemSearchStatus({
    this.count = 0,
    this.companies = 0,
    this.updatedAt,
    this.done,
    this.total,
  });

  /// Items in the index, and how many companies they come from.
  final int count;
  final int companies;

  /// When the last pass finished; null before one has.
  final DateTime? updatedAt;

  /// While a pass is adding items: how many of how many.
  final int? done;
  final int? total;

  bool get adding => total != null;

  static const SystemSearchStatus empty = SystemSearchStatus();
}

/// Keeps the device's search (Spotlight on iPhone, iPad and Mac) holding the
/// signed-in user's records, and empties it whenever it must not
/// (docs/system-search.md).
///
/// It indexes only while all of these hold: the user switched it on
/// ([enabled]), there is a session and it was not ended ([endSession]), App
/// Lock is off (neither Biometric Authentication nor Lock after inactivity),
/// the app is in the foreground, and the app's words have loaded. A pass reads
/// the seven tables a page at a time, builds the items
/// ([buildSystemSearchItems]), diffs them against the ledger the native side
/// keeps beside the index, and sends only the difference, in batches.
///
/// **Every purge empties the whole index** ([SystemSearchBridge.deleteAll]),
/// never what the ledger lists, so a ledger that lost track still leaves
/// nothing behind: switching it off, App Lock turning on, every session end
/// (a 401 and an idle re-lock included), every data wipe, a different user,
/// and every launch that starts signed out, switched off or locked. A purge
/// first stops the pass in flight (a generation bump, checked between
/// batches) and then waits for it on the one queue every call goes through;
/// the Swift side writes on one serial queue too, so a batch already sent is
/// journaled before the delete.
class SystemSearchIndexer {
  SystemSearchIndexer({
    required this.bridge,
    required this.enabled,
    required this.session,
    required this.lockMinutes,
    required this.readPage,
    required this.linkFor,
    required this.dateFormatterFor,
    Listenable? syncProgress,
    bool Function()? syncRunning,
    Listenable? syncFinished,
    Stream<void>? dataChanges,
    // Long enough that scrolling a list (a page written every few seconds)
    // doesn't run a pass per page.
    this.debounce = const Duration(seconds: 10),
    this.batchSize = 500,
    DateTime Function()? now,
  }) : _syncProgress = syncProgress,
       _syncRunning = syncRunning ?? (() => false),
       _syncFinished = syncFinished,
       _dataChanges = dataChanges,
       _now = now ?? DateTime.now;

  final SystemSearchBridge bridge;

  /// Device Settings → Data → Show records in Spotlight
  /// (`DevicePrefKeys.systemSearch`, off when unset).
  final ValueListenable<bool> enabled;
  final ValueListenable<AuthSession?> session;

  /// Lock after inactivity, in minutes; `0` is Never.
  final ValueListenable<double> lockMinutes;

  final SystemSearchPageReader readPage;

  /// The record's link (`buildEntityDeepLink`, the custom-scheme form), or
  /// null when it has none.
  final String? Function(SystemSearchKind kind, String companyId, String id)
  linkFor;

  /// The company's date format (its `Formatter.date`).
  final Future<String Function(String isoDate)> Function(String companyId)
  dateFormatterFor;

  final Listenable? _syncProgress;
  final bool Function() _syncRunning;
  final Listenable? _syncFinished;
  final Stream<void>? _dataChanges;
  final Duration debounce;
  final int batchSize;
  final DateTime Function() _now;

  /// What Device Settings shows.
  final ValueNotifier<SystemSearchStatus> status = ValueNotifier(
    SystemSearchStatus.empty,
  );

  bool get supported => bridge.supported;

  /// Whether App Lock is on: Biometric Authentication or Lock after
  /// inactivity. The switch is off and disabled while it is.
  bool get appLocked =>
      (session.value?.biometricEnabled ?? false) ||
      (!lockMinutes.value.isNaN && lockMinutes.value > 0);

  bool _started = false;
  bool _disposed = false;
  bool _foreground = true;
  SystemSearchTr? _tr;
  String? _localeTag;

  /// Set by [endSession] until a session starts again (after a null one, or
  /// for another user): `onBeforeLogout` runs before the session is cleared,
  /// and a pass started then would put the records back.
  bool _blocked = false;
  String? _blockedUserId;
  String? _lastUserId;

  /// Bumped by every purge: a pass that began before it stops at its next
  /// check and writes nothing more.
  int _generation = 0;

  /// A purge that failed (the native side did not answer, or a locked
  /// device refused the write): tried again before anything else, on every
  /// resume, and every [kPurgeRetryEvery] until it succeeds, whether or not
  /// the app may index.
  bool _purgeOwed = false;
  Timer? _purgeRetry;

  /// What the native ledger says the index holds, read once and kept in step
  /// with each batch; dropped whenever its state changes. Each batch moves
  /// the state on, and its reply says to what.
  Map<String, SystemSearchLedgerEntry>? _ledger;
  String? _ledgerState;

  /// The ledger's salt: every hash is taken with it, so the ledger can't
  /// confirm a guessed name.
  String _salt = '';

  Timer? _pending;
  Future<void> _queue = Future.value();
  final List<StreamSubscription<void>> _subs = [];

  /// Starts listening. Called once the app is open in the foreground (never
  /// for a background launch). A launch that is signed out, switched off or
  /// locked empties the index at once, unconditionally: a crash or a kill
  /// between a session end and its purge can't leave names behind.
  void start() {
    if (_started || _disposed || !bridge.supported) return;
    _started = true;
    _lastUserId = session.value?.userId;
    enabled.addListener(_onConditions);
    session.addListener(_onSession);
    lockMinutes.addListener(_onConditions);
    _syncProgress?.addListener(_onSyncProgress);
    _syncFinished?.addListener(schedule);
    final changes = _dataChanges;
    if (changes != null) _subs.add(changes.listen((_) => schedule()));
    _subs.add(
      bridge.reindexRequests.listen((_) {
        _ledgerState = null;
        _ledger = null;
        schedule();
      }),
    );
    if (session.value == null || !enabled.value || appLocked) {
      unawaited(purge());
    } else {
      schedule();
    }
  }

  /// The app's words (the type words and draft titles); a language change
  /// rewrites every item, since each item's hash covers its words.
  void setLocalization(SystemSearchTr tr, {required String localeTag}) {
    final changed = _localeTag != localeTag || _tr == null;
    _tr = tr;
    _localeTag = localeTag;
    if (changed) schedule();
  }

  /// Passes run only in the foreground. Coming back runs one, which also
  /// removes an item whose record has gone from the device (one a result
  /// just opened onto "not found").
  void setForeground(bool foreground) {
    if (_foreground == foreground) return;
    _foreground = foreground;
    if (foreground) {
      // A purge the locked device refused goes now, signed in or not.
      if (_purgeOwed && !_canRun) unawaited(purge());
      schedule();
    } else {
      _pending?.cancel();
      _pending = null;
    }
  }

  bool get _eligible =>
      _started &&
      !_disposed &&
      !_blocked &&
      enabled.value &&
      session.value != null &&
      !appLocked;

  bool get _canRun => _eligible && _foreground && _tr != null;

  void _onConditions() {
    if (!_started || _disposed) return;
    if (!enabled.value || appLocked || session.value == null) {
      _pending?.cancel();
      _pending = null;
      unawaited(purge());
      return;
    }
    schedule();
  }

  void _onSession() {
    final s = session.value;
    if (s == null) {
      _blocked = false;
      _blockedUserId = null;
      _onConditions();
      return;
    }
    if (_blocked && s.userId != _blockedUserId) {
      _blocked = false;
      _blockedUserId = null;
    }
    final was = _lastUserId;
    _lastUserId = s.userId;
    if (was != null && was != s.userId) {
      // Another user on this device: nothing of the last one's may stay.
      unawaited(purge().whenComplete(_onConditions));
      return;
    }
    _onConditions();
  }

  void _onSyncProgress() {
    // Held while a Sync pass rewrites the tables; run once it is over.
    if (!_syncRunning()) schedule();
  }

  /// Runs a pass after [debounce]; a later call restarts the wait.
  void schedule() {
    if (!_canRun) return;
    _pending?.cancel();
    _pending = Timer(debounce, () {
      _pending = null;
      if (_syncRunning()) return;
      unawaited(_enqueue(_pass));
    });
  }

  /// Runs the pending pass now (tests, and turning the switch on).
  Future<void> flush() {
    _pending?.cancel();
    _pending = null;
    return _enqueue(_pass);
  }

  /// Every session end, from `AuthRepository.onBeforeLogout` — a deliberate
  /// sign-out, a 401 or dead-token 403 that keeps the data, an idle re-lock,
  /// an identity change. Nothing is indexed again until a session starts.
  Future<void> endSession() async {
    _blocked = true;
    _blockedUserId = session.value?.userId;
    await purge();
  }

  /// Empties the index (and the native ledger with it). The pass in flight
  /// is stopped first: the generation bump is checked before every batch it
  /// sends, and Dart is single-threaded, so no batch can be sent after this
  /// line. A batch already sent reaches the native side before the delete
  /// (a channel keeps its order) and is journaled first (one serial queue
  /// there), so the delete always lands last. The pass is given a moment to
  /// finish, never more: a sign-out waits on this. The delete is always
  /// sent, even when nothing is believed to be indexed: what Dart believes
  /// can be wrong (a batch whose reply was lost), and a delete-all is cheap.
  Future<void> purge() async {
    if (!bridge.supported || _disposed) return;
    _generation++;
    _pending?.cancel();
    _pending = null;
    status.value = SystemSearchStatus.empty;
    try {
      await _queue.timeout(kPurgeWaitForPass);
    } on TimeoutException {
      // Ordered behind it on the channel all the same.
    }
    final ok = await bridge.deleteAll();
    _ledger = null;
    _ledgerState = null;
    _purgeOwed = !ok;
    _purgeRetry?.cancel();
    _purgeRetry = null;
    if (!ok && !_disposed) {
      _log.warning('Emptying the device search index failed');
      _purgeRetry = Timer(kPurgeRetryEvery, () {
        if (_purgeOwed) unawaited(purge());
      });
    }
  }

  /// A company purged from this device (the Danger Zone): its items go now,
  /// not at the next pass.
  Future<void> forgetCompany(String companyId) async {
    if (!bridge.supported || _disposed) return;
    _generation++;
    await _enqueue(() async {
      await bridge.deleteCompanies([companyId]);
      _ledger = null;
      _ledgerState = null;
    });
    schedule();
  }

  Future<void> _enqueue(Future<void> Function() job) {
    final next = _queue.then((_) => job());
    _queue = next.catchError((Object e, StackTrace st) {
      _log.warning('A device search pass failed', e, st);
    });
    return _queue;
  }

  Future<void> _pass() async {
    if (!_canRun) return;
    final generation = _generation;
    bool stopped() => generation != _generation || !_canRun;
    await traceAsync('systemSearch.pass', () async {
      if (_purgeOwed) {
        if (!await bridge.deleteAll()) return;
        _purgeOwed = false;
        _ledger = null;
        _ledgerState = null;
      }
      if (stopped()) return;
      final ledger = await _currentLedger();
      if (ledger == null || stopped()) return;
      final s = session.value!;
      final tr = _tr!;
      final companyNames = {
        for (final c in s.companies)
          if (c.id.isNotEmpty) c.id: c.displayName,
      };
      final rows = <SystemSearchRow>[];
      final formats = <String, String Function(String)>{};
      for (final company in s.companies) {
        final companyId = company.id;
        if (companyId.isEmpty) continue;
        formats[companyId] = await dateFormatterFor(companyId);
        if (stopped()) return;
        for (final kind in SystemSearchKind.values) {
          // Only what the side menu offers this user: a permission taken away
          // or a module turned off takes its records out of the index.
          final type = EntityType.values.byName(kind.name);
          if (!company.moduleEnabled(type) || !company.mayBrowse(type)) {
            continue;
          }
          for (var offset = 0; offset < kind.capPerCompany;) {
            final limit = batchSize.clamp(1, kind.capPerCompany - offset);
            final page = await readPage(
              kind,
              companyId,
              limit: limit,
              offset: offset,
            );
            if (stopped()) return;
            rows.addAll(page);
            if (page.length < limit) break;
            offset += page.length;
          }
        }
      }
      final items = buildSystemSearchItems(
        rows: rows,
        companyNames: companyNames,
        tr: tr,
        formatDate: (companyId, iso) => formats[companyId]?.call(iso) ?? iso,
        linkFor: linkFor,
      );
      final diff = diffSystemSearch(
        items: items,
        ledger: ledger,
        now: _now(),
        salt: _salt,
      );
      var removed = 0;
      for (var i = 0; i < diff.deletes.length; i += batchSize) {
        if (stopped()) return;
        final batch = diff.deletes.sublist(
          i,
          (i + batchSize).clamp(0, diff.deletes.length),
        );
        final state = await bridge.delete(batch);
        if (state == null) {
          _forgetLedger();
          return;
        }
        _ledgerState = state;
        batch.forEach(ledger.remove);
        removed += batch.length;
      }
      var added = 0;
      for (var i = 0; i < diff.puts.length; i += batchSize) {
        if (stopped()) return;
        status.value = SystemSearchStatus(
          count: ledger.length,
          companies: _companiesIn(ledger.keys),
          updatedAt: status.value.updatedAt,
          done: added,
          total: diff.puts.length,
        );
        final batch = diff.puts.sublist(
          i,
          (i + batchSize).clamp(0, diff.puts.length),
        );
        final state = await bridge.put(batch, salt: _salt);
        if (state == null) {
          // A purge meanwhile has said what is left: nothing.
          if (stopped()) return;
          status.value = SystemSearchStatus(
            count: ledger.length,
            companies: _companiesIn(ledger.keys),
            updatedAt: status.value.updatedAt,
          );
          _forgetLedger();
          return;
        }
        _ledgerState = state;
        final at = _now().millisecondsSinceEpoch ~/ 1000;
        for (final item in batch) {
          ledger[item.id] = SystemSearchLedgerEntry(
            hash: item.hashWith(_salt),
            indexedAt: at,
          );
        }
        added += batch.length;
      }
      if (stopped()) return;
      status.value = SystemSearchStatus(
        count: ledger.length,
        companies: _companiesIn(ledger.keys),
        updatedAt: _now(),
      );
      // Counts only, never a name (docs/system-search.md § Privacy).
      if (!diff.isEmpty) {
        _log.info('Device search: indexed $added, removed $removed');
      }
    });
  }

  /// The ledger, read from the native side when its state changed; null when
  /// it can't be had. An index the ledger does not agree with (a restore
  /// onto another device, the OS rebuilding it, a first run) is emptied and
  /// started over.
  Future<Map<String, SystemSearchLedgerEntry>?> _currentLedger() async {
    final state = await bridge.state();
    if (state != null && state == _ledgerState && _ledger != null) {
      return _ledger;
    }
    if (state == null && !await bridge.deleteAll()) {
      _purgeOwed = true;
      return null;
    }
    final read = await bridge.ledger();
    if (read == null) return null;
    _ledgerState = read.state;
    _salt = read.salt;
    return _ledger = Map.of(read.items);
  }

  /// A batch that failed may still have been written: the native side has
  /// dropped its ledger, so the next pass empties the index and starts over
  /// rather than trust a list that may be short.
  void _forgetLedger() {
    _ledger = null;
    _ledgerState = null;
  }

  static int _companiesIn(Iterable<String> ids) => {
    for (final id in ids) Uri.tryParse(id)?.queryParameters['company'],
  }.whereType<String>().length;

  void dispose() {
    _disposed = true;
    _pending?.cancel();
    _purgeRetry?.cancel();
    enabled.removeListener(_onConditions);
    session.removeListener(_onSession);
    lockMinutes.removeListener(_onConditions);
    _syncProgress?.removeListener(_onSyncProgress);
    _syncFinished?.removeListener(schedule);
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    status.dispose();
  }
}
