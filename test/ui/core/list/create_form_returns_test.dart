// Leaving a create form goes back to the screen it was opened from: an
// invoice's Enter Payment used to put the user on the Payments list, which
// they had never opened. A form opened from its own list, or with nothing
// behind it, still goes to that list (docs/architecture.md § Navigation).

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/nav_history_controller.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/repositories/_repository_helpers.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/ui/core/edit/entity_edit_scaffold.dart';
import 'package:admin/ui/core/edit/generic_edit_view_model.dart';
import 'package:admin/ui/core/list/master_detail_layout.dart';
import 'package:admin/ui/core/unsaved_changes/unsaved_changes_guard.dart';

import '../../../_localization_helper.dart';

class _FakeServices implements Services {
  @override
  final UnsavedChangesGuard unsavedChangesGuard = UnsavedChangesGuard();
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeVM extends GenericEditViewModel<String> {
  _FakeVM() : super(initialDraft: 'typed something');
  @override
  Future<SaveResult<String>> performSave() async =>
      SaveResult(entity: draft, outboxRowId: 1);
}

void main() {
  late GoRouter router;
  String uri() => router.routerDelegate.currentConfiguration.uri.toString();

  Future<void> mount(
    WidgetTester tester, {
    required List<String> visited,
    bool dirty = false,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final services = _FakeServices();
    final vm = _FakeVM();
    router = GoRouter(
      initialLocation: visited.first,
      routes: [
        GoRoute(
          path: '/invoices/:id',
          builder: (_, _) => const Scaffold(body: Text('INVOICE')),
        ),
        ShellRoute(
          pageBuilder: (context, state, child) => NoTransitionPage<void>(
            key: const ValueKey('master_detail:/payments'),
            child: MasterDetailLayout(
              basePath: '/payments',
              list: const Scaffold(body: Text('LIST')),
              rightPane: child,
              hasPane: state.matchedLocation != '/payments',
              viewMode: null,
            ),
          ),
          routes: [
            GoRoute(
              path: '/payments',
              builder: (_, _) => const SizedBox.shrink(),
            ),
            GoRoute(
              path: '/payments/new',
              onExit: (context, _) =>
                  services.unsavedChangesGuard.confirmIfDirty(context),
              builder: (_, _) => dirty
                  ? EntityEditScaffold<String>(
                      vm: vm,
                      canSave: true,
                      titleBuilder: (_) => 'Enter Payment',
                      bodyBuilder: (_) => const SizedBox.shrink(),
                      resetToEmpty: () => vm.reset(emptyDraft: ''),
                      onSaved: (_, _) {},
                    )
                  : Builder(
                      builder: (context) => Column(
                        children: [
                          ?MasterDetailPaneScope.paneLeadingOf(context),
                          const Expanded(child: Text('FORM')),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ],
    );
    final session = ValueNotifier<AuthSession?>(null);
    final history = NavHistoryController.fromRouter(
      router: router,
      session: session,
    );
    addTearDown(() {
      history.dispose();
      router.dispose();
      session.dispose();
    });
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<Services>.value(value: services),
          ChangeNotifierProvider<NavHistoryController>.value(value: history),
        ],
        child: MaterialApp.router(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final to in visited.skip(1)) {
      router.go(to);
      await tester.pumpAndSettle();
    }
    expect(uri(), '/payments/new');
  }

  Future<void> tapArrow(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  testWidgets('the arrow goes back to the record the form was opened from', (
    tester,
  ) async {
    await mount(tester, visited: ['/invoices/i1', '/payments/new']);
    await tapArrow(tester);
    expect(uri(), '/invoices/i1');
  });

  testWidgets('a form opened from its own list goes back to the list', (
    tester,
  ) async {
    await mount(tester, visited: ['/payments', '/payments/new']);
    await tapArrow(tester);
    expect(uri(), '/payments');
  });

  testWidgets('a form with nothing behind it goes to the list', (tester) async {
    await mount(tester, visited: ['/payments/new']);
    await tapArrow(tester);
    expect(uri(), '/payments');
  });

  testWidgets(
    "an iPhone's edge swipe goes back there too, the form never sliding off "
    'a list it is not going to',
    (tester) async {
      await mount(tester, visited: ['/invoices/i1', '/payments/new']);
      await tester.flingFrom(const Offset(5, 400), const Offset(300, 0), 1500);
      await tester.pumpAndSettle();
      expect(uri(), '/invoices/i1');
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets('discarding a changed form on Android goes back to the record', (
    tester,
  ) async {
    await mount(
      tester,
      visited: ['/invoices/i1', '/payments/new'],
      dirty: true,
    );
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'flutter/navigation',
      const JSONMessageCodec().encodeMessage(<String, dynamic>{
        'method': 'popRoute',
      }),
      (_) {},
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(uri(), '/invoices/i1');
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));
}
