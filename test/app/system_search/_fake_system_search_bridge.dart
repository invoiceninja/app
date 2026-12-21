import 'dart:async';

import 'package:admin/data/services/system_search_bridge.dart';
import 'package:admin/domain/system_search/system_search_item.dart';

/// A device search that keeps its index and ledger in memory and records
/// every call, in order.
class FakeSystemSearchBridge extends SystemSearchBridge {
  FakeSystemSearchBridge({bool known = false}) : super(supported: true) {
    if (known) ledgerItems = {};
  }

  final List<String> calls = [];

  /// What Spotlight holds, by identifier.
  final Map<String, SystemSearchItem> index = {};

  /// The native ledger; null when it does not agree with the index.
  Map<String, SystemSearchLedgerEntry>? ledgerItems;
  String ledgerState = 's0';
  int _states = 0;

  bool failDeleteAll = false;

  /// A batch Spotlight wrote whose reply was lost.
  bool putFailsAfterWriting = false;

  /// When set, every put waits for it: a batch in flight.
  Completer<void>? holdPut;

  final StreamController<void> reindex = StreamController<void>.broadcast();

  @override
  Stream<void> get reindexRequests => reindex.stream;

  @override
  Future<String?> state() async {
    calls.add('state');
    return ledgerItems == null ? null : ledgerState;
  }

  @override
  Future<SystemSearchLedger?> ledger() async {
    calls.add('ledger');
    final l = ledgerItems;
    return l == null
        ? null
        : SystemSearchLedger(
            state: ledgerState,
            items: Map.of(l),
            salt: 'salt',
          );
  }

  @override
  Future<String?> put(List<SystemSearchItem> items, {required String salt}) {
    calls.add('put:${items.length}');
    return _serially(() async {
      final hold = holdPut;
      if (hold != null) await hold.future;
      for (final i in items) {
        index[i.id] = i;
      }
      if (putFailsAfterWriting) {
        // As the native side does: the ledger can't be trusted any more.
        ledgerItems = null;
        return null;
      }
      for (final i in items) {
        ledgerItems?[i.id] = SystemSearchLedgerEntry(
          hash: i.hashWith(salt),
          indexedAt: 0,
        );
      }
      return ledgerState = 's${++_states}';
    });
  }

  @override
  Future<String?> delete(List<String> ids) {
    calls.add('delete:${ids.length}');
    return _serially(() async {
      for (final id in ids) {
        index.remove(id);
        ledgerItems?.remove(id);
      }
      return ledgerState = 's${++_states}';
    });
  }

  /// The native side's one serial queue: a call waits for the one before.
  Future<void> _tail = Future.value();
  Future<T> _serially<T>(Future<T> Function() job) {
    final next = _tail.then((_) => job());
    _tail = next.then((_) {}, onError: (_) {});
    return next;
  }

  @override
  Future<bool> deleteCompanies(List<String> companyIds) async {
    calls.add('deleteCompanies:${companyIds.join(',')}');
    bool gone(String id) => companyIds.any((c) => id.endsWith('company=$c'));
    index.removeWhere((id, _) => gone(id));
    ledgerItems?.removeWhere((id, _) => gone(id));
    return true;
  }

  @override
  Future<bool> deleteAll() {
    calls.add('deleteAll');
    return _serially(() async {
      if (failDeleteAll) return false;
      index.clear();
      ledgerItems = {};
      ledgerState = 's${++_states}';
      return true;
    });
  }
}
