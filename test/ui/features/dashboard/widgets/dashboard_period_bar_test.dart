import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/dashboard/dashboard_totals.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/data/models/value/dashboard_comparison.dart';
import 'package:admin/data/models/value/dashboard_filter.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/statics_repository.dart';
import 'package:admin/data/services/statics_service.dart';
import 'package:admin/ui/features/dashboard/view_models/dashboard_view_model.dart';
import 'package:admin/ui/features/dashboard/widgets/dashboard_period_bar.dart';
import 'package:admin/ui/features/dashboard/widgets/filters/date_range_picker_button.dart';
import 'package:admin/utils/formatting.dart';

import '../../../../_localization_helper.dart';
import '../_fake_dashboard_repo.dart';

/// The controls that decide what the period figures and the chart cover,
/// sitting directly above them: the date range, the currency, and whether
/// drafts count.
///
/// They lived in the page's top bar — the range as a button, the other two
/// behind a cog labelled "Settings" — and on a phone as a funnel icon and that
/// same cog. A control that has to be opened to learn its state is one the
/// user forgets is set.
void main() {
  late AppDatabase db;
  late FakeDashboardRepo repo;
  late DashboardViewModel vm;

  // `CompanyFormatSettings.fallback` is in currency 1.
  final formatter = Formatter(
    settings: CompanyFormatSettings.fallback,
    currencies: const {},
    countries: const {},
    dateFormats: const {},
  );

  DashboardTotals totals(Map<String, String> currencies) =>
      DashboardTotals.fromJson({
        'currencies': currencies,
        for (final id in currencies.keys)
          id: {
            'invoices': {'invoiced_amount': '10', 'code': currencies[id]},
          },
      });

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    repo = FakeDashboardRepo(db);
    vm = DashboardViewModel(
      repo: repo,
      companyId: 'co',
      navStateDao: db.navStateDao,
      statics: StaticsRepository(
        db: db,
        service: StaticsService(dummyDashboardClient),
      ),
      // A filter change schedules a debounced nav_state write; the default
      // 500 ms outlives the pump and trips "a Timer is still pending".
      persistDebounce: const Duration(milliseconds: 1),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
  });

  tearDown(() async {
    vm.dispose();
    await db.close();
  });

  Future<void> pumpBar(
    WidgetTester tester, {
    double width = 1000,
    bool compact = false,
  }) async {
    tester.view.physicalSize = Size(width, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        theme: buildInTheme(InTheme.light),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: ListenableBuilder(
              // As the screen mounts it: the filter on the global notify, the
              // totals (a second currency) on their section's.
              listenable: Listenable.merge([vm, vm.kpiListenable]),
              builder: (context, _) => DashboardPeriodBar(
                vm: vm,
                formatter: formatter,
                compact: compact,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }

  String windows(DashboardComparison c, {required bool both}) {
    final previous = formatter.dateRange(
      c.previousStart.toIso(),
      c.previousEnd.toIso(),
    );
    if (!both) return 'vs $previous';
    final current = formatter.dateRange(
      c.currentStart.toIso(),
      c.currentEnd.toIso(),
    );
    return '$current vs $previous';
  }

  String currentWindow(DashboardComparison c) =>
      formatter.dateRange(c.currentStart.toIso(), c.currentEnd.toIso());
  String previousWindow(DashboardComparison c) =>
      formatter.dateRange(c.previousStart.toIso(), c.previousEnd.toIso());

  Finder onButton(String text) => find.descendant(
    of: find.byType(DateRangePickerButton),
    matching: find.text(text),
  );
  Finder inCompare(String text) => find.descendant(
    of: find.byType(DashboardCompareLabel),
    matching: find.text(text),
  );

  group('the date range', () {
    testWidgets('is a button that names the selected range', (tester) async {
      await vm.setDateRange(
        const DashboardPresetRange(DashboardDatePreset.lastQuarter),
      );
      await pumpBar(tester);

      expect(
        find.descendant(
          of: find.byType(DateRangePickerButton),
          matching: find.text('Last Quarter'),
        ),
        findsOneWidget,
      );
      // A calendar, not a funnel: it picks dates, it does not filter rows.
      expect(find.byIcon(Icons.calendar_today_outlined), findsOneWidget);
      expect(find.byIcon(Icons.filter_alt_outlined), findsNothing);
    });

    // app#37: a preset's name leaves its dates unsaid, and the header that
    // used to state them named only the window's last month. Both windows are
    // derived from the view model rather than hardcoded — a quarter boundary
    // depends on today, and CI runs in UTC while the dev machines do not.
    // Wide, the days measured ride the range button and the days compared
    // the dashed Compare label.
    testWidgets('a preset states the days measured and the days compared', (
      tester,
    ) async {
      await vm.setDateRange(
        const DashboardPresetRange(DashboardDatePreset.lastQuarter),
      );
      await pumpBar(tester);

      final c = vm.comparison!;
      expect(onButton(currentWindow(c)), findsOneWidget);
      expect(inCompare('Compare to'), findsOneWidget);
      expect(inCompare(previousWindow(c)), findsOneWidget);
      // The compact caption's sentence is not repeated beside them.
      expect(find.textContaining(' vs '), findsNothing);
    });

    testWidgets('a custom range prints its dates once, on the button', (
      tester,
    ) async {
      await vm.setDateRange(
        const DashboardCustomRange(
          start: Date(2026, 3, 5),
          end: Date(2026, 3, 12),
        ),
      );
      await pumpBar(tester);

      // The eight days before it, and only those — the range itself is
      // already the button's label, so no second segment repeats it.
      final c = vm.comparison!;
      expect(c.previousStart, const Date(2026, 2, 25));
      expect(c.previousEnd, const Date(2026, 3, 4));
      expect(inCompare(previousWindow(c)), findsOneWidget);
      expect(onButton(currentWindow(c)), findsNothing);
    });

    // An in-progress custom range is summed only up to today
    // (`DashboardApi.fetchTotals`), and the button's dates do not say so —
    // the caption names the window the figures actually cover.
    testWidgets('an in-progress custom range names the window it sums', (
      tester,
    ) async {
      final today = vm.today;
      await vm.setDateRange(
        DashboardCustomRange(start: today.addDays(-5), end: today.addDays(30)),
      );
      await pumpBar(tester);

      final c = vm.comparison!;
      expect(c.currentEnd, today, reason: 'the window runs to today');
      expect(onButton(currentWindow(c)), findsOneWidget);
      expect(inCompare(previousWindow(c)), findsOneWidget);
    });

    testWidgets('All Time has nothing to compare with, and says nothing', (
      tester,
    ) async {
      await vm.setDateRange(
        const DashboardPresetRange(DashboardDatePreset.allTime),
      );
      await pumpBar(tester);

      expect(vm.comparison, isNull);
      expect(find.text('All Time'), findsOneWidget);
      expect(find.textContaining('vs '), findsNothing);
      expect(find.byType(DashboardCompareLabel), findsNothing);
    });
  });

  // The design's "Compare to" box: a label shaped like the controls beside
  // it, so it must not be mistaken for one. There is no compare picker.
  group('the compare label', () {
    testWidgets('is text to a screen reader, never a control', (tester) async {
      final handle = tester.ensureSemantics();
      await vm.setDateRange(
        const DashboardPresetRange(DashboardDatePreset.lastQuarter),
      );
      await pumpBar(tester);

      final label = find.byType(DashboardCompareLabel);
      expect(
        tester.getSemantics(label),
        matchesSemantics(
          label: 'Compare to\n${previousWindow(vm.comparison!)}',
        ),
      );
      for (final type in [InkWell, GestureDetector, Focus, Tooltip]) {
        expect(
          find.descendant(of: label, matching: find.byType(type)),
          findsNothing,
          reason: 'no $type: it takes no tap, focus or hover',
        );
      }
      handle.dispose();
    });
  });

  group('wide arrangement', () {
    testWidgets('range, compare, currency, then drafts at the trailing end', (
      tester,
    ) async {
      await vm.setDateRange(
        const DashboardPresetRange(DashboardDatePreset.lastQuarter),
      );
      repo.totals.add(totals({'1': 'USD', '3': 'EUR'}));
      // Room for the years the windows name from January to March, when last
      // quarter is last year's, in the test font's em-wide glyphs.
      await pumpBar(tester, width: 1800);
      await tester.pump(const Duration(milliseconds: 10));

      final range = tester.getRect(find.byType(DateRangePickerButton));
      final compare = tester.getRect(find.byType(DashboardCompareLabel));
      final currency = tester.getRect(find.text('All currencies'));
      final drafts = tester.getRect(find.byType(IncludeDraftsSwitch));
      final bar = tester.getRect(find.byType(DashboardPeriodBar));
      expect(range.right, lessThanOrEqualTo(compare.left));
      expect(compare.right, lessThanOrEqualTo(currency.left));
      // One line, the switch pushed to the end rather than after the rest.
      expect((drafts.center.dy - range.center.dy).abs(), lessThan(4));
      expect(drafts.right, closeTo(bar.right, 1));
      expect(drafts.left - currency.right, greaterThan(100));
    });

    testWidgets('a narrow row drops the switch under the rest', (tester) async {
      repo.totals.add(totals({'1': 'USD', '3': 'EUR'}));
      await pumpBar(tester, width: 600);
      await tester.pump(const Duration(milliseconds: 10));

      expect(tester.takeException(), isNull);
      expect(
        tester.getRect(find.byType(IncludeDraftsSwitch)).top,
        greaterThanOrEqualTo(
          tester.getRect(find.byType(DateRangePickerButton)).bottom,
        ),
      );
    });
  });

  group('currency', () {
    testWidgets('is not offered to a single-currency company', (tester) async {
      repo.totals.add(totals({'1': 'USD'}));
      await pumpBar(tester);
      await tester.pump(const Duration(milliseconds: 10));

      expect(find.byIcon(Icons.payments_outlined), findsNothing);
    });

    // The old dropdown fell back to every currency in the catalogue until the
    // totals arrived.
    testWidgets('is not offered on the strength of totals not yet loaded', (
      tester,
    ) async {
      await pumpBar(tester);

      expect(find.byIcon(Icons.payments_outlined), findsNothing);
    });

    testWidgets('appears once the totals carry a second currency', (
      tester,
    ) async {
      await pumpBar(tester);
      repo.totals.add(totals({'1': 'USD', '3': 'EUR'}));
      await tester.pump(const Duration(milliseconds: 10));

      expect(find.byIcon(Icons.payments_outlined), findsOneWidget);
      expect(find.text('All currencies'), findsOneWidget);
    });
  });

  group('include drafts', () {
    testWidgets('shows its state at rest and flips it in place', (
      tester,
    ) async {
      await pumpBar(tester);

      expect(find.text('Include Drafts'), findsOneWidget);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);

      await tester.tap(find.byType(Switch));
      await tester.pump(const Duration(milliseconds: 10));

      expect(vm.filter.includeDrafts, isTrue);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    });

    testWidgets('its label is part of the target', (tester) async {
      await pumpBar(tester);

      await tester.tap(find.text('Include Drafts'));
      await tester.pump(const Duration(milliseconds: 10));

      expect(vm.filter.includeDrafts, isTrue);
    });

    testWidgets('is one switch to a screen reader, labelled', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpBar(tester);

      expect(
        tester.getSemantics(find.byType(Switch)),
        isSemantics(
          label: 'Include Drafts',
          hasToggledState: true,
          isToggled: false,
          hasTapAction: true,
        ),
      );
      handle.dispose();
    });
  });

  // On a phone each control with its note beside it is too wide to share a
  // row with the next, and the block came to three 44 px rows. Compact, the
  // controls share a wrapping row and what they resolve to is one caption.
  group('compact', () {
    testWidgets('the controls come first, their notes as one caption', (
      tester,
    ) async {
      await pumpBar(tester, width: 390, compact: true);

      final c = vm.comparison!;
      final caption = find.text(windows(c, both: true));
      expect(caption, findsOneWidget);
      // Under the control, not beside it.
      expect(
        tester.getBottomLeft(find.byType(DateRangePickerButton)).dy,
        lessThanOrEqualTo(tester.getTopLeft(caption).dy),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('holds at 320 px with every control', (tester) async {
      repo.totals.add(totals({'1': 'USD', '3': 'EUR'}));
      await pumpBar(tester, width: 320, compact: true);
      await tester.pump(const Duration(milliseconds: 10));

      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.payments_outlined), findsOneWidget);
      expect(find.textContaining(' vs '), findsOneWidget);
    });

    // The switch took a second 44 px row of a phone. It is set once and left,
    // so it is in the date picker, and the caption says when it is on.
    testWidgets('Include Drafts is in the date picker, and the caption says '
        'when it is on', (tester) async {
      await pumpBar(tester, width: 390, compact: true);
      expect(find.byType(IncludeDraftsSwitch), findsNothing);
      expect(find.textContaining('Drafts included'), findsNothing);

      await tester.tap(find.byType(DateRangePickerButton));
      await tester.pumpAndSettle();
      final drafts = find.byType(Switch);
      // In view with no scrolling, whatever the calendar's height.
      expect(drafts.hitTestable(), findsOneWidget);
      expect(tester.widget<Switch>(drafts).value, isFalse);

      await tester.tap(drafts);
      await tester.pumpAndSettle();
      expect(vm.filter.includeDrafts, isTrue);
      // Still open, and showing its new state: the picker is a route of its
      // own, which the page's rebuild does not reach.
      expect(tester.widget<Switch>(drafts).value, isTrue);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(drafts, findsNothing);
      expect(vm.filter.includeDrafts, isTrue);
      expect(find.textContaining(' · Drafts included'), findsOneWidget);
    });
  });

  group('fits', () {
    for (final width in const <double>[320, 390, 700, 1000]) {
      testWidgets('@ ${width.toInt()}px with every control', (tester) async {
        await vm.setDateRange(
          const DashboardCustomRange(
            start: Date(2026, 12, 28),
            end: Date(2027, 12, 31),
          ),
        );
        repo.totals.add(totals({'1': 'USD', '3': 'EUR'}));
        await pumpBar(tester, width: width);
        await tester.pump(const Duration(milliseconds: 10));

        // It wraps rather than overflowing — every control stays on screen.
        expect(tester.takeException(), isNull);
        expect(find.byType(DateRangePickerButton), findsOneWidget);
        expect(find.byIcon(Icons.payments_outlined), findsOneWidget);
        expect(find.byType(Switch), findsOneWidget);
      });
    }
  });

  // invoiceninja/invoiceninja discussion 13244.
  group('the arrows', () {
    IconButton arrow(WidgetTester tester, IconData icon) =>
        tester.widget<IconButton>(find.widgetWithIcon(IconButton, icon));

    testWidgets('step a period back, and forward again', (tester) async {
      await vm.setDateRange(
        const DashboardPresetRange(DashboardDatePreset.thisYear),
      );
      await pumpBar(tester);
      expect(arrow(tester, Icons.chevron_right).onPressed, isNull);

      await tester.tap(find.byIcon(Icons.chevron_left));
      await tester.pump(const Duration(milliseconds: 10));
      expect(onButton('Last Year'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.chevron_left));
      await tester.pump(const Duration(milliseconds: 10));
      final year = vm.today.year - 2;
      final (start, end) = vm.filter.resolveDates(today: vm.today);
      expect((start, end), (Date(year, 1, 1), Date(year, 12, 31)));

      await tester.tap(find.byIcon(Icons.chevron_right));
      await tester.pump(const Duration(milliseconds: 10));
      expect(onButton('Last Year'), findsOneWidget);
    });

    testWidgets('are not drawn for All Time', (tester) async {
      await vm.setDateRange(
        const DashboardPresetRange(DashboardDatePreset.allTime),
      );
      await pumpBar(tester);
      expect(find.byIcon(Icons.chevron_left), findsNothing);
      expect(find.byIcon(Icons.chevron_right), findsNothing);
    });

    testWidgets('fit a narrow phone, each a full touch target', (tester) async {
      await vm.setDateRange(
        DashboardCustomRange(
          start: const Date(2024, 9, 1),
          end: const Date(2024, 9, 30),
        ),
      );
      await pumpBar(tester, width: 320, compact: true);
      expect(tester.takeException(), isNull);
      for (final icon in [Icons.chevron_left, Icons.chevron_right]) {
        final size = tester.getSize(find.widgetWithIcon(IconButton, icon));
        expect(size.width, greaterThanOrEqualTo(44));
        expect(size.height, greaterThanOrEqualTo(44));
      }
    });
  });
}
