import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/repositories/user_settings_repository.dart';
import 'package:admin/data/repositories/user_settings_sync_dispatcher.dart';
import 'package:admin/data/services/user_settings_api.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/sync/mutation.dart';
import 'package:admin/domain/welcome.dart';

/// `company_user.flutter_settings` (server v5.14.1): this app's own settings,
/// which React's saves can't put back. Everything above the repository still
/// sees `flutter_` keys in one map; these tests are about where they are kept,
/// and the one move from `company_user.settings`
/// (docs/user-settings-storage.md).
///
/// [_Api] stands in for the server: its patch route is
/// `CompanyUserController::updateFlutterSettings`.
class _Api implements UserSettingsApi {
  /// Every patch sent, and every whole body.
  final own = <Map<String, Object?>>[];
  final whole = <Map<String, dynamic>>[];

  Map<String, dynamic> settings = {};

  /// Null for a server before v5.14.1.
  Map<String, dynamic>? flutterSettings = {};

  @override
  Future<Map<String, dynamic>?> update({
    required String userId,
    required Map<String, dynamic> body,
    required String idempotencyKey,
  }) async {
    whole.add(body);
    settings = Map<String, dynamic>.from(
      (body['company_user'] as Map)['settings'] as Map,
    );
    return {
      'data': {'settings': settings, 'flutter_settings': ?flutterSettings},
    };
  }

  @override
  Future<Map<String, dynamic>?> patchOwn({
    required String userId,
    required Map<String, Object?> patch,
    required String idempotencyKey,
  }) async {
    own.add(patch);
    flutterSettings = applySettingsPatch(flutterSettings!, patch);
    return {
      'data': {
        'id': userId,
        'company_user': {
          'settings': settings,
          'flutter_settings': flutterSettings,
        },
      },
    };
  }
}

void main() {
  late AppDatabase db;
  late UserSettingsRepository repo;
  late _Api api;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = UserSettingsRepository(db: db);
    api = _Api();
  });
  tearDown(() => db.close());

  Future<void> capture(
    Map<String, dynamic> settings, {
    Map<String, dynamic>? own,
    bool active = true,
  }) => applyServerSettings(
    db,
    companyId: 'co',
    userId: 'u1',
    settings: settings,
    flutterSettings: own,
    nowMs: 1,
    pushLocal: active,
  );

  Future<List<OutboxRow>> queued() => db.select(db.outbox).get();

  /// Sends everything queued, as the outbox does.
  Future<void> drain() async {
    final dispatcher = UserSettingsSyncDispatcher(api: api, repo: repo);
    for (final row in await queued()) {
      await dispatcher.dispatch(row: row, kind: MutationKind.update);
      await db.outboxDao.deleteRow(row.id);
    }
  }

  const old = {
    'accent_color': '#ff0000',
    'flutter_dashboard': {
      'panels': ['overview|1'],
    },
    'table_columns': {
      'EntityType.client': ['name'],
    },
  };

  test('an older server: everything stays where it was', () async {
    api.flutterSettings = null;
    await capture(old);
    await repo.patchSettings(
      companyId: 'co',
      patch: {'flutter_dashboard.grouping': 'month'},
    );
    await drain();
    expect(api.own, isEmpty);
    final sent = api.whole.single['company_user'] as Map;
    expect(sent['settings'], {
      ...old,
      'flutter_dashboard': {
        'panels': ['overview|1'],
        'grouping': 'month',
      },
    });
  });

  test('a change is sent as paths of its own object', () async {
    api.flutterSettings = {'moved': 1};
    await capture({'accent_color': '#ff0000'}, own: {'moved': 1});
    expect(await queued(), isEmpty);
    await repo.patchSettings(
      companyId: 'co',
      patch: {
        'flutter_dashboard.grouping': 'month',
        'flutter_saved_views.a': null,
      },
    );
    await repo.setColumns(
      companyId: 'co',
      entityType: EntityType.recurringInvoice,
      columns: ['number', 'client'],
    );
    await drain();
    expect(api.whole, isEmpty, reason: 'nothing of React\'s is replaced');
    expect(api.own.single, {
      'dashboard.grouping': 'month',
      'saved_views.a': null,
      'table_columns.recurringInvoice': ['number', 'client'],
    });
  });

  group('the first time the server has it', () {
    Future<void> dashboard(Object? expected) async =>
        expect((await repo.getSettings('co'))!['flutter_dashboard'], expected);

    test('what was kept in settings is ours, and nothing is sent', () async {
      await capture(old, own: {});
      await dashboard({
        'panels': ['overview|1'],
      });
      expect(
        await repo.getColumns(companyId: 'co', entityType: EntityType.client),
        ['name'],
      );
      expect(await queued(), isEmpty);
    });

    test('the first change moves it all, once', () async {
      api.settings = {...old};
      await capture(old, own: {});
      await repo.patchSettings(
        companyId: 'co',
        patch: {'flutter_dashboard.grouping': 'month'},
      );
      await drain();
      expect(api.flutterSettings, {
        'dashboard': {
          'panels': ['overview|1'],
          'grouping': 'month',
        },
        'table_columns': {
          'client': ['name'],
        },
        'moved': 1,
      });
      expect(api.own, hasLength(2), reason: 'it looks first');
      expect(api.own.first, isEmpty);

      await repo.patchSettings(
        companyId: 'co',
        patch: {'flutter_dashboard.grouping': 'week'},
      );
      await drain();
      expect(api.own.last, {'dashboard.grouping': 'week'});
      expect(api.own, hasLength(3));
      await dashboard({
        'panels': ['overview|1'],
        'grouping': 'week',
      });
    });

    test('a device that wakes late puts nothing back', () async {
      api.settings = {...old};
      await capture(old, own: {});
      await repo.patchSettings(companyId: 'co', patch: {'flutter_welcome': 1});
      // Closed before it was sent. Another device moved, and went on.
      api.flutterSettings = {
        'moved': 1,
        'dashboard': {
          'panels': ['tasks|1'],
        },
        'table_columns': {
          'client': ['balance'],
        },
      };
      await drain();
      expect(api.flutterSettings!['dashboard'], {
        'panels': ['tasks|1'],
      });
      expect(api.flutterSettings!['welcome'], 1);
      await dashboard({
        'panels': ['tasks|1'],
      });
      expect(
        await repo.getColumns(companyId: 'co', entityType: EntityType.client),
        ['balance'],
      );
    });

    test('a change that waited through the update is not lost', () async {
      // Queued on an earlier build, and sent before the first refresh.
      await capture(old);
      await repo.patchSettings(
        companyId: 'co',
        patch: {'flutter_dashboard.grouping': 'month'},
      );
      api
        ..settings = {...old}
        ..flutterSettings = {
          'moved': 1,
          'dashboard': {
            'panels': ['tasks|1'],
          },
        };
      await drain();
      expect(api.flutterSettings!['dashboard'], {
        'panels': ['tasks|1'],
        'grouping': 'month',
      });
    });
  });

  test('once moved, a stale save from the web app changes nothing', () async {
    const own = {
      'moved': 1,
      'dashboard': {'grouping': 'week'},
    };
    await capture(old, own: own);
    expect((await repo.getSettings('co'))!['flutter_dashboard'], {
      'grouping': 'week',
    });
    expect(
      await repo.getColumns(companyId: 'co', entityType: EntityType.client),
      isNull,
    );
    expect(await queued(), isEmpty);
  });

  test("a patch's answer is stored, with another device's change", () async {
    await capture({}, own: {'moved': 1});
    await repo.patchSettings(
      companyId: 'co',
      patch: {'flutter_dashboard.grouping': 'month'},
    );
    api
      ..settings = {'accent_color': '#00ff00'}
      ..flutterSettings = {
        'moved': 1,
        'welcome': {'v': 1},
      };
    await drain();
    final settings = (await repo.getSettings('co'))!;
    expect(settings['flutter_welcome'], {'v': 1});
    expect(settings['accent_color'], '#00ff00');
  });

  test("PHP's [] is an empty object", () async {
    await capture({}, own: {'moved': 1});
    await repo.applyOwnResponse(
      companyId: 'co',
      response: {
        'data': {
          'company_user': {
            'settings': <Object>[],
            'flutter_settings': <Object>[],
          },
        },
      },
    );
    await repo.patchSettings(companyId: 'co', patch: {'flutter_welcome': 1});
    await drain();
    expect(api.flutterSettings, {'welcome': 1, 'moved': 1});
  });

  group('a profile save', () {
    const own = {
      'moved': 1,
      'dashboard': {'grouping': 'week'},
    };

    test('before the move, still carries ours', () async {
      await capture(old, own: {});
      final sent = await repo.withFreshAppKeys(
        companyId: 'co',
        userId: 'u1',
        settings: {'accent_color': '#0000ff', 'flutter_dashboard': 'stale'},
      );
      expect(sent['flutter_dashboard'], old['flutter_dashboard']);
    });

    test('sends what it had: our settings are not in it', () async {
      await capture(old, own: own);
      const body = {'accent_color': '#0000ff', 'flutter_dashboard': 'stale'};
      expect(
        await repo.withFreshAppKeys(
          companyId: 'co',
          userId: 'u1',
          settings: body,
        ),
        body,
      );
    });

    test('answers without them, and they are kept', () async {
      await capture(old, own: own);
      await repo.applyProfileSaveSettings(
        companyId: 'co',
        userId: 'u1',
        settings: {...old, 'accent_color': '#0000ff'},
      );
      final settings = (await repo.getSettings('co'))!;
      expect(settings['accent_color'], '#0000ff');
      expect(settings['flutter_dashboard'], {'grouping': 'week'});
      expect(await queued(), isEmpty);
    });
  });

  test('the marker for all this is never sent', () async {
    await db.userSettingsDao.upsert(
      const UserSettingsCompanion(
        companyId: Value('co'),
        userId: Value('u1'),
        updatedAt: Value(0),
        extraJson: Value('{"accent_color":"#fff","$kOwnSettingsMarker":""}'),
      ),
    );
    final body = await repo.putBodyFor(
      companyId: 'co',
      change: const UserSettingsChange(),
    );
    expect(jsonEncode(body), isNot(contains(kOwnSettingsMarker)));
  });

  test('a path set again counts last, over a whole object set between', () {
    final change = const UserSettingsChange(patch: {'flutter_a.x': 1})
        .merge(
          const UserSettingsChange(
            patch: {
              'flutter_a': {'x': 1, 'y': 2},
            },
          ),
        )
        .merge(const UserSettingsChange(patch: {'flutter_a.x': 3}));
    expect(applySettingsPatch({}, change.patch), {
      'flutter_a': {'x': 3, 'y': 2},
    });
    expect(change.patch.keys, ['flutter_a', 'flutter_a.x']);
  });

  test('someone welcomed on another device is not welcomed again', () {
    SignInFacts facts(Map<String, dynamic>? own) => SignInFacts(
      userKey: 'k',
      isSignup: false,
      companyUserSettings: const [{}],
      flutterSettings: [own],
    );
    expect(facts(null).serverSaysWelcomed, isFalse);
    expect(facts({}).serverSaysWelcomed, isFalse);
    expect(facts({'welcome': <String, dynamic>{}}).serverSaysWelcomed, isTrue);
  });
}
