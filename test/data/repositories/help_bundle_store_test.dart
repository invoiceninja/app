import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/repositories/help_bundle_store.dart';
import 'package:admin/data/repositories/help_repository.dart';
import 'package:admin/data/services/help/help_guide_client.dart';

/// The guide's offline copy: downloaded on the panel's first open, kept in
/// Drift, re-checked by ETag at most daily, and answering a topic the way the
/// guide does — alias, topic, then each parent.
void main() {
  const base = 'https://guide.example.test';
  final bundle = File(
    'test/fixtures/help/bundle_desktop.json',
  ).readAsStringSync();

  late AppDatabase db;
  late List<http.Request> sent;
  late DateTime now;
  late String? servedBase;
  late int status;

  HelpBundleStore store({String? guide = base}) => HelpBundleStore(
    dao: db.helpBundlesDao,
    client: HelpGuideClient(
      baseUrl: () => guide,
      httpClient: MockClient((r) async {
        sent.add(r);
        if (status == 304) return http.Response('', 304);
        if (status != 200) return http.Response('', status);
        return http.Response(bundle, 200, headers: {'etag': '"v1"'});
      }),
    ),
    baseUrl: () => servedBase,
    clock: () => now,
  );

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    sent = [];
    now = DateTime.utc(2026, 12, 15, 12);
    servedBase = base;
    status = 200;
  });
  tearDown(() => db.close());

  test(
    'the first refresh downloads and stores it; answers come from it',
    () async {
      final s = store();
      expect(await s.answer('desktop', 'tasks'), isNull);
      expect(s.ready.value, isFalse);
      await s.refreshIfDue('desktop');
      expect(sent, hasLength(1));
      expect(sent.single.url.path, '/docs/api/v1/help/desktop/bundle.json');
      expect(s.ready.value, isTrue);

      final exact = await s.answer('desktop', 'tasks.@timer_panel');
      expect(exact!.exact, isTrue);
      expect(exact.section!.id, 'timers-everywhere');

      // A parent answers a topic the copy has no claim for.
      final parent = await s.answer('desktop', 'tasks.view.time_log');
      expect(parent!.exact, isFalse);
      expect(parent.resolved, 'tasks');
      expect(parent.topic, 'tasks.view.time_log');

      // An exact alias first.
      final alias = await s.answer('desktop', 'activities');
      expect(alias!.resolved, 'activity');

      expect(await s.answer('desktop', 'nothing.at.all'), isNull);
    },
  );

  test('it is checked at most daily, by ETag', () async {
    final s = store();
    await s.refreshIfDue('desktop');
    await s.refreshIfDue('desktop');
    expect(sent, hasLength(1));

    now = now.add(const Duration(days: 1, minutes: 1));
    status = 304;
    await s.refreshIfDue('desktop');
    expect(sent, hasLength(2));
    expect(sent.last.headers['If-None-Match'], '"v1"');
    // The 304 counts as a check.
    await s.refreshIfDue('desktop');
    expect(sent, hasLength(2));
    expect(await s.answer('desktop', 'tasks'), isNotNull);
  });

  test('a failed check is asked again next time', () async {
    final s = store();
    await s.refreshIfDue('desktop');
    now = now.add(const Duration(days: 2));
    status = 500;
    await s.refreshIfDue('desktop');
    await s.refreshIfDue('desktop');
    expect(sent, hasLength(3));
    expect(await s.answer('desktop', 'tasks'), isNotNull);
  });

  test(
    'start-up re-checks a stored copy but never downloads a first one',
    () async {
      final s = store();
      await s.checkAtStartup('desktop');
      expect(sent, isEmpty);
      await s.refreshIfDue('desktop');
      now = now.add(const Duration(days: 2));
      final later = store();
      await later.checkAtStartup('desktop');
      expect(later.ready.value, isTrue);
      expect(sent, hasLength(2));
    },
  );

  test('a copy from another guide never answers', () async {
    await store().refreshIfDue('desktop');
    servedBase = 'https://preview.example.test';
    final other = store(guide: servedBase);
    expect(await other.answer('desktop', 'tasks'), isNull);
  });

  test('offline, the repository answers from the copy', () async {
    final s = store();
    await s.refreshIfDue('desktop');
    final offlineClient = HelpGuideClient(
      baseUrl: () => base,
      httpClient: MockClient((_) async => throw const SocketException('x')),
    );
    final repo = HelpRepository(offlineClient, offline: s);
    final lookup = await repo.answer('desktop', 'tasks.@timer_panel');
    expect(lookup, isA<HelpFound>());
    expect((lookup as HelpFound).fromBundle, isTrue);
  });
}
