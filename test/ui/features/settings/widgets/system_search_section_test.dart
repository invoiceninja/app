import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/ui/features/settings/widgets/system_search_section.dart';

import '../../../../app/system_search/_fake_system_search_bridge.dart';
import '../../shell/_shell_test_helpers.dart';

/// Device Settings → Data → Spotlight (docs/system-search.md § The switch).
void main() {
  Future<ShellFixture> pump(WidgetTester tester) async {
    final fixture = await buildFixture(
      companies: const [FakeCompany(id: 'c1', name: 'Acme Co')],
      systemSearchBridge: FakeSystemSearchBridge(known: true),
    );
    addTearDown(fixture.dispose);
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        const SingleChildScrollView(child: SystemSearchSection()),
      ),
    );
    await tester.pump();
    return fixture;
  }

  Future<void> unmount(WidgetTester tester, ShellFixture fixture) async {
    fixture.services.recentlyViewed.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    debugDefaultTargetPlatformOverride = null;
  }

  Switch toggle(WidgetTester tester) => tester.widget<Switch>(
    find.descendant(
      of: find.byKey(const Key('system_search_toggle')),
      matching: find.byType(Switch),
    ),
  );

  testWidgets('nothing off Apple', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final fixture = await pump(tester);
    expect(find.byType(Switch), findsNothing);
    expect(systemSearchSectionShown(), isFalse);
    await unmount(tester, fixture);
  });

  testWidgets('off by default, saying who can see what it finds', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final fixture = await pump(tester);
    // The test surface is 800 x 600: an iPad's shortest side.
    expect(toggle(tester).value, isFalse);
    expect(toggle(tester).onChanged, isNotNull);
    expect(find.textContaining('Anyone who can unlock this iPad'), findsOne);
    expect(find.byKey(const Key('system_search_status')), findsNothing);
    await unmount(tester, fixture);
  });

  testWidgets('on: the count, what goes in, and when it is removed', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final fixture = await pump(tester);
    await fixture.services.systemSearchEnabled.set(true);
    await tester.pump();
    expect(toggle(tester).value, isTrue);
    expect(find.textContaining('this Mac'), findsWidgets);
    expect(find.byKey(const Key('system_search_status')), findsOne);
    expect(find.textContaining('names, numbers and dates only'), findsOne);
    // Keep all data is off: the card says it finds what was downloaded.
    expect(find.textContaining('Keep all data on this device'), findsOne);
    expect(find.textContaining('Removed from Spotlight'), findsOne);
    await unmount(tester, fixture);
  });

  testWidgets('App Lock: off, disabled, why, and the way to Security', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final fixture = await pump(tester);
    await fixture.services.systemSearchEnabled.set(true);
    await fixture.services.lockAfterInactivity.setMinutes(5);
    await tester.pump();
    expect(toggle(tester).value, isFalse);
    expect(toggle(tester).onChanged, isNull);
    expect(find.textContaining('Off while Biometric Authentication'), findsOne);
    // The user had it on: turning both off brings it back.
    expect(find.textContaining('Turning both off'), findsOne);
    expect(find.byKey(const Key('system_search_security')), findsOne);
    expect(find.byKey(const Key('system_search_status')), findsNothing);

    await fixture.services.systemSearchEnabled.set(false);
    await tester.pump();
    expect(find.textContaining('Turning both off'), findsNothing);
    await unmount(tester, fixture);
  });
}
