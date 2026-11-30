import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:printing/printing.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/domain/document_version.dart';
import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/document_versions_api.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/ui/core/list/master_detail_nav_scope.dart';
import 'package:admin/ui/features/billing_shared/billing_doc_type.dart';
import 'package:admin/ui/features/billing_shared/history/versioned_pdf_pane.dart';
import 'package:admin/ui/features/billing_shared/pdf/billing_doc_pdf_view.dart';
import 'package:admin/ui/features/billing_shared/pdf/pdf_render_cache.dart';

import '../../../_localization_helper.dart';

Uint8List _pdf(String tag, {int pad = 0}) =>
    Uint8List.fromList('%PDF-1.4\n%$tag${' ' * pad}\n%%EOF\n'.codeUnits);

PdfRenderKey _key(
  String id, {
  String company = 'c1',
  PdfRenderSource source = PdfRenderSource.record,
}) => PdfRenderKey(
  companyId: company,
  type: BillingDocType.invoice,
  id: id,
  source: source,
);

class _NoVersionsApi extends DocumentVersionsApi {
  _NoVersionsApi()
    : super(
        ApiClient(
          credentials: ValueNotifier<ApiCredentials?>(
            const ApiCredentials(baseUrl: 'https://test', token: 't'),
          ),
          passwordCache: PasswordCache(),
          onUnauthorized: () async {},
          httpClient: MockClient((_) async => http.Response('{}', 200)),
        ),
      );

  @override
  Future<DocumentVersionPage> fetchForEntity({
    required String basePath,
    required String id,
  }) async => const DocumentVersionPage.empty();
}

void main() {
  group('PdfRenderCache', () {
    test('keeps the most recently used renders, by count', () {
      final cache = PdfRenderCache(maxEntries: 2);
      for (final id in ['a', 'b']) {
        cache.put(_key(id), deliveryNote: false, revision: id, bytes: _pdf(id));
      }
      // Touch `a`, so `b` is the least recently used.
      expect(cache.lookup(_key('a'), deliveryNote: false), isNotNull);
      cache.put(
        _key('c'),
        deliveryNote: false,
        revision: 'c',
        bytes: _pdf('c'),
      );
      expect(cache.contains(_key('a'), deliveryNote: false), isTrue);
      expect(cache.contains(_key('b'), deliveryNote: false), isFalse);
      expect(cache.contains(_key('c'), deliveryNote: false), isTrue);
    });

    test('keeps the total under its byte cap', () {
      final one = _pdf('a', pad: 1000);
      final cache = PdfRenderCache(maxBytes: one.lengthInBytes * 2 + 10);
      for (final id in ['a', 'b', 'c']) {
        cache.put(
          _key(id),
          deliveryNote: false,
          revision: id,
          bytes: _pdf(id, pad: 1000),
        );
      }
      expect(cache.length, 2);
      expect(cache.totalBytes, lessThanOrEqualTo(cache.maxBytes));
      expect(cache.contains(_key('a'), deliveryNote: false), isFalse);

      // A render too big on its own is not kept, and does not evict.
      cache.put(
        _key('huge'),
        deliveryNote: false,
        revision: 'huge',
        bytes: _pdf('huge', pad: 5000),
      );
      expect(cache.length, 2);
    });

    test('the delivery note is a render of its own', () {
      final cache = PdfRenderCache();
      cache.put(_key('a'), deliveryNote: true, revision: 1, bytes: _pdf('n'));
      expect(cache.lookup(_key('a'), deliveryNote: false), isNull);
      expect(cache.lookup(_key('a'), deliveryNote: true), isNotNull);
    });

    test('a hit is current only for the same source, record and age', () {
      var now = DateTime(2026, 11, 30, 12);
      // The default window: seconds, not minutes, so a logo or design
      // changed on the server shows on the next open.
      final cache = PdfRenderCache(now: () => now);
      expect(cache.freshFor, const Duration(seconds: 30));
      cache.put(
        _key('a'),
        deliveryNote: false,
        revision: ('a', 1),
        bytes: _pdf('a'),
      );
      final hit = cache.lookup(_key('a'), deliveryNote: false)!;
      // Equal, not identical: a re-emitted row.
      expect(cache.isFresh(hit, _key('a'), ('a', 1)), isTrue);
      expect(cache.isFresh(hit, _key('a'), ('a', 2)), isFalse);
      // The editor's draft render is the same document, another render.
      final draft = _key('a', source: PdfRenderSource.draft);
      expect(cache.lookup(draft, deliveryNote: false), same(hit));
      expect(cache.isFresh(hit, draft, ('a', 1)), isFalse);
      now = now.add(const Duration(seconds: 29));
      expect(cache.isFresh(hit, _key('a'), ('a', 1)), isTrue);
      now = now.add(const Duration(seconds: 2));
      expect(cache.isFresh(hit, _key('a'), ('a', 1)), isFalse);
    });

    test('prefetch renders once, and skips what is cached', () async {
      final cache = PdfRenderCache();
      var calls = 0;
      Future<Uint8List> fetch() async {
        calls++;
        return _pdf('a');
      }

      await Future.wait([
        cache.prefetch(_key('a'), revision: 1, fetch: fetch),
        cache.prefetch(_key('a'), revision: 1, fetch: fetch),
      ]);
      expect(calls, 1);
      expect(cache.contains(_key('a'), deliveryNote: false), isTrue);
      await cache.prefetch(_key('a'), revision: 1, fetch: fetch);
      expect(calls, 1);
    });

    test('a prefetch on the wire at clear() does not come back', () async {
      final cache = PdfRenderCache();
      final wire = Completer<Uint8List>();
      final done = cache.prefetch(
        _key('a'),
        revision: 1,
        fetch: () => wire.future,
      );
      cache.clear();
      wire.complete(_pdf('a'));
      await done;
      expect(cache.length, 0);
    });
  });

  group('BillingDocPdfView with a render cache', () {
    final notice = find.text(
      "This preview doesn't include your latest changes",
    );
    final share = find.byTooltip('Share PDF');
    final print = find.byTooltip('Print PDF');
    bool enabled(WidgetTester tester, Finder button) =>
        tester
            .widget<IconButton>(
              find
                  .ancestor(of: button, matching: find.byType(IconButton))
                  .first,
            )
            .onPressed !=
        null;

    setUp(() {
      billingDocPdfPrintingInfo = () async =>
          const PrintingInfo(canPrint: true, canShare: true);
    });
    tearDown(() => billingDocPdfPrintingInfo = Printing.info);

    Future<void> mount(
      WidgetTester tester, {
      required PdfRenderCache cache,
      required Object revision,
      required Future<Uint8List> Function() fetch,
      PdfRenderKey? key,
    }) => tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(
          body: BillingDocPdfView(
            // A new view each time, as a re-opened record mounts one.
            key: UniqueKey(),
            entity: BillingDocType.invoice,
            entityNumber: 'INV-1',
            fetcher: ({String? designId, required bool deliveryNote}) =>
                fetch(),
            contentRevision: revision,
            renderCache: cache,
            renderKey: key ?? _key('a'),
          ),
        ),
      ),
    );

    testWidgets('a first open shows a blank page, not a spinner', (
      tester,
    ) async {
      final wire = Completer<Uint8List>();
      await mount(
        tester,
        cache: PdfRenderCache(),
        revision: 1,
        fetch: () => wire.future,
      );
      expect(find.byType(BillingDocPdfPlaceholder), findsOneWidget);
      expect(
        find.byKey(const ValueKey('pdf_page_placeholder')),
        findsOneWidget,
      );
      expect(find.byType(CircularProgressIndicator), findsNothing);
      // The page the render lands on: PdfPreview's own, with faint blocks
      // where a document's parts go, so it is not read as an empty invoice.
      final page = tester.widget<DecoratedBox>(
        find.byKey(const ValueKey('pdf_page_placeholder')),
      );
      expect(page.decoration, BillingDocPdfPlaceholder.page);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('pdf_page_placeholder')),
          matching: find.byType(Container),
        ),
        findsAtLeastNWidgets(8),
      );
      wire.complete(_pdf('a'));
      await tester.pump(const Duration(milliseconds: 10));
      expect(find.byType(PdfPreview), findsOneWidget);
    });

    testWidgets('a reopened record shows its cached render at once and does '
        'not fetch it again', (tester) async {
      final cache = PdfRenderCache();
      var calls = 0;
      Future<Uint8List> fetch() async {
        calls++;
        return _pdf('a');
      }

      await mount(tester, cache: cache, revision: ('a', 1), fetch: fetch);
      await tester.pump(const Duration(milliseconds: 10));
      expect(calls, 1);
      expect(cache.contains(_key('a'), deliveryNote: false), isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
      await mount(tester, cache: cache, revision: ('a', 1), fetch: fetch);
      // The first frame: the PDF, no placeholder.
      expect(find.byType(PdfPreview), findsOneWidget);
      expect(find.byType(BillingDocPdfPlaceholder), findsNothing);
      await tester.pump(const Duration(milliseconds: 10));
      expect(calls, 1, reason: 'the render on screen is already current');
    });

    testWidgets('a render more than 30 s old is shown at once and refreshed '
        'quietly, though its record is unchanged', (tester) async {
      var now = DateTime(2026, 11, 30, 12);
      final cache = PdfRenderCache(now: () => now)
        ..put(_key('a'), deliveryNote: false, revision: 1, bytes: _pdf('a'));
      now = now.add(const Duration(seconds: 31));
      final wire = Completer<Uint8List>();
      var calls = 0;
      await mount(
        tester,
        cache: cache,
        revision: 1,
        fetch: () {
          calls++;
          return wire.future;
        },
      );
      expect(find.byType(PdfPreview), findsOneWidget);
      expect(find.byType(BillingDocPdfPlaceholder), findsNothing);
      expect(calls, 1, reason: 'a logo or design may have changed since');
      expect(find.byType(CircularProgressIndicator), findsNothing);
      // Unconfirmed, not stale: the delayed bar speaks, no notice, and
      // nothing goes out until the refresh confirms it.
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(notice, findsNothing);
      expect(enabled(tester, print), isFalse);
      expect(enabled(tester, share), isFalse);
      final fresh = _pdf('logo');
      wire.complete(fresh);
      await tester.pump(const Duration(milliseconds: 10));
      expect(cache.lookup(_key('a'), deliveryNote: false)!.bytes, fresh);
      expect(notice, findsNothing);
      expect(enabled(tester, print), isTrue);
      expect(enabled(tester, share), isTrue);
    });

    testWidgets('an old render whose quiet refresh fails is marked stale, '
        'with Retry', (tester) async {
      var now = DateTime(2026, 11, 30, 12);
      final cache = PdfRenderCache(now: () => now)
        ..put(_key('a'), deliveryNote: false, revision: 1, bytes: _pdf('a'));
      now = now.add(const Duration(seconds: 31));
      final wire = Completer<Uint8List>();
      await mount(tester, cache: cache, revision: 1, fetch: () => wire.future);
      await tester.pump();
      expect(notice, findsNothing);
      wire.completeError(Exception('offline'));
      await tester.pump(const Duration(milliseconds: 10));
      expect(find.byType(PdfPreview), findsOneWidget, reason: 'kept');
      expect(notice, findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(enabled(tester, print), isFalse);
      expect(enabled(tester, share), isFalse);
    });

    testWidgets('a record that changed shows the cached render and refreshes '
        'it quietly', (tester) async {
      final cache = PdfRenderCache()
        ..put(_key('a'), deliveryNote: false, revision: 1, bytes: _pdf('a'));
      final wire = Completer<Uint8List>();
      var calls = 0;
      await mount(
        tester,
        cache: cache,
        revision: 2,
        fetch: () {
          calls++;
          return wire.future;
        },
      );
      expect(find.byType(PdfPreview), findsOneWidget);
      expect(calls, 1);
      // Quiet: no scrim over the old render; the thin bar after 300 ms.
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      // Not this content: marked so, and nothing can send it out.
      expect(notice, findsOneWidget);
      expect(enabled(tester, print), isFalse);
      expect(enabled(tester, share), isFalse);
      expect(find.text('Retry'), findsNothing, reason: 'a refresh is out');

      final fresh = _pdf('b');
      wire.complete(fresh);
      await tester.pump(const Duration(milliseconds: 10));
      final hit = cache.lookup(_key('a'), deliveryNote: false)!;
      expect(hit.bytes, fresh);
      expect(hit.revision, 2);
      expect(notice, findsNothing);
      expect(enabled(tester, print), isTrue);
      expect(enabled(tester, share), isTrue);
    });

    testWidgets('a current hit is offered at once', (tester) async {
      final cache = PdfRenderCache()
        ..put(_key('a'), deliveryNote: false, revision: 1, bytes: _pdf('a'));
      await mount(
        tester,
        cache: cache,
        revision: 1,
        fetch: () async => _pdf('never'),
      );
      await tester.pump(const Duration(milliseconds: 10));
      expect(notice, findsNothing);
      expect(enabled(tester, print), isTrue);
    });

    testWidgets('a discarded draft\'s render never shows on the record '
        'screen', (tester) async {
      // The editor rendered its draft (revision 2) and the user discarded
      // it: the record is still revision 1.
      final cache = PdfRenderCache()
        ..put(
          _key('a', source: PdfRenderSource.draft),
          deliveryNote: false,
          revision: 2,
          bytes: _pdf('draft'),
        );
      final wire = Completer<Uint8List>();
      await mount(tester, cache: cache, revision: 1, fetch: () => wire.future);
      expect(find.byType(PdfPreview), findsNothing);
      expect(find.byType(BillingDocPdfPlaceholder), findsOneWidget);
      wire.complete(_pdf('record'));
      await tester.pump(const Duration(milliseconds: 10));
      expect(find.byType(PdfPreview), findsOneWidget);
      expect(notice, findsNothing);
    });

    testWidgets('a draft render of the same content is a head start, held '
        'back (no notice) until the record\'s own lands', (tester) async {
      final cache = PdfRenderCache()
        ..put(
          _key('a', source: PdfRenderSource.draft),
          deliveryNote: false,
          revision: 1,
          bytes: _pdf('draft'),
        );
      final wire = Completer<Uint8List>();
      await mount(tester, cache: cache, revision: 1, fetch: () => wire.future);
      // Print and Share appear once the platform has said what it offers.
      await tester.pump();
      expect(find.byType(PdfPreview), findsOneWidget);
      // The same content: unconfirmed, not stale.
      expect(notice, findsNothing);
      expect(enabled(tester, print), isFalse);
      wire.complete(_pdf('record'));
      await tester.pump(const Duration(milliseconds: 10));
      expect(notice, findsNothing);
      expect(enabled(tester, print), isTrue);
    });

    testWidgets('an editor opens on the record screen\'s render and refreshes '
        'it as its own', (tester) async {
      final cache = PdfRenderCache()
        ..put(_key('a'), deliveryNote: false, revision: 1, bytes: _pdf('a'));
      var calls = 0;
      await mount(
        tester,
        cache: cache,
        revision: 1,
        key: _key('a', source: PdfRenderSource.draft),
        fetch: () async {
          calls++;
          return _pdf('draft');
        },
      );
      expect(find.byType(PdfPreview), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 10));
      expect(calls, 1, reason: 'a live_preview is not the stored render');
    });
  });

  group('VersionedPdfPane neighbour prefetch', () {
    testWidgets('renders the rows either side once its own render is in', (
      tester,
    ) async {
      final cache = PdfRenderCache();
      final nav = MasterDetailNavController()
        ..update(
          selectedId: 'b',
          itemIds: const ['a', 'b', 'c', 'd'],
          items: const ['rec-a', 'rec-b', 'rec-c', 'rec-d'],
        );
      final prefetched = <String>[];
      final selection = ValueNotifier<String?>(null);
      addTearDown(selection.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: Scaffold(
            body: MasterDetailNavScope(
              controller: nav,
              child: VersionedPdfPane(
                entity: BillingDocType.invoice,
                entityNumber: '0002',
                selection: selection,
                api: _NoVersionsApi(),
                basePath: '/invoices',
                entityId: 'b',
                liveRevision: 'rec-b',
                hasUnsyncedChanges: false,
                liveFetcher: ({String? designId, required bool deliveryNote}) =>
                    Future<Uint8List>.delayed(
                      const Duration(milliseconds: 500),
                      () => _pdf('b'),
                    ),
                renderCache: cache,
                renderKey: _key('b'),
                prefetchDwell: const Duration(milliseconds: 200),
                neighbourRender: (record) {
                  final id = (record as String).substring(4);
                  return (
                    key: _key(id),
                    revision: record,
                    fetch: () async {
                      prefetched.add(id);
                      return _pdf(id);
                    },
                  );
                },
              ),
            ),
          ),
        ),
      );
      // The dwell passes before the record's own render is in: nothing yet.
      await tester.pump(const Duration(milliseconds: 250));
      expect(prefetched, isEmpty);

      await tester.pump(const Duration(milliseconds: 300)); // own render in
      await tester.pump(const Duration(milliseconds: 250)); // next look
      await tester.pump(const Duration(milliseconds: 10));
      expect(prefetched, unorderedEquals(['a', 'c']));
      expect(cache.contains(_key('c'), deliveryNote: false), isTrue);
      expect(cache.contains(_key('a'), deliveryNote: false), isTrue);
    });
  });
}
