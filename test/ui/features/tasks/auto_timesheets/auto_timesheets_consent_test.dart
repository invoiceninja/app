import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/domain/tasks/auto_timesheets_privacy.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/auto_timesheets_consent.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/auto_timesheets_discovery_card.dart';

import '../../../../_localization_helper.dart';
import '_auto_timesheets_fixture.dart';

/// Automatic timesheets' consent (design 1b, 1c; docs/automatic-timesheets.md
/// § Recording starts only after consent): explicit, so no default button,
/// focus on Cancel, and Enter never consents.
void main() {
  late AutoTimesheetsFixture f;
  setUp(() => f = AutoTimesheetsFixture.create());
  tearDown(() => f.dispose());

  bool? result;

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    result = null;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await showAutoTimesheetsConsent(
                context,
                controls: f.controls,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Finder button(String key) => find.byKey(Key(key));

  /// Whether the primary focus is [finder]'s widget or inside it.
  bool focused(Finder finder) {
    final focus = FocusManager.instance.primaryFocus?.context;
    if (focus == null) return false;
    final target = finder.evaluate().single;
    if (identical(focus, target)) return true;
    var inside = false;
    focus.visitAncestorElements((a) {
      inside = identical(a, target);
      return !inside;
    });
    return inside;
  }

  testWidgets('focus starts on Cancel; Turn on is no default button', (
    tester,
  ) async {
    await open(tester);
    expect(button('auto_timesheets_cancel'), findsOneWidget);
    expect(focused(button('auto_timesheets_cancel')), isTrue);
    expect(focused(button('auto_timesheets_turn_on')), isFalse);
    // No primary action with its ↵ hint on the consent step.
    expect(find.byType(PrimaryDialogAction), findsNothing);
    expect(
      find.textContaining(
        'Corrections you make are remembered until you delete them.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('with several companies it says each has to review a day', (
    tester,
  ) async {
    final line = find.textContaining('With more than one company');
    await open(tester);
    expect(line, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    f.several = true;
    await open(tester);
    expect(line, findsOneWidget);
  });

  test('turned off again, it is not offered: they know where it is', () async {
    expect(f.controls.offerDiscovery, isTrue);
    await f.controls.consentAndTurnOn();
    await f.controls.setTracking(false);
    expect(f.controls.offerDiscovery, isFalse);
  });

  testWidgets('Enter cancels: nothing is consented, nothing turned on', (
    tester,
  ) async {
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(button('auto_timesheets_turn_on'), findsNothing);
    expect(result, isFalse);
    expect(f.consent.value, isEmpty);
    expect(f.tracking.value, isFalse);
    expect(f.bridge.calls, isEmpty);
  });

  testWidgets('Turn on writes the consent record, then tracking; Done closes', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(button('auto_timesheets_turn_on'));
    await tester.pumpAndSettle();
    expect(AutoTimesheetsConsent.given(f.consent.value), isTrue);
    expect(f.tracking.value, isTrue);
    // Step 2: Screen Recording only on its button, never on its own.
    expect(f.bridge.calls, isNot(contains('request')));
    expect(button('auto_timesheets_ask_titles'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Done'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });

  testWidgets(
    'step 2: back from System Settings shows that titles can be read, and '
    'Esc there still answers that it was turned on',
    (tester) async {
      await open(tester);
      await tester.tap(button('auto_timesheets_turn_on'));
      await tester.pumpAndSettle();
      expect(button('auto_timesheets_ask_titles'), findsOneWidget);
      f.bridge.titles = true;
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(button('auto_timesheets_ask_titles'), findsNothing);
      expect(button('auto_timesheets_consent_titles_switch'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(result, isTrue);
    },
  );

  testWidgets('macOS already allows titles (an earlier user, say): they stay '
      'off until this user turns them on', (tester) async {
    f.bridge.titles = true;
    await open(tester);
    await tester.tap(button('auto_timesheets_turn_on'));
    await tester.pumpAndSettle();
    expect(f.titles.value, isFalse);
    expect(button('auto_timesheets_ask_titles'), findsNothing);
    await tester.tap(button('auto_timesheets_consent_titles_switch'));
    await tester.pumpAndSettle();
    expect(f.titles.value, isTrue);
    expect(f.bridge.calls, isNot(contains('request')));
  });

  testWidgets('step 2: the button asks macOS, and is the user wanting titles', (
    tester,
  ) async {
    f.bridge.grants = true;
    await open(tester);
    await tester.tap(button('auto_timesheets_turn_on'));
    await tester.pumpAndSettle();
    await tester.tap(button('auto_timesheets_ask_titles'));
    await tester.pumpAndSettle();
    expect(f.bridge.calls, contains('request'));
    expect(f.titles.value, isTrue);
  });

  testWidgets(
    'on Windows: no meetings, nothing of a Mac, and titles are a switch, off, '
    'since the system asks nobody',
    (tester) async {
      // Whatever the runner says, or cannot.
      f.bridge.titles = null;
      await open(tester);
      final mac = find.textContaining(RegExp('Mac|menu bar|System Settings'));
      expect(mac, findsNothing);
      expect(find.textContaining('alendar'), findsNothing);
      await tester.tap(button('auto_timesheets_turn_on'));
      await tester.pumpAndSettle();
      expect(mac, findsNothing);
      expect(button('auto_timesheets_ask_titles'), findsNothing);
      expect(f.titles.value, isFalse);
      await tester.tap(button('auto_timesheets_consent_titles_switch'));
      await tester.pumpAndSettle();
      expect(f.titles.value, isTrue);
      expect(f.bridge.calls, isNot(contains('request')));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('the side column: the card scrolls in a short window, takes at '
      'most half beside Time check, and has the banner stand for it where '
      'both do not fit', (tester) async {
    tester.view.physicalSize = const Size(800, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const check = SizedBox(key: Key('check'), height: 2000);
    for (final (height, panel) in [
      (260.0, null),
      (1000.0, check),
      (720.0, check),
      (700.0, check),
      (400.0, check),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                width: 340,
                height: height,
                child: DaySideColumn(
                  offer: AutoTimesheetsDiscoveryCard(controls: f.controls),
                  panel: panel,
                  banner: panel == null
                      ? null
                      : const SizedBox(key: Key('banner'), height: 40),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final card = find.byType(AutoTimesheetsDiscoveryCard);
      expect(card, findsOneWidget);
      final beside = panel != null && height >= 720;
      final banner = find.byKey(const Key('banner'));
      expect(banner, panel == null || beside ? findsNothing : findsOneWidget);
      if (beside) {
        // Time check gets all the card leaves, not a fixed half.
        final cardHeight = tester.getSize(card).height + 12;
        expect(cardHeight, lessThanOrEqualTo(height / 2 + 12));
        expect(
          tester.getSize(find.byKey(const Key('check'))).height,
          height - cardHeight,
        );
      } else {
        expect(find.byKey(const Key('check')), findsNothing);
      }
      await tester.ensureVisible(button('auto_timesheets_set_up'));
      await tester.pumpAndSettle();
      expect(button('auto_timesheets_set_up').hitTestable(), findsOneWidget);
    }
  });

  testWidgets('the Day view card: Not now and × hide it; Set up… consents '
      'nothing by itself', (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child: AutoTimesheetsDiscoveryCard(controls: f.controls),
          ),
        ),
      ),
    );
    expect(f.controls.offerDiscovery, isTrue);
    await tester.tap(button('auto_timesheets_set_up'));
    await tester.pumpAndSettle();
    expect(f.consent.value, isEmpty);
    await tester.tap(button('auto_timesheets_cancel'));
    await tester.pumpAndSettle();
    await tester.tap(button('auto_timesheets_not_now'));
    await tester.pump();
    expect(f.controls.offerDiscovery, isFalse);
    await f.hidden.set('');
    await tester.tap(button('auto_timesheets_discovery_close'));
    await tester.pump();
    expect(f.hidden.value, kDiscoveryDismissed);
  });
}
