import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/docs_links.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/ui/core/detail/entity_detail_tabs.dart';
import 'package:admin/ui/core/detail/help_tab_tracker.dart';
import 'package:admin/ui/features/help/current_help_topic.dart';
import 'package:admin/ui/features/help/guide_look.dart';

/// A help link names the screen's topic in the new guide while the switch is
/// on, and today's page while it is off (the default).
void main() {
  tearDown(() {
    debugSetGuideBaseUrl(null);
    HelpTabTracker.instance.reset();
  });

  String? link;

  Future<GoRouter> pump(WidgetTester tester, String location) async {
    final router = GoRouter(
      initialLocation: location,
      routes: [
        GoRoute(
          path: '/invoices',
          builder: (context, state) => const SizedBox(),
          routes: [
            GoRoute(
              path: ':id',
              builder: (context, state) => Scaffold(
                body: Column(
                  children: [
                    TextButton(
                      onPressed: () => link = docsLinkFor(
                        context,
                        currentHelpTopic(context),
                        'https://legacy.test/page',
                      ),
                      child: const Text('help'),
                    ),
                    Expanded(
                      child: EntityDetailTabs(
                        initialIndex: 0,
                        tabs: [
                          for (final id in const ['overview', 'email_history'])
                            EntityDetailTab(
                              id: id,
                              label: id,
                              icon: Icons.tab,
                              bodyBuilder: (_) => Text('body $id'),
                            ),
                        ],
                      ),
                    ),
                  ],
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
        theme: buildInTheme(InTheme.lightSand),
        routerConfig: router,
      ),
    );
    await tester.pumpAndSettle();
    return router;
  }

  testWidgets('off: today\'s page', (tester) async {
    await pump(tester, '/invoices/abc');
    await tester.tap(find.text('help'));
    expect(link, 'https://legacy.test/page');
  });

  testWidgets('on: the screen\'s topic, its record tab, and the look', (
    tester,
  ) async {
    debugSetGuideBaseUrl('http://user-portal-docs-wt.test');
    await pump(tester, '/invoices/abc');
    await tester.tap(find.text('help'));
    var uri = Uri.parse(link!);
    expect(uri.path, '/docs/go/invoices.view');
    expect(uri.queryParameters.keys.toSet(), {'app', 'palette', 'host', 'src'});
    expect(uri.queryParameters['src'], 'app');

    // A tab other than the landing one is part of the topic.
    await tester.tap(find.text('email_history'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('help'));
    uri = Uri.parse(link!);
    expect(uri.path, '/docs/go/invoices.view.email_history');

    // Back on the landing tab, the bare view.
    await tester.tap(find.text('overview'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('help'));
    expect(Uri.parse(link!).path, '/docs/go/invoices.view');
  });
}
