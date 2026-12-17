import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/guide_shot_flags.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/repositories/sync_repository.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/ui/core/widgets/confirm_password_sheet.dart';
import 'package:admin/ui/core/widgets/field_label.dart';
import 'package:admin/ui/features/help/guide_shot_hooks.dart';

import '../../../_localization_helper.dart';
import 'guide_shot_test_support.dart';

/// `fillForm`, `setOffline` and `confirmPassword` the way the capture tool
/// calls them — and none of them saves anything.
void main() {
  setUp(() => GuideShotFlags.debugEnabled = true);
  tearDown(() {
    GuideShotFlags.debugEnabled = false;
    GuideShotFlags.stayOffline.value = false;
  });

  testWidgets('fillForm opens the editor and types into its fields by label, '
      'placeholder or key, and never submits', (tester) async {
    final changes = <String, String>{};
    var submitted = 0;
    Widget field(String name, InputDecoration decoration, {Key? key}) =>
        TextField(
          key: key,
          decoration: decoration,
          onChanged: (v) => changes[name] = v,
          onSubmitted: (_) => submitted++,
        );
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const Text('home')),
        GoRoute(
          path: '/payments/new',
          builder: (_, _) => Scaffold(
            body: Column(
              children: [
                LabeledField(
                  label: 'Amount',
                  child: field(
                    'amount',
                    const InputDecoration(labelText: 'Amount'),
                  ),
                ),
                field(
                  'notes',
                  const InputDecoration(hintText: 'Private Notes'),
                ),
                field(
                  'reference',
                  const InputDecoration(),
                  key: const ValueKey('transaction_reference'),
                ),
              ],
            ),
          ),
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
    GuideShotHooks.bind(
      router: router,
      services: _FakeServices(),
      contextOf: () => null,
    );
    final result = await drive(
      tester,
      GuideShotHooks.run('fillForm', {
        'route': '/payments/new',
        'fields':
            '{"amount": 400, "private notes": "Deposit", '
            '"transaction_reference": "CHK-1042", "Colour": "red"}',
      }),
    );
    await tester.pumpAndSettle();
    expect(result, {
      'ok': false,
      'filled': ['amount', 'private notes', 'transaction_reference'],
      'missing': ['Colour'],
    });
    expect(changes, {
      'amount': '400',
      'notes': 'Deposit',
      'reference': 'CHK-1042',
    });
    expect(find.text('CHK-1042'), findsOneWidget);
    expect(submitted, 0);
  });

  testWidgets('setOffline holds the drains and reports offline; back online '
      'releases them once', (tester) async {
    final services = _FakeServices();
    final router = GoRouter(
      routes: [GoRoute(path: '/', builder: (_, _) => const SizedBox())],
    );
    addTearDown(router.dispose);
    GuideShotHooks.bind(
      router: router,
      services: services,
      contextOf: () => null,
    );
    expect(await GuideShotHooks.run('setOffline', {'on': 'true'}), isTrue);
    expect(await GuideShotHooks.run('setOffline', {'on': 'true'}), isTrue);
    expect(GuideShotFlags.stayOffline.value, isTrue);
    expect(services.sync.holds, 1, reason: 'held once, however often asked');
    expect(await GuideShotHooks.run('setOffline', {'on': 'false'}), isFalse);
    expect(GuideShotFlags.stayOffline.value, isFalse);
    expect(services.sync.holds, 0);
  });

  testWidgets('confirmPassword answers the prompt on screen, and only one '
      'that is showing', (tester) async {
    final cache = PasswordCache();
    final navigatorKey = GlobalKey<NavigatorState>();
    final router = GoRouter(
      navigatorKey: navigatorKey,
      routes: [GoRoute(path: '/', builder: (_, _) => const Text('home'))],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        theme: buildInTheme(InTheme.lightSand),
        routerConfig: router,
        localizationsDelegates: kTestLocalizationsDelegates,
      ),
    );
    GuideShotHooks.bind(
      router: router,
      services: _FakeServices(),
      contextOf: () => navigatorKey.currentContext,
    );
    expect(
      await drive(
        tester,
        GuideShotHooks.run('confirmPassword', {'password': 'changeme!'}),
      ),
      {'ok': false, 'why': 'no password prompt'},
    );
    expect(cache.read(), isNull);

    late Future<bool> asked;
    asked = showConfirmPasswordSheet(
      navigatorKey.currentContext!,
      cache: cache,
    );
    await tester.pumpAndSettle();
    final result = await drive(
      tester,
      GuideShotHooks.run('confirmPassword', {'password': 'changeme!'}),
    );
    await tester.pumpAndSettle();
    expect(result, {'ok': true});
    expect(await asked, isTrue);
    expect(cache.read(), 'changeme!');
  });
}

class _FakeSync implements SyncRepository {
  int holds = 0;

  @override
  void holdDrains() => holds++;

  @override
  void releaseDrains() => holds--;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('touched ${invocation.memberName}');
}

class _FakeServices implements Services {
  @override
  final _FakeSync sync = _FakeSync();

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('touched ${invocation.memberName}');
}
