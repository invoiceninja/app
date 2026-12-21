import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/entity_links.dart';
import 'package:admin/data/repositories/local_data_disposer.dart';
import 'package:admin/domain/system_search/system_search_item.dart';

import '../../ui/features/shell/_shell_test_helpers.dart';
import '_fake_system_search_bridge.dart';

/// The device search wired into the app: every session end and wipe empties
/// it, and every item's identifier is a link the app opens
/// (docs/system-search.md).
void main() {
  late FakeSystemSearchBridge bridge;
  late ShellFixture fixture;

  setUp(() async {
    bridge = FakeSystemSearchBridge(known: true);
    fixture = await buildFixture(
      companies: const [FakeCompany(id: 'co1', name: 'Acme')],
      systemSearchBridge: bridge,
    );
    // As if a pass had run.
    bridge.index['invoiceninja://app/clients/c1?company=co1'] =
        SystemSearchItem(
          id: 'invoiceninja://app/clients/c1?company=co1',
          kind: SystemSearchKind.client,
          companyId: 'co1',
          title: 'Acme',
          description: 'Client',
          keywords: const [],
          updatedAt: 1,
        );
  });

  tearDown(() => fixture.dispose());

  test('a deliberate sign-out empties the index', () async {
    await fixture.services.auth.logout(data: LocalDataPolicy.destroy);
    expect(bridge.calls, contains('deleteAll'));
    expect(bridge.index, isEmpty);
  });

  test('a 401 that keeps the data empties it too', () async {
    await fixture.services.auth.logout(data: LocalDataPolicy.keep);
    expect(bridge.calls, contains('deleteAll'));
    expect(bridge.index, isEmpty);
  });

  test('a wipe for another identity empties it', () async {
    await fixture.services.auth.localData.wipeAll(
      DisposalReason.identityChanged,
    );
    expect(bridge.calls, contains('deleteAll'));
    expect(bridge.index, isEmpty);
  });

  test('a company purged from the device leaves it', () async {
    await fixture.services.auth.localData.wipeCompany(
      'co1',
      DisposalReason.companyGoneOnServer,
    );
    expect(bridge.calls, contains('deleteCompanies:co1'));
  });

  test('the switch is off until the user turns it on', () {
    expect(fixture.services.systemSearchEnabled.value, isFalse);
  });

  test('every indexed type links to its record, and the app opens it', () {
    final indexer = fixture.services.systemSearch!;
    for (final kind in SystemSearchKind.values) {
      final link = indexer.linkFor(kind, 'co1', 'Wpmbk5ezJn');
      expect(link, isNotNull, reason: kind.name);
      expect(link, startsWith('invoiceninja://app/'), reason: kind.name);
      final target = parseAppDeepLink(
        Uri.parse(link!),
        fixture.services.entityRegistry,
      );
      expect(target, isNotNull, reason: kind.name);
      expect(target!.companyId, 'co1');
      expect(target.path, endsWith('/Wpmbk5ezJn'), reason: kind.name);
    }
    expect(indexer.linkFor(SystemSearchKind.client, 'co1', 'tmp_x'), isNull);
  });
}
