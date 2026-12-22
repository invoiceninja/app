import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/system_search/system_search_indexer.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/domain/system_search/system_search_item.dart';

import '_fake_system_search_bridge.dart';

/// Every module's bit.
const _allModules = 0xffff;

/// The indexer's purge paths and its diff against the ledger
/// (docs/system-search.md § Privacy, § How it works).
void main() {
  AuthCompany company(String id) => AuthCompany(
    id: id,
    name: id,
    displayName: 'Company $id',
    permissions: '',
    isAdmin: true,
    isOwner: true,
    enabledModules: _allModules,
  );

  AuthSession session({
    String userId = 'u1',
    bool biometric = false,
    List<String> companies = const ['co1'],
  }) => AuthSession(
    baseUrl: 'https://example.com',
    isHosted: true,
    accountId: 'a1',
    companies: [for (final c in companies) company(c)],
    currentCompanyId: companies.first,
    userId: userId,
    biometricEnabled: biometric,
  );

  late FakeSystemSearchBridge bridge;
  late ValueNotifier<bool> enabled;
  late ValueNotifier<AuthSession?> auth;
  late ValueNotifier<double> lock;
  late Map<String, List<SystemSearchRow>> rows;
  late SystemSearchIndexer indexer;

  SystemSearchRow client(String co, String id, String name, {int at = 1}) =>
      SystemSearchRow(
        kind: SystemSearchKind.client,
        companyId: co,
        id: id,
        name: name,
        updatedAt: at,
      );

  SystemSearchIndexer build({bool start = true, bool localized = true}) {
    final i = SystemSearchIndexer(
      bridge: bridge,
      enabled: enabled,
      session: auth,
      lockMinutes: lock,
      readPage: (kind, companyId, {required limit, required offset}) async {
        final list = [
          for (final r in rows[companyId] ?? const <SystemSearchRow>[])
            if (r.kind == kind) r,
        ];
        return list.skip(offset).take(limit).toList();
      },
      linkFor: (kind, companyId, id) =>
          'invoiceninja://app/${kind.word}s/$id?company=$companyId',
      dateFormatterFor: (_) async =>
          (String iso) => iso,
      debounce: Duration.zero,
      batchSize: 2,
    );
    if (start) i.start();
    if (localized) i.setLocalization((key, [_]) => key, localeTag: 'en');
    return i;
  }

  /// Lets the debounced pass and the queue run.
  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    await indexer.flush();
  }

  setUp(() {
    bridge = FakeSystemSearchBridge(known: true);
    enabled = ValueNotifier(true);
    auth = ValueNotifier(session());
    lock = ValueNotifier(0);
    rows = {
      'co1': [client('co1', 'c1', 'Acme'), client('co1', 'c2', 'Bolt')],
    };
  });

  tearDown(() => indexer.dispose());

  group('a launch', () {
    test(
      'signed out, switched off or locked empties the index at once',
      () async {
        for (final setUpCase in <void Function()>[
          () => auth.value = null,
          () => enabled.value = false,
          () => auth.value = session(biometric: true),
          () => lock.value = 5,
        ]) {
          bridge = FakeSystemSearchBridge(known: true);
          enabled.value = true;
          auth.value = session();
          lock.value = 0;
          setUpCase();
          final i = build();
          for (var n = 0; n < 5; n++) {
            await Future<void>.delayed(Duration.zero);
          }
          expect(bridge.calls, ['deleteAll']);
          i.dispose();
        }
        indexer = build(start: false);
      },
    );

    test('signed in and on indexes the records, and nothing more', () async {
      indexer = build();
      await settle();
      expect(bridge.index.keys, {
        'invoiceninja://app/clients/c1?company=co1',
        'invoiceninja://app/clients/c2?company=co1',
      });
      expect(bridge.calls, isNot(contains('deleteAll')));
      expect(indexer.status.value.count, 2);
      expect(indexer.status.value.updatedAt, isNotNull);
    });

    test('only what the side menu offers the user: a permission taken away, or '
        'a module turned off, takes its records out', () async {
      AuthSession of({
        required String permissions,
        required bool admin,
        required int modules,
      }) => AuthSession(
        baseUrl: 'https://example.com',
        isHosted: true,
        accountId: 'a1',
        companies: [
          AuthCompany(
            id: 'co1',
            name: 'co1',
            displayName: 'Company co1',
            permissions: permissions,
            isAdmin: admin,
            isOwner: admin,
            enabledModules: modules,
          ),
        ],
        currentCompanyId: 'co1',
        userId: 'u1',
        biometricEnabled: false,
      );
      rows['co1']!.add(
        const SystemSearchRow(
          kind: SystemSearchKind.quote,
          companyId: 'co1',
          id: 'q1',
          number: 'Q-1',
          updatedAt: 1,
        ),
      );
      indexer = build();
      await settle();
      expect(bridge.index, hasLength(3));
      auth.value = of(
        permissions: 'view_quote',
        admin: false,
        modules: _allModules,
      );
      await settle();
      expect(bridge.index.keys, [contains('/quotes/q1')]);
      auth.value = of(permissions: '', admin: true, modules: 0);
      await settle();
      expect(bridge.index, hasLength(2));
      expect(bridge.index.keys, everyElement(contains('/clients/')));
    });

    test('a batch that fails leaves no progress on the card', () async {
      bridge.putFailsAfterWriting = true;
      indexer = build();
      await settle();
      expect(indexer.status.value.adding, isFalse);
    });

    test('nothing runs before the words load, or in the background', () async {
      indexer = build(localized: false);
      await Future<void>.delayed(Duration.zero);
      expect(bridge.index, isEmpty);
      indexer.setForeground(false);
      indexer.setLocalization((k, [_]) => k, localeTag: 'en');
      await settle();
      expect(bridge.index, isEmpty);
      indexer.setForeground(true);
      await settle();
      expect(bridge.index, hasLength(2));
    });
  });

  group('the diff', () {
    test(
      'a second pass sends only what changed, and deletes what went',
      () async {
        indexer = build();
        await settle();
        bridge.calls.clear();
        rows['co1'] = [
          client('co1', 'c1', 'Acme Corp', at: 2),
          client('co1', 'c3', 'Cobalt'),
        ];
        await settle();
        expect(bridge.calls.where((c) => c != 'state'), ['delete:1', 'put:2']);
        expect(bridge.index.values.map((i) => i.title).toSet(), {
          'Acme Corp',
          'Cobalt',
        });
      },
    );

    test('an index the ledger does not agree with starts over', () async {
      bridge = FakeSystemSearchBridge();
      indexer = build();
      await settle();
      expect(bridge.calls.take(3), ['state', 'deleteAll', 'ledger']);
      expect(bridge.index, hasLength(2));
    });

    test('the OS rebuilding the index re-reads the ledger', () async {
      indexer = build();
      await settle();
      bridge.ledgerItems!.clear();
      bridge.index.clear();
      bridge.reindex.add(null);
      await settle();
      expect(bridge.index, hasLength(2));
    });

    test('a company no longer in the session goes', () async {
      rows['co2'] = [client('co2', 'x1', 'Other')];
      auth.value = session(companies: ['co1', 'co2']);
      indexer = build();
      await settle();
      expect(bridge.index, hasLength(3));
      expect(
        bridge.index.values.first.description,
        contains('Company'),
        reason: 'two companies: each line names its company',
      );
      auth.value = session(companies: ['co1']);
      await settle();
      expect(bridge.index.keys.where((k) => k.endsWith('co2')), isEmpty);
    });

    test('a purged company leaves at once', () async {
      rows['co2'] = [client('co2', 'x1', 'Other')];
      auth.value = session(companies: ['co1', 'co2']);
      indexer = build();
      await settle();
      rows.remove('co2');
      await indexer.forgetCompany('co2');
      expect(bridge.calls, contains('deleteCompanies:co2'));
      expect(bridge.index.keys.where((k) => k.endsWith('co2')), isEmpty);
    });
  });

  group('purges', () {
    Future<void> indexed() async {
      indexer = build();
      await settle();
      expect(bridge.index, isNotEmpty);
      bridge.calls.clear();
    }

    test('turning it off empties the index', () async {
      await indexed();
      enabled.value = false;
      await settle();
      expect(bridge.calls, ['deleteAll']);
      expect(bridge.index, isEmpty);
      expect(indexer.status.value.count, 0);
    });

    test('Biometric Authentication empties it, and so does a lock', () async {
      await indexed();
      auth.value = session(biometric: true);
      await settle();
      expect(bridge.index, isEmpty);
      expect(indexer.appLocked, isTrue);

      auth.value = session();
      await settle();
      expect(bridge.index, hasLength(2), reason: 'both off brings it back');

      lock.value = 15;
      await settle();
      expect(bridge.index, isEmpty);
    });

    test('a session end empties it and nothing comes back until a session '
        'starts', () async {
      await indexed();
      await indexer.endSession();
      expect(bridge.index, isEmpty);
      // onBeforeLogout runs before the session clears: a data change then
      // must not put the records back.
      indexer.schedule();
      await settle();
      expect(bridge.index, isEmpty);
      auth.value = null;
      await settle();
      expect(bridge.index, isEmpty);
      // The same user signing back in (a 401's re-login) rebuilds it.
      auth.value = session();
      await settle();
      expect(bridge.index, hasLength(2));
    });

    test('a different user empties it before anything of theirs', () async {
      await indexed();
      rows['co1'] = [client('co1', 'z', 'Zed')];
      auth.value = session(userId: 'u2');
      await settle();
      expect(bridge.calls.first, 'deleteAll');
      expect(bridge.index.values.map((i) => i.title), ['Zed']);
    });

    test('a purge stops the pass in flight: nothing is put after it', () async {
      rows['co1'] = [for (var i = 0; i < 6; i++) client('co1', 'c$i', 'N$i')];
      indexer = build();
      bridge.holdPut = Completer<void>();
      final pass = indexer.flush();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(bridge.calls.last, 'put:2');
      final purge = indexer.endSession();
      bridge.holdPut!.complete();
      bridge.holdPut = null;
      await purge;
      await pass;
      final afterPurge = bridge.calls.sublist(
        bridge.calls.lastIndexOf('deleteAll'),
      );
      expect(afterPurge, ['deleteAll']);
      expect(bridge.index, isEmpty);
    });

    test('switching off mid-batch: the delete lands after the batch', () async {
      rows['co1'] = [for (var i = 0; i < 6; i++) client('co1', 'c$i', 'N$i')];
      indexer = build();
      bridge.holdPut = Completer<void>();
      unawaited(indexer.flush());
      for (var n = 0; n < 5; n++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(bridge.calls.last, 'put:2');
      // Off while the batch is still being written, and for longer than the
      // purge waits for it: the delete is sent anyway, and lands after it.
      enabled.value = false;
      await Future<void>.delayed(
        kPurgeWaitForPass + const Duration(milliseconds: 100),
      );
      expect(bridge.calls.last, 'deleteAll');
      bridge.holdPut!.complete();
      bridge.holdPut = null;
      await settle();
      expect(bridge.index, isEmpty);
      expect(bridge.calls.where((c) => c.startsWith('put')), hasLength(1));
    });

    test('a batch whose reply was lost still leaves nothing behind', () async {
      bridge.putFailsAfterWriting = true;
      indexer = build();
      await settle();
      expect(bridge.index, isNotEmpty, reason: 'written, though it failed');
      bridge.putFailsAfterWriting = false;
      lock.value = 1;
      await settle();
      expect(bridge.index, isEmpty);
    });

    test('a purge refused while locked out is retried on resume', () async {
      await indexed();
      bridge.failDeleteAll = true;
      auth.value = null;
      await settle();
      expect(bridge.index, isNotEmpty);
      bridge.failDeleteAll = false;
      indexer.setForeground(false);
      indexer.setForeground(true);
      await settle();
      expect(bridge.index, isEmpty);
    });

    test('an infinite lock is a lock', () async {
      await indexed();
      lock.value = double.infinity;
      await settle();
      expect(indexer.appLocked, isTrue);
      expect(bridge.index, isEmpty);
    });

    test(
      'a purge that failed is owed, and sent before the next pass',
      () async {
        await indexed();
        bridge.failDeleteAll = true;
        enabled.value = false;
        await settle();
        expect(bridge.index, isNotEmpty);
        bridge.failDeleteAll = false;
        enabled.value = true;
        await settle();
        expect(bridge.calls.where((c) => c == 'deleteAll'), hasLength(2));
        expect(bridge.index, hasLength(2));
      },
    );

    test('a wipe empties it even when nothing is indexed', () async {
      enabled.value = false;
      indexer = build();
      await settle();
      bridge.calls.clear();
      await indexer.purge();
      expect(bridge.calls, ['deleteAll']);
    });
  });
}
