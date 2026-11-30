import 'dart:async';

/// The outbox row an HTTP request is being made for, carried in a [Zone].
///
/// `SyncRepository._attempt` runs each row's dispatch inside one, and
/// `ApiClient` reads it for every request the dispatch makes — including the
/// follow-up reads some handlers make, and whatever a future handler adds —
/// without threading a parameter through the ~70 API methods involved.
class RequestScope {
  RequestScope(
    this.companyId, {
    this.sourceRowId,
    this.sourceEntityType,
    this.sourceEntityId,
    this.defersFollowUps = false,
  });

  /// Whether [afterLanding] work queues on this scope instead of running at
  /// once. Only the outbox drain sets it, and only the drain runs the queue
  /// ([runFollowUps]) — once its row has landed and been deleted.
  final bool defersFollowUps;

  final List<Future<void> Function()> _followUps = [];
  bool _followUpsOpen = true;

  /// The outbox row being dispatched, and the record it is for. A server
  /// copy applied during the dispatch may only overwrite local edits OLDER
  /// than this row, and only when it is a copy of this same record
  /// (`BaseEntityRepository.hasNewerLocalEdit`).
  final int? sourceRowId;
  final String? sourceEntityType;
  final String? sourceEntityId;

  /// Whether this scope's row is for the record [entityType] / [entityId].
  bool isFor(String entityType, String entityId) =>
      sourceEntityType == entityType && sourceEntityId == entityId;

  /// The company the row belongs to. `ApiClient` refuses to send under any
  /// other company's credentials: a company switch can land between the
  /// drain's per-row check and the request, and the live credentials would
  /// then send one workspace's mutation with another's token.
  final String companyId;

  /// Whether a write — a non-GET the server answered 2xx — has already
  /// committed during this attempt. Once it has, the server has changed:
  /// whatever fails afterwards, re-sending the row may do the write twice.
  bool get committed => _committed;
  bool _committed = false;

  void markCommitted() => _committed = true;

  /// Whether a write — a non-GET — has started going out during this attempt:
  /// the transport began reading its body. Until one has, a failure proves
  /// the server was never asked to change anything (a follow-up read failing,
  /// a throw before the request), whatever the exception says. Once one has
  /// and has not [committed], its outcome is unknown.
  bool get writeSent => _writeSent;
  bool _writeSent = false;

  void markWriteSent() => _writeSent = true;

  /// Set by the drain when the device reported no connectivity just before
  /// this attempt. On web, where the transport can't prove a request unsent
  /// (the body is read before `fetch`), a transport failure then counts as
  /// "never sent". Natively the body probe proves it or doesn't, and this is
  /// ignored: `connectivity_plus` misreports "none" on some setups, and there
  /// that turned a sent, lost-response write into "never sent" — re-sent.
  /// Classification only — the attempt still goes ahead.
  bool offlineBeforeSend = false;

  /// Run [work] once the row being dispatched has landed — or now, outside
  /// a drain. For the follow-up reads a save sets off for OTHER records (the
  /// client an invoice rolls up into, the invoices a payment paid, the tasks
  /// an invoice billed): the server has already done its part, so the save
  /// is done without them, and making it wait for them held the edit form —
  /// and its `SyncRepository.awaitRow` — for several serial round trips
  /// that were not the save (docs/sync.md § A save is done when the server
  /// accepts it; its follow-up reads run after). The queued work still runs
  /// under this scope, bound to the row's company, and before the drain
  /// sends the next row, so no later queued edit races it.
  ///
  /// [work] must swallow its own failures as it always had to: a write the
  /// server accepted is done, whatever fails after it. [runFollowUps] logs
  /// and drops anything that escapes.
  static Future<void> afterLanding(Future<void> Function() work) async {
    final scope = current;
    if (scope != null && scope.defersFollowUps && scope._followUpsOpen) {
      scope._followUps.add(work);
      return;
    }
    await work();
  }

  /// Whether [afterLanding] queued anything on this scope.
  bool get hasFollowUps => _followUps.isNotEmpty;

  /// Run the [afterLanding] work queued on this scope, in order, with this
  /// scope current, each failure handed to [onError] and never rethrown.
  /// Closes the queue first: follow-up work that itself calls [afterLanding]
  /// runs inline.
  Future<void> runFollowUps({
    required void Function(Object error, StackTrace stackTrace) onError,
  }) async {
    _followUpsOpen = false;
    final queued = List.of(_followUps);
    _followUps.clear();
    if (queued.isEmpty) return;
    await run(() async {
      for (final work in queued) {
        try {
          await work();
        } catch (e, st) {
          onError(e, st);
        }
      }
    });
  }

  /// Drop the queued [afterLanding] work unrun — the row did not land.
  void dropFollowUps() {
    _followUpsOpen = false;
    _followUps.clear();
  }

  static final Object _zoneKey = Object();

  /// The scope of the dispatch the calling code is running in, if any.
  static RequestScope? get current => Zone.current[_zoneKey] as RequestScope?;

  /// Run [body] with this scope current for everything it awaits.
  Future<T> run<T>(Future<T> Function() body) =>
      runZoned(body, zoneValues: {_zoneKey: this});

  /// Run [body] — and everything it starts — with no scope current, from
  /// inside a dispatch. For work a request sets off that is not part of the
  /// row's attempt: the 401 handling, whose rollback makes requests under
  /// another company's token that the row's scope would refuse as a switch.
  static T outside<T>(T Function() body) =>
      runZoned(body, zoneValues: {_zoneKey: null});
}
