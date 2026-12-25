import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/router.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/repositories/gallery_repository.dart';
import 'package:admin/data/services/gallery/gallery_client.dart';
import 'package:admin/ui/core/widgets/in_scrollbar.dart';

import '../../../_localization_helper.dart';

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status);

const _categories = {
  'categories': [
    {'slug': 'invoices', 'label': 'Invoices', 'count': 3},
    {'slug': 'statements', 'label': 'Statements', 'count': 3},
  ],
};

Map<String, Object?> _item(String id, {int previews = 0}) => {
  'id': id,
  'version': 1,
  'kind': 'design',
  'name': 'Name-$id',
  'url': 'https://www.invoiceninja.org/templates/$id/x',
  'creator': {'name': 'Invoice Ninja', 'official': true},
  'works_for': ['invoice'],
  'min_version': '5.14.0',
  'status': 'published',
  'previews': [
    for (var i = 1; i <= previews; i++)
      {'page': i, 'width': 1200, 'height': 1552, 'url': 'bad:$i'},
  ],
  'content': {
    'design': {'body': 'x'},
  },
};

/// A live gallery; [browsed] collects each browse request's query.
GalleryRepository _live({List<String>? browsed, int previews = 0}) =>
    GalleryRepository(
      GalleryClient(
        httpClient: MockClient((r) async {
          final path = r.url.path;
          if (path.endsWith('/categories')) return _json(_categories);
          if (path.endsWith('/browse')) {
            browsed?.add(r.url.query);
            return _json({
              'items': [_item('aaa'), _item('bbb')],
            });
          }
          if (path.contains('/sets/')) {
            final id = path.split('/').last;
            return _json({'id': id, 'name': 'Set-$id', 'items': <Object>[]});
          }
          return _json(_item(path.split('/').last, previews: previews));
        }),
      ),
    );

/// The app's own gallery routes, in an indexed-stack shell like the app's, so
/// the gallery stays mounted while another branch shows.
GoRouter _router(String at) => GoRouter(
  initialLocation: at,
  routes: [
    StatefulShellRoute.indexedStack(
      builder: (_, _, shell) => shell,
      branches: [
        for (final page in ['clients', 'dashboard', 'invoices'])
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/$page',
                builder: (_, _) => Material(child: Text('$page page')),
              ),
            ],
          ),
        StatefulShellBranch(routes: [galleryRoute()]),
      ],
    ),
  ],
);

Future<void> _pump(
  WidgetTester tester,
  GalleryRepository repo,
  GoRouter router, {
  Size size = const Size(1280, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(router.dispose);
  await tester.pumpWidget(
    Provider<GalleryRepository>.value(
      value: repo,
      child: MaterialApp.router(
        scrollBehavior: const InScrollBehavior(),
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        routerConfig: router,
      ),
    ),
  );
}

void main() {
  group('a second link', () {
    testWidgets('shows the second item, not the first', (tester) async {
      final router = _router('/gallery/aaa');
      await _pump(tester, _live(), router);
      await tester.pumpAndSettle();
      expect(find.text('Name-aaa'), findsWidgets);
      router.go('/gallery/bbb');
      await tester.pumpAndSettle();
      expect(find.text('Name-bbb'), findsWidgets);
      expect(find.text('Name-aaa'), findsNothing);
    });

    testWidgets('after leaving the gallery too', (tester) async {
      final router = _router('/gallery/aaa');
      await _pump(tester, _live(), router);
      await tester.pumpAndSettle();
      router.go('/invoices');
      await tester.pumpAndSettle();
      router.go('/gallery/bbb');
      await tester.pumpAndSettle();
      expect(find.text('Name-bbb'), findsWidgets);
    });

    testWidgets('shows the second set', (tester) async {
      final router = _router('/gallery/set/s-one');
      await _pump(tester, _live(), router);
      await tester.pumpAndSettle();
      router.go('/gallery/set/s-two');
      await tester.pumpAndSettle();
      expect(find.textContaining('Set-s-two'), findsWidgets);
      expect(find.textContaining('Set-s-one'), findsNothing);
    });
  });

  group('the category', () {
    testWidgets('is kept when a template is opened and left', (tester) async {
      final browsed = <String>[];
      final router = _router('/gallery?category=statements');
      await _pump(tester, _live(browsed: browsed), router);
      await tester.pumpAndSettle();
      router.go('/gallery/aaa');
      await tester.pumpAndSettle();
      router.go('/gallery');
      await tester.pumpAndSettle();
      expect(browsed, hasLength(1), reason: 'nothing was asked for again');
      expect(browsed.single, contains('category=statements'));
    });

    testWidgets('follows another link', (tester) async {
      final browsed = <String>[];
      final router = _router('/gallery?category=statements');
      await _pump(tester, _live(browsed: browsed), router);
      await tester.pumpAndSettle();
      router.go('/invoices');
      await tester.pumpAndSettle();
      router.go('/gallery?category=invoices');
      await tester.pumpAndSettle();
      expect(browsed.last, contains('category=invoices'));
    });

    testWidgets('follows the same link again after another tab', (
      tester,
    ) async {
      final browsed = <String>[];
      final router = _router('/gallery?category=statements');
      await _pump(tester, _live(browsed: browsed), router);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Invoices'));
      await tester.pumpAndSettle();
      expect(browsed.last, contains('category=invoices'));
      router.go('/invoices');
      await tester.pumpAndSettle();
      router.go('/gallery?category=statements');
      await tester.pumpAndSettle();
      expect(browsed.last, contains('category=statements'));
    });
  });

  group('before the gallery is live', () {
    testWidgets('a page open on the preview is left when the Debug Panel\'s '
        'switch goes off', (tester) async {
      final on = ValueNotifier(true);
      addTearDown(on.dispose);
      final repo = GalleryRepository(
        GalleryClient(
          httpClient: MockClient((_) async => http.Response('<html>', 404)),
        ),
        preview: GalleryClient(
          httpClient: MockClient(
            (r) async => r.url.path.endsWith('/categories')
                ? _json(_categories)
                : _json(_item('aaa')),
          ),
        ),
        previewEnabled: on,
      );
      await _pump(tester, repo, _router('/gallery/aaa'));
      await tester.pumpAndSettle();
      expect(find.text('Name-aaa'), findsWidgets);
      on.value = false;
      await tester.pumpAndSettle();
      expect(find.text('Name-aaa'), findsNothing);
      expect(find.textContaining('page'), findsOneWidget);
    });

    testWidgets('nothing of it is drawn while the check runs', (tester) async {
      final answer = Completer<http.Response>();
      final repo = GalleryRepository(
        GalleryClient(httpClient: MockClient((_) => answer.future)),
      );
      await _pump(tester, repo, _router('/gallery'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(AppBar), findsNothing);
      expect(find.byIcon(Icons.open_in_new), findsNothing);
      answer.complete(http.Response('<html>', 404));
      await tester.pumpAndSettle();
      expect(find.textContaining('page'), findsOneWidget);
    });

    testWidgets('a check that fails later leaves the user where they are', (
      tester,
    ) async {
      final answer = Completer<http.Response>();
      final repo = GalleryRepository(
        GalleryClient(httpClient: MockClient((_) => answer.future)),
      );
      final router = _router('/gallery');
      await _pump(tester, repo, router);
      await tester.pump();
      router.go('/invoices');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      answer.complete(http.Response('<html>', 404));
      await tester.pumpAndSettle();
      expect(find.text('invoices page'), findsOneWidget);
    });

    testWidgets('a link goes home without asking again inside the back-off, '
        'and opens once the gallery is live and it is over', (tester) async {
      var live = false;
      var checks = 0;
      var now = DateTime.utc(2027);
      final repo = GalleryRepository(
        GalleryClient(
          httpClient: MockClient((r) async {
            if (r.url.path.endsWith('/categories')) checks++;
            if (!live) return http.Response('<html>', 404);
            return r.url.path.endsWith('/categories')
                ? _json(_categories)
                : _json(_item('aaa'));
          }),
        ),
        clock: () => now,
      );
      final router = _router('/gallery/aaa');
      await _pump(tester, repo, router);
      await tester.pumpAndSettle();
      expect(checks, 1);
      live = true;
      router.go('/invoices');
      await tester.pumpAndSettle();
      router.go('/gallery/aaa');
      await tester.pumpAndSettle();
      expect(find.text('Name-aaa'), findsNothing);
      expect(checks, 1);
      now = now.add(const Duration(hours: 1));
      router.go('/gallery/aaa');
      await tester.pumpAndSettle();
      expect(find.text('Name-aaa'), findsWidgets);
      expect(checks, 2);
    });
  });

  testWidgets('a further page that fails is not asked for on every frame, and '
      'Retry asks again', (tester) async {
    var more = 0;
    final repo = GalleryRepository(
      GalleryClient(
        httpClient: MockClient((r) async {
          if (r.url.path.endsWith('/categories')) return _json(_categories);
          if (r.url.query.contains('cursor')) {
            more++;
            return _json({
              'error': {'code': 'rate_limited', 'message': 'x'},
            }, 429);
          }
          return _json({
            'items': [_item('aaa')],
            'next_cursor': 'c',
          });
        }),
      ),
    );
    await _pump(
      tester,
      repo,
      _router('/gallery'),
      size: const Size(1440, 2560),
    );
    await tester.pumpAndSettle();
    expect(more, 1);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(more, 2);
  });

  testWidgets("a mouse reaches a template's other previews in a narrow "
      'window', (tester) async {
    await _pump(
      tester,
      _live(previews: 3),
      _router('/gallery/aaa'),
      size: const Size(800, 900),
    );
    await tester.pumpAndSettle();
    final pages = find.byType(PageView);
    final drag = await tester.startGesture(
      tester.getCenter(pages),
      kind: PointerDeviceKind.mouse,
    );
    for (var i = 0; i < 10; i++) {
      await drag.moveBy(const Offset(-50, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await drag.up();
    await tester.pumpAndSettle();
    expect(tester.widget<PageView>(pages).controller!.page, 1);
  });
}
