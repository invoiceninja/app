import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/gallery/gallery_models.dart';
import 'package:admin/data/repositories/gallery_import_repository.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/gallery/view_models/gallery_add_view_model.dart';
import 'package:admin/ui/features/gallery/widgets/gallery_add_by_hand_dialog.dart';
import 'package:admin/ui/features/gallery/widgets/gallery_add_dialog.dart';

import '../../../_localization_helper.dart';

/// A server answering [answer]; [gate], while open, holds the answer back.
class _Repo implements GalleryImportRepository {
  _Repo(this.answer);

  GalleryImportOutcome Function(String id) answer;
  Completer<void>? gate;
  final List<String> sent = [];

  @override
  Future<GalleryImportOutcome> add(String id) async {
    sent.add(id);
    final g = gate;
    if (g != null) await g.future;
    return answer(id);
  }
}

const _creator = GalleryCreator(name: 'Invoice Ninja', official: true);

const _sidebar = GalleryItem(
  id: 'sidebar',
  version: 2,
  kind: GalleryKind.design,
  name: 'Sidebar',
  url: 'https://x/templates/sidebar/sidebar',
  creator: _creator,
  worksFor: ['invoice', 'quote', 'credit', 'purchase_order'],
);

const _statement = GalleryItem(
  id: 'ts2',
  version: 3,
  kind: GalleryKind.template,
  name: 'Color statement',
  url: 'https://x/templates/ts2/color-statement',
  creator: _creator,
  worksFor: ['statement'],
);

const _receipt = GalleryItem(
  id: 'tp6',
  version: 1,
  kind: GalleryKind.template,
  name: 'Standard receipt',
  url: 'https://x/templates/tp6/standard-receipt',
  creator: _creator,
  worksFor: ['payment_receipt'],
);

const _calm = GalleryItem(
  id: 'calm',
  version: 1,
  kind: GalleryKind.emailStyle,
  name: 'Calm',
  url: 'https://x/templates/calm/calm',
  creator: _creator,
  worksFor: ['email'],
);

const _studio = GallerySet(
  id: 's-studio',
  name: 'Studio',
  url: 'https://x/sets/s-studio',
  creator: _creator,
  items: [_sidebar, _statement, _receipt, _calm],
);

GalleryImportItemResult _added(String id, String name, [String kind = '']) =>
    GalleryImportItemResult(
      id: id,
      added: true,
      kind: kind,
      designId: 'd_$id',
      name: name,
    );

GalleryImportOutcome _addedOne(String _) =>
    GalleryImportAdded([_added('sidebar', 'Sidebar', 'design')]);

class _Harness {
  late GalleryAddViewModel vm;
  final List<String> opened = [];
  final List<List<String>> fetched = [];
  int refreshed = 0;
  GalleryByHandReason? closedWith;
  bool closed = false;
}

Future<_Harness> _pump(
  WidgetTester tester,
  _Repo repo, {
  List<GalleryItem> items = const [_sidebar],
  GallerySet? set,
  List<String> existing = const [],
}) async {
  final h = _Harness();
  h.vm = GalleryAddViewModel(
    items: items,
    set: set,
    repository: repo,
    existingNames: existing,
    fetchDesigns: (ids) async => h.fetched.add(ids),
    refreshDesigns: () async => h.refreshed++,
  );
  addTearDown(h.vm.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildInTheme(InTheme.light),
      localizationsDelegates: kTestLocalizationsDelegates,
      supportedLocales: kTestSupportedLocales,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              h.closedWith = await showDialog<GalleryByHandReason>(
                context: context,
                builder: (_) => GalleryAddDialog(
                  vm: h.vm,
                  companyName: 'Harbor & Co',
                  onOpen: h.opened.add,
                ),
              );
              h.closed = true;
            },
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return h;
}

Future<void> _tapAdd(WidgetTester tester, String label) async {
  await tester.tap(find.widgetWithText(PrimaryDialogAction, label));
  await tester.pumpAndSettle();
}

void main() {
  group('confirm', () {
    testWidgets('says which company it goes to, and that nothing else '
        'changes', (tester) async {
      await _pump(tester, _Repo(_addedOne));
      expect(find.text('Add Sidebar'), findsOneWidget);
      expect(
        find.text('Adds a copy to Custom Designs in Harbor & Co.'),
        findsOneWidget,
      );
      expect(
        find.text('Nothing changes until you choose to use it.'),
        findsOneWidget,
      );
      expect(find.textContaining('already have'), findsNothing);
    });

    testWidgets('warns when a design already has the name', (tester) async {
      await _pump(tester, _Repo(_addedOne), existing: ['Ledger', ' sidebar ']);
      expect(
        find.text(
          'You already have a design called Sidebar. This adds a second one.',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Nothing changes until you choose to use it.'),
        findsNothing,
      );
    });

    testWidgets('a set lists its designs, and its styles as links', (
      tester,
    ) async {
      final h = await _pump(
        tester,
        _Repo(_addedOne),
        items: _studio.items,
        set: _studio,
      );
      expect(
        find.text('Adds 3 templates to Custom Designs in Harbor & Co:'),
        findsOneWidget,
      );
      expect(find.text('Color statement'), findsOneWidget);
      expect(find.text('Its styles are added from their own pages:'), findsOne);
      expect(find.text('Add 3 templates'), findsOneWidget);
      await tester.tap(find.text('Calm'));
      await tester.pumpAndSettle();
      expect(h.opened, ['/gallery/calm']);
      expect(find.byType(GalleryAddDialog), findsNothing);
    });
  });

  group('adding', () {
    testWidgets('sends the item ID once; the dialog waits and cannot be '
        'cancelled', (tester) async {
      final repo = _Repo(_addedOne)..gate = Completer<void>();
      await _pump(tester, repo);
      await tester.tap(find.widgetWithText(PrimaryDialogAction, 'Add'));
      await tester.pump();
      expect(repo.sent, ['sidebar']);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      final cancel = tester.widget<OutlinedButton>(
        find.widgetWithText(OutlinedButton, 'Cancel'),
      );
      expect(cancel.onPressed, isNull);
      repo.gate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Sidebar was added'), findsOneWidget);
      expect(repo.sent, ['sidebar']);
    });

    testWidgets('a set sends the set ID', (tester) async {
      final repo = _Repo(_addedOne);
      await _pump(tester, repo, items: _studio.items, set: _studio);
      await _tapAdd(tester, 'Add 3 templates');
      expect(repo.sent, ['s-studio']);
    });
  });

  group('added', () {
    testWidgets('says where it is, fetches it, and offers where to use it', (
      tester,
    ) async {
      final h = await _pump(tester, _Repo(_addedOne));
      await _tapAdd(tester, 'Add');
      expect(find.text('Sidebar was added'), findsOneWidget);
      expect(find.text("It's in your Custom Designs."), findsOneWidget);
      expect(
        find.text(
          'To use it, choose it in Invoice Design for your invoices, quotes, '
          'credits or purchase orders.',
        ),
        findsOneWidget,
      );
      await h.vm.designsFetched;
      expect(h.fetched, [
        ['d_sidebar'],
      ]);
      await _tapAdd(tester, 'Choose where to use it');
      expect(h.opened, ['/settings/invoice_design']);
    });

    testWidgets('names the copy the server made', (tester) async {
      await _pump(
        tester,
        _Repo((_) => GalleryImportAdded([_added('sidebar', 'Sidebar 2')])),
        existing: ['Sidebar'],
      );
      await _tapAdd(tester, 'Add');
      expect(
        find.text("It's in your Custom Designs as “Sidebar 2”."),
        findsOneWidget,
      );
    });

    testWidgets('a set partly added lists what was not, and why', (
      tester,
    ) async {
      await _pump(
        tester,
        _Repo(
          (_) => GalleryImportAdded([
            const GalleryImportItemResult(
              id: 'calm',
              added: false,
              code: 'not_a_design',
              message: 'Calm is an email or client portal style.',
            ),
            const GalleryImportItemResult(
              id: 'tp6',
              added: false,
              code: 'not_found',
              message: 'No template in the gallery has that ID.',
            ),
            _added('sidebar', 'Sidebar'),
            _added('ts2', 'Color statement'),
          ]),
        ),
        items: _studio.items,
        set: _studio,
      );
      await _tapAdd(tester, 'Add 3 templates');
      expect(find.text('2 of 3 were added'), findsOneWidget);
      expect(find.text('Not added:'), findsOneWidget);
      expect(find.text('Standard receipt'), findsOneWidget);
      expect(find.text("It's no longer in the gallery."), findsOneWidget);
      // The style was never going to be added: it stays a link.
      expect(find.text('Its styles are added from their own pages:'), findsOne);
    });

    testWidgets('a whole set added', (tester) async {
      await _pump(
        tester,
        _Repo(
          (_) => GalleryImportAdded([
            const GalleryImportItemResult(
              id: 'calm',
              added: false,
              code: 'not_a_design',
            ),
            _added('sidebar', 'Sidebar'),
            _added('ts2', 'Color statement'),
            _added('tp6', 'Standard receipt'),
          ]),
        ),
        items: _studio.items,
        set: _studio,
      );
      await _tapAdd(tester, 'Add 3 templates');
      expect(find.text('Studio set was added'), findsOneWidget);
      expect(find.text('Not added:'), findsNothing);
    });
  });

  group('the by-hand steps take over', () {
    for (final (name, outcome, reason) in [
      (
        'an older server',
        const GalleryImportByHand(GalleryByHandReason.notSupported),
        GalleryByHandReason.notSupported,
      ),
      (
        'a server that cannot reach the gallery',
        const GalleryImportByHand(GalleryByHandReason.unreachable),
        GalleryByHandReason.unreachable,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final h = await _pump(tester, _Repo((_) => outcome));
        await _tapAdd(tester, 'Add');
        expect(h.closed, isTrue);
        expect(h.closedWith, reason);
        expect(h.fetched, isEmpty);
      });
    }

    testWidgets('unreachable: says so, offers Try again and the code', (
      tester,
    ) async {
      var tried = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showGalleryAddByHandDialog(
                  context,
                  item: const GalleryItem(
                    id: 'sidebar',
                    version: 2,
                    kind: GalleryKind.design,
                    name: 'Sidebar',
                    url: 'https://x',
                    creator: _creator,
                    content: {
                      'design': {'body': '<div></div>'},
                    },
                  ),
                  reason: GalleryByHandReason.unreachable,
                  onTryAgain: () => tried++,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text("Couldn't add Sidebar"), findsOneWidget);
      expect(
        find.text(
          "Your server couldn't reach invoiceninja.org. You can still add it "
          'by hand:',
        ),
        findsOneWidget,
      );
      expect(find.text('Copy design code'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(tried, 1);
    });

    testWidgets('an email style is pasted in, with no server involved', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => startGalleryAdd(context, items: [_calm]),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Add Calm'), findsOneWidget);
      expect(
        find.text(
          'An email style is a setting rather than a design, so you paste it '
          'in:',
        ),
        findsOneWidget,
      );
      expect(find.text('Copy email style'), findsOneWidget);
    });
  });

  group('no answer', () {
    testWidgets('says it may have been added, and never asks again on its '
        'own', (tester) async {
      final repo = _Repo((_) => const GalleryImportNoAnswer());
      final h = await _pump(tester, repo);
      await _tapAdd(tester, 'Add');
      expect(find.text('No answer from your server'), findsOneWidget);
      expect(
        find.text(
          'Sidebar may have been added anyway. Check Custom Designs before you '
          "try again, so you don't end up with two.",
        ),
        findsOneWidget,
      );
      expect(find.text('Add'), findsNothing);
      await h.vm.designsFetched;
      expect(h.refreshed, 1);
      expect(repo.sent, hasLength(1));
      await _tapAdd(tester, 'Open Custom Designs');
      expect(h.opened, ['/settings/invoice_design/custom_designs']);
    });
  });

  group('nothing happened', () {
    testWidgets('not sent: says so and keeps Add', (tester) async {
      final repo = _Repo(
        (_) => const GalleryImportNotSent(GalleryNotSentReason.offline),
      );
      await _pump(tester, repo);
      await _tapAdd(tester, 'Add');
      expect(
        find.text(
          "Couldn't reach your server, so nothing was added. Check your "
          'connection and try again.',
        ),
        findsOneWidget,
      );
      expect(find.text('Add Sidebar'), findsOneWidget);
      repo.answer = _addedOne;
      await _tapAdd(tester, 'Add');
      expect(find.text('Sidebar was added'), findsOneWidget);
      expect(repo.sent, ['sidebar', 'sidebar']);
    });

    testWidgets('a server too old for the item says what it needs', (
      tester,
    ) async {
      await _pump(
        tester,
        _Repo(
          (_) => const GalleryImportRefused(
            code: 'requires_newer_version',
            message: 'Requires Invoice Ninja 9.0 or newer.',
          ),
        ),
      );
      await _tapAdd(tester, 'Add');
      expect(find.text("Couldn't add Sidebar"), findsOneWidget);
      expect(
        find.text(
          'Requires Invoice Ninja 9.0 or newer. Update your server to add it.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('a withdrawn item gives its reason', (tester) async {
      await _pump(
        tester,
        _Repo(
          (_) => const GalleryImportRefused(
            code: 'withdrawn',
            message: 'Replaced by Ledger.',
          ),
        ),
      );
      await _tapAdd(tester, 'Add');
      expect(
        find.text(
          'This template was removed from the gallery: Replaced by '
          'Ledger.',
        ),
        findsOneWidget,
      );
    });
  });
}
