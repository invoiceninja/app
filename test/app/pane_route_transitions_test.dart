import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/router.dart' show kPaneRouteFade, paneRoutePage;
import 'package:admin/ui/core/list/master_detail_layout.dart'
    show kPaneCloseSlide;

/// A record or its editor in an entity pane: the platform's push on touch,
/// a 90 ms fade with a pointer, nothing under reduced motion
/// (docs/motion-and-haptics.md § A pane's record and editor appear in a 90 ms
/// fade with a pointer).
void main() {
  Duration? opened;

  Future<GoRouter> mount(
    WidgetTester tester, {
    bool reduceMotion = false,
  }) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Text('list'),
          routes: [
            GoRoute(
              path: 'r',
              pageBuilder: (context, state) => paneRoutePage(
                state,
                Builder(
                  builder: (context) {
                    opened = ModalRoute.of(context)!.transitionDuration;
                    return const Text('record');
                  },
                ),
              ),
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(disableAnimations: reduceMotion),
          child: child!,
        ),
      ),
    );
    return router;
  }

  bool fading(WidgetTester tester) => find
      .ancestor(of: find.text('record'), matching: find.byType(FadeTransition))
      .evaluate()
      .isNotEmpty;

  testWidgets(
    'with a pointer: a 90 ms fade, and a 120 ms close slide',
    (tester) async {
      final router = await mount(tester);
      router.go('/r');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      expect(opened, kPaneRouteFade);
      expect(
        kPaneRouteFade,
        lessThanOrEqualTo(const Duration(milliseconds: 100)),
      );
      expect(fading(tester), isTrue);
      await tester.pumpAndSettle();
      expect(kPaneCloseSlide, const Duration(milliseconds: 120));
    },
    variant: TargetPlatformVariant(const {
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.linux,
    }),
  );

  testWidgets(
    'on touch: the platform push and the full close slide, as before',
    (tester) async {
      final router = await mount(tester);
      router.go('/r');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      expect(opened, isNot(kPaneRouteFade));
      expect(
        tester.state<NavigatorState>(find.byType(Navigator)).widget.pages.last,
        isA<MaterialPage<void>>(),
      );
      await tester.pumpAndSettle();
      expect(kPaneCloseSlide, const Duration(milliseconds: 220));
    },
    variant: TargetPlatformVariant(const {
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets('reduced motion: no fade at all', (tester) async {
    final router = await mount(tester, reduceMotion: true);
    router.go('/r');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    expect(find.text('record'), findsOneWidget);
    expect(fading(tester), isFalse);
    await tester.pumpAndSettle();
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
