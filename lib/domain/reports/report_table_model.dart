import 'package:decimal/decimal.dart';

import 'package:admin/data/models/domain/report_preview.dart';
import 'package:admin/domain/reports/report_engine.dart';

/// One line of the report table, below its header and totals.
sealed class ReportTableLine {
  const ReportTableLine({required this.depth});

  /// How far the line is indented: 0 at the top level, one more for each
  /// group it sits inside.
  final int depth;
}

/// A group, with what it adds up to.
class ReportTableGroupLine extends ReportTableLine {
  const ReportTableGroupLine({
    required this.id,
    required this.labelKey,
    required this.isPeriod,
    required this.drillKey,
    required this.count,
    required this.totals,
    required this.expanded,
    required super.depth,
  });

  /// Identity of the line among its siblings — what the expanded set holds.
  final String id;

  /// The key to label the line by. A whole engine key at the top level; on
  /// a period line beneath a group, the period's own bucket start (see
  /// [isPeriod]), so the line reads "March 2026" and does not repeat its
  /// parent's name.
  final String labelKey;

  /// Whether [labelKey] is a bare period — a date bucket under a group that
  /// is not itself a date.
  final bool isPeriod;

  /// The engine key of the bucket this line *is*, when it is one — what a
  /// drill-down selects. Null on the parent line of a grouping split by
  /// period, which spans several buckets and is none of them.
  final String? drillKey;

  final int count;

  /// `{columnId: {currencyId: total}}`, as on [GroupTotals].
  final Map<String, Map<String, Decimal>> totals;
  final bool expanded;
}

/// A row of the report.
class ReportTableRowLine extends ReportTableLine {
  const ReportTableRowLine({
    required this.row,
    required super.depth,
    this.repeatsRecord = false,
  });

  final ReportRow row;

  /// Whether a line above this one, among the same rows (the table's, or
  /// one group's), is of the same record: a payment's second invoice, an
  /// invoice's second line. The record's own figures on it are repeats —
  /// counted once in every total — and the table draws them quietly.
  final bool repeatsRecord;
}

/// [columns] with the one named [figureId] third at the latest. A phone's
/// group lines lead with that figure, at the end edge, so further off it
/// would sit under another column's name.
List<ReportColumn> reportColumnsWithFigureNear(
  List<ReportColumn> columns,
  String figureId,
) {
  final at = columns.indexWhere((c) => c.identifier == figureId);
  if (at <= 2) return columns;
  return [...columns]
    ..removeAt(at)
    ..insert(2, columns[at]);
}

/// Under an opened client, the way to what is being billed: its uninvoiced
/// tasks, in the Tasks list, where they are picked and invoiced.
class ReportTableInvoiceLine extends ReportTableLine {
  const ReportTableInvoiceLine({
    required this.clientId,
    required this.client,
    required super.depth,
  });

  final String clientId;

  /// The client's name, as the group above has it.
  final String client;
}

/// A line per row of [rows], each marked when it repeats a record above it.
Iterable<ReportTableRowLine> _rowLines(List<ReportRow> rows, int depth) sync* {
  final seen = <String>{};
  for (final row in rows) {
    final id = row.recordId;
    yield ReportTableRowLine(
      row: row,
      depth: depth,
      repeatsRecord: id != null && id.isNotEmpty && !seen.add(id),
    );
  }
}

/// The id of the parent line that gathers a group's periods. Prefixed with
/// the ASCII record separator so it can never equal an engine key — a group
/// part followed by the unit separator and nothing *is* a real key, the
/// bucket of that group's undated rows.
String reportTableParentId(String groupPart) => '\u001E$groupPart';

/// The lines of the table for [view], with each group in [expanded] opened
/// in place.
///
/// * Not grouped: the rows.
/// * Grouped: a line per group, its rows beneath it when expanded.
/// * Grouped and split by period ([splitByPeriod]): a line per group
///   carrying the sum of its periods; expanded, a line per period; each of
///   those expanded, its rows.
///
/// The engine has already ordered everything — groups by the sort, a
/// group's periods chronologically and together, rows within a bucket by the
/// sort — so this only folds.
List<ReportTableLine> buildReportTableLines(
  ReportView view, {
  Set<String> expanded = const {},
  bool splitByPeriod = false,
  String? Function(GroupTotals group)? invoiceClientOf,
}) {
  if (view.groups.isEmpty) {
    return _rowLines(view.rows, 0).toList();
  }
  final out = <ReportTableLine>[];
  if (!splitByPeriod) {
    for (final group in view.groups) {
      final open = expanded.contains(group.key);
      out.add(
        ReportTableGroupLine(
          id: group.key,
          labelKey: group.key,
          isPeriod: false,
          drillKey: group.key,
          count: group.count,
          totals: group.numericTotals,
          expanded: open,
          depth: 0,
        ),
      );
      if (open) {
        if (invoiceClientOf?.call(group) case final clientId?) {
          out.add(
            ReportTableInvoiceLine(
              clientId: clientId,
              client: group.key,
              depth: 1,
            ),
          );
        }
        out.addAll(_rowLines(group.rows, 1));
      }
    }
    return out;
  }

  // Split by period: consecutive buckets share a group part.
  var i = 0;
  final groups = view.groups;
  while (i < groups.length) {
    final part = splitReportGroupKey(groups[i].key).$1;
    var j = i;
    while (j < groups.length && splitReportGroupKey(groups[j].key).$1 == part) {
      j++;
    }
    final periods = groups.sublist(i, j);
    final parentId = reportTableParentId(part);
    final parentOpen = expanded.contains(parentId);
    out.add(
      ReportTableGroupLine(
        id: parentId,
        labelKey: part,
        isPeriod: false,
        drillKey: null,
        count: periods.fold(0, (sum, g) => sum + g.count),
        totals: _mergeTotals(periods),
        expanded: parentOpen,
        depth: 0,
      ),
    );
    if (parentOpen) {
      for (final period in periods) {
        final open = expanded.contains(period.key);
        out.add(
          ReportTableGroupLine(
            id: period.key,
            labelKey: splitReportGroupKey(period.key).$2 ?? '',
            isPeriod: true,
            drillKey: period.key,
            count: period.count,
            totals: period.numericTotals,
            expanded: open,
            depth: 1,
          ),
        );
        if (open) {
          out.addAll(_rowLines(period.rows, 2));
        }
      }
    }
    i = j;
  }
  return out;
}

/// The per-currency totals of several buckets added together. Safe for a
/// column counted once per record too: a record's rows all share one date,
/// so it falls in exactly one of a group's periods — and where they would
/// not (the day each invoice of a payment was paid), the date is not
/// offered as a period (`ReportsViewModel.periodCandidates`).
Map<String, Map<String, Decimal>> _mergeTotals(List<GroupTotals> groups) {
  if (groups.length == 1) return groups.single.numericTotals;
  final out = <String, Map<String, Decimal>>{};
  for (final group in groups) {
    group.numericTotals.forEach((columnId, perCurrency) {
      final into = out[columnId] ??= {};
      perCurrency.forEach((currency, value) {
        into[currency] = (into[currency] ?? Decimal.zero) + value;
      });
    });
  }
  return out;
}
