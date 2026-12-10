import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/repositories/gallery_repository.dart';
import 'package:admin/data/services/gallery/gallery_client.dart';
import 'package:admin/ui/features/gallery/views/gallery_item_screen.dart';
import 'package:admin/ui/features/gallery/views/gallery_screen.dart';
import 'package:admin/ui/features/gallery/widgets/gallery_gate.dart';

import '../../../_localization_helper.dart';

Map<String, Object?> _item(String id, {String kind = 'template'}) => {
  'id': id,
  'version': 3,
  'kind': kind,
  'name': id == 'ts2' ? 'Color statement' : 'Ledger',
  'url': 'https://www.invoiceninja.org/templates/$id/x',
  'creator': {'name': 'Invoice Ninja', 'official': true},
  'categories': [id == 'ts2' ? 'statements' : 'invoices'],
  'works_for': id == 'ts2' ? ['statement'] : ['invoice', 'quote'],
  'runs_on': id == 'ts2' ? ['client'] : <String>[],
  'adapts_to': {'logo': true, 'colours': false, 'language': true},
  'min_version': id == 'ts2' ? '5.14.0' : '5.16.0',
  'status': 'published',
  'sets': id == 'ledger'
      ? [
          {'id': 's-ledger', 'name': 'Ledger', 'path': '/templates/sets/x'},
        ]
      : <Object>[],
  'previews': <Object>[],
  'description': 'A statement with an aging summary.',
  'fields': 'fixed',
  'content': {
    'design': {'body': '<b>x</b>'},
    'entities': 'client',
  },
};

GalleryRepository _repo() => GalleryRepository(
  GalleryClient(
    httpClient: MockClient((r) async {
      final path = r.url.path;
      final Object body;
      if (path.endsWith('/categories')) {
        body = {
          'categories': [
            {
              'slug': 'invoices',
              'label': 'Invoices, quotes & credits',
              'short': 'Invoices',
              'count': 14,
            },
            {'slug': 'statements', 'label': 'Statements', 'count': 4},
          ],
        };
      } else if (path.endsWith('/browse')) {
        body = {
          'items': [_item('ts2'), _item('ledger', kind: 'design')],
        };
      } else if (path.endsWith('/items/ts2')) {
        body = _item('ts2');
      } else if (path.endsWith('/items/ledger')) {
        body = _item('ledger', kind: 'design');
      } else if (path.endsWith('/sets/s-ledger')) {
        body = {
          'id': 's-ledger',
          'name': 'Ledger',
          'url': 'https://www.invoiceninja.org/templates/sets/s-ledger/x',
          'creator': {'name': 'Invoice Ninja', 'official': true},
          'description': 'Ledger invoices with a matching statement.',
          'items': [_item('ledger', kind: 'design'), _item('ts2')],
        };
      } else {
        return http.Response(
          jsonEncode({
            'error': {'code': 'not_found', 'message': 'Not found.'},
          }),
          404,
        );
      }
      return http.Response(jsonEncode(body), 200);
    }),
  ),
);

Future<void> _pump(
  WidgetTester tester,
  GalleryRepository repo,
  String location,
) async {
  await tester.binding.setSurfaceSize(const Size(1280, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final router = GoRouter(
    initialLocation: location,
    routes: [
      GoRoute(
        path: '/gallery',
        builder: (_, s) =>
            GalleryScreen(initialCategory: s.uri.queryParameters['category']),
        routes: [
          GoRoute(
            path: ':id',
            builder: (_, s) => GalleryItemScreen(id: s.pathParameters['id']!),
          ),
        ],
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    Provider<GalleryRepository>.value(
      value: repo,
      child: MaterialApp.router(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        routerConfig: router,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('GalleryAvailable', () {
    Widget host(GalleryRepository? repo) => MaterialApp(
      localizationsDelegates: kTestLocalizationsDelegates,
      supportedLocales: kTestSupportedLocales,
      home: Builder(
        builder: (context) {
          final gate = GalleryAvailable(
            builder: (_) => const Text('find more'),
          );
          return Scaffold(
            body: repo == null
                ? gate
                : Provider<GalleryRepository>.value(value: repo, child: gate),
          );
        },
      ),
    );

    testWidgets('draws nothing with no gallery at all', (tester) async {
      await tester.pumpWidget(host(null));
      expect(find.text('find more'), findsNothing);
    });

    testWidgets('draws nothing while the old website answers', (tester) async {
      final repo = GalleryRepository(
        GalleryClient(
          httpClient: MockClient(
            (_) async => http.Response('<html>WordPress</html>', 200),
          ),
        ),
      );
      await tester.pumpWidget(host(repo));
      await tester.pumpAndSettle();
      expect(repo.available.value, isFalse);
      expect(find.text('find more'), findsNothing);
    });

    testWidgets('draws its link once the gallery answers', (tester) async {
      final repo = _repo();
      await tester.pumpWidget(host(repo));
      await tester.pumpAndSettle();
      expect(find.text('find more'), findsOneWidget);
    });
  });

  testWidgets('the gallery lists the categories and the items', (tester) async {
    await _pump(tester, _repo(), '/gallery');
    expect(find.text('Templates'), findsOneWidget);
    expect(find.text('All'), findsOneWidget);
    expect(find.text('Invoices'), findsOneWidget);
    expect(find.text('14'), findsOneWidget);
    expect(find.text('Color statement'), findsOneWidget);
    // What it is and who made it, on one line under the name.
    expect(find.text('Statement · Invoice Ninja'), findsOneWidget);
    expect(find.text('Invoice design · Invoice Ninja'), findsOneWidget);
    // Above the baseline: the card says so.
    expect(find.text('Requires 5.16'), findsOneWidget);
  });

  testWidgets('a card opens its item, which says what it works for', (
    tester,
  ) async {
    await _pump(tester, _repo(), '/gallery');
    await tester.tap(find.text('Color statement'));
    await tester.pumpAndSettle();
    expect(find.text('WORKS FOR'), findsOneWidget);
    expect(find.text('Client statements'), findsOneWidget);
    expect(
      find.text(
        'Choose it under Settings › Invoice Design › Statement Design.',
        findRichText: true,
      ),
      findsOneWidget,
    );
    expect(find.text('Uses your logo'), findsOneWidget);
    expect(find.text('Uses its own colors'), findsOneWidget);
    expect(find.text('Shows the fields its designer chose'), findsOneWidget);
    expect(find.text('A statement with an aging summary.'), findsOneWidget);
  });

  testWidgets('Add gives the by-hand steps and copies the design code', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await _pump(tester, _repo(), '/gallery/ts2');
    await tester.tap(find.widgetWithText(FilledButton, 'Add to your designs'));
    await tester.pumpAndSettle();
    expect(find.text('Add Color statement'), findsOneWidget);
    expect(
      find.textContaining('Settings › Invoice Design › Custom Designs'),
      findsOneWidget,
    );
    await tester.tap(find.text('Copy design code'));
    await tester.pumpAndSettle();
    final json = jsonDecode(copied!) as Map;
    expect(json['name'], 'Color statement (Invoice Ninja)');
    expect(json['is_template'], isTrue);
    expect(json['entities'], 'client');
  });

  testWidgets('a design shows its template ID and the set it is part of', (
    tester,
  ) async {
    await _pump(tester, _repo(), '/gallery/ledger');
    expect(find.text('INVOICE DESIGN'), findsOneWidget);
    expect(find.text('Template ID'), findsOneWidget);
    expect(find.text('ledger'), findsOneWidget);
    expect(find.text('Invoices'), findsOneWidget);
    expect(find.text('Quotes'), findsOneWidget);
    expect(
      find.text(
        'Choose it under Settings › Invoice Design for each document type.',
        findRichText: true,
      ),
      findsOneWidget,
    );
    expect(find.text('Ledger set'), findsOneWidget);
    // The card says what the set is, from the set itself.
    expect(
      find.text('Ledger invoices with a matching statement.'),
      findsOneWidget,
    );
  });

  testWidgets('an unknown ID says so and offers the gallery', (tester) async {
    await _pump(tester, _repo(), '/gallery/zz9');
    expect(find.text("We couldn't find zz9 in the gallery"), findsOneWidget);
    expect(find.text('Browse templates'), findsOneWidget);
  });

  // The Sets grid's cells are strips, not pages: a page-shaped skeleton in
  // one overflowed by 141 px on every card.
  for (final location in ['/gallery', '/gallery?category=sets']) {
    testWidgets('the loading grid fits its cells ($location)', (tester) async {
      final never = Completer<http.Response>();
      final repo = GalleryRepository(
        GalleryClient(
          httpClient: MockClient((r) async {
            if (r.url.path.endsWith('/categories')) {
              return http.Response(
                jsonEncode({
                  'categories': [
                    {'slug': 'invoices', 'label': 'Invoices', 'count': 1},
                    {'slug': 'sets', 'label': 'Sets', 'count': 1},
                  ],
                }),
                200,
              );
            }
            return never.future;
          }),
        ),
      );
      await tester.binding.setSurfaceSize(const Size(1200, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final router = GoRouter(
        initialLocation: location,
        routes: [
          GoRoute(
            path: '/gallery',
            builder: (_, s) => GalleryScreen(
              initialCategory: s.uri.queryParameters['category'],
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        Provider<GalleryRepository>.value(
          value: repo,
          child: MaterialApp.router(
            theme: buildInTheme(InTheme.light),
            localizationsDelegates: kTestLocalizationsDelegates,
            supportedLocales: kTestSupportedLocales,
            routerConfig: router,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      // Let the request's timeout fire, so no timer outlives the test.
      await tester.pump(const Duration(seconds: 21));
      await tester.pump();
    });
  }

  group('GalleryGate', () {
    Future<void> pumpGate(
      WidgetTester tester,
      http.Response Function() answer,
    ) async {
      final repo = GalleryRepository(
        GalleryClient(httpClient: MockClient((_) async => answer())),
      );
      final router = GoRouter(
        initialLocation: '/gallery',
        routes: [
          GoRoute(
            path: '/gallery',
            builder: (_, _) => const GalleryGate(child: Text('the gallery')),
          ),
          GoRoute(path: '/clients', builder: (_, _) => const Text('home')),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        Provider<GalleryRepository>.value(
          value: repo,
          child: MaterialApp.router(
            theme: buildInTheme(InTheme.light),
            localizationsDelegates: kTestLocalizationsDelegates,
            supportedLocales: kTestSupportedLocales,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('never live this session (before launch): no answer still '
        'goes home — no offline page', (tester) async {
      await pumpGate(
        tester,
        () => http.Response(
          jsonEncode({
            'error': {'code': 'unavailable', 'message': 'Maintenance'},
          }),
          503,
        ),
      );
      expect(find.text('home'), findsOneWidget);
      expect(find.text("Can't reach the template gallery"), findsNothing);
    });

    testWidgets('seen live, then no answer: says offline, with Retry, and '
        'keeps the link', (tester) async {
      var live = true;
      final repo = GalleryRepository(
        GalleryClient(
          httpClient: MockClient((_) async {
            if (live) {
              return http.Response(
                jsonEncode({
                  'categories': [
                    {'slug': 'invoices', 'label': 'Invoices'},
                  ],
                }),
                200,
              );
            }
            return http.Response(
              jsonEncode({
                'error': {'code': 'unavailable', 'message': 'Maintenance'},
              }),
              503,
            );
          }),
        ),
      );
      expect(await repo.ensureAvailable(), isTrue);
      // Live earlier this session; now the check runs again and fails.
      live = false;
      repo.debugSetAvailable(false);
      final router = GoRouter(
        initialLocation: '/gallery',
        routes: [
          GoRoute(
            path: '/gallery',
            builder: (_, _) => const GalleryGate(child: Text('the gallery')),
          ),
          GoRoute(path: '/clients', builder: (_, _) => const Text('home')),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        Provider<GalleryRepository>.value(
          value: repo,
          child: MaterialApp.router(
            theme: buildInTheme(InTheme.light),
            localizationsDelegates: kTestLocalizationsDelegates,
            supportedLocales: kTestSupportedLocales,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text("Can't reach the template gallery"), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('home'), findsNothing);
    });

    testWidgets('the old website: not live, so home', (tester) async {
      await pumpGate(
        tester,
        () => http.Response('<html>WordPress</html>', 404),
      );
      expect(find.text('home'), findsOneWidget);
    });
  });
}
