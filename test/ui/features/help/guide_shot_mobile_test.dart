import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/guide_shot_flags.dart';
import 'package:admin/app/services.dart';
import 'package:admin/ui/core/guide_keys.dart';
import 'package:admin/ui/features/help/guide_shot_hooks.dart';

import 'guide_shot_test_support.dart';

/// The iOS Simulator tool reaches the hooks only through VM-service
/// extensions (`ext.guideShots.<command>`, string parameters, a JSON answer):
/// a `invoiceninja://` link opens records only, so it can't stand in for
/// `go`. These drive the handlers the way the VM service does.
void main() {
  setUp(() => GuideShotFlags.debugEnabled = true);
  tearDown(() => GuideShotFlags.debugEnabled = false);

  const mobile = [
    'go',
    'setScheme',
    'settle',
    'countText',
    'findText',
    'selectTab',
    'openDialog',
    'openMenu',
    'scrollTo',
    'rectOf',
  ];

  testWidgets('install registers one extension per command, the mobile set '
      'among them', (tester) async {
    final router = GoRouter(
      routes: [GoRoute(path: '/', builder: (_, _) => const SizedBox())],
    );
    addTearDown(router.dispose);
    expect(
      GuideShotHooks.install(
        router: router,
        services: _NoServices(),
        contextOf: () => null,
      ),
      isTrue,
    );
    // Once only: a second call would register each name twice.
    expect(
      GuideShotHooks.install(
        router: router,
        services: _NoServices(),
        contextOf: () => null,
      ),
      isFalse,
    );
    expect(GuideShotHooks.commandNames, containsAll(mobile));
  });

  testWidgets('go, findText, scrollTo and rectOf answer in logical pixels at '
      'the phone\'s 3x', (tester) async {
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    addTearDown(tester.view.reset);
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const Text('home')),
        GoRoute(
          path: '/clients/pine/edit',
          builder: (_, _) => Scaffold(
            body: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < 30; i++)
                    SizedBox(height: 80, child: Text('Field $i')),
                  const SizedBox(
                    key: ValueKey('guide.tax_exempt'),
                    height: 48,
                    child: Text('Tax Exempt'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        debugShowCheckedModeBanner: false,
      ),
    );
    GuideShotHooks.bind(
      router: router,
      services: _NoServices(),
      contextOf: () => null,
    );

    Future<Object?> call(String command, Map<String, String> params) async {
      final response = await drive(
        tester,
        GuideShotHooks.handleExtension('ext.guideShots.$command', params),
      );
      expect(response.errorDetail, isNull, reason: command);
      return (jsonDecode(response.result!) as Map)['result'];
    }

    expect(await call('go', {'route': '/clients/pine/edit'}), {'ok': true});
    await tester.pumpAndSettle();
    expect(await call('findText', {'text': 'tax exempt'}), isEmpty);
    expect(await call('countText', {'text': 'Field 0'}), 1);

    final scrolled = await call('scrollTo', {'text': 'Tax Exempt'}) as Map;
    await tester.pumpAndSettle();
    expect(scrolled['ok'], isTrue);
    final found = await call('findText', {'text': 'Tax Exempt'}) as List;
    expect(found, hasLength(1));
    final box = found.single as Map;
    // Logical pixels: inside a 390-wide window, not 1170.
    expect(box['x'], 0);
    expect(box['width'], 390);
    expect(box['y'] as num, lessThan(844));

    final rect = await call('rectOf', {'key': 'guide.tax_exempt'}) as Map;
    expect(rect['height'], 48);
    expect(rect['y'], box['y']);

    // By key too, with the `guide.` prefix left off.
    expect(
      ((await call('scrollTo', {'key': 'tax_exempt'})) as Map)['ok'],
      isTrue,
    );
    final error = await drive(
      tester,
      GuideShotHooks.handleExtension('ext.guideShots.nothing', {}),
    );
    expect(error.errorDetail, contains('command'));
  });

  test('the keys a mobile shot rings are the desktop ones', () {
    expect(GuideKeys.all, contains(GuideKeys.recordActions));
  });
}

class _NoServices implements Services {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('touched ${invocation.memberName}');
}
