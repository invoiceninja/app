import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/design_api_model.dart';
import 'package:admin/data/repositories/design_repository.dart';
import 'package:admin/data/services/designs_api.dart';
import 'package:admin/domain/sync/mutation.dart';

class _FakeDesignsApi implements DesignsApi {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// A server design as the bundle sends it. [blocks] null leaves the key out.
DesignApi _server({
  required String id,
  bool isCustom = true,
  bool isDeleted = false,
  List<Object?>? blocks = const [],
}) => DesignApi.fromJson({
  'id': id,
  'name': 'Design $id',
  'is_custom': isCustom,
  'is_deleted': isDeleted,
  'updated_at': 3,
  'design': {
    'body': '<div id="body">Body</div>',
    'header': '',
    'footer': '',
    'includes': '',
    'product': '',
    'task': '',
    'blocks': ?blocks,
  },
});

/// A design this app saved before 2026-10-08 carries `"blocks": []`, which the
/// server prints as a blank page (`isset`). The repository re-saves it through
/// the outbox, which leaves the key out.
void main() {
  late AppDatabase db;
  late DesignRepository repo;
  var mayHeal = true;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    mayHeal = true;
    repo = DesignRepository(db: db, api: _FakeDesignsApi())
      ..mayHealDesigns = (_) => mayHeal;
  });

  tearDown(() async => db.close());

  Future<List<OutboxRow>> updates() async => [
    for (final r in await db.outboxDao.watchAll('co').first)
      if (r.mutationKind == MutationKind.update.wireName) r,
  ];

  test('the flag reads the key, not the parsed list', () {
    expect(_server(id: 'a').sentEmptyBlocks, isTrue);
    expect(_server(id: 'a', blocks: null).sentEmptyBlocks, isFalse);
    expect(
      _server(id: 'a').toJson().containsKey('sent_empty_blocks'),
      isFalse,
      reason: 'the flag never reaches the local payload',
    );
  });

  test('a custom design sent with an empty blocks list is re-saved without '
      'the key', () async {
    await repo.applyBundle(
      companyId: 'co',
      bundle: [_server(id: 'blank')],
    );

    final rows = await updates();
    expect(rows, hasLength(1));
    expect(rows.single.entityId, 'blank');
    final design =
        (jsonDecode(rows.single.payload) as Map<String, dynamic>)['design']
            as Map<String, dynamic>;
    expect(design.containsKey('blocks'), isFalse);
    expect(design['body'], '<div id="body">Body</div>');
  });

  test('nothing is re-saved without the key, for a built-in or deleted '
      'design, or without the gate', () async {
    await repo.applyBundle(
      companyId: 'co',
      bundle: [
        _server(id: 'html', blocks: null),
        _server(id: 'builtin', isCustom: false),
        _server(id: 'deleted', isDeleted: true),
      ],
    );
    expect(await updates(), isEmpty);

    mayHeal = false;
    await repo.applyBundle(
      companyId: 'co',
      bundle: [_server(id: 'blank')],
    );
    expect(await updates(), isEmpty);
  });

  test('a design with unsynced edits keeps its own queued save', () async {
    await repo.applyBundle(
      companyId: 'co',
      bundle: [_server(id: 'blank')],
    );
    expect(await updates(), hasLength(1));

    // The heal's own save is still queued, so the row is dirty: a second
    // refresh that still sees the key queues nothing more.
    await repo.applyBundle(
      companyId: 'co',
      bundle: [_server(id: 'blank')],
    );
    expect(await updates(), hasLength(1));
  });
}
