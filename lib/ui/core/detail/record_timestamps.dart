import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/widgets/detail_info_row.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/utils/formatting.dart';

/// Whether a record screen is laid out for a phone: the denser form of the
/// record layout (invoiceninja/app#187) — the standing card's secondary
/// figures on one line with its status, "Updated today ›" as one muted line at
/// the foot of the profile (a tap opens the dates in full) rather than two rows
/// of a Details card, and no icons in the tab strip.
///
/// The device, not the pane: a 440 px desktop pane keeps the pointer layout,
/// where none of it costs a thumb anything. One predicate, so the standing
/// card, the timestamps and the tabs can never disagree about which layout
/// they are in. → `docs/detail-screen-layout.md` § The phone record
/// layout.
bool isPhoneRecordLayout(BuildContext context) => Breakpoints.isPhone(context);

/// A server timestamp as the company writes a date, or null when there is
/// none (epoch 0) or the formatter has not loaded.
///
/// The local calendar day: these are UTC-backed server timestamps, and the
/// ISO date of the UTC instant is the wrong day across the boundary.
String? recordDay(DateTime dt, Formatter? formatter) {
  if (formatter == null || dt.millisecondsSinceEpoch == 0) return null;
  return formatter.date(dt.toLocal().toIso8601String().split('T').first);
}

/// Created / updated as two Details rows, at the foot of a Details card: the
/// two facts about a record a user wants least often.
///
/// **Empty on a phone**, where [RecordTimestampsLine] says when the record was
/// updated in one line under the profile, and opens both dates in full — so a
/// Details card that held nothing else is not drawn at all (each card's
/// `hasContent` is derived from its rows).
List<Widget> recordTimestampRows(
  BuildContext context, {
  required DateTime createdAt,
  required DateTime updatedAt,
  required Formatter? formatter,
}) {
  if (isPhoneRecordLayout(context)) return const [];
  final created = recordDay(createdAt, formatter);
  final updated = recordDay(updatedAt, formatter);
  return [
    if (created != null)
      DetailInfoRow(
        label: context.tr('created_at'),
        value: created,
        copyable: false,
      ),
    if (updated != null)
      DetailInfoRow(
        label: context.tr('updated_at'),
        value: updated,
        copyable: false,
      ),
  ];
}

/// The calendar days between [at] and [now], both read on the device's local
/// calendar: 0 for today, 1 for yesterday, negative for a stamp ahead of the
/// device's clock.
///
/// Counted between UTC midnights of the two local dates, never as
/// `now.difference(at).inDays`: an elapsed-time count calls 11 PM last night
/// "today" at 9 AM, and a local-midnight difference is 23 hours across a
/// spring-forward night, which `inDays` rounds down to the wrong day.
int recordDaysAgo(DateTime at, DateTime now) {
  final a = at.toLocal();
  final n = now.toLocal();
  return DateTime.utc(
    n.year,
    n.month,
    n.day,
  ).difference(DateTime.utc(a.year, a.month, a.day)).inDays;
}

/// How long ago a record's stamp was, in the unit that reads best at that
/// distance (see [recordAge]).
enum RecordAgeUnit {
  /// Under a minute, or a stamp ahead of the device's clock.
  justNow,

  /// Earlier today, under an hour ago.
  minutesToday,

  /// Earlier today.
  hoursToday,

  /// The previous calendar day, at any hour.
  yesterday,

  /// 2 to 13 calendar days.
  days,

  /// From 14 days until a whole calendar month has passed.
  weeks,

  /// 1 to 11 whole calendar months.
  months,

  /// A whole year or more.
  years,
}

/// How long ago [at] was at [now]: a unit and the count in it.
///
/// The day words follow the calendar, not the elapsed hours, so "today" and
/// "yesterday" never lie about which day it was: twenty minutes ago across
/// midnight is yesterday. Under two weeks counts days ("9 days ago" — a week
/// and two days reads worse), then weeks until a whole calendar month has
/// passed, then months, then years.
({RecordAgeUnit unit, int count}) recordAge(DateTime at, DateTime now) {
  final elapsed = now.difference(at);
  final days = recordDaysAgo(at, now);
  if (elapsed.inMinutes < 1 || days < 0) {
    return (unit: RecordAgeUnit.justNow, count: 0);
  }
  if (days == 0) {
    return elapsed.inHours < 1
        ? (unit: RecordAgeUnit.minutesToday, count: elapsed.inMinutes)
        : (unit: RecordAgeUnit.hoursToday, count: elapsed.inHours);
  }
  if (days == 1) return (unit: RecordAgeUnit.yesterday, count: 1);
  if (days < 14) return (unit: RecordAgeUnit.days, count: days);
  final a = at.toLocal();
  final n = now.toLocal();
  final months =
      (n.year - a.year) * 12 + n.month - a.month - (n.day < a.day ? 1 : 0);
  if (months < 1) return (unit: RecordAgeUnit.weeks, count: days ~/ 7);
  if (months < 12) return (unit: RecordAgeUnit.months, count: months);
  return (unit: RecordAgeUnit.years, count: months ~/ 12);
}

/// [recordAge] in words, a whole phrase per unit and number so every
/// language words it its own way: "Just now", "Today, 1 hour ago",
/// "Yesterday", "9 days ago", "3 weeks ago", "2 months ago", "1 year ago".
String recordAgeText(BuildContext context, DateTime at, DateTime now) {
  final age = recordAge(at, now);
  final count = {'count': '${age.count}'};
  final one = age.count == 1;
  return switch (age.unit) {
    RecordAgeUnit.justNow => context.tr('record_age_just_now'),
    RecordAgeUnit.minutesToday => context.tr(
      one ? 'record_age_minutes_singular' : 'record_age_minutes_plural',
      count,
    ),
    RecordAgeUnit.hoursToday => context.tr(
      one ? 'record_age_hours_singular' : 'record_age_hours_plural',
      count,
    ),
    RecordAgeUnit.yesterday => context.tr('record_age_yesterday'),
    RecordAgeUnit.days => context.tr('record_age_days', count),
    RecordAgeUnit.weeks => context.tr('record_age_weeks', count),
    RecordAgeUnit.months => context.tr(
      one ? 'record_age_months_singular' : 'record_age_months_plural',
      count,
    ),
    RecordAgeUnit.years => context.tr(
      one ? 'record_age_years_singular' : 'record_age_years_plural',
      count,
    ),
  };
}

/// What the phone's dates line says about [updatedAt] at [now]: "Updated
/// today", "Updated yesterday", "Updated 3 days ago" inside a week, else
/// "Updated" and the company's date. Null when there is nothing to say — no
/// formatter yet, or a record created offline (an epoch-0 stamp).
String? recordUpdatedText(
  BuildContext context,
  DateTime updatedAt,
  Formatter? formatter,
  DateTime now,
) {
  final day = recordDay(updatedAt, formatter);
  if (day == null) return null;
  final days = recordDaysAgo(updatedAt, now);
  if (days <= 0) return context.tr('record_updated_today');
  if (days == 1) return context.tr('record_updated_yesterday');
  if (days < 7) {
    return context.tr('record_updated_days_ago', {'count': '$days'});
  }
  return context.tr('updated_short', {'date': day});
}

/// A server timestamp as the company writes a date and a time, local:
/// "19. Dec. 2026 9:56 PM". Null for epoch 0 or before the formatter loads.
String? recordStamp(DateTime dt, Formatter? formatter) {
  if (formatter == null || dt.millisecondsSinceEpoch == 0) return null;
  // `Formatter.date`'s time branch localizes the UTC instant itself.
  final stamp = formatter.date(
    dt.toUtc().toIso8601String(),
    showTime: true,
    showSeconds: false,
  );
  return stamp.isEmpty ? null : stamp;
}

/// "Updated today ›", muted and start-aligned on the cards' text edge, on a
/// phone only — the [recordTimestampRows] twin. A tap opens
/// [RecordInfoSheet], which has the created and updated dates in full (and a
/// vendor's last login). Placed by `EntityRecordColumn.timestamps`, last
/// above the tab strip. → `docs/detail-screen-layout.md` § The phone record
/// layout.
///
/// **One line, always**: it is the least-read fact on the screen, so a long
/// date format or a large text scale ellipsizes it rather than taking a
/// second line from the tabs.
///
/// `ink2`, not `ink3`: at 12 px the muted tone is under the 4.5:1 floor on the
/// page in the default light theme.
class RecordTimestampsLine extends StatelessWidget {
  const RecordTimestampsLine({
    super.key,
    required this.createdAt,
    required this.updatedAt,
    required this.formatter,
    this.lastLogin,
    this.now,
  });

  final DateTime createdAt;
  final DateTime updatedAt;
  final Formatter? formatter;

  /// A portal login (a vendor's), the same kind of fact: when, not what.
  /// The host's Details card leaves its row out on a phone; the info sheet
  /// has it.
  final DateTime? lastLogin;

  /// The clock "today" is read from; `DateTime.now` unless a test fixes it.
  final DateTime Function()? now;

  /// What the line says, or null when it draws nothing — on a pointer,
  /// before the formatter loads, or for a record created offline (epoch-0
  /// dates).
  String? _text(BuildContext context) {
    if (!isPhoneRecordLayout(context)) return null;
    return recordUpdatedText(
      context,
      updatedAt,
      formatter,
      (now ?? DateTime.now)(),
    );
  }

  /// Whether this line draws anything here. `EntityRecordColumn` asks before
  /// it has the profile pay the gap above the line: a gap paid for a line that
  /// then draws nothing stood above the tabs for as long as a record stayed
  /// unsynced.
  bool drawsIn(BuildContext context) => _text(context) != null;

  @override
  Widget build(BuildContext context) {
    final text = _text(context);
    if (text == null) return const SizedBox.shrink();
    final tokens = context.inTheme;
    // No gap of its own above: `EntityRecordColumn` has the profile pay one
    // when it draws, and the standing card or comments already carry theirs.
    // None below either — the touch box's own height clears the tab strip.
    // The tap target starts `InSpacing.sm` before the cards' text edge, so the
    // words line up with the card text above while the ripple keeps its
    // padding.
    final inset = InSpacing.lg(context) - InSpacing.sm;
    return Padding(
      padding: EdgeInsetsDirectional.only(start: inset, end: inset),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Semantics(
          button: true,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(InRadii.r1),
              onTap: () => showRecordInfoSheet(
                context,
                createdAt: createdAt,
                updatedAt: updatedAt,
                lastLogin: lastLogin,
                formatter: formatter,
                now: now,
              ),
              // A floor, never a fixed height: a fixed one slices the
              // descenders at a large text scale (docs/touch-targets.md,
              // trap 1). The line only draws on a phone, so always touch.
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: InSizes.touchTarget,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: InSpacing.sm),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          text,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(
                            context,
                          ).textTheme.bodySmall?.copyWith(color: tokens.ink2),
                        ),
                      ),
                      const SizedBox(width: 2),
                      // Says the line opens something, as the standing
                      // card's "DURATION ›" does; mirrors in RTL.
                      Icon(
                        Icons.chevron_right,
                        size: 14,
                        applyTextScaling: true,
                        color: tokens.ink2,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens [RecordInfoSheet] over a record screen.
Future<void> showRecordInfoSheet(
  BuildContext context, {
  required DateTime createdAt,
  required DateTime updatedAt,
  required Formatter? formatter,
  DateTime? lastLogin,
  DateTime Function()? now,
}) => showModalBottomSheet<void>(
  context: context,
  useSafeArea: true,
  showDragHandle: true,
  builder: (context) => RecordInfoSheet(
    createdAt: createdAt,
    updatedAt: updatedAt,
    lastLogin: lastLogin,
    formatter: formatter,
    now: now,
  ),
);

/// A record's dates in full, from the phone's dates line: each as the
/// company writes a date and a time, with how long ago it was under it —
/// "19. Dec. 2026 9:56 PM" over "Today, 1 hour ago". Created, Updated, and a
/// vendor's Last Login.
class RecordInfoSheet extends StatelessWidget {
  const RecordInfoSheet({
    super.key,
    required this.createdAt,
    required this.updatedAt,
    required this.formatter,
    this.lastLogin,
    this.now,
  });

  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? lastLogin;
  final Formatter? formatter;

  /// The clock the ages are read from; `DateTime.now` unless a test fixes it.
  final DateTime Function()? now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = context.inTheme;
    final at = (now ?? DateTime.now)();
    final lastLogin = this.lastLogin;
    final rows = <Widget>[
      ?_row(context, 'record_info_created', createdAt, at),
      ?_row(context, 'record_info_updated', updatedAt, at),
      if (lastLogin != null) ?_row(context, 'last_login', lastLogin, at),
    ];
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsetsDirectional.fromSTEB(
          InSpacing.lg(context),
          0,
          InSpacing.lg(context),
          InSpacing.lg(context),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              headingLevel: 1,
              child: Text(
                context.tr('info'),
                style: theme.textTheme.titleMedium?.copyWith(
                  color: tokens.ink,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(height: InSpacing.sm),
            for (var i = 0; i < rows.length; i++) ...[
              if (i > 0) const DetailRowDivider(),
              rows[i],
            ],
          ],
        ),
      ),
    );
  }

  /// One stamp: the date and time (a value, so left to right in every
  /// locale, and what a tap copies), and under it how long ago, muted.
  Widget? _row(
    BuildContext context,
    String labelKey,
    DateTime dt,
    DateTime at,
  ) {
    final stamp = recordStamp(dt, formatter);
    if (stamp == null) return null;
    final theme = Theme.of(context);
    final tokens = context.inTheme;
    return DetailInfoRow(
      label: context.tr(labelKey),
      value: stamp,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          LtrText(
            stamp,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: tokens.ink,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            recordAgeText(context, dt, at),
            style: theme.textTheme.bodySmall?.copyWith(color: tokens.ink2),
          ),
        ],
      ),
    );
  }
}
