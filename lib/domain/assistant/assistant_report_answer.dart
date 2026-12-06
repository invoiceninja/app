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
    this.peopleAsGroups = false,
  });

  static const String kKind = 'report';

  final String companyId;

  /// The report's identifier, as its page and a saved view name it.
  final String report;

  /// "Invoices", and "Amount by Client · This Year · Acme".
  final String title;
  final String subtitle;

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

  /// The groups are the company's own people: their names stay on screen.
  final bool peopleAsGroups;

  /// A figure in words, in the currency given or its own; and as an axis has
  /// room for.
  final String Function(Decimal value, {String? currencyId}) text;
  final String Function(double value) axisText;

  /// How the full report opens, and what Save this view saves.
  final AssistantReportView view;

  /// The user saved it from here.
  bool saved = false;

  bool get hasPrevious => lines.any((l) => l.previous != null);

  @override
  String get kind => kKind;

  // With no rows it still says which report found none, and opens it.
  @override
  bool get isEmpty => false;

  static const int _kModelRows = 12;

  @override
  List<Map<String, Object?>> get modelRows {
    if (peopleAsGroups) return const [];
    final skip = overTime && lines.length > _kModelRows
        ? lines.length - _kModelRows
        : 0;
    return [
      for (final line in lines.skip(skip).take(_kModelRows))
        {
          'group': line.isOther ? 'Other: ${line.label}' : line.label,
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
      if (peopleAsGroups)
        'It is grouped by person, and their names are only on the user\'s '
            'screen.',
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
