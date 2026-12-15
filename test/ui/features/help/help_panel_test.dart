import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/docs_links.dart';
import 'package:admin/app/help_panel_controller.dart';
import 'package:admin/ui/features/help/help_panel.dart';

import '_help_harness.dart';

/// The help panel renders the guide's section as the approved design has it
/// (`mockups/help.html`): the section, a broader answer's notice, "Common on
/// this screen", search, "Open the full guide" and "Was this helpful?".
void main() {
  setUp(() => debugSetGuideBaseUrl(kHelpTestBase));
  tearDown(() => debugSetGuideBaseUrl(null));

  Future<HelpPanelController> pump(
    WidgetTester tester,
    FakeGuide guide, {
    String topic = 'tasks',
  }) async {
    tester.view.physicalSize = const Size(400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = guide.controller()..open(topic);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      helpTestApp(
        Scaffold(
          body: HelpPanel(controller: controller, onClose: controller.close),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  testWidgets('the section, its steps and the screen\'s common links', (
    tester,
  ) async {
    final guide = FakeGuide();
    await pump(tester, guide);
    expect(find.text('Track time with a timer'), findsOneWidget);
    expect(find.textContaining('Start a timer on a task'), findsOneWidget);
    // The screenshot is its caption, as a link.
    expect(find.text('The Tasks list with a timer running'), findsOneWidget);
    expect(find.text('Common on this screen'), findsOneWidget);
    expect(find.text('How tracked time is rounded'), findsOneWidget);
    expect(find.byKey(HelpPanelKeys.openGuide), findsOneWidget);
    expect(find.byKey(HelpPanelKeys.notExact), findsNothing);
    // Asked for the topic, of the guide's help API.
    expect(
      guide.requests.first.url.path,
      '/docs/api/v1/help/desktop/tasks.json',
    );
  });

  testWidgets('a broader answer says so', (tester) async {
    await pump(
      tester,
      FakeGuide(answer: helpAnswerFixture(exact: false)),
      topic: 'tasks.weekly',
    );
    expect(find.byKey(HelpPanelKeys.notExact), findsOneWidget);
    expect(find.text('No article for this exact screen yet'), findsWidgets);
  });

  testWidgets('a block this build does not know is a Read on the web link', (
    tester,
  ) async {
    final answer = helpAnswerFixture();
    answer['blocks'] = [
      {'type': 'hologram', 'src': 'x'},
    ];
    await pump(tester, FakeGuide(answer: answer));
    expect(find.text('Read on the web'), findsOneWidget);
  });

  testWidgets('Yes sends the section and the app, once', (tester) async {
    final guide = FakeGuide();
    await pump(tester, guide);
    await tester.ensureVisible(find.byKey(HelpPanelKeys.helpfulYes));
    await tester.tap(find.byKey(HelpPanelKeys.helpfulYes));
    await tester.pumpAndSettle();
    final posts = guide.requests.where((r) => r.method == 'POST').toList();
    expect(posts, hasLength(1));
    expect(jsonDecode(posts.single.body), {
      'kind': 'helpful',
      'value': 'yes',
      'page': 'tasks#track-time',
      'app': 'desktop',
    });
    expect(find.text('Thanks for your feedback'), findsOneWidget);
    expect(find.byKey(HelpPanelKeys.helpfulNo), findsNothing);
  });

  testWidgets('nothing answers: the panel says so', (tester) async {
    await pump(tester, FakeGuide()..answer = null);
    expect(find.text('No article for this exact screen yet'), findsOneWidget);
  });

  testWidgets('offline with no copy: a retry', (tester) async {
    await pump(tester, FakeGuide(online: false));
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('search shows the guide\'s hits, and back leaves it', (
    tester,
  ) async {
    final guide = FakeGuide();
    final controller = await pump(tester, guide);
    await tester.enterText(find.byKey(HelpPanelKeys.search), 'timer');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Tasks › Timers everywhere'), findsOneWidget);
    expect(controller.canGoBack, isTrue);
    await tester.tap(find.byKey(HelpPanelKeys.back));
    await tester.pumpAndSettle();
    expect(find.text('Track time with a timer'), findsOneWidget);
  });
}
