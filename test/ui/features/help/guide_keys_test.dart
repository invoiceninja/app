import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/guide_shot_flags.dart';
import 'package:admin/app/services.dart';
import 'package:admin/ui/core/guide_keys.dart';
import 'package:admin/ui/features/help/guide_shot_hooks.dart';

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
      GuideKeys.bulkActions: 'bulkActions',
      GuideKeys.companyMenu: 'companyMenu',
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
    // The strings the guide already refers to.
    expect(GuideKeys.all, containsAll(names.keys));
    expect(GuideKeys.column('balance'), 'guide.column.balance');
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

class _NoServices implements Services {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('touched ${invocation.memberName}');
}
