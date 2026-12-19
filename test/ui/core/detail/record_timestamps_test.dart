// The phone's dates line and the info sheet it opens
// (`docs/detail-screen-layout.md` § The phone record layout): "Updated
// today ›" in one start-aligned line, and both dates in full with how long
// ago each was.
//
// Every clock here is local and fixed: a stamp and "now" built with the
// local `DateTime` constructor read the same calendar day in every time
// zone, so the day words hold on CI (UTC) and on a dev machine alike.

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/data/models/value/datetime_format.dart';
import 'package:admin/ui/core/detail/record_timestamps.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/utils/formatting.dart';

import '../../../_localization_helper.dart';

final _formatter = Formatter(
  settings: const CompanyFormatSettings(
    currencyId: '1',
    countryId: '840',
    dateFormatId: 'X',
    useCommaAsDecimalPlace: false,
    showCurrencyCode: false,
    enableMilitaryTime: false,
    locale: '',
  ),
  currencies: const {},
  countries: const {},
  dateFormats: const {'X': DatetimeFormat(id: 'X', format: 'd/MMM/yyyy')},
);

/// Saturday 19 December 2026, 1 PM on the device's clock.
final _now = DateTime(2026, 12, 19, 13);
DateTime _clock() => _now;

/// A phone (touch-primary at 390 × 844) unless [phone] is false.
Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  bool phone = true,
  TextDirection direction = TextDirection.ltr,
  double textScale = 1,
}) async {
  debugDefaultTargetPlatformOverride = phone
      ? TargetPlatform.android
      : TargetPlatform.macOS;
  tester.view.physicalSize = phone
      ? const Size(390, 844)
      : const Size(1200, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildInTheme(InTheme.light),
      localizationsDelegates: kTestLocalizationsDelegates,
      supportedLocales: kTestSupportedLocales,
      builder: (context, inner) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: Directionality(textDirection: direction, child: inner!),
      ),
      home: Scaffold(
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [child],
        ),
      ),
    ),
  );
  await tester.pump();
}

/// `testWidgets` that clears the platform override before the framework's
/// end-of-test invariant check, which a `tearDown` runs too late for.
void _test(String description, Future<void> Function(WidgetTester) body) =>
    testWidgets(description, (tester) async {
      try {
        await body(tester);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

/// The words [recordAgeText] gives for [at], read in a pumped context.
Future<String> _ago(WidgetTester tester, DateTime at) async {
  late String text;
  await _pump(
    tester,
    Builder(
      builder: (context) {
        text = recordAgeText(context, at, _now);
        return const SizedBox.shrink();
      },
    ),
  );
  return text;
}

/// The line's words for an update at [at].
Future<String?> _line(WidgetTester tester, DateTime at) async {
  String? text;
  await _pump(
    tester,
    Builder(
      builder: (context) {
        text = recordUpdatedText(context, at, _formatter, _now);
        return const SizedBox.shrink();
      },
    ),
  );
  return text;
}

RecordTimestampsLine _lineWidget({DateTime? updated, DateTime? lastLogin}) =>
    RecordTimestampsLine(
      createdAt: DateTime(2026, 12, 10, 9, 14),
      updatedAt: updated ?? DateTime(2026, 12, 19, 12),
      lastLogin: lastLogin,
      formatter: _formatter,
      now: _clock,
    );

RecordInfoSheet _sheet({DateTime? lastLogin}) => RecordInfoSheet(
  createdAt: DateTime(2026, 12, 10, 9, 14),
  updatedAt: DateTime(2026, 12, 19, 12),
  lastLogin: lastLogin,
  formatter: _formatter,
  now: _clock,
);

void main() {
  group('recordAge', () {
    ({RecordAgeUnit unit, int count}) age(DateTime at, [DateTime? now]) =>
        recordAge(at, now ?? _now);

    test('under a minute, or ahead of the clock, is just now', () {
      expect(age(_now).unit, RecordAgeUnit.justNow);
      expect(
        age(_now.subtract(const Duration(seconds: 59))).unit,
        RecordAgeUnit.justNow,
      );
      expect(
        age(_now.add(const Duration(minutes: 5))).unit,
        RecordAgeUnit.justNow,
        reason: 'a server clock a little ahead of the device',
      );
      expect(
        age(_now.add(const Duration(days: 2))).unit,
        RecordAgeUnit.justNow,
      );
    });

    test('earlier today counts minutes, then hours', () {
      expect(age(_now.subtract(const Duration(minutes: 1))), (
        unit: RecordAgeUnit.minutesToday,
        count: 1,
      ));
      expect(age(_now.subtract(const Duration(minutes: 59, seconds: 59))), (
        unit: RecordAgeUnit.minutesToday,
        count: 59,
      ));
      expect(age(_now.subtract(const Duration(hours: 1))), (
        unit: RecordAgeUnit.hoursToday,
        count: 1,
      ));
      expect(age(DateTime(2026, 12, 19, 0, 1)), (
        unit: RecordAgeUnit.hoursToday,
        count: 12,
      ));
    });

    test('the day words follow the calendar, not the elapsed hours', () {
      // 13 hours ago, but on the previous day.
      expect(age(DateTime(2026, 12, 18, 23, 59)).unit, RecordAgeUnit.yesterday);
      expect(age(DateTime(2026, 12, 18, 0, 0)).unit, RecordAgeUnit.yesterday);
      // Fifteen minutes ago, across midnight.
      expect(
        age(DateTime(2026, 12, 18, 23, 55), DateTime(2026, 12, 19, 0, 10)).unit,
        RecordAgeUnit.yesterday,
      );
      expect(age(DateTime(2026, 12, 17, 23, 59)), (
        unit: RecordAgeUnit.days,
        count: 2,
      ));
    });

    test('days up to two weeks, then weeks, months and years', () {
      expect(age(DateTime(2026, 12, 10, 9, 14)), (
        unit: RecordAgeUnit.days,
        count: 9,
      ));
      expect(age(DateTime(2026, 12, 6)), (unit: RecordAgeUnit.days, count: 13));
      expect(age(DateTime(2026, 12, 5)), (unit: RecordAgeUnit.weeks, count: 2));
      // 29 days, short of a whole calendar month.
      expect(age(DateTime(2026, 11, 20)), (
        unit: RecordAgeUnit.weeks,
        count: 4,
      ));
      expect(age(DateTime(2026, 11, 19)), (
        unit: RecordAgeUnit.months,
        count: 1,
      ));
      expect(age(DateTime(2026, 6, 1)), (unit: RecordAgeUnit.months, count: 6));
      expect(age(DateTime(2025, 12, 20)), (
        unit: RecordAgeUnit.months,
        count: 11,
      ));
      expect(age(DateTime(2025, 12, 19)), (
        unit: RecordAgeUnit.years,
        count: 1,
      ));
      expect(age(DateTime(2023, 6, 1)), (unit: RecordAgeUnit.years, count: 3));
    });
  });

  group('how long ago, in words', () {
    _test('each unit reads as a whole phrase', (tester) async {
      final cases = <DateTime, String>{
        _now.subtract(const Duration(seconds: 20)): 'Just now',
        _now.subtract(const Duration(minutes: 1)): 'Today, 1 minute ago',
        _now.subtract(const Duration(minutes: 5)): 'Today, 5 minutes ago',
        _now.subtract(const Duration(hours: 1)): 'Today, 1 hour ago',
        _now.subtract(const Duration(hours: 3)): 'Today, 3 hours ago',
        DateTime(2026, 12, 18, 21, 16): 'Yesterday',
        DateTime(2026, 12, 10, 9, 14): '9 days ago',
        DateTime(2026, 11, 26): '3 weeks ago',
        DateTime(2026, 11, 1): '1 month ago',
        DateTime(2026, 8, 3): '4 months ago',
        DateTime(2025, 10, 1): '1 year ago',
        DateTime(2022, 1, 1): '4 years ago',
      };
      for (final MapEntry(key: at, value: words) in cases.entries) {
        expect(await _ago(tester, at), words, reason: '$at');
      }
    });
  });

  group('the line', () {
    _test('is relative inside a week and the company date beyond it', (
      tester,
    ) async {
      expect(
        await _line(tester, DateTime(2026, 12, 19, 0, 5)),
        'Updated today',
      );
      expect(
        await _line(tester, DateTime(2026, 12, 18, 23, 50)),
        'Updated yesterday',
      );
      expect(
        await _line(tester, DateTime(2026, 12, 16, 8)),
        'Updated 3 days ago',
      );
      expect(
        await _line(tester, DateTime(2026, 12, 13, 12)),
        'Updated 6 days ago',
      );
      expect(
        await _line(tester, DateTime(2026, 12, 12, 12)),
        'Updated 12/Dec/2026',
      );
      expect(
        await _line(tester, DateTime(2026, 12, 19, 13, 30)),
        'Updated today',
        reason: 'a stamp a little ahead of the device clock',
      );
    });

    _test('says nothing for a record created offline', (tester) async {
      expect(
        await _line(tester, DateTime.fromMillisecondsSinceEpoch(0)),
        isNull,
      );
    });

    _test('is a touch-sized button that opens the info sheet', (tester) async {
      await _pump(tester, _lineWidget());
      final target = find.ancestor(
        of: find.text('Updated today'),
        matching: find.byType(InkWell),
      );
      expect(
        tester.getSize(target).height,
        greaterThanOrEqualTo(InSizes.touchTarget),
      );
      expect(
        tester.getSemantics(find.text('Updated today')),
        isSemantics(label: 'Updated today', isButton: true, hasTapAction: true),
      );
      await tester.tap(find.text('Updated today'));
      await tester.pumpAndSettle();
      expect(find.byType(RecordInfoSheet), findsOneWidget);
      expect(find.text('10/Dec/2026 9:14 AM'), findsOneWidget);
    });

    _test('mirrors in RTL: words at the start edge, chevron after them', (
      tester,
    ) async {
      await _pump(tester, _lineWidget(), direction: TextDirection.rtl);
      final text = tester.getRect(find.text('Updated today'));
      final chevron = tester.getRect(find.byIcon(Icons.chevron_right));
      expect(
        text.right,
        closeTo(390 - 12, 1),
        reason: "on the cards' text edge, from the right",
      );
      expect(chevron.right, lessThanOrEqualTo(text.left));
      // The chevron's glyph is flipped to point at the end edge.
      final icon = tester.widget<Icon>(find.byIcon(Icons.chevron_right));
      expect(icon.icon!.matchTextDirection, isTrue);
    });
  });

  group('the info sheet', () {
    _test('has both dates in full and how long ago each was', (tester) async {
      await _pump(tester, _sheet());
      expect(find.text('Created'), findsOneWidget);
      expect(find.text('Updated'), findsOneWidget);
      expect(find.text('10/Dec/2026 9:14 AM'), findsOneWidget);
      expect(find.text('9 days ago'), findsOneWidget);
      expect(find.text('19/Dec/2026 12:00 PM'), findsOneWidget);
      expect(find.text('Today, 1 hour ago'), findsOneWidget);
      expect(find.text('Last Login'), findsNothing);
      // Each date sits above its age.
      expect(
        tester.getTopLeft(find.text('9 days ago')).dy,
        greaterThan(tester.getBottomLeft(find.text('10/Dec/2026 9:14 AM')).dy),
      );
    });

    _test("adds a vendor's last login as a third row", (tester) async {
      await _pump(tester, _sheet(lastLogin: DateTime(2026, 12, 18, 21, 16)));
      expect(find.text('Last Login'), findsOneWidget);
      expect(find.text('18/Dec/2026 9:16 PM'), findsOneWidget);
      expect(find.text('Yesterday'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Last Login')).dy,
        greaterThan(tester.getTopLeft(find.text('Updated')).dy),
      );
    });

    _test('its title is a level-1 screen-reader heading', (tester) async {
      await _pump(tester, _sheet());
      final heading = find.ancestor(
        of: find.text('Info'),
        matching: find.byWidgetPredicate(
          (w) =>
              w is Semantics &&
              w.properties.header == true &&
              w.properties.headingLevel == 1,
        ),
      );
      expect(heading, findsOneWidget);
    });

    _test('mirrors in RTL, the dates kept left to right', (tester) async {
      await _pump(tester, _sheet(), direction: TextDirection.rtl);
      final label = tester.getRect(find.text('Created'));
      final stamp = tester.getRect(find.text('10/Dec/2026 9:14 AM'));
      expect(
        label.left,
        greaterThan(stamp.right),
        reason: 'label at the start',
      );
      final stampText = tester.widget<Text>(
        find.descendant(
          of: find.byType(LtrText).first,
          matching: find.byType(Text),
        ),
      );
      expect(stampText.textDirection, TextDirection.ltr);
    });
  });

  _test('a pointer draws no line', (tester) async {
    await _pump(tester, _lineWidget(), phone: false);
    expect(find.text('Updated today'), findsNothing);
  });
}
