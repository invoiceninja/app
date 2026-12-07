import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/services.dart';
import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_report_answer.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/charts/bar_list.dart';
import 'package:admin/ui/core/charts/chart_chrome.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/features/assistant/answers/assistant_answer_view.dart';
import 'package:admin/ui/features/assistant/assistant_reply.dart';
import 'package:admin/ui/features/dashboard/helpers/totals_math.dart';
import 'package:admin/ui/features/dashboard/widgets/delta_chip.dart';
import 'package:admin/ui/features/reports/view_models/reports_view_model.dart';
import 'package:admin/ui/features/reports/views/reports_gallery_screen.dart';
import 'package:admin/ui/features/reports/widgets/charts/report_series_plot.dart';
import 'package:admin/ui/features/reports/widgets/report_views.dart';

/// How a report is drawn, copied and read aloud.
final AssistantAnswerSpec kAssistantReportSpec = AssistantAnswerSpec(
  build: (context, answer, scope) => AssistantReportCard(
    answer: answer as AssistantReportAnswer,
    onOpen: scope.onOpenLink,
    expanded: scope.expanded,
    onExpand: scope.onExpand,
  ),
  copyText: (l10n, answer, _) {
    final report = answer as AssistantReportAnswer;
    return [
      _heading(report),
      for (final line in report.lines)
        '${line.label}: ${report.text(line.value)}',
      if (_totalText(report) case final total?)
        '${l10n.lookup('total')}: $total',
    ].join('\n');
  },
  announce: (l10n, answer, _) {
    final report = answer as AssistantReportAnswer;
    return l10n.lookup('assistant_report_heard', {
      'report': _heading(report),
      'total': _totalText(report) ?? l10n.lookup('no_records_found'),
    });
  },
);

String _heading(AssistantReportAnswer report) =>
    '${report.title}, ${report.heading}';

/// What it comes to, in every currency it is in; null where nothing was found.
String? _totalText(AssistantReportAnswer report) {
  final total = report.total;
  if (report.rowCount == 0 || total == null) return null;
  return [
    report.text(total),
    for (final e in report.otherTotals.entries)
      report.text(e.value, currencyId: e.key),
  ].join(', ');
}

/// The groups shown before Show all.
const int _kShown = 5;

/// A report small enough for the chat: what it comes to, its chart, its
/// largest groups, and the way to the rest of it.
class AssistantReportCard extends StatefulWidget {
  const AssistantReportCard({
    super.key,
    required this.answer,
    this.onOpen,
    this.expanded = false,
    this.onExpand,
  });

  final AssistantReportAnswer answer;

  /// Null where nothing can be opened.
  final void Function(AssistantLink link)? onOpen;

  /// Shown in full, as the reply remembers it, and how it is told.
  final bool expanded;
  final VoidCallback? onExpand;

  @override
  State<AssistantReportCard> createState() => _AssistantReportCardState();
}

class _AssistantReportCardState extends State<AssistantReportCard> {
  late bool _all = widget.expanded;

  AssistantReportAnswer get _report => widget.answer;

  void _showAll() {
    widget.onExpand?.call();
    setState(() => _all = true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final pad = InSpacing.lg(context);
    final found = _report.rowCount > 0;
    final hidden = _report.overTime
        ? _report.lines.isNotEmpty
        : assistantRowsShown(_report.lines.length, _kShown) <
              _report.lines.length;
    return Material(
      color: theme.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(InRadii.r2),
        side: BorderSide(color: theme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(pad, pad, pad, 0),
            child: _Heading(report: _report),
          ),
          Padding(
            padding: EdgeInsets.all(pad),
            child: !found
                ? Text(
                    context.tr('no_records_found'),
                    style: TextStyle(color: theme.ink2),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _Total(report: _report),
                      if (_hasShape) ...[
                        SizedBox(height: InSpacing.md(context)),
                        _report.overTime ? _Trend(report: _report) : _ranking(),
                      ],
                    ],
                  ),
          ),
          if (found && hidden) ...[
            if (!_all) ...[
              Divider(height: 1, thickness: 1, color: theme.border),
              AssistantShowAllRow(count: _report.lines.length, onTap: _showAll),
            ] else if (_report.overTime)
              Padding(
                padding: EdgeInsetsDirectional.fromSTEB(pad, 0, pad, pad),
                child: _Figures(report: _report),
              ),
          ],
          Divider(height: 1, thickness: 1, color: theme.border),
          _Actions(report: _report, onOpen: widget.onOpen),
        ],
      ),
    );
  }

  /// Anything to draw: marks that aren't every one of them zero.
  bool get _hasShape => _report.lines.any(
    (l) =>
        l.value != Decimal.zero || (l.previous ?? Decimal.zero) != Decimal.zero,
  );

  Widget _ranking() {
    final lines = _all
        ? _report.lines
        : _report.lines
              .take(assistantRowsShown(_report.lines.length, _kShown))
              .toList();
    final longest = lines.fold(
      Decimal.zero,
      (best, l) => l.value.abs() > best ? l.value.abs() : best,
    );
    return BarList(
      stacked: true,
      items: [
        for (final line in lines)
          BarListItem(
            label: line.label,
            valueText: _report.text(line.value),
            fraction: longest == Decimal.zero
                ? 0
                : (line.value.abs() / longest).toDouble(),
            muted: line.isOther,
          ),
      ],
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading({required this.report});

  final AssistantReportAnswer report;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.bar_chart_outlined, size: 18, color: theme.accentInk),
        const SizedBox(width: InSpacing.sm + 2),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                report.title,
                style: TextStyle(
                  color: theme.ink,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                report.heading,
                style: TextStyle(color: theme.ink2, fontSize: 12.5),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// What it comes to, how that moved, and what it is besides in other
/// currencies.
class _Total extends StatelessWidget {
  const _Total({required this.report});

  final AssistantReportAnswer report;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final total = report.total;
    final previous = report.previousTotal;
    final quiet = TextStyle(color: theme.ink2, fontSize: 12.5);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(context.tr('total'), style: quiet),
        Wrap(
          spacing: InSpacing.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            LtrText(
              total == null ? '—' : report.text(total),
              style: report.unit == AssistantReportUnit.money
                  ? moneyTextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w500,
                      letterSpacing: -0.4,
                      color: theme.ink,
                    )
                  : TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w500,
                      letterSpacing: -0.4,
                      color: theme.ink,
                    ),
            ),
            if (previous != null)
              DeltaChip(
                percent: percentDelta(total, previous),
                goodDirection: report.lowerIsBetter
                    ? GoodDirection.down
                    : GoodDirection.up,
              ),
          ],
        ),
        if (previous != null)
          Text(
            [
              context.tr('previous_period'),
              report.text(previous),
              if (report.comparison.isNotEmpty) report.comparison,
            ].join(' · '),
            style: quiet,
          ),
        if (report.beforeRefunds)
          Text(context.tr('assistant_report_before_refunds'), style: quiet),
        if (report.comparisonMissing)
          Text(context.tr('assistant_report_no_comparison'), style: quiet),
        if (report.otherTotals.isNotEmpty)
          Text(
            context.tr('assistant_report_also', {
              'amounts': [
                for (final e in report.otherTotals.entries)
                  report.text(e.value, currencyId: e.key),
              ].join(', '),
            }),
            style: TextStyle(color: theme.ink2, fontSize: 12.5),
          ),
      ],
    );
  }
}

/// The report's own chart of a measure over time, read and not drilled into.
class _Trend extends StatelessWidget {
  const _Trend({required this.report});

  final AssistantReportAnswer report;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final lines = report.lines;
    final scaler = MediaQuery.textScalerOf(context);
    final plot = ReportSeriesPlot(
      labels: [for (final l in lines) l.label],
      axisLabels: [for (final l in lines) l.axisLabel],
      series: [
        ReportPlotSeries(
          name: report.measure,
          color: theme.series.first,
          values: [for (final l in lines) l.value.toDouble()],
        ),
        if (report.hasPrevious)
          ReportPlotSeries(
            name: context.tr('previous_period'),
            color: theme.ink4,
            values: [for (final l in lines) l.previous?.toDouble() ?? 0],
            context: true,
          ),
      ],
      style: lines.length <= 24
          ? ReportTimeChartStyle.columns
          : ReportTimeChartStyle.line,
      axisText: report.axisText,
      valueText: (v) => report.text(Decimal.parse(v.toStringAsFixed(2))),
      wholeNumbers: report.unit == AssistantReportUnit.count,
      semanticsLabel: report.heading,
      // The axis takes its room out of the plot's, more at a large text size.
      height: 140 + scaler.scale(20) - 20,
    );
    if (!report.hasPrevious) return plot;
    // Two series, so a legend.
    Widget entry(Color color, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ChartSwatch(color: color),
        const SizedBox(width: 6),
        Flexible(
          child: Text(text, style: TextStyle(fontSize: 12, color: theme.ink2)),
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: InSpacing.lg(context),
          runSpacing: 4,
          children: [
            entry(theme.series.first, report.measure),
            entry(theme.ink4, context.tr('previous_period')),
          ],
        ),
        const SizedBox(height: InSpacing.sm),
        plot,
      ],
    );
  }
}

/// A trend's figures, which its chart only draws.
class _Figures extends StatelessWidget {
  const _Figures({required this.report});

  final AssistantReportAnswer report;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return Column(
      children: [
        for (final line in report.lines)
          MergeSemantics(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      line.label,
                      style: TextStyle(fontSize: 13, color: theme.ink2),
                    ),
                  ),
                  const SizedBox(width: InSpacing.sm),
                  LtrText(
                    report.text(line.value),
                    style: moneyTextStyle(fontSize: 13, color: theme.ink),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _Actions extends StatefulWidget {
  const _Actions({required this.report, required this.onOpen});

  final AssistantReportAnswer report;
  final void Function(AssistantLink link)? onOpen;

  @override
  State<_Actions> createState() => _ActionsState();
}

class _ActionsState extends State<_Actions> {
  Future<void> _save() async {
    final report = widget.report;
    final views = context.read<Services>().savedViews;
    final name = await askReportViewName(context);
    if (name == null) return;
    await views.createReportView(
      companyId: report.companyId,
      name: name,
      reportIdentifier: report.report,
      state: report.view.state,
    );
    report.saved = true;
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final report = widget.report;
    final open = widget.onOpen;
    final style = TextButton.styleFrom(
      minimumSize: Size(64, Env.isTouchPrimary ? InSizes.touchTarget : 36),
      padding: const EdgeInsets.symmetric(horizontal: InSpacing.sm),
    );
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: InSpacing.lg(context) - InSpacing.sm,
        vertical: InSpacing.xs,
      ),
      // Side by side, or one under the other at a large text size.
      child: Wrap(
        children: [
          TextButton.icon(
            style: style,
            onPressed: open == null
                ? null
                : () => open(
                    AssistantLink(
                      title: report.title,
                      route: reportRoutePath(report.report),
                      report: report.view,
                    ),
                  ),
            icon: const Icon(Icons.open_in_full, size: 16),
            label: Text(context.tr('assistant_report_open')),
          ),
          if (report.rowCount > 0)
            Semantics(
              liveRegion: report.saved,
              child: TextButton.icon(
                style: style,
                onPressed: report.saved ? null : _save,
                icon: Icon(
                  report.saved ? Icons.check : Icons.bookmark_add_outlined,
                  size: 16,
                ),
                label: Text(
                  context.tr(
                    report.saved ? 'view_saved' : 'assistant_report_save',
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
