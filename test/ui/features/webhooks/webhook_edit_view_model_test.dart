import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/webhook.dart';
import 'package:admin/data/repositories/webhook_repository.dart';
import 'package:admin/data/services/webhooks_api.dart';
import 'package:admin/ui/features/webhooks/view_models/webhook_edit_view_model.dart';

class _FakeApi implements WebhooksApi {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  late AppDatabase db;
  late WebhookRepository repo;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = WebhookRepository(db: db, api: _FakeApi());
  });
  tearDown(() => db.close());

  Future<List<Webhook>> saved() => repo.watchPage(companyId: 'co').first;

  WebhookEditViewModel build({Webhook? existing}) =>
      WebhookEditViewModel(repo: repo, companyId: 'co', existing: existing);

  test('a webhook for several events is saved as one for each', () async {
    final vm = build()
      ..setTargetUrl('https://example.com/hook')
      ..setRestMethod('put')
      ..addHeader('X-Key', 'secret')
      ..setEventId('1')
      ..addEvent('2')
      ..addEvent('3')
      ..addEvent('4')
      ..removeEvent('3');
    expect(await vm.save(), isNotNull);

    final hooks = await saved();
    expect(hooks.map((h) => h.eventId).toSet(), {'1', '2', '4'});
    expect(hooks, hasLength(3));
    for (final h in hooks) {
      expect(h.targetUrl, 'https://example.com/hook');
      expect(h.restMethod, 'put');
      expect(h.headers, {'X-Key': 'secret'});
    }
    expect(hooks.map((h) => h.id).toSet(), hasLength(3));
  });

  test('an event is only ever added once', () async {
    final vm = build()
      ..setTargetUrl('https://example.com')
      ..setEventId('1')
      ..addEvent('1')
      ..addEvent('2')
      ..addEvent('2')
      ..addEvent('')
      // Chosen as the main one after it was added.
      ..setEventId('2');
    await vm.save();
    expect((await saved()).map((h) => h.eventId), ['2']);
  });

  test('saved again, the others are not made twice', () async {
    final vm = build()
      ..setTargetUrl('https://example.com')
      ..setEventId('1')
      ..addEvent('2');
    await vm.save();
    vm.setRestMethod('put');
    await vm.save();
    expect((await saved()).where((h) => h.eventId == '2'), hasLength(1));
  });
}
