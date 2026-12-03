import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:admin/data/models/gallery/gallery_models.dart';
import 'package:admin/data/repositories/gallery_repository.dart';
import 'package:admin/data/services/gallery/gallery_client.dart';
import 'package:admin/ui/features/gallery/view_models/gallery_browse_view_model.dart';

Map<String, Object?> _item(String id) => {
  'id': id,
  'version': 1,
  'kind': 'design',
  'name': 'Item $id',
  'url': 'https://x/templates/$id/x',
  'creator': {'name': 'Jane'},
  'works_for': ['invoice'],
};

/// A gallery that answers from [handler], with the categories every test
/// needs.
GalleryRepository _repo(
  FutureOr<Object> Function(Uri url) handler, {
  List<Uri>? log,
}) => GalleryRepository(
  GalleryClient(
    httpClient: MockClient((r) async {
      log?.add(r.url);
      if (r.url.path.endsWith('/categories')) {
        return http.Response(
          jsonEncode({
            'categories': [
              {'slug': 'invoices', 'label': 'Invoices', 'count': 2},
              {'slug': 'statements', 'label': 'Statements', 'count': 1},
              {'slug': 'sets', 'label': 'Sets', 'count': 1},
            ],
          }),
          200,
        );
      }
      final body = await handler(r.url);
      if (body is http.Response) return body;
      return http.Response(jsonEncode(body), 200);
    }),
  ),
);

void main() {
  test('loads the categories and the first page', () async {
    final vm = GalleryBrowseViewModel(
      repository: _repo(
        (_) => {
          'items': [_item('a1'), _item('b2')],
          'next_cursor': 'c1',
        },
      ),
    );
    await vm.load();
    expect(vm.categories.map((c) => c.slug), [
      'invoices',
      'statements',
      'sets',
    ]);
    expect(vm.items.map((i) => i.id), ['a1', 'b2']);
    expect(vm.hasMore, isTrue);
    expect(vm.loading, isFalse);
  });

  test('a category the gallery no longer lists opens All', () async {
    final log = <Uri>[];
    final vm = GalleryBrowseViewModel(
      repository: _repo((_) => {'items': <Object>[]}, log: log),
      initialCategory: 'gone',
    );
    await vm.load();
    expect(vm.category, '');
    expect(log.last.queryParameters.containsKey('category'), isFalse);
  });

  test('loadMore appends the next page with the cursor', () async {
    final vm = GalleryBrowseViewModel(
      repository: _repo(
        (u) => u.queryParameters['cursor'] == 'c1'
            ? {
                'items': [_item('c3')],
                'next_cursor': null,
              }
            : {
                'items': [_item('a1')],
                'next_cursor': 'c1',
              },
      ),
    );
    await vm.load();
    await vm.loadMore();
    expect(vm.items.map((i) => i.id), ['a1', 'c3']);
    expect(vm.hasMore, isFalse);
    // Nothing more to ask for.
    await vm.loadMore();
    expect(vm.items, hasLength(2));
  });

  test('the Sets category lists sets', () async {
    final vm = GalleryBrowseViewModel(
      repository: _repo(
        (u) => u.path.endsWith('/sets')
            ? {
                'sets': [
                  {
                    'id': 's-studio',
                    'name': 'Studio',
                    'creator': {'name': 'Invoice Ninja', 'official': true},
                    'item_count': 5,
                  },
                ],
              }
            : {'items': <Object>[]},
      ),
      initialCategory: kGallerySetsCategory,
    );
    await vm.load();
    expect(vm.showingSets, isTrue);
    expect(vm.sets.single.name, 'Studio');
    expect(vm.sets.single.itemCount, 5);
  });

  test('a search is debounced and sends the latest text only', () async {
    final log = <Uri>[];
    final vm = GalleryBrowseViewModel(
      repository: _repo((_) => {'items': <Object>[]}, log: log),
      searchDebounce: const Duration(milliseconds: 10),
    );
    await vm.load();
    log.clear();
    vm.setQuery('st');
    vm.setQuery('statement');
    await Future<void>.delayed(const Duration(milliseconds: 40));
    final browses = log.where((u) => u.path.endsWith('/browse')).toList();
    expect(browses, hasLength(1));
    expect(browses.single.queryParameters['q'], 'statement');
    expect(vm.isEmpty, isTrue);
    vm.dispose();
  });

  test('a slow old answer never replaces a newer one', () async {
    final slow = Completer<Object>();
    final vm = GalleryBrowseViewModel(
      repository: _repo(
        (u) => u.queryParameters['category'] == 'invoices'
            ? slow.future
            : {
                'items': [_item('s1')],
              },
      ),
      initialCategory: 'invoices',
    );
    final first = vm.load();
    await Future<void>.delayed(Duration.zero);
    vm.selectCategory('statements');
    await Future<void>.delayed(const Duration(milliseconds: 10));
    slow.complete({
      'items': [_item('old')],
    });
    await first;
    expect(vm.category, 'statements');
    expect(vm.items.map((i) => i.id), ['s1']);
  });

  test('offline is an error the screen can retry', () async {
    var online = false;
    final vm = GalleryBrowseViewModel(
      repository: _repo(
        (_) => online
            ? {
                'items': [_item('a1')],
              }
            : throw http.ClientException('offline'),
      ),
    );
    await vm.load();
    expect(vm.errorCode, GalleryException.network);
    online = true;
    await vm.load();
    expect(vm.errorCode, isNull);
    expect(vm.items, hasLength(1));
  });

  test('GalleryDetailViewModel keeps a withdrawn item to explain it', () async {
    final vm = GalleryDetailViewModel<GalleryItem>(
      ({bool refresh = false}) => throw GalleryException(
        GalleryException.withdrawn,
        item: GalleryItem.fromJson({
          ..._item('ts2'),
          'status': 'withdrawn',
          'withdrawn_reason': 'Withdrawn for security reasons.',
        }),
      ),
    );
    await vm.load();
    expect(vm.errorCode, GalleryException.withdrawn);
    expect(
      vm.withdrawnItem?.withdrawnReason,
      'Withdrawn for security reasons.',
    );
  });

  test('a new category while a page is loading does not stop paging', () async {
    final slowPage = Completer<Object>();
    final vm = GalleryBrowseViewModel(
      repository: _repo((u) {
        if (u.queryParameters['cursor'] == 'c1') return slowPage.future;
        return {
          'items': [_item('a1')],
          'next_cursor': 'c1',
        };
      }),
    );
    await vm.load();
    final more = vm.loadMore();
    expect(vm.loadingMore, isTrue);
    vm.selectCategory('statements');
    await Future<void>.delayed(const Duration(milliseconds: 10));
    slowPage.complete({
      'items': [_item('stale')],
    });
    await more;
    expect(vm.loadingMore, isFalse);
    expect(vm.items.map((i) => i.id), ['a1']);
    expect(vm.hasMore, isTrue, reason: 'the new category can page again');
  });

  test('a second link replaces the category and the search', () async {
    final log = <Uri>[];
    final vm = GalleryBrowseViewModel(
      repository: _repo((_) => {'items': <Object>[]}, log: log),
      initialCategory: 'invoices',
    );
    await vm.load();
    vm.applyLink(category: 'statements');
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(vm.category, 'statements');
    expect(log.last.queryParameters['category'], 'statements');
  });
}
