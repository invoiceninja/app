// The phone-width list ⇄ record page transition (`MasterDetailLayout`'s
// narrow branch; docs/page-transitions.md). A frame-by-frame capture showed
// the list vanishing on the tap's first frame and the record sliding in over
// an empty page; the way back was a cut; an iOS edge swipe did nothing; and on
// Android every push faded through white. These pin the shape that replaced
// it: one controller moving the list and the record together.

import 'package:admin/app/router.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/ui/core/list/master_detail_layout.dart';
import 'package:admin/ui/core/unsaved_changes/unsaved_changes_guard.dart';
import 'package:admin/ui/core/widgets/last_frame_boundary.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageTransition;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../_localization_helper.dart';

class _FakeServices implements Services {
  @override
  final ValueNotifier<int> seedGenTick = ValueNotifier(0);
  @override
  final UnsavedChangesGuard unsavedChangesGuard = UnsavedChangesGuard();
  @override
  int editSeedGenFor(String basePath, String id) => 0;
  @override
  int seedGenFor(String basePath) => 0;
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

const _frame = Duration(microseconds: 16667);

final _touch = TargetPlatformVariant(const {
  TargetPlatform.iOS,
  TargetPlatform.android,
});

void main() {
  late GoRouter router;

  Future<void> mount(
    WidgetTester tester, {
    String initial = '/clients',
    bool reduceMotion = false,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    router = GoRouter(
      initialLocation: initial,
      routes: [
        StatefulShellRoute.indexedStack(
          // As `ScaffoldWithNav`'s narrow branch wraps the shell.
          builder: (_, _, shell) => LastFrameBoundary(child: shell),
          branches: [
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/dashboard',
                  builder: (context, _) => Scaffold(
                    body: Center(
                      child: TextButton(
                        onPressed: () => GoRouter.of(context).go('/clients/2'),
                        child: const Text('DASHBOARD'),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            StatefulShellBranch(
              routes: [
                buildEntityRouteBlock(
                  basePath: '/clients',
                  list: (context, _) => Scaffold(
                    body: Center(
                      child: TextButton(
                        onPressed: () => GoRouter.of(context).go('/clients/1'),
                        child: const Text('LIST'),
                      ),
                    ),
                  ),
                  create: null,
                  // Places the pane's ← as the real detail header does.
                  detail: (_, s) => Builder(
                    builder: (context) => Column(
                      children: [
                        ?MasterDetailPaneScope.paneLeadingOf(context),
                        Expanded(
                          child: Center(
                            child: Text('RECORD ${s.pathParameters['id']}'),
                          ),
                        ),
                      ],
                    ),
                  ),
                  edit: (_, s) =>
                      Center(child: Text('EDIT ${s.pathParameters['id']}')),
                ),
              ],
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      Provider<Services>.value(
        value: _FakeServices(),
        child: MaterialApp.router(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          routerConfig: router,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(disableAnimations: reduceMotion),
            child: child!,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  String location() =>
      router.routerDelegate.currentConfiguration.uri.toString();

  Finder frozenFrames() => find.byType(RawImage);

  testWidgets(
    'a record opens over its list: the list stays painted under it, moving, '
    'until the record is in place — never an empty page behind the record',
    (tester) async {
      await mount(tester);
      await tester.tap(find.text('LIST'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('RECORD 1'), findsOneWidget);
      expect(find.text('LIST'), findsOneWidget, reason: 'under the record');
      final arriving = tester.getCenter(find.text('RECORD 1')).dx;

      await tester.pumpAndSettle();
      expect(
        arriving,
        greaterThan(tester.getCenter(find.text('RECORD 1')).dx),
        reason: 'mid-way the record was still coming in from the end edge',
      );
      expect(find.text('LIST'), findsNothing, reason: 'off stage once covered');
    },
    variant: _touch,
  );

  testWidgets(
    'the record is the only thing that moves it in: its page in the pane '
    'Navigator does not play a push of its own',
    (tester) async {
      await mount(tester);
      await tester.tap(find.text('LIST'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        // The page's own transition (the nearest one) holds it in place;
        // only the layout's, further out, moves it.
        final own = tester.widget<CupertinoPageTransition>(
          find
              .ancestor(
                of: find.text('RECORD 1'),
                matching: find.byType(CupertinoPageTransition),
              )
              .first,
        );
        expect(own.primaryRouteAnimation.value, 1);
      }
      await tester.pumpAndSettle();
    },
    variant: _touch,
  );

  testWidgets(
    'an editor pushed over the record still moves the record, as any covered '
    'page moves — it is not frozen while the editor slides over it',
    (tester) async {
      await mount(tester, initial: '/clients/1');
      final atRest = tester.getCenter(find.text('RECORD 1')).dx;
      router.go('/clients/1/edit');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      final record = find.text('RECORD 1', skipOffstage: false);
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        expect(tester.getCenter(record).dx, lessThan(atRest));
      } else {
        // Fade-forwards: the covered page fades out in the first quarter.
        final opacities = tester
            .widgetList<FadeTransition>(
              find.ancestor(of: record, matching: find.byType(FadeTransition)),
            )
            .map((f) => f.opacity.value);
        expect(opacities.any((o) => o < 1), isTrue);
      }
      await tester.pumpAndSettle();
      expect(find.text('EDIT 1'), findsOneWidget);
    },
    variant: _touch,
  );

  testWidgets(
    'iOS: the list parallaxes a third of the way out under the record',
    (tester) async {
      await mount(tester);
      final listAtRest = tester.getCenter(find.text('LIST')).dx;
      await tester.tap(find.text('LIST'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      final list = tester.getCenter(find.text('LIST')).dx;
      final record = tester.getCenter(find.text('RECORD 1')).dx;
      expect(list, lessThan(listAtRest), reason: 'the list moves too');
      expect(list, greaterThan(listAtRest - 390 / 3 - 1));
      expect(record, greaterThan(195), reason: 'the record is still arriving');
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'a record closed to the list — by any route, here a bare go() as '
    "Android's back makes — slides away as its last frame over the live list",
    (tester) async {
      await mount(tester, initial: '/clients/1');
      router.go('/clients');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('LIST'), findsOneWidget);
      expect(frozenFrames(), findsOneWidget, reason: "the record's last frame");
      expect(find.text('RECORD 1'), findsNothing, reason: 'already torn down');

      await tester.pumpAndSettle();
      expect(frozenFrames(), findsNothing);
      expect(location(), '/clients');
    },
    variant: _touch,
  );

  testWidgets('the pane back arrow closes with the same slide', (tester) async {
    await mount(tester, initial: '/clients/1');
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('LIST'), findsOneWidget);
    expect(frozenFrames(), findsOneWidget);
    await tester.pumpAndSettle();
    expect(frozenFrames(), findsNothing);
    expect(location(), '/clients');
  }, variant: _touch);

  testWidgets(
    'a record opened from another branch slides in over the last frame of '
    'the screen the user left',
    (tester) async {
      await mount(tester, initial: '/dashboard');
      await tester.tap(find.text('DASHBOARD'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('RECORD 2'), findsOneWidget);
      expect(frozenFrames(), findsOneWidget, reason: 'the dashboard, frozen');
      await tester.pumpAndSettle();
      expect(frozenFrames(), findsNothing);
    },
    variant: _touch,
  );

  testWidgets(
    'reduced motion: the record and the list swap in one frame, both ways',
    (tester) async {
      await mount(tester, reduceMotion: true);
      await tester.tap(find.text('LIST'));
      await tester.pump();
      expect(find.text('RECORD 1'), findsOneWidget);
      expect(find.text('LIST'), findsNothing);
      expect(tester.hasRunningAnimations, isFalse);

      router.go('/clients');
      await tester.pump();
      expect(find.text('LIST'), findsOneWidget);
      expect(frozenFrames(), findsNothing);
    },
    variant: _touch,
  );

  Future<void> swipe(
    WidgetTester tester, {
    required int steps,
    bool holdThenRelease = false,
  }) async {
    final g = await tester.createGesture();
    await g.down(const Offset(4, 420));
    var ts = Duration.zero;
    for (var i = 0; i < steps; i++) {
      ts += _frame;
      await g.moveBy(const Offset(18, 0), timeStamp: ts);
      await tester.pump(_frame);
    }
    if (holdThenRelease) {
      for (var i = 0; i < 6; i++) {
        ts += _frame;
        await g.moveBy(Offset.zero, timeStamp: ts);
        await tester.pump(_frame);
      }
      ts += const Duration(milliseconds: 200);
    }
    await g.up(timeStamp: ts + _frame);
  }

  testWidgets(
    'iOS: an edge swipe drags the record off the list, and let go goes back',
    (tester) async {
      await mount(tester, initial: '/clients/1');
      // A quick flick: a fling decides by its direction, not its distance.
      await swipe(tester, steps: 4);
      await tester.pumpAndSettle();
      expect(location(), '/clients');
      expect(find.text('LIST'), findsOneWidget);
      expect(find.text('RECORD 1'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'iOS: a short swipe held and let go short of halfway puts the record back',
    (tester) async {
      await mount(tester, initial: '/clients/1');
      final atRest = tester.getCenter(find.text('RECORD 1'));
      await swipe(tester, steps: 5, holdThenRelease: true);
      expect(find.text('LIST'), findsOneWidget, reason: 'shown mid-swipe');
      await tester.pumpAndSettle();
      expect(location(), '/clients/1');
      expect(tester.getCenter(find.text('RECORD 1')), atRest);
      expect(find.text('LIST'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'Android has no edge swipe: the system back gesture is the way back',
    (tester) async {
      await mount(tester, initial: '/clients/1');
      await swipe(tester, steps: 12);
      await tester.pumpAndSettle();
      expect(location(), '/clients/1');
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
