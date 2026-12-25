import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/group_setting_api_model.dart';
import 'package:admin/data/services/connectivity_watcher.dart';
import 'package:admin/data/services/token_storage.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_write_runner.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';

/// What `Services.build` hands the assistant to read a card from this
/// device (docs/ai-assistant.md § Writes): a create card's client, and each
/// client's currency by the server's cascade.
void main() {
  late AppDatabase db;
  late Services services;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    services = Services.build(
      db: db,
      tokenStorage: InMemoryTokenStorage(),
      connectivityWatcher: ConnectivityWatcher.fixed(online: false),
    );
    // Cards are loaded only by a conversation that makes changes.
    services.trials.assistant.value = true;
  });

  tearDown(() async {
    await services.auth.dispose();
    await db.close();
  });

  Future<AssistantCardData> createCard(String clientId) =>
      services.assistant.conversation.loadCard!(
        AssistantPendingWrite(
          toolUseId: 'tu_1',
          name: 'create_invoice',
          call: McpCall(
            tool: 'invoices',
            operation: 'store',
            data: {'client_id': clientId, 'line_items': const <Object?>[]},
          ),
          tainted: const {},
        ),
      );

  test('a create card whose client this device cannot load fails, to be '
      'retried, rather than showing the company\'s defaults', () async {
    await expectLater(
      createCard('missing'),
      throwsA(isA<AssistantReadFailed>()),
    );
  });

  test('a client\'s currency is its group\'s, or unknown when the group is '
      'not on this device', () async {
    await services.groupSettings.applyUpdateResponse(
      companyId: '',
      serverResponse: const GroupSettingApi(
        id: 'g1',
        name: 'Euro clients',
        updatedAt: 1,
        settings: {'currency_id': '3'},
      ),
    );
    for (final (id, group) in [('c1', 'g1'), ('c2', 'g9'), ('c3', '')]) {
      await services.clients.applyUpdateResponse(
        companyId: '',
        serverResponse: ClientApi(
          id: id,
          name: 'Client $id',
          groupSettingsId: group,
          updatedAt: 1,
        ),
      );
    }

    final grouped = (await createCard('c1')).clients['c1']!;
    expect(grouped.currencyId, '3');
    expect(grouped.currencyUnknown, isFalse);

    final lost = (await createCard('c2')).clients['c2']!;
    expect(lost.currencyId, isNull);
    expect(lost.currencyUnknown, isTrue);

    // No group: the company's.
    final plain = (await createCard('c3')).clients['c3']!;
    expect(plain.currencyId, isNull);
    expect(plain.currencyUnknown, isFalse);
  });
}
