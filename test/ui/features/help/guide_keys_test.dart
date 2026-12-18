import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/guide_shot_flags.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/ui/core/detail/entity_detail_actions_row.dart';
import 'package:admin/ui/core/guide_keys.dart';
import 'package:admin/ui/core/list/entity_actions_popup_button.dart';
import 'package:admin/ui/core/list/guide_row_scope.dart';
import 'package:admin/ui/features/help/guide_shot_hooks.dart';
import 'package:admin/ui/features/shell/widgets/app_drawer.dart';

import '../../../_localization_helper.dart';
import 'guide_shot_test_support.dart';

/// The stable keys the guide rings, and `rectOf(key)` finding one in CSS
/// (logical) pixels — the units the guide draws its rings in.
void main() {
  setUp(() => GuideShotFlags.debugEnabled = true);
  tearDown(() => GuideShotFlags.debugEnabled = false);

  test('every key is on a control in the app, and is never renamed', () {
    final sources = [
      for (final f in Directory('lib').listSync(recursive: true))
        if (f is File &&
            f.path.endsWith('.dart') &&
            f.path != 'lib/ui/core/guide_keys.dart')
          f.readAsStringSync(),
    ].join('\n');
    // The constants that name each key, by name.
    const names = {
      GuideKeys.helpButton: 'helpButton',
      GuideKeys.timerBar: 'timerBar',
      GuideKeys.newRecord: 'newRecord',
      GuideKeys.sidebarUserGuide: 'sidebarUserGuide',
      GuideKeys.recordActions: 'recordActions',
      GuideKeys.recordMenu: 'recordMenu',
      GuideKeys.bulkActions: 'bulkActions',
      GuideKeys.companyMenu: 'companyMenu',
      GuideKeys.drawerMenu: 'drawerMenu',
      GuideKeys.searchField: 'searchField',
      GuideKeys.save: 'save',
      GuideKeys.settingsSave: 'settingsSave',
      GuideKeys.offlineStrip: 'offlineStrip',
      GuideKeys.needsAttention: 'needsAttention',
      GuideKeys.clientStanding: 'clientStanding',
      GuideKeys.listSearch: 'listSearch',
      GuideKeys.statusTabs: 'statusTabs',
      GuideKeys.confirmPassword: 'confirmPassword',
    };
    for (final key in GuideKeys.all) {
      final name = names[key];
      final placed =
          sources.contains("ValueKey('$key')") ||
          (name != null && sources.contains('ValueKey(GuideKeys.$name)'));
      expect(placed, isTrue, reason: '$key is on no control');
    }
    expect(sources, contains('ValueKey(GuideKeys.column(col.id))'));
    // A list row's ⋮, named by its row: the list names each row (capture
    // builds only) and the row's ⋮ takes its key from that.
    expect(sources, contains('ValueKey(GuideKeys.rowMenu(rowId))'));
    expect(
      File(
        'lib/ui/core/list/entity_list_screen_scaffold.dart',
      ).readAsStringSync(),
      contains('GuideShotFlags.enabled ? GuideRowScope(id: id, child: tile)'),
    );
    // The strings the guide already refers to.
    expect(GuideKeys.all, containsAll(names.keys));
    expect(GuideKeys.column('balance'), 'guide.column.balance');
    expect(GuideKeys.rowMenu('VolejRejNm'), 'guide.row.VolejRejNm.menu');
    expect(GuideKeys.recordMenu, 'guide.record_actions.menu');
    expect(GuideKeys.drawerMenu, 'guide.drawer_menu');
  });

  group('the icon-only controls', () {
    testWidgets('a list row\'s ⋮ is keyed by its row, and opens by that key', (
      tester,
    ) async {
      await _pump(
        tester,
        GuideRowScope(
          id: 'VolejRejNm',
          child: EntityActionsPopupButton<_Action>(
            items: [_item(_Action.archive, 'Archive')],
          ),
        ),
      );
      expect(GuideShotHooks.rectOf('guide.row.VolejRejNm.menu'), isNotNull);
      expect(find.text('Archive'), findsNothing);
      final result = await drive(
        tester,
        GuideShotHooks.run('openMenu', {'key': 'row.VolejRejNm.menu'}),
      );
      await tester.pumpAndSettle();
      expect(result, {'ok': true, 'via': 'menu'});
      expect(find.text('Archive'), findsOneWidget);
    });

    testWidgets('outside a capture build a row\'s ⋮ has no key', (
      tester,
    ) async {
      GuideShotFlags.debugEnabled = false;
      await _pump(
        tester,
        GuideRowScope(
          id: 'VolejRejNm',
          child: EntityActionsPopupButton<_Action>(
            items: [_item(_Action.archive, 'Archive')],
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey('guide.row.VolejRejNm.menu')),
        findsNothing,
      );
      expect(find.byIcon(Icons.more_vert), findsOneWidget);
    });

    for (final width in const [400.0, 1400.0]) {
      testWidgets('a record\'s ⋮ is keyed where the bar is compact '
          '($width px)', (tester) async {
        await _pump(
          tester,
          SizedBox(
            width: width,
            child: EntityDetailActionsRow<_Action>(
              items: [
                _item(_Action.edit, 'Edit', edit: true),
                _item(_Action.archive, 'Archive'),
              ],
            ),
          ),
          width: width,
        );
        final menu = find.byKey(const ValueKey(GuideKeys.recordMenu));
        if (width < 600) {
          expect(menu, findsOneWidget);
          expect(
            find.descendant(of: menu, matching: find.byIcon(Icons.more_vert)),
            findsOneWidget,
          );
          expect(GuideShotHooks.rectOf(GuideKeys.recordMenu), isNotNull);
        } else {
          // Wide, the actions are spread as labelled buttons (a menu, when
          // one is needed, is "More", found by its text): no icon to key.
          expect(menu, findsNothing);
          expect(find.byIcon(Icons.more_vert), findsNothing);
          expect(GuideShotHooks.findText('Archive'), hasLength(1));
        }
      });
    }

    // An editor's bar (Save + its actions) is compact on a phone too, and
    // its `⋮` carries the record's key: the guide opens it the same way.
    for (final width in const [400.0, 1400.0]) {
      testWidgets('an editor\'s ⋮ is keyed where its bar is compact '
          '($width px)', (tester) async {
        await _pump(
          tester,
          SizedBox(
            width: width,
            child: EntityOverflowActionBar<_Action>(
              leading: FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
                onPressed: () {},
                child: const Text('Save'),
              ),
              items: [_item(_Action.archive, 'Archive')],
            ),
          ),
          width: width,
        );
        final menu = find.byKey(const ValueKey(GuideKeys.recordMenu));
        if (width < 600) {
          expect(menu, findsOneWidget);
          expect(
            find.descendant(of: menu, matching: find.byIcon(Icons.more_vert)),
            findsOneWidget,
          );
          expect(find.text('Archive'), findsNothing);
          final result = await drive(
            tester,
            GuideShotHooks.run('openMenu', {'key': 'record_actions.menu'}),
          );
          await tester.pumpAndSettle();
          expect(result, {'ok': true, 'via': 'menu'});
          expect(find.text('Archive'), findsOneWidget);
        } else {
          expect(menu, findsNothing);
          expect(find.byIcon(Icons.more_vert), findsNothing);
        }
      });
    }

    testWidgets('the phone\'s menu button is keyed, and a tap on it opens the '
        'drawer', (tester) async {
      await _pump(
        tester,
        const SizedBox.shrink(),
        width: 400,
        scaffold: (body) => Scaffold(
          appBar: AppBar(leading: const DrawerHamburger()),
          drawer: const Drawer(child: Text('Drawer is open')),
          body: body,
        ),
      );
      expect(GuideShotHooks.rectOf(GuideKeys.drawerMenu), isNotNull);
      final result = await drive(
        tester,
        GuideShotHooks.run('openMenu', {'key': 'drawer_menu'}),
      );
      await tester.pumpAndSettle();
      expect(result, {'ok': true, 'via': 'tap'});
      expect(find.text('Drawer is open'), findsOneWidget);
    });
  });

  testWidgets('rectOf answers logical pixels at any device pixel ratio', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(1440 * 2, 900 * 2);
    addTearDown(tester.view.reset);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Align(
            alignment: Alignment.topLeft,
            child: Padding(
              padding: EdgeInsets.only(left: 100, top: 40),
              child: SizedBox(
                key: ValueKey(GuideKeys.listSearch),
                width: 300,
                height: 36,
              ),
            ),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    GuideShotHooks.bind(
      router: router,
      services: _NoServices(),
      contextOf: () => null,
    );
    final rect = await drive(
      tester,
      GuideShotHooks.run('rectOf', {'key': GuideKeys.listSearch}),
    );
    expect(rect, {'x': 100.0, 'y': 40.0, 'width': 300.0, 'height': 36.0});
    expect(
      await drive(tester, GuideShotHooks.run('rectOf', {'key': 'nope'})),
      isNull,
    );
    expect(await GuideShotHooks.run('keys', {}), GuideKeys.all);
  });
}

enum _Action { edit, archive }

EntityActionItem<_Action> _item(
  _Action kind,
  String label, {
  bool edit = false,
}) => EntityActionItem<_Action>(
  kind: kind,
  icon: Icons.circle,
  label: label,
  enabled: true,
  isPrimary: edit,
  isEdit: edit,
  onTap: () {},
);

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  double width = 1400,
  Widget Function(Widget body)? scaffold,
}) async {
  // The window itself, not just the surface: `findText` keeps to the
  // window's boxes.
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 800);
  addTearDown(tester.view.reset);
  final navigatorKey = GlobalKey<NavigatorState>();
  final router = GoRouter(
    navigatorKey: navigatorKey,
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) {
          final body = Align(
            alignment: AlignmentDirectional.topStart,
            child: child,
          );
          return scaffold?.call(body) ?? Scaffold(body: body);
        },
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    MaterialApp.router(
      theme: buildInTheme(InTheme.lightSand),
      routerConfig: router,
      localizationsDelegates: kTestLocalizationsDelegates,
    ),
  );
  await tester.pumpAndSettle();
  GuideShotHooks.bind(
    router: router,
    services: _NoServices(),
    contextOf: () => navigatorKey.currentContext,
  );
}

class _NoServices implements Services {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('touched ${invocation.memberName}');
}
