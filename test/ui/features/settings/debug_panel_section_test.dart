import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/debug_capture_store.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/app/review_prompt_controller.dart';
import 'package:admin/domain/review_prompt.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/screenshot_window_controller.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/ui/features/settings/views/advanced/debug_panel_section.dart';

import '../../../_localization_helper.dart';
import '../../../_responsive_helper.dart';

void main() {
  const channel = MethodChannel('invoice_ninja/native_window');
  late List<MethodCall> calls;

  final onMacOS = TargetPlatformVariant.only(TargetPlatform.macOS);
  final onAndroid = TargetPlatformVariant.only(TargetPlatform.android);

  setUp(() {
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'setContentSize') {
            final args = call.arguments as Map<Object?, Object?>;
            return {'width': args['width'], 'height': args['height']};
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Widget buildPanel(ScreenshotWindowController controller) {
    // The panel's Column contains Expanded, so it needs the bounded height a
    // real band gives it; Align keeps the loose width of a Scaffold body.
    return Align(
      alignment: Alignment.topLeft,
      child: SizedBox(
        height: 480,
        child: DebugPanelSection(
          store: DebugCaptureStore(),
          windowController: controller,
          onHide: () {},
        ),
      ),
    );
  }

  List<MethodCall> sizeCalls() =>
      calls.where((c) => c.method == 'setContentSize').toList();

  testWidgets('no overflow across widths with desktop controls', (
    tester,
  ) async {
    final controller = ScreenshotWindowController();
    for (final width in [320.0, 360.0, 500.0, 800.0, 1200.0]) {
      await pumpAt(tester, width, buildPanel(controller), scroll: false);
      expectNoOverflow(tester);
    }
    expect(find.text('Screenshot size'), findsOneWidget);
    expect(find.text('Hide window buttons'), findsOneWidget);
    expect(find.text('Take screenshot'), findsOneWidget);
  }, variant: onMacOS);

  testWidgets('no overflow across widths on mobile, controls hidden', (
    tester,
  ) async {
    final controller = ScreenshotWindowController();
    for (final width in [320.0, 360.0, 500.0, 800.0, 1200.0]) {
      await pumpAt(tester, width, buildPanel(controller), scroll: false);
      expectNoOverflow(tester);
    }
    expect(find.text('Screenshot size'), findsNothing);
    expect(find.text('Hide window buttons'), findsNothing);
    // The capture button is all-platforms, unlike the desktop-only size tools.
    expect(find.text('Take screenshot'), findsOneWidget);
  }, variant: onAndroid);

  testWidgets('renders without a Scaffold/Material ancestor (mobile shell)', (
    tester,
  ) async {
    // The narrow shell hosts the band in a bare Column with no Scaffold above
    // it, so the panel must supply its own Material. Regression for the
    // "No Material widget found" crash on phones — built directly here because
    // the shared `pumpAt` harness wraps everything in a Scaffold and so masks
    // the bug.
    await tester.binding.setSurfaceSize(const Size(390, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Center(
          child: SizedBox(
            width: 390,
            height: 480,
            child: DebugPanelSection(
              store: DebugCaptureStore(),
              windowController: ScreenshotWindowController(),
              onHide: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    // The capture switch: this harness hands the panel nothing to switch.
    expect(find.byType(Switch), findsOneWidget);
  }, variant: onAndroid);

  testWidgets('the toolbar is one line at every width, all of it on screen', (
    tester,
  ) async {
    for (final width in [320.0, 390.0, 1200.0]) {
      await pumpAt(
        tester,
        width,
        buildPanel(ScreenshotWindowController()),
        scroll: false,
      );
      final close = tester.getRect(find.byIcon(Icons.close));
      expect(close.right, lessThanOrEqualTo(width));
      for (final icon in [Icons.clear_all, Icons.copy_outlined]) {
        expect(tester.getCenter(find.byIcon(icon)).dy, close.center.dy);
      }
      expect(
        tester.getCenter(find.byType(Switch).first).dy,
        close.center.dy,
        reason: 'the capture switch shares the line',
      );
    }
  }, variant: onAndroid);

  testWidgets('every option is a labelled row, on a phone too', (tester) async {
    final review = ReviewPromptController(
      prefs: DevicePrefsStore(null),
      autoAsk: false,
      isBeta: false,
      channel: ReviewChannel.capterra,
      version: '5.2.0',
    );
    addTearDown(review.dispose);
    final rtl = ValueNotifier(false);
    final fold = ValueNotifier(false);
    addTearDown(rtl.dispose);
    addTearDown(fold.dispose);

    for (final width in [320.0, 390.0, 1200.0]) {
      await pumpAt(
        tester,
        width,
        ChangeNotifierProvider<ReviewPromptController?>.value(
          value: review,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              height: 480,
              child: DebugPanelSection(
                store: DebugCaptureStore(),
                windowController: ScreenshotWindowController(),
                onHide: () {},
                forceRtl: rtl,
                simulateFold: fold,
              ),
            ),
          ),
        ),
        scroll: false,
      );
      expectNoOverflow(tester);
      for (final label in [
        'Force right-to-left',
        'Simulate fold',
        'Force review prompt',
        'Reset review schedule',
        'Take screenshot',
      ]) {
        await tester.ensureVisible(find.text(label));
        final box = tester.getRect(find.text(label));
        expect(box.right, lessThanOrEqualTo(width), reason: label);
      }
      // The words toggle it, not only the switch.
      final before = fold.value;
      await tester.ensureVisible(find.text('Simulate fold'));
      await tester.pump();
      await tester.tap(find.text('Simulate fold'));
      await tester.pump();
      expect(fold.value, !before);
    }
    // Nothing the server hasn't got.
    expect(find.text('New features'), findsNothing);
  }, variant: onAndroid);

  testWidgets('preset tap sends px ÷ devicePixelRatio to the channel', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = ScreenshotWindowController();

    await pumpAt(tester, 900, buildPanel(controller), scroll: false);
    await tester.ensureVisible(find.byIcon(Icons.aspect_ratio).last);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.aspect_ratio).last);
    await tester.pumpAndSettle();

    expect(find.text('Mac App Store'), findsOneWidget);
    expect(find.text('Google Play'), findsOneWidget);
    expect(find.text('Custom size…'), findsOneWidget);
    // Re-keyed Android labels render (device + orientation + dimensions).
    expect(
      find.text('10" tablet portrait (compact) — 1080 × 1920'),
      findsOneWidget,
    );
    expect(find.text('7" tablet landscape — 2560 × 1440'), findsOneWidget);

    await tester.tap(find.text('1280 × 800'));
    await tester.pumpAndSettle();

    expect(sizeCalls(), hasLength(1));
    expect(sizeCalls().single.arguments, {'width': 640.0, 'height': 400.0});
    expect(controller.appliedSizePx, (width: 1280, height: 800));
  }, variant: onMacOS);

  testWidgets('window buttons toggle drives the controller', (tester) async {
    final controller = ScreenshotWindowController();
    await pumpAt(tester, 900, buildPanel(controller), scroll: false);

    await tester.ensureVisible(find.text('Hide window buttons'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hide window buttons'));
    await tester.pumpAndSettle();
    expect(controller.windowButtonsHidden, isTrue);
    expect(
      calls.where((c) => c.method == 'setWindowButtonsHidden').single.arguments,
      {'hidden': true},
    );
  }, variant: onMacOS);

  testWidgets('custom size dialog validates and applies through the channel', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = ScreenshotWindowController();

    await pumpAt(tester, 900, buildPanel(controller), scroll: false);
    await tester.ensureVisible(find.byIcon(Icons.aspect_ratio).last);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.aspect_ratio).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Custom size…'));
    await tester.pumpAndSettle();

    final widthField = find.widgetWithText(TextField, 'Width (px)');
    final heightField = find.widgetWithText(TextField, 'Height (px)');
    final applyButton = find.widgetWithText(FilledButton, 'Apply');
    expect(widthField, findsOneWidget);
    expect(heightField, findsOneWidget);

    // Out-of-range input disables Apply.
    await tester.enterText(widthField, '50');
    await tester.pump();
    expect(tester.widget<FilledButton>(applyButton).onPressed, isNull);

    // Digits-only: letters are filtered out, leaving the field empty.
    await tester.enterText(widthField, 'abc');
    await tester.pump();
    expect(tester.widget<TextField>(widthField).controller!.text, isEmpty);

    await tester.enterText(widthField, '2000');
    await tester.enterText(heightField, '1200');
    await tester.pump();
    expect(tester.widget<FilledButton>(applyButton).onPressed, isNotNull);

    // Enter in the height field submits via FormSaveScope.
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(sizeCalls(), hasLength(1));
    expect(sizeCalls().single.arguments, {'width': 1000.0, 'height': 600.0});
    expect(controller.appliedSizePx, (width: 2000, height: 1200));
  }, variant: onMacOS);

  testWidgets('errors tab level filter stays usable at 320', (tester) async {
    final controller = ScreenshotWindowController();
    await pumpAt(tester, 320, buildPanel(controller), scroll: false);

    // The counted tab labels exceed 320 px — the TabBar must scroll (it is
    // isScrollable when narrow) to reach the third tab.
    await tester.ensureVisible(find.textContaining('Recent Errors'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Recent Errors'));
    await tester.pumpAndSettle();
    expectNoOverflow(tester);
    expect(find.text('Warning+'), findsOneWidget);
  }, variant: onAndroid);
}
