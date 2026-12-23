import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/services/timer_notification_bridge.dart';
import 'package:admin/ui/features/settings/widgets/running_timer_section.dart';

import '../../../../_localization_helper.dart';

class _FakeBridge extends TimerNotificationBridge {
  _FakeBridge() : super(supported: true);

  bool permitted = false;
  int asked = 0;

  @override
  Future<TimerNotificationState?> state() async => TimerNotificationState(
    permitted: permitted,
    promoted: null,
    hidden: false,
  );

  @override
  Future<bool> requestPermission() async {
    asked++;
    return permitted = true;
  }
}

/// Device Settings → Running timer on Android, with the system refusing the
/// notification (docs/timer-everywhere.md). It read as one more grey line of
/// help, its Allow button a paragraph away.
void main() {
  testWidgets('blocked notifications are a warning, with Allow right under '
      'its words', (tester) async {
    final bridge = _FakeBridge();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(body: AndroidTimerNotificationStatus(bridge: bridge)),
      ),
    );
    await tester.pumpAndSettle();

    final icon = find.byIcon(Icons.warning_amber_rounded);
    expect(tester.widget<Icon>(icon).color, InTheme.light.warning);
    final words = find.textContaining("isn't allowing notifications");
    final allow = find.byType(OutlinedButton);
    expect(
      tester.getRect(allow).top - tester.getRect(words).bottom,
      inInclusiveRange(0, 12),
    );

    await tester.tap(allow);
    await tester.pumpAndSettle();
    expect(bridge.asked, 1);
    expect(icon, findsNothing);
  });
}
