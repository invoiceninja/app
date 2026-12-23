import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';
import 'package:admin/ui/features/settings/widgets/setting_row.dart';

/// docs/settings-screens.md § The settings row: where the icon and the control
/// sit beside a short text and a tall one.
void main() {
  const title = 'Timer notification';
  const short = 'One line of help.';
  final long = List.filled(12, 'A sentence of help that wraps.').join(' ');

  Future<void> pump(
    WidgetTester tester, {
    required String subtitle,
    Widget? button,
    double textScale = 1,
    TextDirection direction = TextDirection.ltr,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: buildInTheme(InTheme.light),
      home: MediaQuery.withClampedTextScaling(
        minScaleFactor: textScale,
        maxScaleFactor: textScale,
        child: Directionality(
          textDirection: direction,
          child: Scaffold(
            body: SingleChildScrollView(
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 360,
                  child: FormSection(
                    title: null,
                    flush: true,
                    children: [
                      if (button == null)
                        SettingRow.toggle(
                          icon: const Icon(Icons.timer_outlined),
                          title: title,
                          subtitle: subtitle,
                          value: true,
                          onChanged: (_) {},
                        )
                      else
                        SettingRow(
                          icon: const Icon(Icons.timer_outlined),
                          title: title,
                          subtitle: subtitle,
                          control: button,
                          stackWhenNarrow: false,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Rect icon(WidgetTester tester) =>
      tester.getRect(find.byIcon(Icons.timer_outlined));
  Rect row(WidgetTester tester) => tester.getRect(find.byType(SettingRow));

  testWidgets('a short text: both in the middle of the row', (tester) async {
    await pump(tester, subtitle: short);
    final middle = row(tester).center.dy;
    expect(icon(tester).center.dy, moreOrLessEquals(middle, epsilon: 1));
    expect(
      tester.getCenter(find.byType(Switch)).dy,
      moreOrLessEquals(middle, epsilon: 1),
    );
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('a tall text at ${scale}x: both level with the title', (
      tester,
    ) async {
      await pump(tester, subtitle: long, textScale: scale);
      expect(tester.takeException(), isNull);
      // The first line of a title that may wrap at 2x.
      final titleTop = tester.getRect(find.text(title)).top;
      final line = titleTop + 10 * scale;
      expect(icon(tester).center.dy, moreOrLessEquals(line, epsilon: 8));
      expect(
        tester.getCenter(find.byType(Switch)).dy,
        moreOrLessEquals(line, epsilon: 10),
      );
      expect(
        tester.getCenter(find.byType(Switch)).dy,
        lessThan(row(tester).center.dy - 40),
      );
    });
  }

  testWidgets('a button beside a tall text never starts above it', (
    tester,
  ) async {
    await pump(
      tester,
      subtitle: long,
      button: OutlinedButton(
        style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
        onPressed: () {},
        child: const Text('Add'),
      ),
    );
    final button = tester.getRect(find.byType(OutlinedButton));
    expect(
      button.top,
      greaterThanOrEqualTo(tester.getRect(find.text(title)).top),
    );
    expect(button.center.dy, lessThan(row(tester).center.dy));
  });

  testWidgets('right to left: the icon at the right, the switch at the left', (
    tester,
  ) async {
    await pump(tester, subtitle: long, direction: TextDirection.rtl);
    expect(
      icon(tester).left,
      greaterThan(tester.getRect(find.text(title)).right),
    );
    expect(
      tester.getRect(find.byType(Switch)).right,
      lessThan(tester.getRect(find.text(title)).left + 1),
    );
  });
}
