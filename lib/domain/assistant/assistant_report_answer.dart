import 'package:decimal/decimal.dart';

import 'package:admin/domain/assistant/assistant_answer.dart';

/// What a report's figures are in, as the model is told.
enum AssistantReportUnit { money, hours, number, count }

/// One group of a report, or one of its rows, and its figure.
class AssistantReportLine {
  const AssistantReportLine(
    this.label,
    this.value, {
    this.axisLabel = '',
    this.previous,
    this.isOther = false,
    this.staysOnScreen = false,
  });

  final String label;
  final Decimal value;

  /// [label] short enough for a chart's axis; a period's only.
  final String axisLabel;

  /// The same of the period before; null where nothing is compared or there
  /// was no such period.
  final Decimal? previous;

  /// What the groups past the first few come to together.
  final bool isOther;

  /// [label] may be a person's name (a client without a name of its own goes
  /// by its contact's), so the model isn't told it.
  final bool staysOnScreen;

  AssistantReportLine onScreenOnly() => AssistantReportLine(
    label,
    value,
    axisLabel: axisLabel,
    previous: previous,
    isOther: isOther,
    staysOnScreen: true,
  );
}

/// A report the app ran (`build_report`): its figures from the report engine,
/// its chart, and how the full report opens on the same thing.
class AssistantReportAnswer extends AssistantAnswer {
  AssistantReportAnswer({
    required this.companyId,
    required this.report,
    required this.title,
    required this.subtitle,
    required this.measure,
    required this.unit,
    required this.currencyId,
    required this.lines,
    required this.overTime,
    required this.rowCount,
    required this.total,
    required this.text,
    required this.axisText,
    required this.view,
    this.previousTotal,
    this.comparison = '',
    this.lowerIsBetter = false,
    this.otherTotals = const {},
    this.namesStayOnScreen = false,
    this.clientName = '',
    this.modelClientName = '',
    this.beforeRefunds = false,
    this.comparisonMissing = false,
  });

  static const String kKind = 'report';

  final String companyId;

  /// The report's identifier, as its page and a saved view name it.
  final String report;

  /// "Invoices", and "Amount by Client · This Year".
  final String title;
  final String subtitle;

  /// The one client it is of, as the app names it and as the model may hear
  /// it: the client's own name, never a contact's.
  final String clientName;
  final String modelClientName;

  /// "Amount by Client · This Year · Acme".
  String get heading =>
      [subtitle, clientName].where((s) => s.isNotEmpty).join(' · ');

  /// What is added up ("Amount"), in what, and in which currency: '' for
  /// figures that are no money.
  final String measure;
  final AssistantReportUnit unit;
  final String currencyId;

  /// The largest first, or the oldest first where they are [overTime].
  final List<AssistantReportLine> lines;

  /// [lines] are periods, every one in between included.
  final bool overTime;

  final int rowCount;

  /// Null where there is nothing to add up.
  final Decimal? total;

  /// What the period before came to, where it was compared, and which it was,
  /// in dates.
  final Decimal? previousTotal;
  final String comparison;

  /// Less of it is good news: money spent, money still owed.
  final bool lowerIsBetter;

  /// By currency, what the report came to in the others.
  final Map<String, Decimal> otherTotals;

  /// What names its lines is the company's own people, a bank account, or
  /// whatever was typed on a row: it stays on screen, all of it.
  final bool namesStayOnScreen;

  /// Payments as they came in: what was refunded since is still counted.
  final bool beforeRefunds;

  /// The period before was asked for and couldn't be had.
  final bool comparisonMissing;

  /// A figure in words, in the currency given or its own; and as an axis has
  /// room for.
  final String Function(Decimal value, {String? currencyId}) text;
  final String Function(double value) axisText;

  /// How the full report opens, and what Save this view saves.
  final AssistantReportView view;

  /// The user saved it from here.
  bool saved = false;

  AssistantReportAnswer withLines(List<AssistantReportLine> lines) =>
      AssistantReportAnswer(
        companyId: companyId,
        report: report,
        title: title,
        subtitle: subtitle,
        measure: measure,
        unit: unit,
        currencyId: currencyId,
        lines: lines,
        overTime: overTime,
        rowCount: rowCount,
        total: total,
        text: text,
        axisText: axisText,
        view: view,
        previousTotal: previousTotal,
        comparison: comparison,
        lowerIsBetter: lowerIsBetter,
        otherTotals: otherTotals,
        namesStayOnScreen: namesStayOnScreen,
        clientName: clientName,
        modelClientName: modelClientName,
        beforeRefunds: beforeRefunds,
        comparisonMissing: comparisonMissing,
      );

  bool get hasPrevious => lines.any((l) => l.previous != null);

  @override
  String get kind => kKind;

  // With no rows it still says which report found none, and opens it.
  @override
  bool get isEmpty => false;

  static const int _kModelRows = 12;

  @override
  List<Map<String, Object?>> get modelRows {
    if (namesStayOnScreen) return const [];
    final skip = overTime && lines.length > _kModelRows
        ? lines.length - _kModelRows
        : 0;
    return [
      for (final line in lines.skip(skip).take(_kModelRows))
        {
          'group': line.isOther
              ? 'Other: ${line.label}'
              : line.staysOnScreen
              ? '(a name only on the user\'s screen)'
              : line.label,
          'total': _figure(line.value),
          if (line.previous case final previous?)
            'previous_total': _figure(previous),
        },
    ];
  }

  @override
  Map<String, Object?> get modelMeta => {
    'report': title,
    'showing': subtitle,
    if (modelClientName.isNotEmpty) 'client': modelClientName,
    'measure': measure,
    'unit': unit.name,
    if (currencyId.isNotEmpty) 'currency_id': currencyId,
    if (total case final total?) 'report_total': _figure(total),
    if (previousTotal case final previous?)
      'previous_report_total': _figure(previous),
    'rows_counted': rowCount,
    if (otherTotals.isNotEmpty)
      'other_currencies': [
        for (final e in otherTotals.entries)
          '${_figure(e.value)} in currency_id ${e.key}',
      ].join('; '),
    'note': ?_note,
  };

  String? get _note {
    final note = [
      if (rowCount == 0) 'Nothing was found for that period and filter.',
      if (overTime && lines.length > _kModelRows)
        'You were given the last $_kModelRows of ${lines.length} periods.',
      if (namesStayOnScreen)
        'What each figure is for is only on the user\'s screen.',
      if (beforeRefunds)
        'These are the payments received, before refunds: say so.',
      if (comparisonMissing)
        'There was no period before to compare it with: say so.',
    ].join(' ');
    return note.isEmpty ? null : note;
  }

  String _figure(Decimal value) => switch (unit) {
    AssistantReportUnit.hours => (value / Decimal.fromInt(3600)).toDecimal(
      scaleOnInfinitePrecision: 2,
    ),
    _ => value,
  }.round(scale: 2).toString();
}
