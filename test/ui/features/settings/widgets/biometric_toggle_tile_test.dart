// Regression guard: the biometric toggle renders straight from the auth
// session, with no internal availability FutureBuilder. The Device Settings
// screen already gates the whole Security section on
// BiometricService.isAvailable(), so the tile must not re-check — it just
// reflects session.biometricEnabled.

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/ui/features/settings/widgets/biometric_toggle_tile.dart';

import '../../shell/_shell_test_helpers.dart';

void main() {
  testWidgets(
    'renders the switch directly from the session (no availability gate)',
    (tester) async {
      final fixture = await buildFixture(
        companies: const [
          FakeCompany(id: 'c1', name: 'Acme Co', token: 'tok-c1'),
        ],
        currentCompanyId: 'c1',
      );
      addTearDown(fixture.dispose);

      await tester.pumpWidget(
        wrapWithShell(fixture.services, const BiometricToggleTile()),
      );
      await tester.pumpAndSettle();

      // Visible immediately from the session — not gated behind an async
      // isAvailable() round-trip. No biometric flag persisted → off.
      expect(find.byType(Switch), findsOneWidget);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      expect(find.text('Biometric Authentication'), findsOneWidget);

      fixture.services.recentlyViewed.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  // Face ID and Touch ID are Apple's names, and Android showed them too.
  testWidgets(
    'names Face ID and Touch ID on Apple devices only',
    (tester) async {
      final fixture = await buildFixture(
        companies: const [
          FakeCompany(id: 'c1', name: 'Acme Co', token: 'tok-c1'),
        ],
        currentCompanyId: 'c1',
      );
      addTearDown(fixture.dispose);
      await tester.pumpWidget(
        wrapWithShell(fixture.services, const BiometricToggleTile()),
      );
      await tester.pumpAndSettle();

      final apple = switch (defaultTargetPlatform) {
        TargetPlatform.iOS || TargetPlatform.macOS => true,
        _ => false,
      };
      expect(
        find.textContaining('Face ID or Touch ID'),
        apple ? findsOneWidget : findsNothing,
      );
      expect(
        find.textContaining('your fingerprint or face'),
        apple ? findsNothing : findsOneWidget,
      );

      fixture.services.recentlyViewed.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
      TargetPlatform.iOS,
      TargetPlatform.macOS,
    }),
  );
}
