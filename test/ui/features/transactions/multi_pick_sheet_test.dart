import 'dart:io';
import 'dart:typed_data';

import 'package:decimal/decimal.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/ui/features/transactions/widgets/multi_pick_sheet.dart';

import '../../../_localization_helper.dart';

void main() {
  // The app's own fonts: the test font's letters are about twice as wide.
  setUpAll(() async {
    for (final (family, path) in const [
      ('Inter Tight', 'assets/fonts/InterTight.ttf'),
      ('JetBrains Mono', 'assets/fonts/JetBrainsMono.ttf'),
    ]) {
      final bytes = File(path).readAsBytes();
      await (FontLoader(
        family,
      )..addFont(bytes.then((b) => ByteData.view(b.buffer)))).load();
    }
  });

  testWidgets('the total is whole on a narrow phone at twice the text size, '
      'and the title is a heading', (tester) async {
    tester.view.physicalSize = const Size(360, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showMultiPickSheet<String>(
                context: context,
                title: 'Expenses',
                items: const ['a', 'b'],
                idOf: (s) => s,
                displayString: (s) => s,
                amountOf: (_) => Decimal.parse('6172.80'),
                initialSelected: const ['a', 'b'],
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final total = tester.getRect(find.textContaining('12345.60'));
    expect(total.right, lessThanOrEqualTo(360));
    expect(
      find.ancestor(
        of: find.text('Expenses'),
        matching: find.byWidgetPredicate(
          (w) =>
              w is Semantics &&
              w.properties.header == true &&
              w.properties.headingLevel == 1,
        ),
      ),
      findsOneWidget,
    );
  });
}
