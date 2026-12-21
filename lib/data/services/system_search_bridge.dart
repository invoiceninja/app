import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';

import 'package:admin/domain/system_search/system_search_item.dart';

final _log = Logger('SystemSearchBridge');

/// Whether this platform has a device search the app can put records into:
/// iPhone, iPad and Mac (Core Spotlight), natively. Nothing on Android,
/// Windows, Linux or the web (docs/system-search.md § What each platform
/// really gets), where the Device Settings card renders nothing.
bool get systemSearchSupported =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.macOS);

/// What the native ledger says the index holds, item by item.
class SystemSearchLedger {
  const SystemSearchLedger({
    required this.state,
    required this.items,
    this.salt = '',
  });

  /// The client state the index carries: a new one with every batch, so a
  /// batch written without its ledger entry (a crash between the two) reads
  /// as a ledger the index does not agree with.
  final String state;

  /// What every item's hash is keyed with; new whenever the index starts
  /// over.
  final String salt;
  final Map<String, SystemSearchLedgerEntry> items;
}

/// The app's half of `invoice_ninja/system_search`. The Swift half,
/// `ios/Runner/SystemSearch.swift` (compiled into both Apple Runners), writes
/// Core Spotlight on one serial queue and keeps the ledger of what it wrote
/// next to the index, so the two start over together.
///
/// Every call is a no-op off Apple and survives a platform that has not
/// registered the channel (a test, a build without the native half). The
/// calls answer whether they were done: a purge that was not is owed and
/// tried again (`SystemSearchIndexer`).
class SystemSearchBridge {
  SystemSearchBridge({MethodChannel? channel, bool? supported})
    : _channel = channel ?? const MethodChannel(kChannelName),
      supported = supported ?? systemSearchSupported;

  static const String kChannelName = 'invoice_ninja/system_search';

  final MethodChannel _channel;
  final bool supported;

  /// A put of one batch (500 items) is journaled by Spotlight before it
  /// answers; a delete-all is awaited inside the sign-out hooks, and a
  /// handler that never replied must not hang the sign-out.
  static const Duration kWriteTimeout = Duration(seconds: 60);
  static const Duration kPurgeTimeout = Duration(seconds: 10);

  final StreamController<void> _reindexRequests =
      StreamController<void>.broadcast();
  bool _listening = false;

  /// Fires when the OS says it lost the index and asks for everything again
  /// (`reindexAllSearchableItems`) while the app runs. The ledger has
  /// already started over by then.
  Stream<void> get reindexRequests {
    _listen();
    return _reindexRequests.stream;
  }

  void _listen() {
    if (_listening || !supported) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'reindex') _reindexRequests.add(null);
      return null;
    });
  }

  /// The ledger's state when it agrees with the index; null when it does
  /// not (or there is none), and the next pass starts over.
  Future<String?> state() async {
    final reply = await _call('state', null, kPurgeTimeout);
    return reply is String && reply.isNotEmpty ? reply : null;
  }

  /// The whole ledger, or null when it does not agree with the index.
  Future<SystemSearchLedger?> ledger() async {
    final reply = await _call('ledger', null, kWriteTimeout);
    if (reply is! Map) return null;
    final state = reply['state'];
    final items = reply['items'];
    if (state is! String || state.isEmpty || items is! Map) return null;
    final out = <String, SystemSearchLedgerEntry>{};
    for (final MapEntry(:key, :value) in items.entries) {
      if (key is! String || value is! List || value.length < 2) continue;
      final hash = value[0];
      final at = value[1];
      if (hash is! String || at is! num) continue;
      out[key] = SystemSearchLedgerEntry(hash: hash, indexedAt: at.toInt());
    }
    final salt = reply['salt'];
    return SystemSearchLedger(
      state: state,
      items: out,
      salt: salt is String ? salt : '',
    );
  }

  /// Adds or replaces [items], hashed with the ledger's [salt]; the ledger
  /// records each once Spotlight has journaled the batch. The ledger's new
  /// state, or null when the batch failed (and the native side dropped its
  /// ledger, since the batch may have been written all the same).
  Future<String?> put(List<SystemSearchItem> items, {required String salt}) =>
      _batch('put', {
        'items': [for (final i in items) i.toChannel(salt)],
      });

  /// Removes the items with these identifiers; the ledger's new state, or
  /// null as for [put].
  Future<String?> delete(List<String> ids) => _batch('delete', {'ids': ids});

  Future<String?> _batch(String method, Map<String, Object> arguments) async {
    final reply = await _call(method, arguments, kWriteTimeout);
    return reply is String && reply.isNotEmpty ? reply : null;
  }

  /// Removes every item of these companies.
  Future<bool> deleteCompanies(List<String> companyIds) async =>
      companyIds.isEmpty ||
      await _call('deleteDomains', {'domains': companyIds}, kPurgeTimeout) ==
          true;

  /// Empties the app's whole index and its ledger, after any batch being
  /// written.
  Future<bool> deleteAll() async =>
      await _call('deleteAll', null, kPurgeTimeout) == true;

  Future<Object?> _call(
    String method,
    Object? arguments,
    Duration timeout,
  ) async {
    if (!supported) return null;
    _listen();
    try {
      return await _channel
          .invokeMethod<Object?>(method, arguments)
          .timeout(timeout);
    } on MissingPluginException {
      return null;
    } on TimeoutException {
      _log.warning('$method timed out');
      return null;
    } on PlatformException catch (e) {
      // Codes only, never a record's name.
      _log.warning('$method failed: ${e.code}');
      return null;
    }
  }
}
