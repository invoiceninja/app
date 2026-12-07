import 'dart:math' as math;

import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/domain/dashboard/dashboard_forecast.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/features/dashboard/view_models/async_section.dart';
import 'package:admin/ui/features/dashboard/widgets/card_shell.dart';
import 'package:admin/ui/features/dashboard/widgets/dashboard_panel_grid.dart';
import 'package:admin/ui/features/dashboard/widgets/list_card.dart';
import 'package:admin/ui/features/dashboard/widgets/list_card_skeleton.dart';
import 'package:admin/utils/formatting.dart';

/// The Expected Payments panel: what unpaid invoices should bring in, week by
/// week, by the server's estimate ([DashboardForecast]).
class ExpectedPaymentsCard extends StatelessWidget {
  const ExpectedPaymentsCard({
    super.key,
    required this.section,
    required this.formatter,
    required this.today,
    this.utcToday,
    this.ownRecordsOnly = false,
    this.onRetry,
  });

  final AsyncSection<DashboardForecast> section;
  final Formatter formatter;

  /// This device's day.
  final Date today;

  /// The server's; tests pass it.
  final Date? utcToday;

  /// The server counts only the invoices this user created.
  final bool ownRecordsOnly;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final forecast = section.data;
    final Widget body;
    if (forecast == null || forecast.unsupported) {
      body = section.hasError
          ? DashboardPanelError(onRetry: onRetry)
          : Padding(
              padding: EdgeInsets.symmetric(
                horizontal: InSpacing.lg(context),
                vertical: InSpacing.sm,
              ),
              child: const ListCardSkeleton(rowCount: 3),
            );
    } else {
      final utc = DateTime.now().toUtc();
      final outlook = forecast.outlook(
        today: today,
        utcToday: utcToday ?? Date(utc.year, utc.month, utc.day),
      );
      body = outlook.isEmpty
          ? DashboardPanelMessage(
              title: [
                context.tr('assistant_cashflow_none'),
                if (ownRecordsOnly) context.tr('assistant_own_records'),
              ].join(' '),
            )
          : Padding(
              padding: EdgeInsets.fromLTRB(
                InSpacing.lg(context),
                InSpacing.xs,
                InSpacing.lg(context),
                InSpacing.lg(context),
              ),
              child: _Outlook(
                outlook: outlook,
                formatter: formatter,
                ownRecordsOnly: ownRecordsOnly,
              ),
            );
    }
    return DashboardCardShell(
      title: context.tr('expected_payments'),
      padding: EdgeInsets.zero,
      child: body,
    );
  }
}

class _Outlook extends StatelessWidget {
  const _Outlook({
    required this.outlook,
    required this.formatter,
    required this.ownRecordsOnly,
  });

  final ForecastOutlook outlook;
  final Formatter formatter;
  final bool ownRecordsOnly;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final muted = TextStyle(color: tokens.ink2, fontSize: 12.5);
    final apart = [
      for (final (key, amount) in [
        ('assistant_cashflow_recurring', outlook.recurring),
        ('assistant_cashflow_quotes', outlook.quotes),
      ])
        if (amount != Decimal.zero) (key, amount),
    ];
    final chart = ForecastBars(outlook: outlook, formatter: formatter);
    final notCounted = apart.isEmpty
        ? null
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                context.tr('assistant_cashflow_apart'),
                style: TextStyle(color: tokens.ink3, fontSize: 12.5),
              ),
              for (final (key, amount) in apart)
                Padding(
                  padding: const EdgeInsets.only(top: InSpacing.sm),
                  child: Row(
                    children: [
                      Expanded(child: Text(context.tr(key), style: muted)),
                      const SizedBox(width: InSpacing.sm),
                      LtrText(
                        formatter.money(amount),
                        style: TextStyle(color: tokens.ink, fontSize: 13),
                      ),
                    ],
                  ),
                ),
            ],
          );
    // Only a panel across the whole row has room for the two side by side; a
    // `LayoutBuilder` can't ask, under the grid's `IntrinsicHeight`.
    final beside = DashboardPanelCell.spansOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        MergeSemantics(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.tr('assistant_cashflow_until', {
                  'date': formatter.date(outlook.until.toIso()),
                }),
                style: muted,
              ),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: LtrText(
                  formatter.money(outlook.total),
                  style: TextStyle(
                    color: tokens.ink,
                    fontSize: 26,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (outlook.byNow > Decimal.zero)
          Text(
            '${context.tr('assistant_cashflow_expected_by_now')}: '
            '${formatter.money(outlook.byNow)}',
            style: muted,
          ),
        SizedBox(height: InSpacing.lg(context)),
        if (beside && notCounted != null)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: chart),
              const SizedBox(width: InSpacing.xxl),
              SizedBox(width: 260, child: notCounted),
            ],
          )
        else ...[
          chart,
          if (notCounted != null) ...[
            Padding(
              padding: EdgeInsets.symmetric(vertical: InSpacing.md(context)),
              child: Divider(height: 1, color: tokens.border),
            ),
            notCounted,
          ],
        ],
        SizedBox(height: InSpacing.md(context)),
        Text(
          [
            context.tr('expected_payments_how'),
            if (ownRecordsOnly) context.tr('assistant_own_records'),
          ].join('. '),
          style: TextStyle(color: tokens.ink3, fontSize: 12),
        ),
      ],
    );
  }
}

/// A column for what is expected by now, then one for each week to come.
///
/// Drawn from boxes rather than fl_chart, which lays itself out with a
/// `LayoutBuilder` and so can't be in a paired panel (docs/dashboard-panels.md).
class ForecastBars extends StatelessWidget {
  const ForecastBars({
    super.key,
    required this.outlook,
    required this.formatter,
  });

  final ForecastOutlook outlook;
  final Formatter formatter;

  static const double _height = 132;

  /// Columns to a date under the plot.
  static const int _labelEvery = 4;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final values = [outlook.byNow, ...outlook.weeks];
    final step = axisStep(values.map((v) => v.toDouble()).reduce(math.max));
    final lines = (values.map((v) => v.toDouble()).reduce(math.max) / step)
        .ceil()
        .clamp(1, 4);
    final top = step * lines;
    final axis = TextStyle(color: tokens.ink3, fontSize: 10);
    String money(double value) =>
        formatter.money(Decimal.parse(value.toStringAsFixed(2)), compact: true);
    String name(int i) =>
        i == 0 ? context.tr('assistant_cashflow_expected_by_now') : _week(i);

    final plot = Stack(
      children: [
        Positioned.fill(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (var l = lines; l >= 0; l--)
                Container(
                  height: 1,
                  color: l == 0 ? tokens.borderStrong : tokens.border,
                ),
            ],
          ),
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, value) in values.indexed)
              Expanded(
                child: Tooltip(
                  message: '${name(i)}: ${formatter.money(value)}',
                  triggerMode: TooltipTriggerMode.tap,
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: FractionallySizedBox(
                      widthFactor: 0.6,
                      heightFactor: (value.toDouble() / top).clamp(0.0, 1.0),
                      alignment: Alignment.bottomCenter,
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints.expand(width: 24),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: tokens.partial,
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(4),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );

    return Directionality(
      // rtl: physical a chart's time axis runs left to right in every language
      textDirection: TextDirection.ltr,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: _height,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 44,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      for (var l = lines; l >= 0; l--)
                        // Centred on its line, which is a pixel tall.
                        SizedBox(
                          height: 1,
                          child: OverflowBox(
                            maxHeight: 20,
                            alignment: AlignmentDirectional.centerEnd,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: LtrText(money(step * l), style: axis),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: InSpacing.sm),
                Expanded(child: plot),
              ],
            ),
          ),
          const SizedBox(height: InSpacing.xs),
          ExcludeSemantics(
            child: Padding(
              padding: const EdgeInsetsDirectional.only(
                start: 44 + InSpacing.sm,
              ),
              child: Row(
                children: [
                  for (var i = 0; i < values.length; i += _labelEvery)
                    Expanded(
                      flex: math.min(_labelEvery, values.length - i),
                      child: Text(
                        i == 0
                            ? context.tr('now')
                            : formatter.dateShort(_weekStart(i).toIso()),
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.fade,
                        style: axis,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The first day of the week column [i] (from 1) stands for.
  Date _weekStart(int i) => outlook.from.addDays((i - 1) * 7);

  String _week(int i) {
    final end = _weekStart(i).addDays(6);
    final last = end.compareTo(outlook.until) > 0 ? outlook.until : end;
    return '${formatter.date(_weekStart(i).toIso())} – '
        '${formatter.date(last.toIso())}';
  }

  /// A round step that takes [max] in at most four.
  @visibleForTesting
  static double axisStep(double max) {
    if (max <= 0) return 1;
    final magnitude = math.pow(10, (math.log(max / 4) / math.ln10).floor());
    for (final m in const [1, 2, 2.5, 5, 10]) {
      final step = m * magnitude.toDouble();
      if (step * 4 >= max) return step;
    }
    return max;
  }
}
