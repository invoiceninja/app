import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/ui/features/shell/widgets/sidebar_hidden_rows.dart';

import '../../../../_localization_helper.dart';

void main() {
  Future<void> pump(
    WidgetTester tester, {
    required int count,
    bool touch = false,
    double scale = 1,
    VoidCallback? onTap,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: buildInTheme(InTheme.light),
      localizationsDelegates: kTestLocalizationsDelegates,
      supportedLocales: kTestSupportedLocales,
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Center(
            // The rail's content width, the narrower of the two hosts.
            child: SizedBox(
              width: 208,
              child: SidebarHiddenRows(
                count: count,
                touch: touch,
                onTap: onTap ?? () {},
              ),
            ),
          ),
        ),
      ),
    ),
  );

  testWidgets('says how many rows are hidden, and a tap opens the way back', (
    tester,
  ) async {
    var taps = 0;
    await pump(tester, count: 3, onTap: () => taps++);
    expect(find.text('3 hidden'), findsOneWidget);
    expect(find.byTooltip('Customize menu'), findsOneWidget);
    await tester.tap(find.text('3 hidden'));
    expect(taps, 1);
  });

  testWidgets('draws nothing while no row is hidden', (tester) async {
    await pump(tester, count: 0, touch: true);
    expect(find.byType(InkWell), findsNothing);
    expect(tester.getSize(find.byType(SidebarHiddenRows)).height, 0);
  });

  testWidgets('is a full touch target on touch, and grows with the text', (
    tester,
  ) async {
    await pump(tester, count: 3, touch: true);
    expect(
      tester.getSize(find.byType(InkWell)).height,
      greaterThanOrEqualTo(InSizes.sidebarTouchTarget),
    );
    await pump(tester, count: 3, scale: 3);
    expect(tester.takeException(), isNull);
    expect(
      tester.getSize(find.byType(InkWell)).height,
      greaterThanOrEqualTo(tester.getSize(find.text('3 hidden')).height),
    );
  });
}
