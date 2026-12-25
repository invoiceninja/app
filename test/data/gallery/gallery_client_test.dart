import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:admin/data/models/gallery/gallery_models.dart';
import 'package:admin/data/repositories/gallery_repository.dart';
import 'package:admin/data/services/gallery/gallery_client.dart';

const _categories = {
  'categories': [
    {
      'slug': 'invoices',
      'label': 'Invoices, quotes & credits',
      'short': 'Invoices',
      'count': 14,
    },
    {'slug': 'sets', 'label': 'Sets', 'count': 4},
  ],
};

const _item = {
  'id': 'TS2',
  'version': 3,
  'kind': 'template',
  'name': 'Color statement',
  'url': 'https://www.invoiceninja.org/templates/ts2/color-statement',
  'creator': {'name': 'Invoice Ninja', 'official': true},
  'categories': ['statements'],
  'works_for': ['statement'],
  'runs_on': ['client'],
  'adapts_to': {
    'logo': true,
    'colours': false,
    'language': true,
    'visual_designer': false,
    'paper': ['a4', 'letter'],
  },
  'min_version': '5.14.0',
  'status': 'published',
  'sets': [
    {'id': 's-studio', 'name': 'Studio', 'path': '/templates/sets/s-studio'},
  ],
  'previews': [
    {'page': 2, 'width': 1200, 'height': 1552, 'url': 'https://m/2.webp'},
    {'page': 1, 'width': 1200, 'height': 1552, 'url': 'https://m/1.webp'},
  ],
  'added_label': '1,240+',
  'future_field': {'ignored': true},
  'content': {
    'design': {'body': '<b>x</b>'},
    'entities': 'client',
  },
};

http.Response _json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

void main() {
  group('GalleryClient', () {
    test('reads an item and ignores fields it does not know', () async {
      late Uri seen;
      final client = GalleryClient(
        baseUrl: 'http://user-portal.test/api/v1',
        httpClient: MockClient((r) async {
          seen = r.url;
          return _json(_item);
        }),
      );
      final item = await client.item('ts2');
      expect(seen.toString(), 'http://user-portal.test/api/v1/items/ts2');
      expect(item.id, 'ts2');
      expect(item.kind, GalleryKind.template);
      expect(item.worksFor, ['statement']);
      expect(item.adaptsTo.colours, isFalse);
      expect(item.adaptsTo.paper, ['a4', 'letter']);
      expect(item.previews.map((p) => p.page), [1, 2]);
      expect(item.sets.single.id, 's-studio');
      expect(item.addedLabel, '1,240+');
      expect(item.content?['entities'], 'client');
      expect(item.description, isNull);
      expect(item.fields, isNull);
    });

    test('browse sends only the query: nothing about the caller', () async {
      late http.BaseRequest seen;
      final client = GalleryClient(
        httpClient: MockClient((r) async {
          seen = r;
          return _json({
            'items': [_item],
            'next_cursor': 'abc',
          });
        }),
      );
      final page = await client.browse(
        category: 'statements',
        query: '  aging ',
        sort: GallerySort.newest,
      );
      expect(page.items.single.name, 'Color statement');
      expect(page.nextCursor, 'abc');
      expect(seen.url.path, '/api/v1/browse');
      expect(seen.url.queryParameters, {
        'category': 'statements',
        'q': 'aging',
        'sort': 'newest',
        'limit': '24',
      });
      expect(seen.headers.keys.map((k) => k.toLowerCase()), ['accept']);
    });

    test('an API error carries its code', () async {
      final client = GalleryClient(
        httpClient: MockClient(
          (_) async => _json({
            'error': {'code': 'not_found', 'message': 'Not found.'},
          }, 404),
        ),
      );
      await expectLater(
        client.item('zz9'),
        throwsA(
          isA<GalleryException>().having(
            (e) => e.code,
            'code',
            GalleryException.notFound,
          ),
        ),
      );
    });

    test('a withdrawn item is still described', () async {
      final client = GalleryClient(
        httpClient: MockClient(
          (_) async => _json({
            'error': {
              'code': 'withdrawn',
              'message': 'Withdrawn.',
              'item': {..._item, 'status': 'withdrawn'},
            },
          }, 410),
        ),
      );
      await expectLater(
        client.item('ts2'),
        throwsA(
          isA<GalleryException>()
              .having((e) => e.code, 'code', 'withdrawn')
              .having((e) => e.item?.withdrawn, 'item', isTrue),
        ),
      );
    });

    test("the old website's HTML is not the gallery", () async {
      final client = GalleryClient(
        httpClient: MockClient(
          (_) async => http.Response('<!doctype html><p>WordPress', 200),
        ),
      );
      await expectLater(
        client.categories(),
        throwsA(
          isA<GalleryException>().having(
            (e) => e.code,
            'code',
            GalleryException.invalid,
          ),
        ),
      );
    });

    test('no answer at all is a network error', () async {
      final client = GalleryClient(
        httpClient: MockClient((_) async => throw http.ClientException('x')),
      );
      await expectLater(
        client.categories(),
        throwsA(
          isA<GalleryException>().having(
            (e) => e.code,
            'code',
            GalleryException.network,
          ),
        ),
      );
    });

    test('the website for an API base', () {
      expect(
        galleryWebsiteUrl('https://www.invoiceninja.org/api/v1'),
        'https://www.invoiceninja.org',
      );
      expect(
        galleryWebsiteUrl('http://user-portal.test/api/v1/'),
        'http://user-portal.test',
      );
    });
  });

  group('GalleryRepository availability', () {
    test('passes once the gallery answers, and keeps the answer', () async {
      var calls = 0;
      final repo = GalleryRepository(
        GalleryClient(
          httpClient: MockClient((_) async {
            calls++;
            return _json(_categories);
          }),
        ),
      );
      expect(repo.available.value, isNull);
      final results = await Future.wait([
        repo.ensureAvailable(),
        repo.ensureAvailable(),
      ]);
      expect(results, [true, true]);
      expect(calls, 1, reason: 'single-flight');
      expect(await repo.ensureAvailable(), isTrue);
      expect(calls, 1);
      // The check's categories are reused.
      expect((await repo.categories()).first.short, 'Invoices');
      expect(calls, 1);
    });

    test('the old website fails it, and is asked again only after the '
        'back-off', () async {
      var now = DateTime.utc(2026, 12, 3, 12);
      var calls = 0;
      var live = false;
      final repo = GalleryRepository(
        GalleryClient(
          httpClient: MockClient((_) async {
            calls++;
            return live
                ? _json(_categories)
                : http.Response('<html>old site</html>', 200);
          }),
        ),
        clock: () => now,
      );
      expect(await repo.ensureAvailable(), isFalse);
      expect(repo.available.value, isFalse);
      live = true;
      now = now.add(const Duration(minutes: 29));
      expect(await repo.ensureAvailable(), isFalse);
      expect(calls, 1);
      now = now.add(const Duration(minutes: 2));
      expect(await repo.ensureAvailable(), isTrue);
      expect(repo.available.value, isTrue);
    });

    test('a gallery with nothing in it yet is not live', () async {
      final repo = GalleryRepository(
        GalleryClient(
          httpClient: MockClient(
            (_) async => _json({
              'categories': [
                {'slug': 'invoices', 'label': 'Invoices', 'count': 0},
              ],
            }),
          ),
        ),
      );
      expect(await repo.ensureAvailable(), isFalse);
    });

    test(
      'an item is asked for again after a while: it may be withdrawn',
      () async {
        var now = DateTime.utc(2027);
        var calls = 0;
        final repo = GalleryRepository(
          GalleryClient(
            httpClient: MockClient((_) async {
              calls++;
              return _json({'id': 'ts2', 'version': 1, 'kind': 'template'});
            }),
          ),
          clock: () => now,
        );
        await repo.item('ts2');
        await repo.item('ts2');
        expect(calls, 1);
        now = now.add(GalleryRepository.itemFreshFor);
        await repo.item('ts2');
        expect(calls, 2);
      },
    );

    test('offline retries sooner', () async {
      var now = DateTime.utc(2026, 12, 3, 12);
      var calls = 0;
      final repo = GalleryRepository(
        GalleryClient(
          httpClient: MockClient((_) async {
            calls++;
            throw http.ClientException('offline');
          }),
        ),
        clock: () => now,
      );
      expect(await repo.ensureAvailable(), isFalse);
      now = now.add(const Duration(seconds: 61));
      expect(await repo.ensureAvailable(), isFalse);
      expect(calls, 2);
    });

    test('an empty category list is not a live gallery', () async {
      final repo = GalleryRepository(
        GalleryClient(
          httpClient: MockClient(
            (_) async => _json({'categories': <Object>[]}),
          ),
        ),
      );
      expect(await repo.ensureAvailable(), isFalse);
    });
  });

  group('the preview gallery', () {
    late ValueNotifier<bool> on;
    late List<String> asked;
    late bool publicLive;
    late GalleryRepository repo;

    GalleryClient client(String host, bool Function() live) => GalleryClient(
      baseUrl: 'https://$host/api/v1',
      httpClient: MockClient((r) async {
        asked.add(r.url.host);
        return live() ? _json(_categories) : http.Response('<html>', 404);
      }),
    );

    setUp(() {
      on = ValueNotifier(false);
      addTearDown(on.dispose);
      asked = [];
      publicLive = false;
      repo = GalleryRepository(
        client('public.test', () => publicLive),
        preview: client('preview.test', () => true),
        previewEnabled: on,
      );
    });

    test('is never asked while the switch is off', () async {
      expect(await repo.ensureAvailable(), isFalse);
      expect(asked, ['public.test']);
    });

    test('stands in for a public one that is not live, at once, and goes with '
        'the switch', () async {
      // Refused, so inside the 30-minute back-off.
      await repo.ensureAvailable();
      on.value = true;
      expect(await repo.ensureAvailable(), isTrue);
      expect(repo.available.value, isTrue);
      expect(repo.websiteUrl, 'https://preview.test');
      expect(asked, ['public.test', 'public.test', 'preview.test']);

      on.value = false;
      expect(repo.available.value, isFalse);
      expect(repo.seenLive, isFalse);
      expect(repo.websiteUrl, 'https://public.test');
      expect(asked, hasLength(3), reason: 'turning it off asks nobody');
      expect(await repo.ensureAvailable(), isFalse);
      expect(asked.last, 'public.test');
    });

    test('changes nothing once the public one is live', () async {
      publicLive = true;
      expect(await repo.ensureAvailable(), isTrue);
      on.value = true;
      on.value = false;
      expect(repo.available.value, isTrue);
      expect(asked, ['public.test']);
    });

    test('an answer asked for before the switch does not undo it', () async {
      final held = Completer<http.Response>();
      var first = true;
      repo = GalleryRepository(
        GalleryClient(
          baseUrl: 'https://public.test/api/v1',
          httpClient: MockClient((_) async {
            if (!first) return http.Response('<html>', 404);
            first = false;
            return held.future;
          }),
        ),
        preview: client('preview.test', () => true),
        previewEnabled: on,
      );
      final before = repo.ensureAvailable();
      on.value = true;
      expect(await repo.ensureAvailable(), isTrue);
      held.complete(http.Response('<html>', 404));
      expect(await before, isTrue);
      expect(repo.available.value, isTrue);
    });
  });

  test('an odd error body is still a GalleryException, and the check backs '
      'off', () async {
    var now = DateTime.utc(2026, 12, 3, 12);
    var calls = 0;
    final repo = GalleryRepository(
      GalleryClient(
        httpClient: MockClient((_) async {
          calls++;
          return _json({
            'error': {
              'code': 7,
              'message': {'en': 'nope'},
            },
          }, 500);
        }),
      ),
      clock: () => now,
    );
    expect(await repo.ensureAvailable(), isFalse);
    // A 5xx is transient: the short back-off.
    now = now.add(const Duration(seconds: 30));
    expect(await repo.ensureAvailable(), isFalse);
    expect(calls, 1);
  });

  test('on the web a failed fetch waits the long back-off: the old site '
      'reads as one', () async {
    var now = DateTime.utc(2026, 12, 3, 12);
    var calls = 0;
    final repo = GalleryRepository(
      GalleryClient(
        httpClient: MockClient((_) async {
          calls++;
          throw http.ClientException('Failed to fetch');
        }),
      ),
      clock: () => now,
      isWeb: true,
    );
    expect(await repo.ensureAvailable(), isFalse);
    now = now.add(const Duration(minutes: 5));
    expect(await repo.ensureAvailable(), isFalse);
    expect(calls, 1);
  });

  test('an item with an ID the app cannot route to is left out of a list', () {
    final page = GalleryPage.fromJson({
      'items': [
        {'id': 'ts2', 'name': 'ok'},
        {'id': '../x', 'name': 'bad'},
        {'id': 7, 'name': 'bad'},
      ],
    });
    expect(page.items.map((i) => i.id), ['ts2']);
  });

  test('a busy or failing gallery is a transient failure; the old site is '
      'not', () async {
    final busy = GalleryRepository(
      GalleryClient(
        httpClient: MockClient(
          (_) async => _json({
            'error': {'code': 'rate_limited', 'message': 'Slow down'},
          }, 429),
        ),
      ),
    );
    expect(await busy.ensureAvailable(), isFalse);
    expect(busy.lastFailureTransient, isTrue);

    final old = GalleryRepository(
      GalleryClient(
        httpClient: MockClient((_) async => http.Response('<html>', 404)),
      ),
    );
    expect(await old.ensureAvailable(), isFalse);
    expect(old.lastFailureTransient, isFalse);
  });
}
