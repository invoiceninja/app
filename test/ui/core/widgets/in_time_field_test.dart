import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/ui/core/widgets/in_time_field.dart';
import 'package:admin/utils/formatting.dart';

import '../../../_localization_helper.dart';

Formatter _formatter({required bool military}) => Formatter(
  settings: CompanyFormatSettings(
    currencyId: '1',
    countryId: '840',
    dateFormatId: '5',
    useCommaAsDecimalPlace: false,
    showCurrencyCode: false,
    enableMilitaryTime: military,
    locale: '',
  ),
  currencies: const {},
  countries: const {},
  dateFormats: const {},
);

Future<void> _pump(
  WidgetTester tester, {
  Formatter? formatter,
  TimeOfDay? value,
  String? hintText,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildInTheme(InTheme.light),
      localizationsDelegates: kTestLocalizationsDelegates,
      supportedLocales: kTestSupportedLocales,
      home: Scaffold(
        body: SizedBox(
          width: 360,
          child: InTimeField(
            value: value,
            formatter: formatter,
            hintText: hintText,
            onChanged: (_) {},
            labelText: 'Time',
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// See the note in `in_date_field_test.dart`: `maintainHintSize` keeps the
/// hint mounted at opacity 0, so `find.text` cannot tell a live placeholder
/// from a hidden one.
String? _hintOf(WidgetTester tester) =>
    tester.widget<TextField>(find.byType(TextField)).decoration!.hintText;

void main() {
  testWidgets('placeholder is a worked example on military time', (
    tester,
  ) async {
    await _pump(tester, formatter: _formatter(military: true));
    expect(_hintOf(tester), 'e.g. 13:45');
    expect(_hintOf(tester), isNot('HH:MM'));
  });

  testWidgets('placeholder is a worked example on 12-hour time', (
    tester,
  ) async {
    await _pump(tester, formatter: _formatter(military: false));
    expect(_hintOf(tester), 'e.g. 1:45 PM');
    expect(_hintOf(tester), isNot('h:mm AM'));
  });

  testWidgets('the two renderings are distinguishable', (tester) async {
    // The sample hour is past noon on purpose — a morning one would render
    // near-identically under both and teach the user nothing.
    expect(
      timeFormatSample(military: true),
      isNot(timeFormatSample(military: false)),
    );
  });

  testWidgets('an explicit hintText still wins', (tester) async {
    // The `tr('running')` label the task time-log cells pass for a running
    // entry, which must survive the default becoming an example.
    await _pump(
      tester,
      formatter: _formatter(military: true),
      hintText: 'Running',
    );
    expect(_hintOf(tester), 'Running');
  });

  testWidgets('defaults to military when no Formatter is passed', (
    tester,
  ) async {
    await _pump(tester);
    expect(_hintOf(tester), 'e.g. 13:45');
  });

  testWidgets('renders a committed value in the same shape as the hint', (
    tester,
  ) async {
    await _pump(
      tester,
      formatter: _formatter(military: false),
      value: const TimeOfDay(hour: 9, minute: 5),
    );
    expect(find.text('9:05 AM'), findsOneWidget);
  });

  // invoiceninja/app#273.
  group('stepping the time', () {
    Future<TextEditingController> editing(
      WidgetTester tester, {
      required bool military,
      TimeOfDay? value = const TimeOfDay(hour: 13, minute: 59),
      ValueChanged<TimeOfDay?>? onChanged,
      bool focus = true,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: Scaffold(
            body: ListView(
              children: [
                InTimeField(
                  value: value,
                  formatter: _formatter(military: military),
                  onChanged: onChanged ?? (_) {},
                ),
                const SizedBox(height: 3000),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (focus) {
        await tester.tap(find.byType(TextField));
        await tester.pumpAndSettle();
      }
      return tester.widget<TextField>(find.byType(TextField)).controller!;
    }

    Future<void> wheel(
      WidgetTester tester,
      Offset at,
      double dy,
      int ms,
    ) async {
      final pointer = TestPointer(7, PointerDeviceKind.mouse)..hover(at);
      await tester.sendEventToBinding(
        pointer.scroll(Offset(0, dy), timeStamp: Duration(milliseconds: ms)),
      );
      await tester.pump();
    }

    /// Over the character at [offset] of the time.
    Offset over(WidgetTester tester, int offset) {
      final editable = tester
          .state<EditableTextState>(find.byType(EditableText))
          .renderEditable;
      final caret = editable.getLocalRectForCaret(TextPosition(offset: offset));
      return editable.localToGlobal(caret.center + const Offset(1, 0));
    }

    testWidgets('the arrow keys change the part the caret is in', (
      tester,
    ) async {
      final text = await editing(tester, military: true);
      text.selection = const TextSelection.collapsed(offset: 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      expect(text.text, '14:59');
      expect(text.selection.textInside(text.text), '14');

      text.selection = const TextSelection.collapsed(offset: 4);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      expect(text.text, '15:00', reason: 'minutes carry into the hour');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      expect(text.text, '14:59');
    });

    testWidgets('AM and PM are a part of their own', (tester) async {
      final text = await editing(tester, military: false);
      expect(text.text, '1:59 PM');
      text.selection = const TextSelection.collapsed(offset: 6);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      expect(text.text, '1:59 AM');
    });

    testWidgets('the wheel changes the part under the pointer, and leaving '
        'the field takes it', (tester) async {
      TimeOfDay? taken;
      final text = await editing(
        tester,
        military: true,
        onChanged: (t) => taken = t,
      );
      await wheel(tester, over(tester, 0), -50, 1000);
      expect(text.text, '14:59');
      await wheel(tester, over(tester, 4), 50, 2000);
      expect(text.text, '14:58');
      expect(taken, isNull);

      FocusManager.instance.primaryFocus!.unfocus();
      await tester.pumpAndSettle();
      expect(taken, const TimeOfDay(hour: 14, minute: 58));
    });

    testWidgets('a smooth wheel is not a run of steps', (tester) async {
      final text = await editing(tester, military: true);
      for (var i = 0; i < 6; i++) {
        await wheel(tester, over(tester, 4), 4, 1000 + i * 10);
      }
      // The first move, then 20 more pixels.
      expect(text.text, '13:57');
    });

    testWidgets('over a field that is not being edited the page scrolls', (
      tester,
    ) async {
      final text = await editing(tester, military: true, focus: false);
      await wheel(tester, over(tester, 0), 50, 1000);
      await tester.pumpAndSettle();
      expect(text.text, '13:59');
      final list = tester.state<ScrollableState>(find.byType(Scrollable).first);
      expect(list.position.pixels, 50);
    });

    testWidgets('and over the one being edited it does not', (tester) async {
      await editing(tester, military: true);
      await wheel(tester, over(tester, 0), 50, 1000);
      await tester.pumpAndSettle();
      final list = tester.state<ScrollableState>(find.byType(Scrollable).first);
      expect(list.position.pixels, 0);
    });
  });

  testWidgets('a pick made after the field has gone is dropped', (
    tester,
  ) async {
    final shown = ValueNotifier(true);
    addTearDown(shown.dispose);
    var picks = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: shown,
            builder: (_, on, _) => on
                ? InTimeField(
                    value: const TimeOfDay(hour: 9, minute: 0),
                    formatter: _formatter(military: false),
                    onChanged: (_) => picks++,
                  )
                : const SizedBox.shrink(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(IconButton).last);
    await tester.pumpAndSettle();
    shown.value = false;
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(picks, 0);
  });
}
