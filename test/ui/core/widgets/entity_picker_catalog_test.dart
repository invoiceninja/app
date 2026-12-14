// A picker reading the device's store offered only part of its catalogue
// (forum, 2026-12-14: an expense's Vendor and Client lists stopped part way
// through B). Two causes: an untouched field offered the first 20 rows, and the
// store held only what had been browsed. Now an untouched field offers every
// row, the first focus fills the rest of the catalogue in (PickerCatalog), and
// a typed query searches the server.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/ui/core/widgets/entity_picker_field.dart';
import 'package:admin/ui/core/widgets/picker_catalog.dart';

import '../../../_localization_helper.dart';

class _Rec {
  const _Rec(this.id, this.name);
  final String id;
  final String name;
}

List<_Rec> _recs(int from, int to) => [
  for (var i = from; i < to; i++)
    _Rec('v$i', 'Vendor ${i.toString().padLeft(3, '0')}'),
];

Future<void> _pump(
  WidgetTester tester, {
  required Stream<List<_Rec>> items,
  Future<bool> Function(int page)? loadPage,
  Future<List<_Rec>> Function(String query)? searchRemote,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildInTheme(InTheme.light),
      localizationsDelegates: kTestLocalizationsDelegates,
      supportedLocales: kTestSupportedLocales,
      home: Scaffold(
        body: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: 360,
            child: EntityPickerField<_Rec>(
              label: 'Vendor',
              selectedId: '',
              cacheKey: 'co1',
              itemsStream: () => items,
              watchById: (_) => Stream<_Rec?>.value(null),
              displayString: (r) => r.name,
              idOf: (r) => r.id,
              onChanged: (_) {},
              loadPage: loadPage,
              searchRemote: searchRemote,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.byType(TextField));
  await tester.pumpAndSettle();
}

void main() {
  setUp(PickerCatalog.reset);

  testWidgets('an untouched field offers every row on the device, not 20', (
    tester,
  ) async {
    await _pump(tester, items: Stream.value(_recs(0, 40)));
    await _open(tester);
    await tester.scrollUntilVisible(
      find.text('Vendor 039'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Vendor 039'), findsOneWidget);
  });

  testWidgets('the first focus fills the catalogue in, page by page, once', (
    tester,
  ) async {
    final updates = StreamController<List<_Rec>>.broadcast();
    final loaded = <int>[];
    var have = _recs(0, 5);
    // What the device holds now, then each page as it lands: the store's
    // watch stream.
    Stream<List<_Rec>> store() async* {
      yield have;
      yield* updates.stream;
    }

    await _pump(
      tester,
      items: store(),
      loadPage: (page) async {
        loaded.add(page);
        have = _recs(0, 5 + page * 10);
        updates.add(have);
        return page < 3;
      },
    );
    await tester.pump();
    await _open(tester);
    await tester.pumpAndSettle();
    expect(loaded, [1, 2, 3]);
    // Closing and focusing again loads nothing more this session.
    await tester.tap(find.text('Vendor'), warnIfMissed: false);
    await tester.pumpAndSettle();
    await _open(tester);
    expect(loaded, [1, 2, 3]);
    // Every page landed in the list.
    await tester.scrollUntilVisible(
      find.text('Vendor 034'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await updates.close();
  });

  testWidgets('a typed query finds a record the device does not hold yet', (
    tester,
  ) async {
    final queries = <String>[];
    await _pump(
      tester,
      items: Stream.value(_recs(0, 5)),
      searchRemote: (query) async {
        queries.add(query);
        return const [_Rec('far', 'Zephyr Supplies')];
      },
    );
    await _open(tester);
    await tester.enterText(find.byType(TextField), 'zep');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Zephyr Supplies'), findsOneWidget);
    // Debounced: one request for the query, not one per letter.
    expect(queries, ['zep']);
  });

  group('PickerCatalog', () {
    test('loads pages while more remain, up to the cap', () async {
      final pages = <int>[];
      await PickerCatalog.loadAll('a', (page) async {
        pages.add(page);
        return true;
      });
      expect(pages.length, PickerCatalog.maxPages);
      expect(PickerCatalog.isDone('a'), isTrue);
    });

    test('a running pass is joined, a finished one is not repeated', () async {
      var calls = 0;
      Future<bool> load(int page) async {
        calls++;
        await Future<void>.delayed(const Duration(milliseconds: 5));
        return page < 2;
      }

      await Future.wait([
        PickerCatalog.loadAll('b', load),
        PickerCatalog.loadAll('b', load),
      ]);
      expect(calls, 2);
      await PickerCatalog.loadAll('b', load);
      expect(calls, 2);
    });

    test('a failure leaves the catalogue unfinished, to try again', () async {
      var fail = true;
      Future<bool> load(int page) async {
        if (fail) throw Exception('offline');
        return false;
      }

      await PickerCatalog.loadAll('c', load);
      expect(PickerCatalog.isDone('c'), isFalse);
      fail = false;
      await PickerCatalog.loadAll('c', load);
      expect(PickerCatalog.isDone('c'), isTrue);
    });
  });
}
