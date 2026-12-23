import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/entity_links.dart' show kTimeCheckRoute;
import 'package:admin/app/services.dart';
import 'package:admin/app/version.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/time_audit.dart';
import 'package:admin/domain/tasks/time_check_prefs.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/tasks/task_round_up_lookup.dart';
import 'package:admin/ui/features/tasks/time_check/time_check_card.dart';
import 'package:admin/ui/features/tasks/time_check/time_check_model.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_lane.dart'
    show laneDurationLabel;
import 'package:admin/utils/formatting.dart';

/// The pane width from which the Day view shows Time check as a panel
/// beside the lane or list; below it, a banner opens the Time check page.
const double kTimeCheckPanelMinPane = 1080;

/// The panel's width.
const double kTimeCheckPanelWidth = 360;

/// A [TimeCheckModel] for the active company, or null while Time check is
/// not shipped or there is no session.
TimeCheckModel? buildTimeCheckModel(
  Services services,
  String companyId, {
  required int Function() firstDayOfWeek,
}) {
  if (!kTimeCheckShipped && !debugTimeCheckShown) return null;
  final session = services.auth.session.value;
  if (session == null) return null;
  return TimeCheckModel(
    repo: services.tasks,
    companyId: companyId,
    userId: session.userId,
    prefs: services.timeCheckPref,
    dismissedPref: services.timeCheckDismissedPref,
    firstDayOfWeek: firstDayOfWeek,
    loadRounding: (clientId) =>
        lookupTaskRounding(services, companyId: companyId, clientId: clientId),
    useActivityDates: ServerFeatures.supports(
      services.serverVersion.value,
      ServerFeatures.taskActivityDates,
      isHosted: session.isHosted,
    ),
  );
}

/// Shows Time check before it ships: for its own tests.
@visibleForTesting
bool debugTimeCheckShown = false;

String _rangeLabel(TimeCheckModel model, Formatter? formatter) {
  final b = model.bounds;
  if (formatter == null) return '';
  return formatter.dateRange(b.from.toIso(), b.to.toIso());
}

/// "Today · Tue, Mar 17", or just the day, as a section label.
String timeCheckDayLabel(BuildContext context, Date day, Formatter? f) {
  final name = f?.dayWithWeekday(day) ?? '';
  final today = context.tr('today');
  final text = day != Date.today()
      ? name
      : name.isEmpty
      ? today
      : '$today · $name';
  return text.toUpperCase();
}

/// The range menu: This week / Last 14 days / This month / Last month.
class TimeCheckRangeMenu extends StatelessWidget {
  const TimeCheckRangeMenu({
    super.key,
    required this.model,
    this.touch = false,
  });

  final TimeCheckModel model;
  final bool touch;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return PopupMenuButton<TimeCheckRange>(
      key: const Key('time_check_range'),
      tooltip: '',
      initialValue: model.range,
      onSelected: (r) => unawaited(model.setRange(r)),
      itemBuilder: (context) => [
        for (final r in TimeCheckRange.values)
          PopupMenuItem(value: r, child: Text(context.tr(r.labelKey))),
      ],
      child: Container(
        constraints: BoxConstraints(minHeight: touch ? 48 : 40),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          border: Border.all(color: tokens.border),
          borderRadius: BorderRadius.circular(InRadii.r1),
          color: tokens.surface,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(context.tr(model.range.labelKey)),
            const SizedBox(width: 4),
            Icon(Icons.arrow_drop_down, color: tokens.ink2),
          ],
        ),
      ),
    );
  }
}

/// The panel's ⋮: Show again (while any is hidden) and Time check settings.
class TimeCheckMoreMenu extends StatelessWidget {
  const TimeCheckMoreMenu({super.key, required this.model});

  final TimeCheckModel model;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      key: const Key('time_check_more'),
      icon: const Icon(Icons.more_vert),
      onSelected: (v) {
        if (v == 'show') unawaited(model.showAgain());
        if (v == 'settings') {
          context.go('/settings/device_settings/time_tracking');
        }
      },
      itemBuilder: (context) => [
        PopupMenuItem(
          value: 'show',
          enabled: model.hiddenInRange > 0,
          child: Text(context.tr('show_again')),
        ),
        PopupMenuItem(
          value: 'settings',
          child: Text(context.tr('time_check_settings')),
        ),
      ],
    );
  }
}

/// What was checked, and the ranged load: "Checked 214 entries on this
/// device, Mar 4 – 17. Some of that range may not be on this device yet."
class TimeCheckFooter extends StatelessWidget {
  const TimeCheckFooter({
    super.key,
    required this.model,
    this.formatter,
    this.touch = false,
  });

  final TimeCheckModel model;
  final Formatter? formatter;
  final bool touch;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final theme = Theme.of(context);
    final range = _rangeLabel(model, formatter);
    final load = model.load;
    final style = theme.textTheme.bodySmall?.copyWith(color: tokens.ink2);
    if (load == TimeCheckLoad.loading) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            context.tr('time_check_loading', {'range': range}),
            style: style,
          ),
          const SizedBox(height: 8),
          const LinearProgressIndicator(),
        ],
      );
    }
    final checked = model.audit.checked;
    final count = formatter?.integer(checked) ?? '$checked';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          context.tr(
            (load == TimeCheckLoad.loaded
                    ? 'time_check_checked_loaded'
                    : 'time_check_checked') +
                (checked == 1 ? '_one' : ''),
            {'count': count, 'range': range},
          ),
          style: style,
        ),
        if (load == TimeCheckLoad.failed)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              context.tr('time_check_load_failed'),
              style: style?.copyWith(color: tokens.warningInk),
            ),
          ),
        if (load != TimeCheckLoad.loaded)
          TextButton.icon(
            key: const Key('time_check_load'),
            style: TextButton.styleFrom(
              minimumSize: Size(0, touch ? InSizes.touchTarget : 36),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              foregroundColor: tokens.accentInk,
            ),
            onPressed: () => unawaited(model.loadRange()),
            icon: const Icon(Icons.sync, size: 18),
            label: Text(context.tr('time_check_load_range', {'range': range})),
          ),
      ],
    );
  }
}

/// Nothing to check: a green ✓, what was looked for, and how many are
/// hidden.
class TimeCheckEmpty extends StatelessWidget {
  const TimeCheckEmpty({super.key, required this.model, this.touch = false});

  final TimeCheckModel model;
  final bool touch;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final theme = Theme.of(context);
    final hidden = model.hiddenInRange;
    return Column(
      key: const Key('time_check_empty'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.check_circle, size: 20, color: tokens.paid),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                context.tr('time_check_none_${model.range.name}', {
                  'hours': laneDurationLabel(model.settings.longHours * 60),
                }),
                style: theme.textTheme.bodyMedium?.copyWith(color: tokens.ink),
              ),
            ),
          ],
        ),
        if (hidden > 0)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 28),
            child: Row(
              children: [
                Text(
                  context.tr('time_check_hidden_short', {'count': '$hidden'}),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.ink2,
                  ),
                ),
                Text(' · ', style: TextStyle(color: tokens.ink2)),
                TextButton(
                  key: const Key('time_check_show_again'),
                  style: TextButton.styleFrom(
                    minimumSize: Size(0, touch ? InSizes.touchTarget : 32),
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    foregroundColor: tokens.accentInk,
                  ),
                  onPressed: () => unawaited(model.showAgain()),
                  child: Text(context.tr('show_again')),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// A row for an issue on another day: what is wrong, then the day and the
/// task. A tap opens that day.
class TimeCheckOtherDayRow extends StatelessWidget {
  const TimeCheckOtherDayRow({
    super.key,
    required this.issue,
    required this.military,
    required this.onOpenDay,
    this.formatter,
  });

  final TimeAuditIssue issue;
  final bool military;
  final Formatter? formatter;
  final ValueChanged<Date> onOpenDay;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final theme = Theme.of(context);
    final t = TimeCheckTexts(context, issue, military: military);
    final day = formatter?.dayWithWeekday(issue.day) ?? '';
    return Semantics(
      button: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: ValueKey('time_check_row_${issue.key}'),
          borderRadius: BorderRadius.circular(InRadii.r1),
          onTap: () => onOpenDay(issue.day),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
              child: Row(
                children: [
                  Icon(t.kindIcon, size: 18, color: tokens.warningInk),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          t.kind,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: tokens.ink,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          day.isEmpty ? t.title : '$day · ${t.title}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.ink2,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right, size: 18, color: tokens.ink3),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The section label above a group of cards.
class TimeCheckSectionLabel extends StatelessWidget {
  const TimeCheckSectionLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 8),
    child: Semantics(
      header: true,
      headingLevel: 2,
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: context.inTheme.ink2,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.4,
        ),
      ),
    ),
  );
}

/// Time check beside the Day view's lane or list (wide panes): the focused
/// day's issues as cards, every other day's as a row, then what was checked.
/// With nothing to check it is one line.
class TimeCheckPanel extends StatelessWidget {
  const TimeCheckPanel({
    super.key,
    required this.model,
    required this.actions,
    required this.day,
    required this.military,
    required this.onOpenDay,
    this.formatter,
    this.onHoverFix,
    this.onFocus,
    this.touch = false,
  });

  /// Touch-sized fixes and links (`Env.isTouchPrimary`).
  final bool touch;

  /// A card under the pointer, for the lane to outline.
  final ValueChanged<TimeAuditIssue?>? onFocus;
  final TimeCheckModel model;
  final TimeCheckActions actions;
  final Date day;
  final bool military;
  final Formatter? formatter;
  final ValueChanged<Date> onOpenDay;
  final void Function(TimeAuditIssue issue, String? fixKey)? onHoverFix;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) {
        // Nothing until the tasks are read: never a false all-clear.
        if (!model.hasLoaded) return const SizedBox.shrink();
        final audit = model.audit;
        final onDay = [
          for (final i in audit.issues)
            if (i.day == day) i,
        ];
        final others = [
          for (final i in audit.issues)
            if (i.day != day) i,
        ];
        final header = Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                headingLevel: 2,
                child: Text(
                  context.tr('time_check'),
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: tokens.ink,
                  ),
                ),
              ),
            ),
            TimeCheckRangeMenu(model: model, touch: touch),
            TimeCheckMoreMenu(model: model),
          ],
        );
        final body = audit.issues.isEmpty
            // Scrolls in a short window, beside the day's drafts.
            ? Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(top: 12),
                  child: TimeCheckEmpty(model: model, touch: touch),
                ),
              )
            : Expanded(
                child: ShaderMask(
                  // The list fades over the last 24 px, so a card's actions
                  // are never cut by the footer's edge.
                  shaderCallback: (rect) => LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [
                      0,
                      rect.height <= 24 ? 0 : (rect.height - 24) / rect.height,
                      1,
                    ],
                    colors: const [
                      Colors.black,
                      Colors.black,
                      Colors.transparent,
                    ],
                  ).createShader(rect),
                  blendMode: BlendMode.dstIn,
                  child: ListView(
                    addAutomaticKeepAlives: false,
                    padding: const EdgeInsets.only(bottom: 24),
                    children: [
                      if (onDay.isNotEmpty) ...[
                        TimeCheckSectionLabel(
                          timeCheckDayLabel(context, day, formatter),
                        ),
                        for (final i in onDay)
                          Padding(
                            key: ValueKey(i.key),
                            padding: const EdgeInsets.only(bottom: 12),
                            child: TimeCheckCard(
                              issue: i,
                              actions: actions,
                              military: military,
                              formatter: formatter,
                              touch: touch,
                              onHoverFix: onHoverFix,
                              onFocus: onFocus,
                            ),
                          ),
                      ],
                      if (others.isNotEmpty) ...[
                        TimeCheckSectionLabel(
                          context.tr('time_check_other_days').toUpperCase(),
                        ),
                        for (final i in others)
                          TimeCheckOtherDayRow(
                            issue: i,
                            military: military,
                            formatter: formatter,
                            onOpenDay: onOpenDay,
                          ),
                      ],
                    ],
                  ),
                ),
              );
        return Container(
          key: const Key('time_check_panel'),
          decoration: BoxDecoration(
            color: tokens.surfaceAlt,
            borderRadius: BorderRadius.circular(InRadii.r2),
            border: Border.all(color: tokens.border),
          ),
          padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 8, 12),
          child: Column(
            mainAxisSize: audit.issues.isEmpty
                ? MainAxisSize.min
                : MainAxisSize.max,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header,
              if (audit.issues.isNotEmpty)
                Text(
                  context.tr('time_check_count', {
                    'count': '${audit.issues.length}',
                    'day': '${onDay.length}',
                  }),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.ink2,
                  ),
                ),
              body,
              Divider(height: 24, color: tokens.border),
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 8),
                child: TimeCheckFooter(
                  model: model,
                  formatter: formatter,
                  touch: touch,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Above the Day view where there is no room for the panel: "3 to check:
/// 2 overlaps, 1 empty · 5 in the last 14 days". A tap opens Time check.
/// Nothing while the range has nothing to check.
class TimeCheckBanner extends StatelessWidget {
  const TimeCheckBanner({super.key, required this.model, required this.day});

  final TimeCheckModel model;
  final Date day;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) {
        if (!model.enabled || !model.hasLoaded) return const SizedBox.shrink();
        final all = model.audit.issues;
        if (all.isEmpty) return const SizedBox.shrink();
        final tokens = context.inTheme;
        final onDay = [
          for (final i in all)
            if (i.day == day) i,
        ];
        final rangeText = context.tr(
          'time_check_in_range_${model.range.name}',
          {'count': '${all.length}'},
        );
        final String text;
        if (onDay.isEmpty) {
          text = rangeText;
        } else {
          final kinds = <String>[];
          int n(TimeAuditKind k) => onDay.where((i) => i.kind == k).length;
          final o = n(TimeAuditKind.overlap);
          final z = n(TimeAuditKind.zeroLength);
          final l = n(TimeAuditKind.longEntry);
          if (o > 0) {
            kinds.add(
              context.tr(
                o == 1 ? 'time_check_overlaps_one' : 'time_check_overlaps',
                {'count': '$o'},
              ),
            );
          }
          if (z > 0) {
            kinds.add(context.tr('time_check_empties', {'count': '$z'}));
          }
          if (l > 0) {
            kinds.add(context.tr('time_check_longs', {'count': '$l'}));
          }
          text =
              '${context.tr('time_check_to_check_kinds', {'count': '${onDay.length}', 'kinds': kinds.join(', ')})} · $rangeText';
        }
        return Semantics(
          button: true,
          child: Material(
            color: tokens.warningSoft,
            child: InkWell(
              key: const Key('time_check_banner'),
              // Pushed, so Back returns to the day it was opened from.
              onTap: () => context.push(kTimeCheckRoute),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.fact_check_outlined,
                        size: 20,
                        color: tokens.warningInk,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          text,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: tokens.warningInk),
                        ),
                      ),
                      Icon(Icons.chevron_right, color: tokens.warningInk),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Week and Month's header chip: "5 to check" over the days shown, opening
/// the first such day in Day. Nothing when there is nothing to check.
class TimeCheckChip extends StatelessWidget {
  const TimeCheckChip({
    super.key,
    required this.model,
    required this.from,
    required this.to,
    required this.onOpenDay,
  });

  final TimeCheckModel model;
  final Date from;
  final Date to;
  final ValueChanged<Date> onOpenDay;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) {
        if (!model.enabled || !model.hasLoaded) {
          return const SizedBox.shrink();
        }
        final issues = model.between(from, to).issues;
        if (issues.isEmpty) return const SizedBox.shrink();
        final tokens = context.inTheme;
        return Semantics(
          button: true,
          child: Material(
            color: tokens.warningSoft,
            borderRadius: BorderRadius.circular(InRadii.r1),
            child: InkWell(
              key: const Key('time_check_chip'),
              borderRadius: BorderRadius.circular(InRadii.r1),
              onTap: () => onOpenDay(issues.first.day),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: Env.isTouchPrimary ? 48 : 40,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.fact_check_outlined,
                        size: 18,
                        color: tokens.warningInk,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        context.tr('time_check_to_check', {
                          'count': '${issues.length}',
                        }),
                        style: TextStyle(
                          color: tokens.warningInk,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A day number's mark in Week and Month: the amber count of what to check.
class TimeCheckDayMark extends StatelessWidget {
  const TimeCheckDayMark({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Semantics(
      label: context.tr('time_check_to_check', {'count': '$count'}),
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        decoration: BoxDecoration(
          color: tokens.warningSoft,
          borderRadius: BorderRadius.circular(InRadii.r1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.fact_check_outlined, size: 12, color: tokens.warningInk),
            const SizedBox(width: 2),
            Text(
              '$count',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: tokens.warningInk,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
