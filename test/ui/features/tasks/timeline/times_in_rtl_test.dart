import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/api/calendar_connection_api_model.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/domain/tasks/task_schedule.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/tasks/view_models/calendar_connection_view_model.dart';
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart'
    show emptyTask;
import 'package:admin/ui/features/tasks/widgets/calendar/calendar_event_chip.dart';
import 'package:admin/ui/features/tasks/widgets/calendar/convert_event_to_task_sheet.dart';
import 'package:admin/ui/features/tasks/widgets/daily/task_daily_entry_row.dart';
import 'package:admin/ui/features/tasks/widgets/detail/task_detail_time_log.dart';
import 'package:admin/ui/features/tasks/widgets/time_log_problem_message.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_lane.dart';
import 'package:admin/utils/formatting.dart';

import '../../../../_localization_helper.dart';
import '../_task_row_fakes.dart';

/// An Arabic company's dates: the month is a word.
class _ArabicDates extends Formatter {
  _ArabicDates()
    : super(
        settings: const CompanyFormatSettings(
          currencyId: '1',
          countryId: '840',
          dateFormatId: '5',
          useCommaAsDecimalPlace: false,
          showCurrencyCode: false,
          enableMilitaryTime: false,
          locale: 'ar',
        ),
        currencies: const {},
        countries: const {},
        dateFormats: const {},
      );
  @override
  String date(
    String? value, {
    bool showDate = true,
    bool showTime = false,
    bool showSeconds = true,
  }) => _arabicDate;
}

const _arabicDate = '16 مارس 2027';

class _CalendarVm implements CalendarConnectionViewModel {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Arabic extends LocalizationsDelegate<Localization> {
  @override
  bool isSupported(Locale locale) => true;
  @override
  Future<Localization> load(Locale locale) => SynchronousFuture(
    Localization.forTesting(
      strings: {
        for (final e
            in (jsonDecode(File('assets/i18n/ar.json').readAsStringSync())
                    as Map<String, dynamic>)
                .entries)
          e.key: '${e.value}',
      },
      fallback: enStrings(),
      pending: pendingStrings(),
    ),
  );
  @override
  bool shouldReload(LocalizationsDelegate<Localization> old) => false;
}

/// A clock time with AM or PM, or a range: what the page's direction reorders.
/// A number alone ("2:15") reads the same in either.
final _time = RegExp(r'\d ?[AP]M|\d:\d\d – ');
final _isolated = RegExp('\u2066[^\u2069]*\u2069');

/// Every time on screen, each laid out left to right: its text is, or it is
/// isolated in a right-to-left one, where "1:15 PM" would read "PM 1:15".
List<String> times(WidgetTester tester) {
  final out = <String>[];
  for (final t in tester.widgetList<RichText>(find.byType(RichText))) {
    final text = t.text.toPlainText();
    if (!_time.hasMatch(text)) continue;
    out.add(text);
    if (t.textDirection == TextDirection.ltr) continue;
    expect(
      _time.hasMatch(text.replaceAll(_isolated, '')),
      isFalse,
      reason: text,
    );
  }
  return out;
}

/// docs/right-to-left-layout.md § Values read left-to-right.
void main() {
  const day = Date(2027, 3, 16);
  DateTime at(int h, [int m = 0]) => DateTime(2027, 3, 16, h, m).toUtc();
  Task task(String name, List<TimeEntry> log) =>
      emptyTask().copyWith(id: name, description: name, timeLog: log);

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    TargetPlatform platform = TargetPlatform.macOS,
  }) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: [_Arabic()],
        theme: ThemeData(platform: platform, extensions: [InTheme.lightSand]),
        // Above the navigator, so a sheet is right to left too.
        builder: (_, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: Scaffold(body: SizedBox(width: 760, child: child)),
      ),
    );
    await tester.pump();
  }

  testWidgets('on the timeline: the hours, now, entries, a drag and a '
      'split', (tester) async {
    final split = ValueNotifier<({String taskId, TimeEntry entry})?>(null);
    addTearDown(split.dispose);
    final entry = TimeEntry(start: at(9), stop: at(11));
    await pump(
      tester,
      TimelineLane(
        days: const [day],
        tasks: [
          task('Design', [entry]),
          task('Call', [TimeEntry(start: at(13), stop: null)]),
        ],
        canEdit: (_) => true,
        now: () => at(14, 40),
        onCommit: (_, _, _) async {},
        onOpen: (_) {},
        splitRequest: split,
        onUndo: () {},
        onCreate: (_, _, _, _) async {},
      ),
    );
    final arabicNow = _nowInArabic();
    expect(RegExp('[\u0600-\u06FF]').hasMatch(arabicNow), isTrue);
    expect(
      times(tester),
      containsAll(['9 AM', '9:00 AM – 11:00 AM · 2h', '1:00 PM – $arabicNow']),
    );

    final g = await tester.startGesture(
      tester.getCenter(find.text('9:00 AM – 11:00 AM · 2h')),
      kind: PointerDeviceKind.mouse,
    );
    await g.moveBy(const Offset(0, 24));
    await g.moveBy(const Offset(0, 24));
    await tester.pump();
    expect(times(tester), contains(startsWith('10:00 AM – 12:00 PM')));
    await g.cancel();
    await tester.pump();

    split.value = (taskId: 'Design', entry: entry);
    await tester.pump();
    expect(times(tester), contains(startsWith('10:00 AM')));
  });

  testWidgets('beside a date whose month is an Arabic word, both read in '
      'order', (tester) async {
    // One left-to-right line put the hour between the day and its month.
    late BuildContext context;
    await pump(
      tester,
      Builder(
        builder: (c) {
          context = c;
          return const SizedBox.expand();
        },
      ),
    );
    const day = '\u2068$_arabicDate\u2069';
    unawaited(
      showConvertEventSheet(
        context: context,
        event: CalendarEvent(
          title: 'Call',
          start: at(13, 15).toIso8601String(),
          end: at(14).toIso8601String(),
        ),
        companyId: 'co1',
        calendarVm: _CalendarVm(),
        formatter: _ArabicDates(),
      ),
    );
    await tester.pumpAndSettle();
    final line = find.text('$day · \u20661:15 PM – 2:00 PM\u2069');
    expect(line, findsOneWidget);
    expect(tester.widget<Text>(line).textDirection, isNull);

    expect(
      timeEntryWhen(
        context,
        TimeEntry(start: at(9), stop: at(11)),
        formatter: _ArabicDates(),
        seconds: false,
      ),
      '$day \u20669:00 AM – 11:00 AM\u2069',
    );
  });

  testWidgets('in the sentence about an overlap', (tester) async {
    late String text;
    await pump(
      tester,
      Builder(
        builder: (c) => Text(
          text = timeLogProblemMessage(c, (
            kind: TimeLogProblemKind.overlap,
            from: at(9),
            to: at(11),
          ), formatter: _ArabicDates()),
        ),
      ),
    );
    expect(times(tester), [text]);
    expect(text, contains('\u20669:00 AM – 11:00 AM\u2069'));
  });

  testWidgets('the badge on the now line', (tester) async {
    // Drawn on the real today only.
    final today = Date.today();
    await pump(
      tester,
      TimelineLane(
        days: [today],
        tasks: const [],
        canEdit: (_) => true,
        now: () => DateTime(today.year, today.month, today.day, 14, 40),
        onCommit: (_, _, _) async {},
        onOpen: (_) {},
      ),
    );
    expect(times(tester), contains('2:40 PM'));
  });

  testWidgets('in the Day list and on a calendar event', (tester) async {
    await pump(
      tester,
      Provider<Services>.value(
        value: taskRowFakeServices(),
        child: Column(
          children: [
            TaskDailyEntryRow(
              task: task('Design', const []),
              entry: TimeEntry(start: at(9), stop: at(11, 15)),
              companyId: 'co1',
            ),
            CalendarEventChip(
              event: CalendarEvent(
                title: 'لقاء',
                start: at(13, 15).toIso8601String(),
                end: at(14).toIso8601String(),
              ),
              onTap: () {},
            ),
          ],
        ),
      ),
    );
    expect(times(tester), [contains(' – '), '\u20661:15 PM\u2069  لقاء']);
  });
}

String _nowInArabic() =>
    (jsonDecode(File('assets/i18n/ar.json').readAsStringSync())
            as Map<String, dynamic>)['now']
        as String;
