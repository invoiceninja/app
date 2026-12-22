import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:drift/drift.dart' show Insertable, Value;
import 'package:flutter/foundation.dart' show protected, visibleForTesting;
import 'package:logging/logging.dart';
import 'package:uuid/uuid.dart';

import 'package:admin/domain/record_identity.dart';
import 'package:admin/domain/entity_state.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/sync/mutation.dart';
import 'package:admin/data/repositories/ensure_loaded_outcome.dart';
import 'package:admin/data/repositories/dirty_flag_claims.dart';
import 'package:admin/data/repositories/payment_projection_store.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/db/dao/billing_extra_filters.dart'
    show clientScopeForWire, resolveRelativeFilterTokens;
import 'package:admin/data/db/dao/base_entity_dao.dart';
import 'package:admin/data/db/dao/id_remap_dao.dart';
import 'package:admin/data/db/dao/outbox_dao.dart';
import 'package:admin/data/db/dao/sync_state_dao.dart';
import 'package:admin/data/models/api/document_api_model.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/company_switched_exception.dart';
import 'package:admin/data/services/request_scope.dart';
import 'package:admin/data/repositories/create_already_landed_exception.dart';
import 'package:admin/data/repositories/search_fetch_memo.dart';
import 'package:admin/data/repositories/unconfirmed_prior_mutation_exception.dart';
import 'package:admin/utils/perf_trace.dart';
import 'package:admin/utils/search_fold.dart';

export 'package:admin/data/services/company_switched_exception.dart';

final _log = Logger('BaseEntityRepository');

/// Force-refreshes related entities whose server state changed as a *side
/// effect* of a mutation on a different entity — e.g. adding a payment updates
/// its invoice(s) and client; converting a quote creates an invoice; merging a
/// client moves its children (issue #7 + the stale-sibling sweep). Given the
/// affected entities grouped by [EntityType], the DI-wired implementation
/// force-refetches each via `repoFor(type).refreshByIds`, with an explicit
/// invoice→client cascade (a bank-transaction match knows the invoice, not the
/// client). Injected as `onRelatedEntitiesAffected` on the culprit repos.
typedef RelatedEntitiesRefresher =
    Future<void> Function(
      String companyId,
      Map<EntityType, Set<String>> byType,
    );

/// Shared outbox + id-remap + cursor mechanics. Concrete repositories
/// (`ClientRepository`, `ProductRepository`, ...) extend this with their
/// entity-specific data movement (API → Drift → domain).
///
/// `TDomain` is the clean domain model the UI consumes (`Client`,
/// `Product`, …). `TApi` is the API DTO returned by the server endpoint
/// for this entity (`ClientApi`, `ProductApi`, …). Generics let the sync
/// dispatcher pass typed responses into [applyCreateResponse] /
/// [applyUpdateResponse] without per-entity casts.
///
/// The `is_dirty` flag is local-only — `<Entity>.fromApi(...)` defaults
/// it to `false`, so concrete repos must overlay the row's value when
/// reading from Drift (see `ClientRepository._fromRow`). Without that
/// overlay an unsaved edit looks clean after app restart.
abstract class BaseEntityRepository<TDomain, TApi> {
  BaseEntityRepository({
    required this.db,
    required this.entityType,
    this.uuid = const Uuid(),
    DateTime Function()? now,
    this.onEnqueued,
    this.activeCompanyId,
    Set<MutationKind> requiresPasswordFor = const {},
  }) : _now = now ?? DateTime.now,
       _passwordRequiredKinds = requiresPasswordFor;

  final AppDatabase db;

  /// Whether this entity's server `filter=` already splits the text into
  /// words that must each match some column (only `ClientFilters` does today).
  /// When it doesn't, a list search sends one word ([serverSearchTerms]) and
  /// the local every-word search narrows what comes back — sending the whole
  /// text would match it as one phrase and find nothing for `s22 120hz`.
  /// See docs/local-search-matching.md.
  bool get serverSplitsSearchWords => false;

  /// What this session's search-scoped fetches already put in Drift — lets a
  /// search the cache holds in full skip the server ([SearchFetchMemo]).
  @visibleForTesting
  final SearchFetchMemo searchFetchMemo = SearchFetchMemo();

  /// The `filter=` value for [search]: the text itself when the server splits
  /// words ([serverSplitsSearchWords]) or the caller wants the exact phrase
  /// ([phraseOnWire], an exact-name lookup), else its most selective word.
  @protected
  String? wireSearchTerm(String? search, {bool phraseOnWire = false}) {
    if (search == null || search.isEmpty) return search;
    if (phraseOnWire || serverSplitsSearchWords) return search;
    final terms = serverSearchTerms(search);
    return terms.isEmpty ? search : terms.first;
  }

  final EntityType entityType;
  final Uuid uuid;
  final DateTime Function() _now;
  final Set<MutationKind> _passwordRequiredKinds;

  /// Invoked fire-and-forget after [enqueueMutation] writes an outbox row.
  /// Wired by DI to `SyncRepository.drainOnce` so the row gets drained
  /// immediately when online instead of sitting until the next explicit
  /// trigger (company switch, app resume, etc.). Tests leave it null.
  final void Function(String companyId)? onEnqueued;

  /// The company whose token requests are currently going out under —
  /// `auth.credentials.value?.companyId`, wired by DI. Tests leave it null,
  /// which disables the check.
  ///
  /// `ApiClient` resolves credentials from a live notifier at request-build
  /// time and takes no company parameter, while every paged fetch takes
  /// `companyId` as an argument and stamps the rows it writes with that same
  /// argument. Nothing tied the two together, so a company switch landing
  /// mid-pass — a user tapping Sync then switching, or the 401 rollback that
  /// re-activates the previous company and starts a second prefetch sweep —
  /// fetched company B's records under B's token and wrote them under
  /// `company_id = A`. See [companyStillActive].
  String? Function()? activeCompanyId;

  /// Whether [companyId] is still the company whose token is being used.
  ///
  /// An unbound hook (a test) is a no-op. A bound hook answering null means
  /// signed out, and blocks: `ApiClient` sends nothing without credentials
  /// (`_requireCreds`), so a response that finds them gone was sent under a
  /// session that has since ended. `logout()` clears the credentials before
  /// it wipes the database and forgets the identity, so a page let through
  /// here landed after the wipe, where the next sign-in's identity check can
  /// no longer see it, and a second user inherited the first one's records.
  /// Same rule as `DashboardRepository._ensureStillActive`.
  @protected
  bool companyStillActive(String companyId) {
    final hook = activeCompanyId;
    if (hook == null) return true;
    return hook() == companyId;
  }

  OutboxDao get _outbox => db.outboxDao;
  IdRemapDao get _idRemap => db.idRemapDao;
  SyncStateDao get _syncState => db.syncStateDao;

  /// In-flight + negative-result guards for [ensureLoadedTemplate], so the
  /// N rows referencing the same uncached entity issue one network fetch
  /// and a 404 / deleted id isn't re-fetched on every rebuild this session.
  ///
  /// Keyed by `companyId/id`, not the bare id: repos are process-wide
  /// singletons, so an id negative-cached under one company would otherwise
  /// stay poisoned after a company switch. That used to degrade a
  /// `*NameLabel` to a raw id; now that a detail screen's `hydrate` runs
  /// through here too, it would leave the record's own screen permanently
  /// empty for the rest of the session.
  final Map<String, Future<EnsureLoadedOutcome>> _ensureInFlight = {};
  final Set<String> _ensureMissing = {};

  /// Most recently OBSERVED value per `companyId/id`, mirrored out of [watch]'s
  /// emissions so a freshly-MOUNTED widget can paint the right thing on its
  /// first frame instead of a raw hashid.
  ///
  /// Why this exists: the master-detail pane re-keys its subtree per `:id`
  /// (`router.dart`), so every row click is a fresh mount — and a fresh mount is
  /// the one event that makes `StreamBuilder` start at `AsyncSnapshot.nothing()`
  /// (a *rebuild* can't: `afterDisconnected` preserves `data`). Without a seed,
  /// `ClientNameLabel` paints `Wpmbk5ezJn` and swaps to `Acme Corp` a frame
  /// later, on every single click.
  ///
  /// **NOT a source of truth** — Drift remains the only thing the UI reads
  /// from. Exactly one legal use: `initialData` on a `StreamBuilder` whose
  /// stream is [watch] for the SAME `(companyId, id)`. Never branch on it,
  /// never consult it after the watch has emitted.
  /// `test/lint/peek_is_seed_only_test.dart` enforces that.
  ///
  /// Same shape as `Services.formatterIfReady`, and the same key discipline as
  /// [_ensureMissing] — repos are process-wide singletons, so the company must
  /// be in the key.
  final Map<String, TDomain> _lastSeen = {};

  /// Cap on [_lastSeen]. The requirement is "the ids in the viewport plus the
  /// one just clicked": a 4K datatable shows ~60 rows and a page is 50, so this
  /// is ~2x headroom (and buys warm names when scrolling back up). Domain
  /// objects aren't tiny — a `Client` carries contacts / locations / documents
  /// — so this is deliberately bounded rather than unlimited.
  @visibleForTesting
  static const int peekCacheLimit = 128;

  /// Each record's last decoded entity, with the stored row it came from.
  ///
  /// Every Drift change to a table re-emits each mounted list's whole window
  /// — page 1 plus every page scrolled through — and every row in it used to
  /// be decoded again from its JSON payload (`jsonDecode` → `fromJson` →
  /// `fromApi`) on the UI isolate: ~50 ms for one edit while ten pages of
  /// invoices were loaded (`invoices.list_deep_scroll`,
  /// docs/performance-tracking.md). A row equal to the one a record was last
  /// decoded from is now looked up; scrolling a page further decodes only
  /// the new page.
  ///
  /// One entry per record (`companyId/id`), so an edit replaces the record's
  /// previous version rather than leaving it behind. A hit needs the whole
  /// row to match — Drift's row classes compare every column — so a row whose
  /// payload, dirty flag, archive stamp, any column, changed is decoded fresh.
  /// **That is correct only while a repository's row decoder is a pure
  /// function of its row**: no clock, no settings, no other table. Every one
  /// is today; the date-dependent questions (`Invoice.isPastDue`,
  /// `Quote.isExpired`, …) are getters, asked on access.
  /// `test/lint/row_decoder_purity_test.dart` holds every `_decode` to it.
  ///
  /// Least-recently-used, capped at [decodedRowCacheLimit]. A list window
  /// past the cap re-read in order misses on every row — each lookup evicts
  /// the next row it is about to need — which costs what decoding cost before
  /// the cache, plus a lookup. Dropped on logout ([clearPeekCache]) because
  /// decoded records are user data, and when the OS reports memory pressure
  /// (`Services.releaseMemory`).
  final LinkedHashMap<String, ({Object row, TDomain entity})> _decoded =
      LinkedHashMap();

  /// Cap on [_decoded]: twenty loaded pages of one list.
  @visibleForTesting
  static const int decodedRowCacheLimit = 1000;

  /// How many records [_decoded] holds.
  @visibleForTesting
  int get decodedRowCount => _decoded.length;

  /// [row] — the stored row of record [key] (`companyId/id`) — decoded by
  /// [decode], or the entity the record was last decoded to when its row is
  /// unchanged: the same instance. See [_decoded] for when that is correct.
  @protected
  TDomain decodeRow<R extends Object>(
    String key,
    R row,
    TDomain Function(R row) decode,
  ) {
    final cached = _decoded.remove(key);
    if (cached != null && cached.row == row) {
      // Re-inserted, so it is the most recently used.
      _decoded[key] = cached;
      return cached.entity;
    }
    final entity = decode(row);
    _decoded[key] = (row: row, entity: entity);
    if (_decoded.length > decodedRowCacheLimit) {
      _decoded.remove(_decoded.keys.first);
    }
    return entity;
  }

  /// Drop every decoded record. They are rebuilt from Drift as lists read
  /// them again.
  void clearDecodedRows() => _decoded.clear();

  /// The last value [watch] emitted for `(companyId, id)`, or null if this
  /// session has never observed it. Read the contract on [_lastSeen] before
  /// using this: it is a first-frame seed, not a source of truth.
  TDomain? peek({required String companyId, required String id}) =>
      _lastSeen['$companyId/$id'];

  /// Drop every seed, and every decoded record ([clearDecodedRows]). Called
  /// on logout — display names and records are user data, and a second user
  /// on the same install must not inherit them.
  void clearPeekCache() {
    _lastSeen.clear();
    // The "not found" answers too: they are the outgoing user's. A record a
    // restricted user was refused must not read as missing for the admin who
    // signs in next.
    _ensureMissing.clear();
    clearDecodedRows();
  }

  /// Mirror an emission into [_lastSeen] and pass it through unchanged.
  TDomain? _remember(String companyId, String id, TDomain? value) {
    final key = '$companyId/$id';
    // A null emission REMOVES the entry. Load-bearing: a record deleted
    // server-side must not be resurrected as a seed on the next remount.
    if (value == null) {
      _lastSeen.remove(key);
      return null;
    }
    // Re-insert so Dart's insertion-ordered map keeps the most recently
    // observed key at the end, then evict from the front.
    _lastSeen
      ..remove(key)
      ..[key] = value;
    while (_lastSeen.length > peekCacheLimit) {
      _lastSeen.remove(_lastSeen.keys.first);
    }
    return value;
  }

  /// API path segment in the EntityType registry sense, used by the sync
  /// engine to know which API to call. Concrete repos override.
  String get entityTypeName => entityType.name;

  /// Whether the given mutation requires the user's password (forces the
  /// outbox row's `requiresPassword=true`). Read from the set passed to
  /// the constructor — pass `requiresPasswordFor: const {MutationKind.purge,
  /// ...}` in the concrete repo's `super(...)` call. A plain delete isn't one:
  /// the server gates only a user's and a document's, and an API token's is
  /// asked for here (docs/sync.md § Destructive ops need the API password).
  /// Settings-only / read-only entities can omit it (defaults to empty).
  bool requiresPasswordFor(MutationKind kind) =>
      _passwordRequiredKinds.contains(kind);

  /// Resolve `maybeTempId` through `id_remap`. If the id isn't a tmp id (or
  /// no remap exists), the input is returned unchanged. Used by `watch(id)`
  /// so an open detail screen survives a tmp→real swap.
  Future<String> resolveId(String maybeTempId) async {
    if (!maybeTempId.startsWith('tmp_')) return maybeTempId;
    final real = await _idRemap.resolve(
      entityType: entityTypeName,
      tempId: maybeTempId,
    );
    return real ?? maybeTempId;
  }

  /// The number a save rebound from a `tmp_` id sends: the draft's, unless it
  /// is blank and the stored record — the server's copy, written when its
  /// create landed — has one.
  ///
  /// A form opened on a record before its create landed holds the blank
  /// number the create was sent with. Sent on the update, the server stores
  /// the blank and then gives the record the *next* number
  /// (`ApplyNumber::run`, with `counter_number_applied` = `when_saved`), so
  /// the number it already had is skipped. Only a rebound save: a blank on a
  /// record the form opened with a number is the user clearing it, which
  /// does ask the server for a new one (docs/after-saving.md).
  /// The ids the server gave a new record's contacts ([stored], from the
  /// create's reply), written into the updates of it queued before its
  /// create landed — an offline form that stayed open and saved again sends
  /// its contacts without ids, and the server deletes and recreates contacts
  /// a save sends without them (`ClientContactRepository::save`). Matched by
  /// [storedContactIds] — email, then the server's primary-first order, and
  /// not at all when that is ambiguous (docs/after-saving.md). Run after the
  /// create's reply was applied, which rewrote the rows' `tmp_` id to
  /// [realId].
  @protected
  Future<void> fillQueuedContactIds({
    required String companyId,
    required String realId,
    required List<ContactIdentity> stored,
  }) async {
    final rows = await db.outboxDao.pendingRowsForEntity(
      companyId: companyId,
      entityType: entityTypeName,
      entityId: realId,
      mutationKind: MutationKind.update.wireName,
    );
    String text(Object? v) => v is String ? v : '';
    for (final row in rows) {
      final Object? payload;
      try {
        payload = jsonDecode(row.payload);
      } on FormatException {
        continue;
      }
      if (payload is! Map<String, dynamic>) continue;
      final items = payload['contacts'];
      if (items is! List || items.any((c) => c is! Map<String, dynamic>)) {
        continue;
      }
      final contacts = items.cast<Map<String, dynamic>>();
      final ids = storedContactIds([
        for (final c in contacts)
          (
            id: text(c['id']),
            email: text(c['email']),
            firstName: text(c['first_name']),
            lastName: text(c['last_name']),
            isPrimary: c['is_primary'] == true,
          ),
      ], stored);
      if (ids == null || ids.every((id) => id == null)) continue;
      for (var i = 0; i < contacts.length; i++) {
        if (ids[i] != null) contacts[i]['id'] = ids[i];
      }
      await db.outboxDao.updatePayload(
        id: row.id,
        payload: jsonEncode(payload),
      );
    }
  }

  @protected
  Future<String> numberKeptOnRebind({
    required String draftNumber,
    required Future<String?> Function() storedNumber,
  }) async {
    if (draftNumber.trim().isNotEmpty) return draftNumber;
    final stored = await storedNumber();
    return stored == null || stored.trim().isEmpty ? draftNumber : stored;
  }

  /// Enqueue an outbox row. The caller has already written the local
  /// optimistic state to Drift; this just registers the pending sync.
  ///
  /// Rows given one [batchId] are sent as a unit: a row of the batch that
  /// writes its record waits for the batch's earlier rows to land, and is
  /// not sent if one of them fails (`OutboxDao.earlierRowsOfBatch`,
  /// `docs/sync.md` § A change queued in a batch waits for the batch's
  /// earlier rows).
  ///
  /// The drain kick (`onEnqueued`, typically `sync.drainOnce`) is scheduled
  /// on the next event-loop iteration via `Future(() => ...)` so it runs
  /// *after* any `db.transaction(...)` wrapping this call has committed —
  /// otherwise `nextReady`'s SELECT either races the commit or queues
  /// behind the still-open transaction, and the row we just INSERTed sits
  /// at `state=pending, attempts=0` until the next user-driven drain
  /// trigger. `Future.microtask` / `scheduleMicrotask` aren't enough:
  /// microtasks run before timers and can fire while the transaction is
  /// mid-commit.
  ///
  /// The schedule call is wrapped in `Zone.root.run(...)` so the deferred
  /// callback runs in the root zone — without this, a transactional caller
  /// would propagate Drift's `#drift_transaction` zone value into the
  /// timer callback, and the drain's `nextReady` would route through the
  /// now-closed transaction executor and silently return no rows.
  ///
  /// [notBefore] parks the row: the drain leaves it until then, and
  /// `SyncRepository`'s retry timer (or the next drain after it) sends it.
  /// For a change whose toast offers an Undo that takes the row back before
  /// it is sent (the review inbox's Confirm, docs/expense-review-inbox.md
  /// § Confirm and its Undo): without it the kick claims the row at once.
  Future<int> enqueueMutation({
    required String companyId,
    required String entityId,
    required MutationKind kind,
    required Map<String, dynamic> payload,
    String? batchId,
    Duration? notBefore,
  }) async {
    final nowMs = _now().millisecondsSinceEpoch;
    final id = await _outbox.enqueue(
      OutboxCompanion.insert(
        companyId: companyId,
        entityType: entityTypeName,
        entityId: entityId,
        mutationKind: kind.wireName,
        payload: jsonEncode(payload),
        idempotencyKey: uuid.v4(),
        nextAttemptAt: nowMs + (notBefore?.inMilliseconds ?? 0),
        createdAt: nowMs,
        requiresPassword: requiresPasswordFor(kind)
            ? const Value(true)
            : const Value.absent(),
        batchId: Value.absentIfNull(batchId),
      ),
    );
    final kick = onEnqueued;
    if (kick != null) {
      // Escape any wrapping db.transaction() zone — see the method doc.
      Zone.root.run(() {
        unawaited(Future(() => kick(companyId)));
      });
    }
    return id;
  }

  /// Move the record's unsent document uploads behind a create of it that was
  /// just re-sent under [tempId] (invoiceninja/app#173 — New Expense queues
  /// its attached files under the record's temp id). Returns how many moved.
  ///
  /// A create the server rejected takes its uploads down with it
  /// (`SyncRepository._failTmpDependents` marks them dead), and nothing brings
  /// them back: the re-sent create's landing re-keys them to the real id but
  /// leaves them dead (`rewriteTempIdInPayloads`, `deleteOlderDeadSaves`).
  /// Re-arming them in place is not enough either: they are OLDER than the
  /// re-sent create, so the drain pass reaches them first, defers them on the
  /// unresolved temp id, and — one pass per kick — leaves them for whatever
  /// triggers the next one. A transient failure leaves them `pending` with the
  /// same problem. So each is replaced by a fresh row of the same payload,
  /// queued after the create, which the same pass then sends.
  ///
  /// Safe to re-send: an upload naming an unresolved temp id has never been
  /// dispatched. Nothing is dropped — every old row is replaced by its copy,
  /// in one transaction. (This file is a listed owner of outbox deletes in
  /// `test/lint/local_data_disposal_test.dart`.)
  Future<int> requeueUnsentDocumentUploads({
    required String companyId,
    required String tempId,
  }) async {
    if (!tempId.startsWith('tmp_')) return 0;
    var moved = 0;
    await db.transaction(() async {
      final rows = await _outbox.unsentUploadsForEntity(
        companyId: companyId,
        entityType: entityTypeName,
        entityId: tempId,
      );
      for (final row in rows) {
        final Map<String, dynamic> payload;
        try {
          payload = (jsonDecode(row.payload) as Map).cast<String, dynamic>();
        } catch (_) {
          continue; // Unreadable: leave the row for the user to see.
        }
        await enqueueMutation(
          companyId: companyId,
          entityId: tempId,
          kind:
              MutationKind.tryParse(row.mutationKind) ??
              MutationKind.documentUpload,
          payload: payload,
        );
        await _outbox.deleteRow(row.id);
        moved++;
      }
    });
    return moved;
  }

  /// Replace whatever uploads earlier create attempts of the record [tempId]
  /// left unsent with the ones [enqueue] queues now, in one transaction
  /// (invoiceninja/app#173). For a create form that holds its own
  /// attachments (New Expense): the form's list is the truth for each attempt.
  ///
  /// The rows can't be: a rejected create's uploads die with it, the
  /// save-failed banner's Discard deletes them with the record, a transient
  /// failure leaves them parked ahead of the re-sent create — and the form may
  /// have gained or lost files in between. Queued fresh, after the create, the
  /// same drain pass sends them once it lands (see
  /// [requeueUnsentDocumentUploads] for why an older row would wait).
  ///
  /// Never touches an `in_flight` or `unconfirmed` upload (it may have reached
  /// the server); neither exists for an unresolved temp id. (This file is a
  /// listed owner of outbox deletes in `test/lint/local_data_disposal_test.dart`.)
  ///
  /// Returns the `local_path` of every upload it replaced, so the caller can
  /// hand back a file the user removed from the form after an earlier
  /// attempt — which no row names any more.
  Future<List<String>> replaceUnsentDocumentUploads({
    required String companyId,
    required String tempId,
    required Future<void> Function() enqueue,
  }) async {
    final replaced = <String>[];
    await db.transaction(() async {
      if (tempId.startsWith('tmp_')) {
        final rows = await _outbox.unsentUploadsForEntity(
          companyId: companyId,
          entityType: entityTypeName,
          entityId: tempId,
        );
        for (final row in rows) {
          final path = _localPathOf(row.payload);
          if (path != null) replaced.add(path);
          await _outbox.deleteRow(row.id);
        }
      }
      await enqueue();
    });
    return replaced;
  }

  static String? _localPathOf(String payload) {
    try {
      final decoded = jsonDecode(payload);
      final path = decoded is Map ? decoded['local_path'] : null;
      return path is String && path.isNotEmpty ? path : null;
    } on FormatException {
      return null;
    }
  }

  /// Generate a fresh `tmp_<uuid>` id for an offline-created entity.
  String mintTempId() => 'tmp_${uuid.v4()}';

  /// The injected clock (defaults to `DateTime.now`). Exposed for subclasses
  /// that override mutation methods for a bespoke DAO (e.g. [TagRepository]'s
  /// optimistic archive/restore/delete) so they stay deterministic under the
  /// test-injected `now`.
  @protected
  DateTime now() => _now();

  /// Drop any prior `pending` outbox row for this `(company, type, id, kind)`
  /// tuple. Call **inside** the same `db.transaction` that does the
  /// optimistic Drift write + [enqueueMutation], so the new row replaces the
  /// stale one atomically. Used by `create` / `save` to suppress duplicates
  /// when the user retries from a synchronous-when-online inline error — for
  /// CREATE the stale row would otherwise produce a server-side duplicate;
  /// for UPDATE it would waste an HTTP round-trip with stale data. `in_flight`
  /// rows are left alone — their HTTP request may already be landing, so
  /// deleting them would race the dispatcher's `applyCreateResponse` — and so
  /// are `unconfirmed` ones, which wait for the user.
  ///
  /// An `update` also replaces the record's failed (`dead`) updates, and
  /// deletes them here: the new save carries the whole record, and a failed
  /// save the form re-saved is what the user fixed. Their action comes along
  /// — a "Save & Mark Paid" rejected for a taken number and re-saved with a
  /// plain Save used to land without `paid`, the failed row's cleanup then
  /// deleting the only record of it. So an action that itself caused the
  /// rejection goes with every re-save, failing it again, until the user
  /// discards it. A row carrying a company / user `_action` is no save of
  /// the record and stays.
  ///
  /// Returns the SAVE-PARAM query this save carries forward: that of the
  /// newest replaced row (by row id) that had one. That salvage is
  /// load-bearing: the billing repos fold an action (`mark_sent`, `paid`,
  /// `cancel`, `auto_bill`) into an ordinary `update` row's payload under
  /// [kSaveQueryPayloadKey], and this predicate keys only on
  /// `(company, type, id, kind)` — so it cannot tell an action-bearing save
  /// from a plain one. Without carrying the query forward, an offline "Mark
  /// Sent" followed by an offline typo-fix Save silently dropped the action:
  /// the invoice synced with the edit and stayed a draft, with nothing in the
  /// Outbox to show for it. The newest one, never a union, for the reason in
  /// [mergeSaveQuery]. Callers that build a payload merge this in via
  /// [mergeSaveQuery].
  ///
  /// A `create` whose earlier create of the same record is `unconfirmed`
  /// throws [UnconfirmedPriorMutationException] instead: the server may
  /// already have made the record, so a second create would make it twice.
  /// One whose temp id has already landed throws
  /// [CreateAlreadyLandedException]: the server made it. Callers run this
  /// inside their save transaction, which then rolls back — the local copy
  /// the save wrote with it too.
  ///
  /// A `create` also replaces the record's queued `update` rows: the record
  /// was never created, so they wait for a create to land, while a create
  /// queued after them waited behind them — neither ever sent. The create
  /// carries the whole record, and their save queries come with it. A
  /// re-create under a `tmp_` id carries its failed saves' action as well;
  /// the failed updates go now, the failed creates once it lands.
  @protected
  Future<Map<String, String>> dedupPendingMutations({
    required String companyId,
    required String entityId,
    required MutationKind kind,
  }) async {
    if (kind == MutationKind.create) {
      final landed = await _idRemap.resolve(
        entityType: entityTypeName,
        tempId: entityId,
      );
      if (landed != null) throw CreateAlreadyLandedException(landed);
      final unconfirmed = await _outbox.findUnconfirmedForEntity(
        companyId: companyId,
        entityType: entityTypeName,
        entityId: entityId,
      );
      if (unconfirmed != null &&
          unconfirmed.mutationKind == MutationKind.create.wireName) {
        throw UnconfirmedPriorMutationException(unconfirmed.id);
      }
    }
    final pending = [
      for (final k in [
        kind,
        if (kind == MutationKind.create) MutationKind.update,
      ])
        ...await _outbox.pendingRowsForEntity(
          companyId: companyId,
          entityType: entityTypeName,
          entityId: entityId,
          mutationKind: k.wireName,
        ),
    ];
    // The failed saves this one replaces. A re-create of a record whose
    // create failed replaces them all: once it lands, `recordCreateSuccess`
    // deletes the failed creates. An update replaces the failed updates.
    // Either way one of them may be the only record of the action the user
    // saved with, and the fixed re-save is usually a plain Save.
    final dead = [
      if (kind == MutationKind.update ||
          (kind == MutationKind.create && entityId.startsWith('tmp_')))
        ...await _deadSavesReplaced(
          companyId: companyId,
          entityId: entityId,
          includeCreates: kind == MutationKind.create,
        ),
    ];
    await _outbox.deletePendingForEntity(
      companyId: companyId,
      entityType: entityTypeName,
      entityId: entityId,
      mutationKind: kind.wireName,
    );
    if (kind == MutationKind.create) {
      await _outbox.deletePendingForEntity(
        companyId: companyId,
        entityType: entityTypeName,
        entityId: entityId,
        mutationKind: MutationKind.update.wireName,
      );
    }
    for (final row in dead) {
      if (row.mutationKind == MutationKind.update.wireName) {
        await _outbox.deleteRow(row.id);
      }
    }
    var carried = const <String, String>{};
    for (final row in [...dead, ...pending]..sort((a, b) => a.id - b.id)) {
      final query = saveQueryOf(row.payload);
      if (query.isNotEmpty) carried = query;
    }
    return {...carried};
  }

  /// The failed saves [dedupPendingMutations] replaces and deletes.
  Future<List<OutboxRow>> _deadSavesReplaced({
    required String companyId,
    required String entityId,
    required bool includeCreates,
  }) async => [
    for (final row in await _outbox.deadSavesForEntity(
      companyId: companyId,
      entityType: entityTypeName,
      entityId: entityId,
      includeCreates: includeCreates,
    ))
      // A batch row that died (its batch's earlier row failed) is not a
      // failed save this one fixes: it holds the record's later changes
      // until the user retries or discards it (docs/sync.md § A change
      // queued in a batch waits for the batch's earlier rows).
      if (!_carriesRecordAction(row.payload) && row.batchId == null) row,
  ];

  /// The rows an `update` save's [dedupPendingMutations] replaces, in id
  /// order: the record's pending updates and its failed ones. For a caller
  /// that must carry something of them into the new body.
  @protected
  Future<List<OutboxRow>> updateRowsReplacedBySave({
    required String companyId,
    required String entityId,
  }) async => [
    ...await _outbox.pendingRowsForEntity(
      companyId: companyId,
      entityType: entityTypeName,
      entityId: entityId,
      mutationKind: MutationKind.update.wireName,
    ),
    ...await _deadSavesReplaced(
      companyId: companyId,
      entityId: entityId,
      includeCreates: false,
    ),
  ]..sort((a, b) => a.id - b.id);

  /// Whether a raw outbox payload carries a company / user `_action` (an
  /// upload, an OAuth connect…) — not a save of the record's fields. An
  /// undecodable one counts: a salvage step must never take a row it can't
  /// read.
  static bool _carriesRecordAction(String rawPayload) {
    try {
      final decoded = jsonDecode(rawPayload);
      return decoded is! Map || decoded.containsKey('_action');
    } catch (_) {
      return true;
    }
  }

  /// The SAVE-PARAM query stored in a raw outbox payload, or empty. Tolerant
  /// of a malformed payload — a salvage step must never break the save it is
  /// trying to protect.
  @protected
  @visibleForTesting
  static Map<String, String> saveQueryOf(String rawPayload) {
    try {
      final decoded = jsonDecode(rawPayload);
      if (decoded is! Map) return const {};
      final q = decoded[kSaveQueryPayloadKey];
      if (q is! Map) return const {};
      return {
        for (final e in q.entries)
          if (e.key is String && e.value != null) e.key as String: '${e.value}',
      };
    } catch (_) {
      return const {};
    }
  }

  /// The save-query this save should send: its [own] if it has one, otherwise
  /// the [carried] one salvaged from the row it supersedes.
  ///
  /// **Deliberately not a union.** Merging by key only disambiguates the *same*
  /// verb; contradictory actions live under *different* keys, so a union keeps
  /// both. On a sent, unpaid invoice `canMarkPaid` and `canCancel` are true at
  /// the same time (`invoice_actions.dart`) and neither flips the local status,
  /// so offline both stay enabled — a union would drain as
  /// `PUT /invoices/{id}?cancel=true&paid=true`, cancelling the invoice AND
  /// recording a payment, with the outcome decided by server param ordering
  /// rather than by the user. `start` / `stop` on a recurring invoice are
  /// exclusive by definition too.
  ///
  /// So: a save that carries its own action states the user's latest intent and
  /// wins outright (which is what the pre-salvage behaviour did, correctly).
  /// The carried query is only for the case this salvage exists to fix — a
  /// PLAIN save superseding an action-bearing one, where dropping it silently
  /// lost an offline Mark Sent.
  ///
  /// Returns null when there is nothing to send, so `_withSaveQuery` skips the
  /// key entirely.
  @protected
  Map<String, String>? mergeSaveQuery(
    Map<String, String> carried,
    Map<String, String>? own,
  ) {
    if (own != null && own.isNotEmpty) return own;
    return carried.isEmpty ? null : carried;
  }

  /// Archive a row: flip the local Drift row optimistically (`archived_at`
  /// now, `is_dirty=true`) AND enqueue the mutation, in one transaction — so
  /// offline the row leaves the active list immediately instead of sitting
  /// there with no feedback (users would otherwise re-tap → duplicate
  /// mutations). The dispatcher hits `DELETE /entity/{id}?action=archive` on
  /// drain and `applyUpdateResponse` reconciles the row. The optimistic flip
  /// is gated on [localDao] (BaseEntityDao entities); bespoke-DAO entities
  /// fall back to enqueue-only (see [localDao]). `is_dirty=true` keeps a
  /// `/refresh` from clobbering the flip before sync.
  Future<void> archive({required String companyId, required String id}) async {
    await db.transaction(() async {
      await localDao?.setArchived(
        companyId: companyId,
        id: id,
        atEpochSeconds: _now().millisecondsSinceEpoch ~/ 1000,
      );
      await enqueueMutation(
        companyId: companyId,
        entityId: id,
        kind: MutationKind.archive,
        payload: {'id': id},
      );
    });
  }

  /// A status verb (Mark Sent, Mark Paid, Cancel, Approve): [project] writes
  /// the record as the server will leave it, `is_dirty = true`, and the
  /// [kind] row is queued — in one transaction, like [archive], so the pill
  /// and the actions change on the tap, online or not, and the verb's button
  /// is gone before a second tap can queue it twice. The echo replaces the
  /// projection (`applyEchoTemplate`); a row that dies or is discarded
  /// releases the flag and re-fetches the record, which reverts it
  /// (docs/sync.md § A status verb writes its result locally first).
  @protected
  Future<void> enqueueStatusVerb({
    required String companyId,
    required String id,
    required MutationKind kind,
    required Future<void> Function() project,
  }) => db.transaction(() async {
    await project();
    await enqueueMutation(
      companyId: companyId,
      entityId: id,
      kind: kind,
      payload: {'id': id},
    );
  });

  /// [stored] (a row's `payload` JSON) with only [keys] replaced by their
  /// values in [wire] — the projected record's `toApiJson`. Everything else
  /// the server sent (invitation links, timestamps, computed totals, fields
  /// `toApiJson` never writes) is kept as stored, which a whole-record upsert
  /// of the projection would drop until the echo lands — offline, for hours.
  @protected
  static String patchStoredPayload(
    String stored,
    Map<String, dynamic> wire,
    Iterable<String> keys,
  ) {
    final payload = jsonDecode(stored) as Map<String, dynamic>;
    for (final key in keys) {
      payload[key] = wire[key];
    }
    return jsonEncode(payload);
  }

  /// Restore a row: optimistically clear archived/deleted flags (the inverse
  /// of both [archive] and [delete]) + enqueue, in one transaction. See
  /// [archive].
  ///
  /// An Undo of an archive that has not been sent yet takes the archive back
  /// instead: the queued `archive` row is deleted and nothing is queued, so
  /// the two never reach the server. Only an archive — a delete may have been
  /// of an archived record, which a local restore cannot tell — and only one
  /// never tried: an `in_flight` one may already have landed, and so may a
  /// `pending` one put back in line after an attempt (an archive is re-sent
  /// on a dropped answer or a 5xx, its error kept on the row). And only when
  /// no later archive / restore / delete / purge of the record is queued — a
  /// delete after the archive would still land. The record's dirty flag goes
  /// with it when no other change of it is queued.
  Future<void> restore({required String companyId, required String id}) async {
    await db.transaction(() async {
      final unsentArchives = [
        for (final row in await _outbox.pendingRowsForEntity(
          companyId: companyId,
          entityType: entityTypeName,
          entityId: id,
          mutationKind: MutationKind.archive.wireName,
        ))
          if (row.attempts == 0 && row.lastError == null) row,
      ];
      if (unsentArchives.isNotEmpty &&
          localDao != null &&
          !await _outbox.hasLifecycleRowAfter(
            companyId: companyId,
            entityType: entityTypeName,
            entityId: id,
            afterRowId: unsentArchives.last.id,
          )) {
        for (final row in unsentArchives) {
          await _outbox.deleteRow(row.id);
        }
        await localDao!.markRestored(companyId: companyId, id: id);
        final stillQueued =
            await _outbox.hasActiveRowsForEntity(
              companyId: companyId,
              entityType: entityTypeName,
              entityId: id,
            ) ||
            await _outbox.hasEditRowForEntity(
              companyId: companyId,
              entityType: entityTypeName,
              entityId: id,
            ) ||
            // A queued payment's projection onto this invoice or client.
            await PaymentProjectionStore(db).holds(
              companyId: companyId,
              entityType: entityTypeName,
              entityId: id,
            );
        if (!stillQueued) {
          await localDao!.clearDirtyById(companyId: companyId, id: id);
        }
        return;
      }
      await localDao?.markRestored(companyId: companyId, id: id);
      await enqueueMutation(
        companyId: companyId,
        entityId: id,
        kind: MutationKind.restore,
        payload: {'id': id},
      );
    });
  }

  /// Delete a row: optimistically soft-delete the local row (`is_deleted=true`,
  /// `is_dirty=true`) + enqueue, in one transaction (see [archive]).
  /// No password for an ordinary record: the server asks for none, nor does
  /// React. An entity that opted in through the constructor's
  /// `requiresPasswordFor:` set gets `requiresPassword=true` on its outbox row
  /// and the sync engine prompts via `ConfirmPasswordSheet`. (Invoice Ninja
  /// delete is a soft-delete; [purge] is the irreversible hard delete.)
  Future<void> delete({required String companyId, required String id}) async {
    await db.transaction(() async {
      await localDao?.markDeletedDirty(companyId: companyId, id: id);
      await enqueueMutation(
        companyId: companyId,
        entityId: id,
        kind: MutationKind.delete,
        payload: {'id': id},
      );
    });
  }

  /// Enqueue a `purge` mutation. Irreversible — the dispatcher hard-deletes
  /// the local row via `applyPurgeResponse` after the server confirms.
  /// Password-gated for entities that opted in.
  Future<void> purge({required String companyId, required String id}) =>
      enqueueMutation(
        companyId: companyId,
        entityId: id,
        kind: MutationKind.purge,
        payload: {'id': id},
      );

  /// Called by the sync engine after a successful `create` round-trip:
  /// remember the temp → real id remap and rewrite any pending outbox
  /// payloads that referenced the temp id.
  ///
  /// While the drain dispatches the create that landed, the record's earlier
  /// failed saves are deleted first — the attempts at the create that died (a
  /// 422 the user fixed and re-saved past), and the edits that died with them.
  /// Re-keyed to the real id they would be failures of a record that now
  /// exists: a Retry of a create would make it twice, of an edit PUT older
  /// content over the new record. Only rows OLDER than the one that landed —
  /// a newer one holds newer content.
  Future<void> recordCreateSuccess({
    required String companyId,
    required String tempId,
    required String realId,
  }) async {
    if (tempId == realId) return;
    final nowMs = _now().millisecondsSinceEpoch;
    final scope = RequestScope.current;
    final landedRowId = scope != null && scope.isFor(entityTypeName, tempId)
        ? scope.sourceRowId
        : null;
    await db.transaction(() async {
      await _idRemap.remember(
        entityType: entityTypeName,
        tempId: tempId,
        realId: realId,
        now: nowMs,
      );
      if (landedRowId != null) {
        await _outbox.deleteOlderDeadSaves(
          companyId: companyId,
          entityType: entityTypeName,
          entityId: tempId,
          beforeId: landedRowId,
          includeCreates: true,
        );
      }
      await _outbox.rewriteTempIdInPayloads(
        companyId: companyId,
        entityType: entityTypeName,
        tempId: tempId,
        realId: realId,
      );
    });
  }

  /// Shared shape for `applyCreateResponse` implementations. Mirrors the
  /// three-step contract every CRUD repo (Client / Product / Task / …) shares:
  ///   1. Upsert the new row under the real id (via the [upsert] callback).
  ///   2. Delete the tmp row (if `realId != tempId`) via [deleteById].
  ///   3. Call [recordCreateSuccess] so the id-remap is recorded and pending
  ///      outbox payloads referencing the tmp id are rewritten.
  ///
  /// All three steps run inside a single transaction. Concrete repos call
  /// this from their [applyCreateResponse] override, supplying the typed
  /// dao calls and the per-entity `_apiToCompanion` projection.
  ///
  /// When a newer local edit of the record is still queued (it was saved
  /// again while the create was in flight), the server's copy is the OLDER
  /// one: the local row is re-keyed to the real id with its content intact
  /// instead of being replaced — see [hasNewerLocalEdit]. Needs [localDao];
  /// an entity without one keeps the plain behaviour.
  @protected
  Future<void> applyCreateResponseTemplate<TCompanion>({
    required String companyId,
    required String tempId,
    required String realId,
    required TCompanion companion,
    required Future<void> Function(TCompanion) upsert,
    required Future<void> Function(String id) deleteById,
  }) async {
    await db.transaction(() async {
      final dao = localDao;
      // Only while the drain dispatches THIS create: outside it (tests, any
      // future direct caller) the queued create row itself would count as a
      // "newer" edit of its own record.
      final dispatching = RequestScope.current?.isFor(entityTypeName, tempId);
      if (dao != null &&
          realId != tempId &&
          dispatching == true &&
          await hasNewerLocalEdit(companyId: companyId, id: tempId)) {
        _log.fine(
          'Keeping the newer local edit of $entityTypeName $tempId as '
          '$realId over the create response',
        );
        await dao.rekeyRow(
          companyId: companyId,
          fromId: tempId,
          toId: realId,
          // The server's stamp, not the device's — see `rekeyRow`.
          serverUpdatedAt: switch (companion) {
            final Insertable<Object?> row => dao.updatedAtOf(row),
            _ => null,
          },
        );
        await recordCreateSuccess(
          companyId: companyId,
          tempId: tempId,
          realId: realId,
        );
      } else {
        // The server's copy is adopted whole — its number, invitation links
        // and ids — even with a status verb or an archive of the new record
        // queued behind the create: those rows' results go back on top once
        // `recordCreateSuccess` has moved them to the real id.
        await upsert(companion);
        if (realId != tempId) {
          await deleteById(tempId);
        }
        await recordCreateSuccess(
          companyId: companyId,
          tempId: tempId,
          realId: realId,
        );
        await reapplyQueuedProjections(companyId: companyId, id: realId);
      }
    });
  }

  /// Whether the user has an edit of record [id] that a server copy would
  /// overwrite: a create/update outbox row for it — pending, in flight or
  /// failed — newer than the row whose response is being applied.
  ///
  /// Applying a response by upserting the server's copy used to be
  /// unconditional, so with v1 in flight and v2 saved behind it, v1's echo
  /// replaced the local v2 (and cleared its dirty flag); if v2 then failed
  /// validation, the edit form reopened on v1 and v2 survived only in the
  /// dead row's payload. "Newer" is measured against the dispatching row
  /// ([RequestScope]) when that row is for this same record; anywhere else —
  /// a response for a related record, a refresh outside the drain — any
  /// queued edit of the record counts.
  Future<bool> hasNewerLocalEdit({
    required String companyId,
    required String id,
  }) {
    final scope = RequestScope.current;
    final afterRowId = scope != null && scope.isFor(entityTypeName, id)
        ? scope.sourceRowId
        : null;
    return db.outboxDao.hasEditRowForEntity(
      companyId: companyId,
      entityType: entityTypeName,
      entityId: id,
      afterRowId: afterRowId,
    );
  }

  /// Re-applies, in queue order, the local result of every status verb and
  /// lifecycle change of [id] still waiting to land ([kLocallyProjectedKinds])
  /// — newer than the dispatching row when the drain is applying a response
  /// for this record. Called right after a server copy of the record is
  /// written, in the same transaction.
  ///
  /// A server copy is older than such a row, but it is not *worse* than the
  /// local one the way an older copy of an edit is: everything in it but the
  /// fields those rows project (status, balance, `archived_at`, …) is newer
  /// than what the device holds — the number the server assigned, the
  /// invitation links, the created record's ids. So it is written whole, and
  /// the queued rows' results go back on top. Skipping it instead (or keeping
  /// a `tmp_` row's content over a create response) held those fields back
  /// until the queued row's own echo. Without the re-application, Mark Sent's
  /// echo put Draft — and the Mark Paid button — back over a queued Mark
  /// Paid until it landed.
  @protected
  Future<void> reapplyQueuedProjections({
    required String companyId,
    required String id,
  }) async {
    final dao = localDao;
    if (dao == null) return;
    final scope = RequestScope.current;
    final afterRowId = scope != null && scope.isFor(entityTypeName, id)
        ? scope.sourceRowId
        : null;
    final rows = [
      ...await _outbox.activeProjectedRowsForEntity(
        companyId: companyId,
        entityType: entityTypeName,
        entityId: id,
        afterRowId: afterRowId,
      ),
      ...await queuedRowsProjectingOnto(
        companyId: companyId,
        id: id,
        afterRowId: afterRowId,
      ),
    ]..sort((a, b) => a.id.compareTo(b.id));
    for (final row in rows) {
      // Another record's row (a payment allocating to this invoice): in
      // queue order with this record's own, so a verb queued after the
      // payment still has the last word.
      if (row.entityType != entityTypeName || row.entityId != id) {
        await reprojectQueuedRow(companyId: companyId, id: id, row: row);
        continue;
      }
      switch (MutationKind.tryParse(row.mutationKind)) {
        case MutationKind.archive:
          await dao.setArchived(
            companyId: companyId,
            id: id,
            atEpochSeconds: row.createdAt ~/ 1000,
          );
        case MutationKind.restore:
          await dao.markRestored(companyId: companyId, id: id);
        case MutationKind.delete:
          await dao.markDeletedDirty(companyId: companyId, id: id);
        case final MutationKind kind:
          await reprojectStatusVerb(companyId: companyId, id: id, kind: kind);
        case null:
          break;
      }
    }
  }

  /// Rows of OTHER records still waiting to land that projected onto record
  /// [id] — a payment's allocations onto an invoice — newer than
  /// [afterRowId], for [reapplyQueuedProjections] to put back with
  /// [reprojectQueuedRow]. None for an entity nothing projects onto.
  @protected
  Future<List<OutboxRow>> queuedRowsProjectingOnto({
    required String companyId,
    required String id,
    int? afterRowId,
  }) async => const [];

  /// Writes another record's queued [row]'s projection onto record [id]
  /// again — see [queuedRowsProjectingOnto].
  @protected
  Future<void> reprojectQueuedRow({
    required String companyId,
    required String id,
    required OutboxRow row,
  }) async {}

  /// Writes [kind]'s local result over the stored record [id] again — the
  /// projection the repository's own status-verb method wrote when the row
  /// was queued ([enqueueStatusVerb]). A no-op for an entity with none.
  @protected
  Future<void> reprojectStatusVerb({
    required String companyId,
    required String id,
    required MutationKind kind,
  }) async {}

  /// Write a server copy of one record — [write], typically the DAO upsert of
  /// the response — unless [hasNewerLocalEdit] says the user has a newer edit
  /// of it queued: the single-row counterpart of `upsertAllPreservingDirty`.
  /// Every `applyUpdateResponse` goes through this
  /// (`test/lint/echo_apply_guard_test.dart`).
  @protected
  Future<void> applyEchoTemplate({
    required String companyId,
    required String id,
    required Future<void> Function() write,
  }) => db.transaction(() async {
    if (await hasNewerLocalEdit(companyId: companyId, id: id)) {
      _log.fine(
        'Keeping the newer local edit of $entityTypeName $id over a server '
        'copy',
      );
      return;
    }
    await write();
    // A status verb or lifecycle change still queued keeps its result on
    // screen over the (older) server copy.
    await reapplyQueuedProjections(companyId: companyId, id: id);
  });

  /// Sync engine entry point for "the server accepted our `create` and
  /// returned the real entity." Concrete repos override and:
  ///   1. Upsert the new row under the real id.
  ///   2. Delete the tmp row (if `realId != tempId`).
  ///   3. Call [recordCreateSuccess] to remap and rewrite pending payloads.
  /// All three steps run inside a single transaction.
  ///
  /// Settings-only entities (e.g. company) that have no create flow can
  /// leave this as the default — the dispatcher never calls it.
  Future<void> applyCreateResponse({
    required String companyId,
    required String tempId,
    required TApi serverResponse,
  }) => throw UnsupportedError(
    '$runtimeType does not support create — entity $entityTypeName is '
    'settings-only or read-only.',
  );

  /// Sync engine entry point for "the server accepted our `update` /
  /// `archive` / `restore` and returned the canonical entity." Concrete
  /// repos upsert the row with `is_dirty=false`.
  Future<void> applyUpdateResponse({
    required String companyId,
    required TApi serverResponse,
  }) => throw UnsupportedError(
    '$runtimeType does not implement applyUpdateResponse — every CRUD '
    'entity must override this.',
  );

  /// Sync engine entry point for "the server accepted our `delete`."
  /// Concrete repos mark the local row as `is_deleted=true` so the list
  /// hides it immediately, without waiting for a pull-to-refresh.
  ///
  /// Settings-only entities that have no delete flow can leave this as
  /// the default — the dispatcher never calls it.
  Future<void> applyDeleteResponse({
    required String companyId,
    required String id,
  }) => throw UnsupportedError(
    '$runtimeType does not support delete — entity $entityTypeName is '
    'settings-only or read-only.',
  );

  /// Sync engine entry point for "the server accepted our `purge`."
  /// Concrete repos hard-delete the local row — purge is irreversible
  /// and the server has forgotten the entity, so the local copy should
  /// be gone too (not just flagged `is_deleted=true` the way
  /// [applyDeleteResponse] does).
  ///
  /// Entities that haven't wired purge can leave this as the default —
  /// the dispatcher only reaches here when an outbox row of kind
  /// [MutationKind.purge] exists, which their UI can't enqueue today.
  Future<void> applyPurgeResponse({
    required String companyId,
    required String id,
  }) => throw UnsupportedError(
    '$runtimeType does not support purge — entity $entityTypeName has '
    'not wired the purge flow.',
  );

  /// Hard-delete the local Drift row for [id] without enqueuing any server
  /// mutation. Called when a never-synced offline `create` is discarded from
  /// the outbox (see `SyncRepository.discardOutboxRow`): the `tmp_` row would
  /// otherwise linger forever as a ghost with no outbox row to ever sync it.
  ///
  /// Concrete CRUD repos override with the one-line DAO call (the same
  /// `deleteById` they already pass into [applyCreateResponseTemplate]).
  /// Settings-only / create-less entities (e.g. company) leave this as the
  /// default — they can never produce a `tmp_` ghost create, so the discard
  /// path never reaches here for them.
  Future<void> deleteLocalById({
    required String companyId,
    required String id,
  }) => throw UnsupportedError(
    '$runtimeType does not support deleteLocalById — entity $entityTypeName '
    'is settings-only or has no offline create flow.',
  );

  /// The entity's Drift DAO, used only by the generic [clearLocalDirty]
  /// reconciliation below. Entities whose DAO extends [BaseEntityDao]
  /// override this with their one-liner (`db.xDao`); the bespoke-DAO
  /// entities (bundled / settings lists whose DAO extends `DatabaseAccessor`
  /// directly — tax rates, gateways, payment terms, tokens, webhooks,
  /// schedules, designs, task statuses, expense categories, payment links,
  /// bank accounts/transactions, transaction rules) leave it null.
  ///
  /// Those entities therefore override [clearLocalDirty] themselves. They must:
  /// the "they're refreshed wholesale so a stale dirty flag is harmless"
  /// reasoning that used to live here was **false** — every one of them writes
  /// `is_dirty = true` on optimistic create/save AND refreshes through
  /// `upsertAllPreservingDirty`, which *skips dirty rows*. A row left dirty
  /// after the user discards its edit is skipped by every later bundle and
  /// paged refresh, so the abandoned value is shown as authoritative until the
  /// database is wiped.
  ///
  /// Additive — does not replace the per-entity [deleteLocalById] override.
  /// (The sibling gap — no optimistic `setArchived` / `markRestored` /
  /// `markDeletedDirty` for these entities — IS benign, because it sets no
  /// `is_dirty`; see the note on [archive].)
  @protected
  BaseEntityDao<dynamic, dynamic>? get localDao => null;

  /// Clear the local record's `is_dirty` flag — the discard-reconciliation
  /// hook (see `SyncRepository.discardOutboxRow`). No-op when the entity has
  /// no DAO (`localDao == null`). The SyncRepository gates the call on "no
  /// other active outbox row for this entity", so this never un-protects a
  /// still-queued edit.
  Future<void> clearLocalDirty({
    required String companyId,
    required String id,
  }) async => localDao?.clearDirtyById(companyId: companyId, id: id);

  /// Release record [id]'s flag for row [exceptRowId], which is landing with
  /// no record in its reply to write over it (a verb or archive the server
  /// answered with nothing) — unless something else still claims the flag
  /// ([isDirtyFlagClaimed], the rule the sync engine releases by when a row
  /// dies or is discarded). Released under a queued edit, the next `/refresh`
  /// delta, which reads the flag and nothing else, wrote the server's copy
  /// over the edit before it was sent.
  Future<void> releaseLocalDirty({
    required String companyId,
    required String id,
    required int exceptRowId,
  }) async {
    await releaseDirtyFlagUnlessClaimed(
      db,
      companyId: companyId,
      entityType: entityTypeName,
      entityId: id,
      exceptRowId: exceptRowId,
      clear: () => clearLocalDirty(companyId: companyId, id: id),
    );
  }

  /// Translate the requested UI [EntityState]s into server query params for
  /// the list endpoint, e.g. `{'status': 'archived,deleted'}`.
  ///
  /// Lifecycle (active/archived/deleted) is the Invoice Ninja **`status`**
  /// param (`QueryFilters::status` — `deleted_at` / `is_deleted`), inherited
  /// by every list entity. It is **not** `client_status` (that param is the
  /// per-entity *computed* business status: invoice unpaid/overdue, quote
  /// expired, payment completed, …). Sending lifecycle on `client_status`
  /// (the old behaviour) silently no-op'd archived/deleted views and
  /// collided with the quote/payment status filters.
  ///
  /// Empty or all-states → no constraint, which on the server means **every**
  /// lifecycle state comes back, not just active: `QueryFilters::status('')`
  /// returns the builder untouched. That is what makes `refreshAll`'s
  /// all-states sweep pull the archived/deleted tail into the local cache.
  /// (`status=active,archived,deleted` would be an equivalent no-op.)
  /// Concrete repos should not override this — with one exception:
  /// `DocumentRepository`, whose table has no `is_deleted` column for
  /// `archived` / `deleted` to read, always sends nothing.
  @protected
  Map<String, String> stateQueryParams(Set<EntityState> states) {
    if (states.isEmpty || states.containsAll(EntityState.values)) {
      return const {};
    }
    final names = states.map((s) => s.serverName).toList()..sort();
    return {'status': names.join(',')};
  }

  /// Watch a single row by a *real* (non-tmp) id, mapping Drift rows to the
  /// domain model. Concrete repos implement this with their DAO and the
  /// private `_fromRow` overlay that re-applies local-only flags like
  /// `is_dirty`. Called by [watch] and [watchByTempId].
  @protected
  Stream<TDomain?> watchByRealId({
    required String companyId,
    required String id,
  });

  /// Watch a single row by id. The id may be a tmp id; we transparently
  /// resolve through `id_remap` so an open detail screen survives the swap
  /// the sync engine makes after a successful create — even when the swap
  /// happens **while** the screen is open.
  ///
  /// Emissions are mirrored into [_lastSeen] so a later remount can seed its
  /// first frame via [peek]. Keyed by the REQUESTED id (tmp ids included), so
  /// `peek(id: x)` answers exactly `watch(id: x)` — the base class has no
  /// `idOf(TDomain)` to key on the object instead.
  Stream<TDomain?> watch({required String companyId, required String id}) {
    final inner = id.startsWith('tmp_')
        ? watchByTempId(companyId: companyId, tempId: id)
        : watchByRealId(companyId: companyId, id: id);
    return inner.map((v) => _remember(companyId, id, v));
  }

  /// Drift's `watchById(tempId)` goes blank when the sync engine deletes the
  /// tmp row mid-swap. To keep the detail screen alive, we listen to
  /// `id_remap` in parallel and re-subscribe to the new id when it lands.
  ///
  /// A listener that cancels while the first `resolveId` is still reading
  /// subscribes to nothing: `onListen` used to carry on after the await and
  /// open a row watch and a remap watch that `onCancel` had already run past,
  /// and nothing ever closed them. A throw there reaches the stream, not the
  /// zone.
  @protected
  Stream<TDomain?> watchByTempId({
    required String companyId,
    required String tempId,
  }) {
    final controller = StreamController<TDomain?>();
    StreamSubscription<TDomain?>? rowSub;
    StreamSubscription<String?>? remapSub;
    String? currentId;
    var cancelled = false;

    void subscribeToRow(String resolved) {
      if (cancelled || resolved == currentId) return;
      currentId = resolved;
      rowSub?.cancel();
      rowSub = watchByRealId(companyId: companyId, id: resolved).listen((
        value,
      ) async {
        // The swap deletes the tmp row and writes the real one and its
        // `id_remap` in one commit, but the two watches report in no set
        // order. Passing on the tmp row's "gone" before the remap watch moved
        // us made the open record flash "not found" right after a create
        // (Hillel, 2026-12-06). So a vanished tmp row asks the remap first.
        if (value == null && resolved == tempId) {
          final real = await resolveId(tempId);
          if (cancelled) return;
          if (real != tempId) {
            subscribeToRow(real);
            return;
          }
          // Still unmapped: a real deletion, or a create the server refused.
          if (currentId != tempId) return;
        }
        controller.add(value);
      }, onError: controller.addError);
    }

    controller.onListen = () async {
      try {
        final initial = await resolveId(tempId);
        if (cancelled) return;
        subscribeToRow(initial);
        remapSub = _idRemap
            .watchRealId(entityType: entityTypeName, tempId: tempId)
            .listen((realId) {
              if (realId != null) subscribeToRow(realId);
            }, onError: controller.addError);
      } catch (e, st) {
        if (!cancelled) controller.addError(e, st);
      }
    };
    controller.onCancel = () async {
      cancelled = true;
      await rowSub?.cancel();
      await remapSub?.cancel();
    };

    return controller.stream;
  }

  /// Pages a `/list` delta is followed for before it gives up without
  /// moving the cursor — 1 000 changed rows at the default page size.
  static const int _kMaxDeltaPages = 20;

  /// Whether writing [updatedAt] would move the stored cursor backwards.
  Future<bool> _wouldMoveCursorBack(String companyId, int updatedAt) async {
    final stored = await _syncState.read(
      companyId: companyId,
      entityType: entityTypeName,
    );
    final at = stored.updatedAt;
    return at != null && updatedAt < at;
  }

  /// Advance the keyset cursor after upserting a page.
  Future<void> advanceCursor({
    required String companyId,
    required int updatedAt,
    required String id,
    bool wasFullSync = false,
  }) {
    return _syncState.writeCursor(
      companyId: companyId,
      entityType: entityTypeName,
      updatedAt: updatedAt,
      id: id,
      now: _now().millisecondsSinceEpoch,
      wasFullSync: wasFullSync,
    );
  }

  /// Whether a just-fetched page implies more rows are reachable.
  ///
  /// Read by [ensurePageLoadedTemplate], which every paginated repo's
  /// `ensurePageLoaded` delegates to, so the rule lives in one place.
  ///
  /// [cursorApplied] must mean a REAL watermark went out on the request, not
  /// merely that a cursor object was read: `SyncStateDao.read` returns an
  /// empty `SyncCursor` (never null) when nothing is stored, and the request
  /// then sends `sinceUpdatedAt: null` — so a cold first load is unnarrowed and
  /// must conclude normally. Pass `cursor?.isEmpty == false`.
  ///
  /// The subtlety is the keyset cursor. A page-1 fetch that applied it returned
  /// only the `updated_at >= W` **delta**, not a true first page — so a short
  /// (or empty) result means "the delta window is exhausted", NOT "end of
  /// list". Concluding `false` there latched `hasMore = false`, which
  /// hard-gates `loadMore()`, so every warm-session filter/sort change capped
  /// the list at one page while rows 51+ sat unreachable in the local cache.
  /// Defer the decision to the next page, which drops the cursor (`page > 1`)
  /// and reads true offset rows. A cold page 1 (no cursor) concludes normally
  /// from the row count.
  @protected
  @visibleForTesting
  bool hasMoreAfterPage({
    required int rowCount,
    required bool cursorApplied,
    required int pageSize,
  }) {
    if (cursorApplied) return true;
    return rowCount >= pageSize;
  }

  /// Whether this fetch is a NARROWED VIEW of the entity — a slice — rather
  /// than a canonical page of the whole list.
  ///
  /// One predicate, two consumers, so the cursor READ gate and the cursor
  /// ADVANCE gate can never disagree again (they did: the read gate ignored
  /// `extraFilters` / `states` while the advance gate honoured both, which is
  /// app#32):
  ///
  ///  * **READ** ([shouldReadCursor]) — a narrowed page-1 fetch must NOT apply
  ///    the `updated_at >=` keyset cursor. The server ANDs the watermark onto
  ///    the filter, so a cursor'd filtered fetch returns only rows in the slice
  ///    that changed since the last sync and silently misses older,
  ///    not-recently-edited matches. Worse, after a full resync the watermark
  ///    is ~now, so a filtered page 1 comes back empty and the list renders a
  ///    false "No records found". This is verbatim the reasoning the SEARCH
  ///    gate has always had — it applies to any filter.
  ///  * **ADVANCE** ([shouldAdvanceCursor]) — a narrowed page's `data.last` is
  ///    a high-water mark for that SLICE, not for the entity.
  ///    `SyncStateDao.writeCursor` is last-write-wins with no max guard, so
  ///    advancing from it walks the shared watermark past rows the filter
  ///    excluded, and the next unfiltered delta never fetches them.
  ///
  /// The narrowing dimensions:
  ///
  ///  * **parent scope** (a client's Invoices tab, a bank account's
  ///    Transactions tab).
  ///  * **an active search**.
  ///  * **any user filter** with a non-empty value set in `extraFilters`.
  ///  * **a `states` set that narrows away from the list's baseline.** Two
  ///    shapes are baselines and are NOT narrowing: the default `{active}`
  ///    (whose delta goes out with no state filter at all, so a record that
  ///    was archived or deleted since the watermark still comes back —
  ///    invoiceninja/app#208), and any set [stateQueryParams] sends nothing
  ///    for (empty, or all of `EntityState.values` — the widest possible
  ///    fetch, which is what `refreshAll` sends). Anything in between, e.g.
  ///    `{archived}` from the status chip, is a slice.
  ///
  /// `staticFilters` is deliberately NOT considered: those are per-repo
  /// constants, and the ones that do narrow the row set (e.g. `active_banks` on
  /// bank transactions) are constant for that repo's list, so they can't skew
  /// the watermark relative to its own baseline.
  @protected
  @visibleForTesting
  bool isNarrowedFetch({
    required bool hasParentScope,
    required bool isSearchScoped,
    required Set<EntityState> states,
    required Map<String, Set<String>> extraFilters,
  }) {
    if (hasParentScope || isSearchScoped) return true;
    if (extraFilters.values.any((v) => v.isNotEmpty)) return true;
    if (stateQueryParams(states).isEmpty) return false;
    return !(states.length == 1 && states.contains(EntityState.active));
  }

  /// Whether this fetch may APPLY the shared `(companyId, entityType)` keyset
  /// cursor. Page 1 of an un-narrowed fetch only — see [isNarrowedFetch] for
  /// why, and note the `page > 1` exclusion: the server applies the cursor as a
  /// plain `updated_at >=` WHERE filter on top of offset paging (default order
  /// `id DESC` — see CLAUDE.md § Sync), so letting it leak into page >= 2 turns
  /// "browse the full list" into "browse only recently-changed rows" — page 2
  /// is mostly the same ~50 rows page 1 already returned → near-empty →
  /// `hasMore = false`. That silently capped pagination, search, and even a
  /// forced full resync at roughly one page for any organically-grown account.
  ///
  /// Pure, so it unit-tests against [shouldAdvanceCursor] for symmetry;
  /// [readCursorIfEligible] is the form repos actually call.
  @protected
  @visibleForTesting
  bool shouldReadCursor({
    required bool ignoreCursor,
    required int page,
    required bool hasParentScope,
    required bool isSearchScoped,
    required Set<EntityState> states,
    required Map<String, Set<String>> extraFilters,
  }) {
    if (ignoreCursor || page > 1) return false;
    return !isNarrowedFetch(
      hasParentScope: hasParentScope,
      isSearchScoped: isSearchScoped,
      states: states,
      extraFilters: extraFilters,
    );
  }

  /// Read the shared keyset cursor when this fetch is entitled to it, else
  /// null. The single call [ensurePageLoadedTemplate] makes, so the gate
  /// expression exists in exactly one place.
  ///
  /// Pass the `extraFilters` map **after** [resolveRelativeFilterTokens], the
  /// same one handed to [shouldAdvanceCursor].
  @protected
  Future<SyncCursor?> readCursorIfEligible({
    required String companyId,
    required bool ignoreCursor,
    required int page,
    required bool hasParentScope,
    required bool isSearchScoped,
    required Set<EntityState> states,
    required Map<String, Set<String>> extraFilters,
  }) async {
    if (!shouldReadCursor(
      ignoreCursor: ignoreCursor,
      page: page,
      hasParentScope: hasParentScope,
      isSearchScoped: isSearchScoped,
      states: states,
      extraFilters: extraFilters,
    )) {
      return null;
    }
    return _syncState.read(companyId: companyId, entityType: entityTypeName);
  }

  /// Whether this page's `data.last` may advance the shared
  /// `(companyId, entityType)` keyset cursor.
  ///
  /// Only an UNSCOPED, UNFILTERED page 1 may — see [isNarrowedFetch], which
  /// this shares with the cursor READ gate. The `page != 1` exclusion is its
  /// own: under `id DESC` deeper pages carry OLDER rows, so last-write-wins
  /// would walk the watermark backwards.
  @protected
  @visibleForTesting
  bool shouldAdvanceCursor({
    required int page,
    required bool hasParentScope,
    required bool isSearchScoped,
    required Set<EntityState> states,
    required Map<String, Set<String>> extraFilters,
  }) {
    if (page != 1) return false;
    return !isNarrowedFetch(
      hasParentScope: hasParentScope,
      isSearchScoped: isSearchScoped,
      states: states,
      extraFilters: extraFilters,
    );
  }

  /// The parent-scope filter keys — the same ones [ensurePageLoadedTemplate]
  /// keeps off the sync cursor.
  static const List<String> _parentScopeKeys = [
    'client_id',
    'client_ids',
    'vendor_id',
    'bank_integration_ids',
    'project_id',
    'project_ids',
    'project_tasks',
  ];

  /// True when some parent scope names only local `tmp_` records. Every value
  /// has to be local: a set mixing a real id with a local one still has
  /// server rows to fetch.
  static bool _scopedToUnsyncedParent(Map<String, Set<String>> extraFilters) {
    for (final key in _parentScopeKeys) {
      final values = extraFilters[key];
      if (values == null || values.isEmpty) continue;
      if (values.every((v) => v.startsWith('tmp_'))) return true;
    }
    return false;
  }

  /// Shared shape for `ensurePageLoaded` across every paginated repo (CRUD
  /// + bundled). Encodes the contract every list-fetching repo has shared
  /// independently:
  ///   1. Read cursor (or skip when `ignoreCursor`).
  ///   2. Merge `stateQueryParams(states)` (every state when the cursor is
  ///      applied) + per-call [staticFilters] + the
  ///      open-ended [extraFilters] map (each set comma-joined, keys sorted
  ///      deterministically) into a flat `Map<String, String>`.
  ///   3. Call [listCall] with cursor + filters.
  ///   4. The company switched while the page was in flight → throw
  ///      [CompanySwitchedException], before anything reads the page — an
  ///      empty page from the other company's token is not "end of list".
  ///   5. Empty page → return false (no more rows).
  ///   6. Upsert via [upsert] with `{id → companion}` projected via [idOf] +
  ///      [toCompanion].
  ///   7. Advance the cursor when the server returned a non-null
  ///      `(cursorUpdatedAt, cursorId)` — never as a full sync, whatever
  ///      `ignoreCursor` says. `refreshAllTemplate` stamps that once, after a
  ///      full sweep has actually finished (`SyncStateDao.markFullSync`).
  ///   8. Return `apiRows.length >= pageSize` — more pages remain when the
  ///      server filled the page.
  ///
  /// [listCall] accepts the typed `*Api.list` tear-off directly (the
  /// signature matches `BaseEntityApi.list`). [itemsOf] projects the inner
  /// array out of the `*ListApi` wrapper (typically `(l) => l.data`). The
  /// extra `TList` generic lets call sites pass `api.list` without a
  /// wrapping closure.
  @protected
  Future<bool> ensurePageLoadedTemplate<TList, TItem, TCompanion>({
    required String companyId,
    required int page,
    required int pageSize,
    String? search,
    Set<EntityState> states = const {EntityState.active},
    Map<String, Set<String>> extraFilters = const {},
    Map<String, String> staticFilters = const {},
    bool ignoreCursor = false,
    bool excludeDeletedClients = false,
    bool phraseOnWire = false,
    required Future<({TList data, int? cursorUpdatedAt, String? cursorId})>
    Function({
      required int page,
      int perPage,
      String? search,
      int? sinceUpdatedAt,
      String? sinceId,
      Map<String, String> filters,
    })
    listCall,
    required List<TItem> Function(TList) itemsOf,
    required String Function(TItem) idOf,
    required TCompanion Function(TItem) toCompanion,
    required Future<void> Function(Map<String, TCompanion> byId) upsert,
  }) async {
    // Rolling `rel:` tokens must be resolved to absolute values before
    // they hit the wire — the server never sees a relative token. Several
    // clients travel as `client_ids` (see `clientScopeForWire`); the scope
    // checks below read both names.
    final resolvedExtra = clientScopeForWire(
      resolveRelativeFilterTokens(extraFilters, now: now()),
    );
    // A fetch scoped to a parent record — an embedded detail tab, or a
    // standalone list the user has filtered to one parent — is a filtered VIEW,
    // not a canonical full-entity sync. Two distinct scope checks below:
    //
    //  * `hasClientScope` (client only) gates the `without_deleted_clients`
    //    suppression so a deleted client's own detail tabs still fetch (React
    //    parity). Client-specific, so it stays narrow.
    //
    //  * `hasParentScope` (client OR vendor OR bank-integration OR project)
    //    gates the shared `(companyId, entityType)` keyset cursor — neither
    //    read nor advanced for a scoped fetch. The scoped page's `data.last` is
    //    not a valid global high-water mark: reading it would make the scoped
    //    list under-fetch, and advancing it would corrupt the *unscoped* list's
    //    delta sync (e.g. opening a client's Invoices tab or a bank account's
    //    Transactions tab skipping the standalone list forward). A scoped fetch
    //    offset-paginates its narrowed view from page 1 instead.
    //
    //    `project_id` used to be deliberately absent, on the grounds that
    //    project-embedded lists scoped only the LOCAL watch and never the
    //    fetch. That stopped being true: Invoices, Expenses and Tasks each
    //    send project scope on the wire now, under the three different names
    //    their own `*Filters.php` accepts (`InvoiceFilters::project_id`,
    //    `ExpenseFilters::project_ids`, `TaskFilters::project_tasks`). Quotes
    //    still don't, because `QuoteFilters.php` has no project method.
    //
    //    **The enumeration is belt-and-braces, not the guarantee.** What
    //    actually keeps a scoped fetch off the cursor is `isNarrowedFetch`'s
    //    `extraFilters` arm, which is true for ANY non-empty filter — so
    //    adding the three keys here changes no behaviour. Don't read this list
    //    as a contract every call site owes you; a new scope param is safe the
    //    moment it lands in `extraFilters`.
    //    It is written out anyway because DIVERGENCE between this gate and
    //    `isNarrowedFetch` is precisely what app#32 was — the two
    //    disagreed, and a stale enumeration is how they start to.
    final hasClientScope =
        resolvedExtra.containsKey('client_id') ||
        resolvedExtra.containsKey('client_ids');
    final hasParentScope =
        hasClientScope ||
        resolvedExtra.containsKey('vendor_id') ||
        resolvedExtra.containsKey('bank_integration_ids') ||
        resolvedExtra.containsKey('project_id') ||
        resolvedExtra.containsKey('project_ids') ||
        resolvedExtra.containsKey('project_tasks');

    // A list scoped to a parent the server has never seen — the Invoices tab
    // of a client created offline — has nothing to fetch: no server record can
    // point at a `tmp_` id. Asking anyway is a guaranteed error (the id does
    // not decode), which the tab then shows as "Failed to load" over what is
    // simply an empty list.
    if (_scopedToUnsyncedParent(resolvedExtra)) return false;

    // The cursor is a PAGE-1, UNSCOPED, UN-NARROWED delta probe only — see
    // `isNarrowedFetch` / `shouldReadCursor` for the full rationale, shared
    // with the ADVANCE gate below so the two can't disagree.
    final isSearchScoped = search != null && search.isNotEmpty;
    final cursor = await readCursorIfEligible(
      companyId: companyId,
      ignoreCursor: ignoreCursor,
      page: page,
      hasParentScope: hasParentScope,
      isSearchScoped: isSearchScoped,
      states: states,
      extraFilters: resolvedExtra,
    );

    // A delta asks for every state. The cursor is read only for the `{active}`
    // baseline (or no state filter at all), and an `{active}` delta cannot
    // return a record that LEFT the active set since the watermark: an invoice
    // paid and auto-archived on the server stayed Sent / Past Due here, in
    // Unpaid and in Outstanding, for good (invoiceninja/app#208). Drift applies
    // the list's own state predicate, so the archived row lands and drops out.
    final isDelta = cursor?.updatedAt != null;
    final wireStates = isDelta ? EntityState.values.toSet() : states;
    final filters = <String, String>{
      ...stateQueryParams(wireStates),
      ...staticFilters,
      if (excludeDeletedClients && !hasClientScope)
        'without_deleted_clients': 'true',
      for (final entry in resolvedExtra.entries)
        if (entry.value.isNotEmpty)
          entry.key: (entry.value.toList()..sort()).join(','),
    };

    // A search whose answer this session already put in Drift asks nothing:
    // a term paged to the end that the search's words contain, or this very
    // page of the same wire term (docs/local-search-matching.md § A search
    // the cache already holds in full makes no request).
    final wireTerm = wireSearchTerm(search, phraseOnWire: phraseOnWire);
    final memoScope = isSearchScoped
        ? _searchMemoScope(companyId, pageSize, filters)
        : null;
    if (memoScope != null) {
      final known = searchFetchMemo.answer(
        scope: memoScope,
        generation: db.dataGeneration,
        search: search!,
        wireTerm: wireTerm!,
        page: page,
      );
      if (known != null) return known;
    }
    // Taken before the request: a wipe while it is in flight makes the
    // answer describe rows that are gone.
    final generation = db.dataGeneration;
    void remember(bool hasMore) {
      if (memoScope == null) return;
      searchFetchMemo.record(
        scope: memoScope,
        generation: generation,
        wireTerm: wireTerm!,
        serverSplits: serverSplitsSearchWords,
        page: page,
        hasMore: hasMore,
      );
    }

    final result = await listCall(
      page: page,
      perPage: pageSize,
      search: wireTerm,
      sinceUpdatedAt: cursor?.updatedAt,
      sinceId: cursor?.id,
      filters: filters,
    );

    // The company switched while this page was in flight, so the page came
    // back under a DIFFERENT company's token and stamping its rows with our
    // `companyId` would file one workspace's records under another. Abandon
    // the page, leave the cursor alone.
    //
    // A throw, not a return value. This method's bool is `hasMore`, and
    // neither answer is safe: `false` latches a list at its current page
    // forever, while `true` makes `refreshAll`'s `while (hasMore)` loop spin
    // through its 1000-page cap re-fetching pages it will keep discarding.
    // `CompanySwitchedException` ends the loop and leaves `hasMore` untouched
    // in the list VM, which catches it and stays armed for the next attempt.
    //
    // Checked BEFORE the empty-page return, because an empty page is an
    // answer too. The other company's empty page 3 reads as "end of list",
    // and a full sweep that reaches the end prunes what it never saw — so a
    // switch during a Sync's Documents step deleted the first company's
    // cached files, and stamped a full sync it never finished.
    if (!companyStillActive(companyId)) {
      throw CompanySwitchedException(
        expected: companyId,
        active: activeCompanyId?.call(),
        entityType: entityTypeName,
      );
    }

    final apiRows = itemsOf(result.data);
    if (apiRows.isEmpty) {
      final hasMore = hasMoreAfterPage(
        rowCount: 0,
        cursorApplied: cursor?.isEmpty == false,
        pageSize: pageSize,
      );
      remember(hasMore);
      return hasMore;
    }

    // Server-refresh: skip ids whose existing local row has is_dirty=true,
    // so a paged refresh doesn't clobber the user's pending offline edit.
    final spanArgs = {'entity': entityTypeName, 'rows': apiRows.length};
    final byId = traceSync(
      'page.map',
      () => {for (final a in apiRows) idOf(a): toCompanion(a)},
      args: spanArgs,
    );
    await traceAsync('page.write', () => upsert(byId), args: spanArgs);

    // A delta is paged to its end. The server orders it `id DESC` like any
    // list, so one page held only the fifty newest ids that changed: an older
    // invoice archived since the watermark sat on delta page 2, and the cursor
    // then moved past it (invoiceninja/app#208). Every delta row is changed
    // since `W`, so whichever page's `data.last` the cursor takes, it is never
    // older than `W` and never past a row the drain did not see. Capped: a
    // delta still full at [_kMaxDeltaPages] leaves the cursor where it was, and
    // the next delta (or pull-to-refresh) asks again.
    var deltaDrained = true;
    var markUpdatedAt = result.cursorUpdatedAt;
    var markId = result.cursorId;
    if (isDelta && apiRows.length >= pageSize) {
      deltaDrained = false;
      for (var p = 2; p <= _kMaxDeltaPages; p++) {
        final next = await listCall(
          page: p,
          perPage: pageSize,
          sinceUpdatedAt: cursor!.updatedAt,
          sinceId: cursor.id,
          filters: filters,
        );
        if (!companyStillActive(companyId)) {
          throw CompanySwitchedException(
            expected: companyId,
            active: activeCompanyId?.call(),
            entityType: entityTypeName,
          );
        }
        final rows = itemsOf(next.data);
        if (rows.isNotEmpty) {
          await upsert({for (final a in rows) idOf(a): toCompanion(a)});
          final at = next.cursorUpdatedAt;
          if (at != null &&
              next.cursorId != null &&
              (markUpdatedAt == null || at > markUpdatedAt)) {
            markUpdatedAt = at;
            markId = next.cursorId;
          }
        }
        if (rows.length < pageSize) {
          deltaDrained = true;
          break;
        }
      }
    }

    // Only an unscoped, un-narrowed page 1 may move the global watermark —
    // same `isNarrowedFetch` predicate the cursor READ above is gated on.
    // Three more conditions, all invoiceninja/app#208:
    //  * a deliberate first page (`ignoreCursor`) that still carried a state
    //    filter never moves it. `{active}` saw none of the records archived or
    //    deleted since the watermark, and moving past them means no later
    //    delta asks again. A cold page 1 (no cursor stored) still seeds one —
    //    its `data.last` is the oldest id of the newest fifty, so the seed is
    //    usually wide, not ahead. Known residue: a Sync that reset the cursor
    //    and then failed leaves Drift's stale rows behind a filtered seed.
    //  * a delta that hit the page cap never moves it (above).
    //  * a page that is not a delta only ever moves it FORWARD. Its `data.last`
    //    is the fiftieth-newest id's `updated_at`, which can be months older
    //    than the stored watermark; pull-to-refresh (page 1 ignores the cursor)
    //    used to drag it back there and widen every later delta.
    final wireFiltersStates = stateQueryParams(wireStates).isNotEmpty;
    if (shouldAdvanceCursor(
          page: page,
          hasParentScope: hasParentScope,
          isSearchScoped: isSearchScoped,
          states: states,
          extraFilters: resolvedExtra,
        ) &&
        !(ignoreCursor && wireFiltersStates) &&
        deltaDrained &&
        markUpdatedAt != null &&
        markId != null &&
        (isDelta || !await _wouldMoveCursorBack(companyId, markUpdatedAt))) {
      await advanceCursor(
        companyId: companyId,
        updatedAt: markUpdatedAt,
        id: markId,
        // Never from here. This used to be `wasFullSync: ignoreCursor`, but
        // `ignoreCursor` means "do not read the cursor" — true for page 1 of a
        // real full sync, and equally true of every page of a deliberately
        // single-page sweep (the dashboard's Billing Pipeline `All` tab, a
        // saved-view apply), which then stamped `last_full_sync_at` from fifty
        // rows. `refreshAllTemplate` marks it once, when a sweep has actually
        // walked to the end — see `SyncStateDao.markFullSync`.
        wasFullSync: false,
      );
    }

    // A page-1 fetch that applied the keyset cursor returned only the
    // `updated_at >= W` DELTA (rows changed since the last sync), not a true
    // first page — so a partial result means "the delta window is exhausted",
    // NOT "end of list". Latching hasMore=false here permanently capped
    // warm-session lists at one page: rows 51+ sit in the local cache but the
    // Drift watch window (`LIMIT pageSize * loadedPages`) never widens because
    // loadMore() is hard-gated on hasMore. Defer the has-more decision to the
    // next page, which drops the cursor (see the `page > 1` guard above) and
    // reads true offset rows. A cold page 1 (no cursor) still concludes
    // normally from the row count.
    final hasMore = hasMoreAfterPage(
      rowCount: apiRows.length,
      cursorApplied: cursor?.isEmpty == false,
      pageSize: pageSize,
    );
    remember(hasMore);
    return hasMore;
  }

  /// The [SearchFetchMemo] scope of a search-scoped fetch: the company, the
  /// page size (page numbers mean nothing across sizes) and every filter that
  /// went on the wire, keys sorted, so a status tab or a parent scope never
  /// borrows another view's answer.
  static String _searchMemoScope(
    String companyId,
    int pageSize,
    Map<String, String> filters,
  ) {
    final keys = filters.keys.toList()..sort();
    return [
      companyId,
      '$pageSize',
      for (final k in keys) '$k=${filters[k]}',
    ].join('\u0000');
  }

  /// Shared shape for `refreshAll` across every paginated repo: walk the whole
  /// entity from page 1 with every lifecycle state included, so the archived
  /// and deleted tail lands in Drift too.
  ///
  /// Page 1 never reads the keyset cursor, full or not. Pages after the first
  /// never apply it either (see [shouldReadCursor]), so the sweep downloads
  /// every page anyway — and a delta page 1 left the NEWEST fifty rows the one
  /// slice it did not re-read: pull-to-refresh walked the whole table except
  /// the invoices most likely to have just been paid and archived
  /// (invoiceninja/app#208). [full] adds the cursor reset before the sweep and
  /// the `last_full_sync_at` stamp after it.
  ///
  /// [maxPages] is a safety cap, not a tuning knob — it exists so a server
  /// that keeps answering `hasMore` can't spin forever. It is a parameter
  /// because the right ceiling is per-entity: bounded reference tables
  /// (gateways, task statuses, expense categories) cap at 100, the browsable
  /// entities at 1000 (50 rows x 1000 = 50 000 records), and bank transactions
  /// at 200. Those values used to live in 28 hand-copied loop bodies, where the
  /// split had drifted into 100 for 13 repos, 1000 for 14 and 200 for one, with
  /// a rationale recorded for only three of them.
  ///
  /// [fetchPage] is the repo's own `ensurePageLoaded`, passed as a tear-off.
  /// The base can't call it directly — each repo declares its own signature,
  /// and `group_setting`'s takes no `extraFilters`.
  ///
  /// Returns whether the sweep walked to the end of the server's list rather
  /// than stopping at the [maxPages] cap. A repo that prunes local rows the
  /// server no longer has (Documents — a hard delete leaves no tombstone) may
  /// do so only after a `full` sweep that returned `true`; every other caller
  /// ignores it.
  @protected
  Future<bool> refreshAllTemplate({
    required String companyId,
    required bool full,
    required Future<bool> Function({
      required String companyId,
      required int page,
      required Set<EntityState> states,
      required bool ignoreCursor,
    })
    fetchPage,
    int maxPages = 1000,
  }) async {
    // A refresh is the user (or a Sync) asking the server again — a search
    // typed after it must not be answered by what an earlier one fetched.
    searchFetchMemo.clear();
    if (full) {
      await db.syncStateDao.reset(
        companyId: companyId,
        entityType: entityTypeName,
      );
    }
    var page = 1;
    var hasMore = true;
    // Whether the loop ran out of pages rather than out of patience. The
    // `maxPages` cap `break`s with `hasMore` still true, and a sweep that stopped
    // there has NOT seen every row.
    var walkedToTheEnd = true;
    final allStates = EntityState.values.toSet();
    while (hasMore) {
      hasMore = await fetchPage(
        companyId: companyId,
        page: page,
        states: allStates,
        ignoreCursor: page == 1,
      );
      page++;
      if (page > maxPages) {
        // Names the entity explicitly: this logger is the base class's, so
        // every repo's cap warning now shares one `loggerName` and the
        // per-repo loggers that used to identify it are gone.
        _log.warning(
          'refreshAll hit the $maxPages page safety cap for $entityTypeName '
          'in company $companyId — cursor will resume on the next sync '
          'trigger.',
        );
        walkedToTheEnd = false;
        break;
      }
    }
    // Stamped here, once, and only for a full sweep that actually finished: the
    // column reads "when did this entity last have every row". Three ways not to
    // qualify, and all three matter — a partial (delta) sweep, a sweep that hit
    // the `maxPages` cap (which `break`s with `hasMore` still true), and a sweep
    // that threw (`CompanySwitchedException`), which never reaches this line.
    if (full && walkedToTheEnd) {
      await db.syncStateDao.markFullSync(
        companyId: companyId,
        entityType: entityTypeName,
        now: DateTime.now().millisecondsSinceEpoch,
      );
    }
    return walkedToTheEnd;
  }

  /// Merge a server-confirmed document into the entity's `documents` column.
  ///
  /// Replaces the entry with the same id, or appends when it is new. Shared by
  /// the fourteen document-bearing repos, which each carried a byte-identical
  /// copy differing only in the Drift lambda variable.
  ///
  /// [readDocuments] returns `null` when the row isn't cached locally, which
  /// skips the write. That is a write-AVOIDANCE shortcut, not a correctness
  /// guard: [writeDocuments] issues an `UPDATE ... WHERE id = ?`, so on a
  /// missing row it would match nothing and change nothing either way. Callers
  /// supply the closure because the row type is per-entity.
  @protected
  Future<void> applyDocumentChangedTemplate({
    required DocumentApi document,
    required Future<List<DocumentApi>?> Function() readDocuments,
    required Future<void> Function(String encodedJson) writeDocuments,
  }) async {
    final current = await readDocuments();
    if (current == null) return;
    final next = [
      for (final d in current)
        if (d.id == document.id) document else d,
    ];
    if (!current.any((d) => d.id == document.id)) {
      next.add(document);
    }
    await writeDocuments(jsonEncode(next.map((d) => d.toJson()).toList()));
  }

  /// Drop a document from the entity's `documents` column.
  ///
  /// Sibling of [applyDocumentChangedTemplate]; same [readDocuments] contract.
  /// The unchanged-length early return is likewise write-avoidance — re-encoding
  /// an unchanged list would store the identical bytes.
  @protected
  Future<void> applyDocumentDeletedTemplate({
    required String documentId,
    required Future<List<DocumentApi>?> Function() readDocuments,
    required Future<void> Function(String encodedJson) writeDocuments,
  }) async {
    final current = await readDocuments();
    if (current == null) return;
    final next = current.where((d) => d.id != documentId).toList();
    if (next.length == current.length) return;
    await writeDocuments(jsonEncode(next.map((d) => d.toJson()).toList()));
  }

  /// Lazily hydrate a single referenced row into Drift on a cache miss —
  /// e.g. a `*NameLabel` watch yielded null because the vendor an expense
  /// references isn't on the prefetched first page. Network-fetch by id
  /// via [fetch] (`api.get`), then upsert via the **same** projection the
  /// repo's `ensurePageLoaded` uses ([idOf] + [toCompanion] + [upsert]).
  ///
  /// Safe to call from many rows / every rebuild: short-circuits when the
  /// row is already cached, coalesces concurrent calls for the same id,
  /// stores the ids asked for in the same frame in one write (see
  /// [ensureLoadedBatchSize]), skips empty / `tmp_` (local-only) ids, and
  /// negative-caches ids the
  /// server reports as gone (`NotFoundException` / 404) so a deleted/unknown
  /// reference doesn't hammer the network. A *transient* failure
  /// (network down, 5xx, rate-limit, stale 401) is NOT negative-cached — the
  /// id stays eligible so the next rebuild retries once connectivity
  /// recovers, instead of showing a raw id for the rest of the session. This
  /// is a read-only hydrate — no outbox / `is_dirty` semantics.
  ///
  /// Returns what happened as an [EnsureLoadedOutcome], so a detail screen can
  /// tell "the server has no such record" from "the server could not be
  /// reached". Every `ensureLoaded` wrapper is still declared `Future<void>`
  /// and most callers ignore the value.
  @protected
  Future<EnsureLoadedOutcome> ensureLoadedTemplate<TItem, TCompanion>({
    required String companyId,
    required String id,
    required Future<TItem> Function(String id) fetch,
    required String Function(TItem) idOf,
    required TCompanion Function(TItem) toCompanion,
    required Future<void> Function(Map<String, TCompanion> byId) upsert,
  }) {
    final cacheKey = '$companyId/$id';
    if (id.isEmpty || id.startsWith('tmp_')) {
      return Future<EnsureLoadedOutcome>.value(EnsureLoadedOutcome.skipped);
    }
    if (_ensureMissing.contains(cacheKey)) {
      return Future<EnsureLoadedOutcome>.value(EnsureLoadedOutcome.missing);
    }
    final inFlight = _ensureInFlight[cacheKey];
    if (inFlight != null) return inFlight;

    var batch = _ensureBatches[companyId];
    if (batch == null) {
      final opened = _EnsureBatch(
        (byId) => upsert(Map<String, TCompanion>.from(byId)),
      );
      batch = _ensureBatches[companyId] = opened;
      // Every row a frame mounts asks from inside that frame's build, so one
      // microtask later the batch holds all of them.
      scheduleMicrotask(() {
        if (identical(_ensureBatches[companyId], opened)) {
          _ensureBatches.remove(companyId);
        }
        unawaited(_flushEnsureBatch(companyId, opened));
      });
    }
    final request = _EnsureRequestOf<TItem, TCompanion>(
      id: id,
      fetch: fetch,
      idOf: idOf,
      toCompanion: toCompanion,
    );
    batch.requests.add(request);
    final outcome = request.outcome;
    _ensureInFlight[cacheKey] = outcome;
    // `remove` returns the in-flight future itself; awaiting it here would
    // deadlock, so explicitly mark it unawaited.
    unawaited(
      outcome.whenComplete(() => unawaited(_ensureInFlight.remove(cacheKey))),
    );
    return outcome;
  }

  /// Most ids one [ensureLoadedTemplate] write holds. A bigger batch is split,
  /// each slice fetched and stored in turn, which also caps how many of its
  /// requests are on the wire at once.
  ///
  /// An invoice list page mounts a client-name label per row, and each asks
  /// for its client. Stored one by one, fifty uncached clients were fifty
  /// commits, each re-running every query on `clients` and — through their
  /// client-name subqueries — every invoice list as well.
  @visibleForTesting
  static const int ensureLoadedBatchSize = 50;

  /// How long a batch's write waits for its slowest request. What has arrived
  /// by then is stored and the rest follows as it lands: a hung request used
  /// to delay only its own name, and must not start delaying the others' in
  /// its slice. A later slice of the batch does wait for it — slices are
  /// taken in turn ([_flushEnsureBatch]), which caps the requests in flight.
  @visibleForTesting
  static const Duration ensureLoadedWriteDeadline = Duration(milliseconds: 400);

  /// The [ensureLoadedTemplate] calls not yet flushed, by company. The company
  /// is the key for the same reason it is in [_ensureMissing]'s.
  final Map<String, _EnsureBatch> _ensureBatches = {};

  Future<void> _flushEnsureBatch(String companyId, _EnsureBatch batch) async {
    final requests = batch.requests;
    try {
      for (var i = 0; i < requests.length; i += ensureLoadedBatchSize) {
        final end = i + ensureLoadedBatchSize;
        await _ensureSlice(
          companyId,
          batch.upsert,
          requests.sublist(i, end > requests.length ? requests.length : end),
        );
      }
    } catch (e, st) {
      _log.warning('ensureLoaded: a $entityTypeName batch failed', e, st);
    } finally {
      // Nothing may wait forever; a request already answered keeps its answer.
      for (final request in requests) {
        request.finish(EnsureLoadedOutcome.failed);
      }
    }
  }

  /// One slice of a batch: which ids are cached, then the rest fetched — one
  /// request each, since no list route takes several ids (docs/sync.md § Ids
  /// asked for together are stored in one write) — and stored in as few
  /// writes as [ensureLoadedWriteDeadline] allows, usually one.
  Future<void> _ensureSlice(
    String companyId,
    Future<void> Function(Map<String, Object?> byId) upsert,
    List<_EnsureRequest> slice,
  ) async {
    final uncached = <_EnsureRequest>[];
    await Future.wait([
      for (final request in slice)
        () async {
          try {
            final cached = await watch(
              companyId: companyId,
              id: request.id,
            ).first;
            if (cached != null) {
              request.finish(EnsureLoadedOutcome.cached);
            } else {
              uncached.add(request);
            }
          } catch (_) {
            request.finish(EnsureLoadedOutcome.failed);
          }
        }(),
    ]);
    if (uncached.isEmpty) return;

    final arrived = <_EnsureFetched>[];
    var outstanding = uncached.length;
    var deadlinePassed = false;
    Completer<void>? wake;
    void wakeIfDue() {
      final w = wake;
      if (w == null || w.isCompleted) return;
      if (outstanding == 0 || (deadlinePassed && arrived.isNotEmpty)) {
        w.complete();
      }
    }

    for (final request in uncached) {
      unawaited(
        _ensureFetch(companyId, request).then((fetched) {
          outstanding--;
          if (fetched != null) arrived.add(fetched);
          wakeIfDue();
        }),
      );
    }
    while (true) {
      if (outstanding > 0) {
        final waiting = wake = Completer<void>();
        deadlinePassed = false;
        // One request out is simply awaited: there is no one to hold back.
        final timer = outstanding > 1 || arrived.isNotEmpty
            ? Timer(ensureLoadedWriteDeadline, () {
                deadlinePassed = true;
                wakeIfDue();
              })
            : null;
        await waiting.future;
        timer?.cancel();
      }
      final ready = List.of(arrived);
      arrived.clear();
      await _ensureWrite(companyId, upsert, ready);
      if (outstanding == 0 && arrived.isEmpty) return;
    }
  }

  /// [request]'s record, mapped for the write, or null when it has already
  /// been answered with what the server said instead.
  Future<_EnsureFetched?> _ensureFetch(
    String companyId,
    _EnsureRequest request,
  ) async {
    final cacheKey = '$companyId/${request.id}';
    try {
      final (id, companion) = await request.fetchCompanion();
      return (request: request, id: id, companion: companion);
    } on NotFoundException {
      // Genuinely gone server-side (404) — negative-cache so a deleted /
      // unknown reference isn't re-fetched on every rebuild this session.
      // Not when the company switched under the request: the answer was
      // about the other company, and caching it under this one would leave
      // the record "missing" here once the user switches back.
      if (!companyStillActive(companyId)) {
        request.finish(EnsureLoadedOutcome.failed);
        return null;
      }
      _ensureMissing.add(cacheKey);
      request.finish(EnsureLoadedOutcome.missing);
      return null;
    } on PermissionDeniedException {
      // There is such a record and this user may not see it. To the screen
      // that is "missing", and it is negative-cached for the same reason:
      // asking again gets the same answer. A screen left mounted across a
      // company switch asks about the old company's record under the new
      // company's token and is refused too, but that refusal says nothing
      // about the old company, so it is not cached.
      if (!companyStillActive(companyId)) {
        request.finish(EnsureLoadedOutcome.failed);
        return null;
      }
      _ensureMissing.add(cacheKey);
      request.finish(EnsureLoadedOutcome.missing);
      return null;
    } on NetworkException {
      // Never got an answer. Not negative-cached, like every other
      // transient failure below: the id stays eligible for the next try.
      request.finish(EnsureLoadedOutcome.unreachable);
      return null;
    } catch (_) {
      // Transient failure (5xx ServerException / RateLimitedException /
      // stale 401) or a record that would not map: leave the id eligible so
      // the next rebuild retries once the network recovers, rather than
      // pinning the *NameLabel to a dash for the rest of the session.
      request.finish(EnsureLoadedOutcome.failed);
      return null;
    }
  }

  /// Store [fetched] in one write and answer each request.
  Future<void> _ensureWrite(
    String companyId,
    Future<void> Function(Map<String, Object?> byId) upsert,
    List<_EnsureFetched> fetched,
  ) async {
    if (fetched.isEmpty) return;
    // Answered under another company's token, or after a sign-out: the same
    // guard as a page ([companyStillActive]).
    if (!companyStillActive(companyId)) {
      for (final f in fetched) {
        f.request.finish(EnsureLoadedOutcome.failed);
      }
      return;
    }
    try {
      await upsert({for (final f in fetched) f.id: f.companion});
    } catch (_) {
      for (final f in fetched) {
        f.request.finish(EnsureLoadedOutcome.failed);
      }
      return;
    }
    for (final f in fetched) {
      f.request.finish(EnsureLoadedOutcome.fetched);
    }
  }

  /// Force-refetch [ids] from the server and upsert them into Drift,
  /// **dirty-preserving**, even when already cached — the non-cache-gated
  /// sibling of [ensureLoadedTemplate]. Converges a sibling entity that a
  /// mutation on *another* entity changed server-side (issue #7 + the
  /// stale-sibling sweep). Runs **inside the outbox drain**, so every per-id
  /// fetch **swallows all errors**: a thrown exception here would be
  /// mis-attributed to the already-succeeded mutation by the drain's typed
  /// error handling (404 → bogus conflict, 422 → dead, …). A missed refresh
  /// self-heals on the next full resync. Returns the successfully-fetched items
  /// so callers can derive further ids (e.g. an invoice's `clientId`). Skips
  /// empty/`tmp_` ids.
  @protected
  Future<List<TItem>> refreshByIdsTemplate<TItem, TCompanion>({
    required String companyId,
    required Iterable<String> ids,
    required Future<TItem> Function(String id) fetch,
    required String Function(TItem) idOf,
    required TCompanion Function(TItem) toCompanion,
    required Future<void> Function(Map<String, TCompanion> byId) upsert,
  }) async {
    final realIds = ids
        .where((id) => id.isNotEmpty && !id.startsWith('tmp_'))
        .toSet();
    if (realIds.isEmpty) return const [];
    final fetched = <TItem>[];
    final byId = <String, TCompanion>{};
    await Future.wait(
      realIds.map((id) async {
        try {
          final item = await fetch(id);
          // Not the record asked for (`GET /clients/create` is a route, which
          // answers with a blank one): never stored.
          if (idOf(item) != id) {
            _log.warning('refreshByIds: $entityTypeName $id is another record');
            return;
          }
          fetched.add(item);
          byId[id] = toCompanion(item);
        } catch (e) {
          _log.warning(
            'refreshByIds: failed to refetch $entityTypeName $id: $e',
          );
        }
      }),
    );
    // A detail screen's open-time recheck calls this outside the drain, so a
    // sign-out or a company switch can land while it is on the wire. Same
    // guard as a page ([companyStillActive]); a missed refresh self-heals.
    if (!companyStillActive(companyId)) {
      _log.fine(
        'refreshByIds: dropped ${byId.length} $entityTypeName row(s) for '
        '$companyId, no longer the active company',
      );
      return const [];
    }
    if (byId.isNotEmpty) await upsert(byId);
    return fetched;
  }

  /// Force-refetch [ids] and upsert them dirty-preserving. Default is a no-op —
  /// settings/bundled repos aren't fetched by id this way; every list repo
  /// overrides this via [refreshByIdsTemplate]. Reached generically through the
  /// DI `repoFor(EntityType)` map by [RelatedEntitiesRefresher].
  Future<void> refreshByIds({
    required String companyId,
    required Iterable<String> ids,
  }) async {}

  /// Shared shape for bundled-entity `applyBundle` implementations. Encodes
  /// the contract every bundled repo (task_statuses, payment_terms,
  /// company_gateways, tax_rates, expense_categories, designs, payment_links)
  /// shares:
  ///   1. Empty bundle → no-op (preserves the existing cursor).
  ///   2. Project each API item to a Drift companion via [toCompanion].
  ///   3. Inside one transaction: invoke [upsert] with the projected map,
  ///      then advance the keyset cursor to the bundle's max `updated_at`
  ///      and the corresponding id.
  ///
  /// [wasFullSync] (default true — login / forced / first refresh) marks the
  /// cursor as a complete snapshot so a later `ensurePageLoaded`
  /// short-circuits its first page fetch. On a *delta* refresh
  /// (`current_company=true`, `wasFullSync: false`) the bundle is **partial**:
  ///   * the cursor is advanced but **not** marked full (so pagination still
  ///     back-fills rows the delta didn't carry),
  ///   * it is never *regressed* — a delta whose max `updated_at` is behind
  ///     the cursor we already hold leaves the cursor untouched (the upsert
  ///     still runs, so archived/deleted flags from the delta still land), and
  ///   * it is never *created* — with no cursor stored, page 1 has never been
  ///     fetched, and seeding one from a delta would narrow every later page 1
  ///     to `updated_at >=` rows while page 2 starts at row 51, stranding the
  ///     newest records. The upsert still runs; only the cursor write is
  ///     skipped.
  ///
  /// Soft-delete note: this is upsert-only and never deletes. A delta returns
  /// archived/deleted rows with their flags set; bundled-entity `watchAll`
  /// DAOs already filter `archived_at`/`is_deleted`, so display stays correct
  /// while tombstones accumulate locally — matching legacy admin-portal
  /// behavior (it keeps them too, filtered by `isActive`). If local growth
  /// ever matters, prune in a separate maintenance pass, never here.
  ///
  /// Why a callback for [upsert] instead of a DAO reference: bundled DAOs
  /// disagree on the upsert signature today — most take `(companyId:, byId:
  /// {String: Companion})` and use `upsertAllPreservingDirty` so pending
  /// offline edits survive a refresh, while a couple take a flat companion
  /// list via plain `upsertAll`. Pass-through preserves the existing
  /// per-entity choice without forcing alignment here.
  @protected
  Future<void> applyBundleUpsertOnly<TItem, TCompanion>({
    required String companyId,
    required List<TItem> bundle,
    required String Function(TItem) idOf,
    required int Function(TItem) updatedAtOf,
    required TCompanion Function(TItem) toCompanion,
    required Future<void> Function(Map<String, TCompanion> byId) upsert,
    bool wasFullSync = true,
  }) async {
    if (bundle.isEmpty) return;
    final byId = <String, TCompanion>{
      for (final a in bundle) idOf(a): toCompanion(a),
    };
    var maxUpdatedAt = 0;
    String? lastId;
    for (final a in bundle) {
      final updatedAt = updatedAtOf(a);
      if (updatedAt > maxUpdatedAt) {
        maxUpdatedAt = updatedAt;
        lastId = idOf(a);
      }
    }
    await db.transaction(() async {
      // Always upsert (preserving dirty) — even when we skip the cursor
      // write below, the rows (incl. archived/deleted flags) must land.
      await upsert(byId);
      // A local final: Dart 3.13 no longer keeps a captured variable promoted
      // across the `await` below.
      final cursorId = lastId;
      if (cursorId == null) return;
      if (wasFullSync) {
        await advanceCursor(
          companyId: companyId,
          updatedAt: maxUpdatedAt,
          id: cursorId,
          wasFullSync: true,
        );
        return;
      }
      // Delta: never claim a full sync, and only advance the keyset cursor
      // on a *strictly greater* `updatedAt`. At an equal timestamp the
      // delta's `lastId` is arbitrary (just the last row in the partial
      // bundle); moving the cursor to `(T, thatId)` could push it sideways
      // past rows at `(T, id ≤ thatId)` that the delta didn't carry, which a
      // later keyset `ensurePageLoaded` would then skip. Leaving the cursor
      // is safe — the rows were already upserted above; worst case is one
      // cheap idempotent re-fetch, never a skip. The server's
      // `updated_at >= T-buffer` window is complete, so a strictly-greater
      // max is a legitimate forward move.
      //
      // And a delta may only MOVE a cursor, never create one. A cursor says
      // "page 1 was fetched up to here", and with none stored the list has
      // never fetched its page 1 — the activation prefetch failed or was
      // abandoned, or a delta beat it on a first switch to the company. A
      // cursor seeded from the delta's newest row turns every later page 1
      // into an `updated_at >= W` delta, while page 2 starts at offset row 51,
      // so the newest ~50 records the delta didn't carry never load — and the
      // cursor persists in Drift, so that lasts until a full Sync.
      final existing = await _syncState.read(
        companyId: companyId,
        entityType: entityTypeName,
      );
      final storedAt = existing.updatedAt;
      if (storedAt == null || maxUpdatedAt <= storedAt) return;
      await advanceCursor(
        companyId: companyId,
        updatedAt: maxUpdatedAt,
        id: cursorId,
        wasFullSync: false,
      );
    });
  }

  /// Shared shape for the fourteen browsable entities' `applyRefreshDelta`.
  ///
  /// These are **not** bundled entities — they still load page-by-page through
  /// `BaseEntityApi` (CLAUDE.md § Data loading). This applies the *top-up*
  /// slice the `/refresh` envelope already carries: the server's
  /// `refreshResponse()` parses the full `first_load` include set
  /// unconditionally, so every delta refresh ships each of these tables
  /// filtered to `updated_at >= <watermark>`. Dropping it on the floor is what
  /// let a long-lived session show days-old data (invoiceninja/app#170).
  ///
  /// Two things this adds on top of [applyBundleUpsertOnly]:
  ///
  ///  1. **`wasFullSync: false` is not a parameter.** A browsable entity's
  ///     cursor must never be marked full from a delta, or its own pagination
  ///     stops back-filling. Hard-coding it means a call site cannot get it
  ///     wrong. The delta branch it selects also moves only a cursor that
  ///     already exists — it never creates one, since a list whose page 1 was
  ///     never fetched would then never fetch its newest rows (see
  ///     [applyBundleUpsertOnly]).
  ///  2. **A staleness guard.** The `/refresh` body is computed server-side
  ///     before it is persisted here, so an outbox echo landing in between
  ///     holds a NEWER row than the delta does — and that echo has already
  ///     cleared `is_dirty`, so `upsertAllPreservingDirty` will not skip it.
  ///     Without the guard the user's just-saved change visibly reverts until
  ///     the next tick. Rows whose delta `updated_at` is **strictly older**
  ///     than the stored row are dropped; equal-or-newer still applies, so a
  ///     legitimate update is never suppressed.
  ///
  /// [storedUpdatedAt] is the entity DAO's `updatedAtAmong`. The cursor is
  /// advanced from the rows that actually applied, so dropping a stale row can
  /// only make the watermark **lag** — costing at most one cheap idempotent
  /// re-fetch — and can never walk it past a row we haven't stored. That is
  /// the same trade [applyBundleUpsertOnly] already makes at an equal
  /// timestamp: lag is safe, a skip is not.
  @protected
  Future<void> applyRefreshDeltaTemplate<TItem, TCompanion>({
    required String companyId,
    required List<TItem> bundle,
    required String Function(TItem) idOf,
    required int Function(TItem) updatedAtOf,
    required TCompanion Function(TItem) toCompanion,
    required Future<void> Function(Map<String, TCompanion> byId) upsert,
    required Future<Map<String, int>> Function({
      required String companyId,
      required List<String> ids,
    })
    storedUpdatedAt,
  }) async {
    if (bundle.isEmpty) return;
    final stored = await storedUpdatedAt(
      companyId: companyId,
      ids: [for (final a in bundle) idOf(a)],
    );
    // Mapped one row at a time. A row that will not map is skipped and named,
    // not allowed to throw: the throw rolled back the entity's whole delta,
    // every row changed in the window, and an invoice paid and archived on the
    // server stayed Sent here for days (invoiceninja/app#208).
    final companions = <String, TCompanion>{};
    final fresh = <TItem>[];
    final skipped = <String>[];
    for (final a in bundle) {
      final id = idOf(a);
      if (updatedAtOf(a) < (stored[id] ?? 0)) continue;
      try {
        companions[id] = toCompanion(a);
        fresh.add(a);
      } catch (e, st) {
        skipped.add(id);
        _log.warning(
          'refresh delta: $entityTypeName $id skipped — it would not map',
          e,
          st,
        );
      }
    }
    if (fresh.isNotEmpty) {
      _log.fine(
        'refresh delta: $entityTypeName applied ${fresh.length}/'
        '${bundle.length} row(s) for company $companyId',
      );
    }
    await applyBundleUpsertOnly<TItem, TCompanion>(
      companyId: companyId,
      bundle: fresh,
      idOf: idOf,
      updatedAtOf: updatedAtOf,
      toCompanion: (a) => companions[idOf(a)] as TCompanion,
      upsert: upsert,
      wasFullSync: false,
    );
    // The rest landed; say the delta did not, so the company's watermark is
    // held and the next refresh asks for the skipped rows again (bounded —
    // `kMaxDeltaRetries`).
    if (skipped.isNotEmpty) {
      throw RefreshDeltaRowsSkipped(entityTypeName, skipped);
    }
  }
}

/// A `/refresh` delta landed every row but [ids], which would not map
/// (`BaseEntityRepository.applyRefreshDeltaTemplate`). Thrown AFTER the rest
/// is written, so the delta fan-out counts the entity as not fully landed and
/// the company's watermark is held for a retry.
class RefreshDeltaRowsSkipped implements Exception {
  const RefreshDeltaRowsSkipped(this.entity, this.ids);

  final String entity;
  final List<String> ids;

  @override
  String toString() =>
      'RefreshDeltaRowsSkipped: $entity ${ids.join(', ')} would not map';
}

/// The [BaseEntityRepository.ensureLoadedTemplate] calls for one company
/// collected within one microtask, and the write that stores them (the first
/// caller's — every call of one repository passes the same one).
final class _EnsureBatch {
  _EnsureBatch(this.upsert);

  final Future<void> Function(Map<String, Object?> byId) upsert;
  final List<_EnsureRequest> requests = [];
}

/// One id waiting in an [_EnsureBatch]. The batch sees only this untyped
/// face: the closures are typed per entity, and reading one through
/// `Object?` would fail Dart's covariance check.
abstract interface class _EnsureRequest {
  String get id;

  /// Fetch the record and map it for the write: its id and its companion.
  Future<(String, Object?)> fetchCompanion();

  /// Answer the caller. Only the first answer counts.
  void finish(EnsureLoadedOutcome outcome);
}

final class _EnsureRequestOf<TItem, TCompanion> implements _EnsureRequest {
  _EnsureRequestOf({
    required this.id,
    required Future<TItem> Function(String id) fetch,
    required String Function(TItem) idOf,
    required TCompanion Function(TItem) toCompanion,
  }) : _fetch = fetch,
       _idOf = idOf,
       _toCompanion = toCompanion;

  @override
  final String id;
  final Future<TItem> Function(String id) _fetch;
  final String Function(TItem) _idOf;
  final TCompanion Function(TItem) _toCompanion;
  final Completer<EnsureLoadedOutcome> _outcome = Completer();

  Future<EnsureLoadedOutcome> get outcome => _outcome.future;

  @override
  Future<(String, Object?)> fetchCompanion() async {
    final item = await _fetch(id);
    return (_idOf(item), _toCompanion(item));
  }

  @override
  void finish(EnsureLoadedOutcome outcome) {
    if (!_outcome.isCompleted) _outcome.complete(outcome);
  }
}

typedef _EnsureFetched = ({
  _EnsureRequest request,
  String id,
  Object? companion,
});
