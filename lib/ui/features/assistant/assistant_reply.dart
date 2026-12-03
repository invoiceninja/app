import 'package:decimal/decimal.dart';
import 'package:flutter/gestures.dart';
import 'package:intl/intl.dart' as intl show Bidi, TextDirection;
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/ui/core/widgets/app_selection_area.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/app/env.dart';
import 'package:admin/domain/assistant/assistant_markup.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/assistant/assistant_motion.dart';
import 'package:admin/ui/features/assistant/assistant_view_model.dart';
import 'package:admin/ui/features/dashboard/widgets/dashboard_record_row.dart';
import 'package:admin/utils/formatting.dart';

/// Opens a record: `('invoices', id)`.
typedef AssistantOpenRecord = void Function(String entityPath, String id);

const _entityPaths = {
  'invoice': 'invoices',
  'client': 'clients',
  'payment': 'payments',
  'product': 'products',
};

/// One reply: its tool rows, its text with record chips, result rows and
/// amounts, and the notice when it ended without an answer.
class AssistantReplyView extends StatelessWidget {
  const AssistantReplyView({
    super.key,
    required this.reply,
    required this.results,
    required this.labels,
    required this.formatter,
    required this.onOpenRecord,
    this.onContinue,
    this.onCopy,
    this.onReport,
    this.cardBuilder,
    this.onRetry,
  });

  /// Tries the message again after a reply that failed (connection, busy).
  final VoidCallback? onRetry;

  final AssistantReplyItem reply;
  final AssistantProjection? Function(String ref) results;

  /// A record's label by id, from the rows read in this conversation.
  final String? Function(String type, String id) labels;
  final Formatter? formatter;
  final AssistantOpenRecord onOpenRecord;
  final VoidCallback? onContinue;
  final VoidCallback? onCopy;
  final VoidCallback? onReport;

  /// Draws a change this reply proposed (`AssistantWriteCardView`).
  final Widget Function(AssistantWriteCard card)? cardBuilder;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final text = reply.text.toString();
    final done = !reply.streaming && text.trim().isNotEmpty;
    final children = <Widget>[
      if (reply.tools.isNotEmpty)
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [for (final tool in reply.tools) _ToolRowView(tool: tool)],
        ),
      ..._body(context, text),
      if (cardBuilder != null)
        for (final card in reply.writes) cardBuilder!(card),
      // Thinking, or between a lookup and the words: the dots say it is
      // still going.
      if (reply.streaming && text.isEmpty)
        Semantics(
          liveRegion: true,
          label: context.tr('assistant_working'),
          child: const Align(
            alignment: AlignmentDirectional.centerStart,
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 6),
              child: AssistantTypingDots(),
            ),
          ),
        ),
      if (reply.notice != null)
        _NoticeView(
          notice: reply.notice!,
          onContinue: onContinue,
          onRetry: onRetry,
          resetsAt: reply.resetsAt,
          military: formatter?.settings.enableMilitaryTime ?? false,
        ),
      if (done && (onCopy != null || onReport != null))
        Row(
          children: [
            if (onCopy != null)
              TextButton(
                style: TextButton.styleFrom(foregroundColor: theme.ink3),
                onPressed: onCopy,
                child: Text(context.tr('copy')),
              ),
            if (onReport != null)
              TextButton(
                style: TextButton.styleFrom(foregroundColor: theme.ink3),
                onPressed: onReport,
                child: Text(context.tr('report')),
              ),
          ],
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, child) in children.indexed) ...[
          if (i > 0) const SizedBox(height: InSpacing.sm),
          child,
        ],
      ],
    );
  }

  /// The text, split at each result set so its rows sit where the model put
  /// the `[[results:]]` token.
  List<Widget> _body(BuildContext context, String text) {
    final out = <Widget>[];
    final spans = <AssistantSpan>[];
    void flush({bool caret = false}) {
      if (spans.isEmpty) return;
      // Selectable, as every record's text is (AppSelectionArea, CLAUDE.md
      // § Detail screens): part of an answer can be copied.
      out.add(
        AppSelectionArea(
          child: _ReplyText(
            caret: caret,
            spans: [...spans],
            labels: labels,
            formatter: formatter,
            onOpenRecord: onOpenRecord,
          ),
        ),
      );
      spans.clear();
    }

    for (final span in _trimmedAroundResults(parseAssistantMarkup(text))) {
      if (span is AssistantResultsSpan) {
        flush();
        final projection = results(span.ref);
        if (projection != null) {
          out.add(
            AssistantResultRows(
              projection: projection,
              formatter: formatter,
              onOpenRecord: onOpenRecord,
              expanded: reply.expandedResults.contains(projection.ref),
              onExpand: () => reply.expandedResults.add(projection.ref),
            ),
          );
        }
      } else {
        spans.add(span);
      }
    }
    // The words still arriving end in a caret (static: it says "more
    // coming" without blinking at the reader).
    flush(caret: reply.streaming);
    // On touch the records are chips a finger can hit, under the text.
    if (Env.isTouchPrimary) {
      final records = <(String, String)>{
        for (final span in parseAssistantMarkup(text))
          if (span case AssistantRecordSpan(
            :final type,
            :final id,
          ) when _entityPaths.containsKey(type))
            (type, id),
      };
      if (records.isNotEmpty) {
        out.add(
          Wrap(
            spacing: InSpacing.sm,
            runSpacing: InSpacing.sm / 2,
            children: [
              for (final (type, id) in records)
                ActionChip(
                  label: LtrText(labels(type, id) ?? context.tr(type)),
                  onPressed: () => onOpenRecord(_entityPaths[type]!, id),
                ),
            ],
          ),
        );
      }
    }
    return out;
  }
}

/// The direction a message reads in, from its own text (the share of
/// right-to-left words decides), whatever the app's locale.
TextDirection assistantTextDirection(String text) =>
    intl.Bidi.estimateDirectionOfText(text) == intl.TextDirection.RTL
    ? TextDirection.rtl
    : TextDirection.ltr;

/// The text next to a result set loses the spaces that joined it to the
/// token, which would otherwise indent the paragraph after the rows.
List<AssistantSpan> _trimmedAroundResults(List<AssistantSpan> spans) => [
  for (final (i, span) in spans.indexed)
    if (span is AssistantTextSpan)
      AssistantTextSpan(
        _trimEdges(
          span.text,
          start: i > 0 && spans[i - 1] is AssistantResultsSpan,
          end: i < spans.length - 1 && spans[i + 1] is AssistantResultsSpan,
        ),
      )
    else
      span,
];

String _trimEdges(String text, {required bool start, required bool end}) {
  var out = text;
  if (start) out = out.trimLeft();
  if (end) out = out.trimRight();
  return out;
}

class _ReplyText extends StatefulWidget {
  const _ReplyText({
    required this.spans,
    required this.labels,
    required this.formatter,
    required this.onOpenRecord,
    this.caret = false,
  });

  /// The words are still arriving: they end in a caret.
  final bool caret;
  final List<AssistantSpan> spans;
  final String? Function(String type, String id) labels;
  final Formatter? formatter;
  final AssistantOpenRecord onOpenRecord;

  @override
  State<_ReplyText> createState() => _ReplyTextState();
}

class _ReplyTextState extends State<_ReplyText> {
  /// One recognizer per linked record, kept across the rebuilds a streaming
  /// reply makes and disposed with the text.
  final Map<String, TapGestureRecognizer> _taps = {};

  @override
  void dispose() {
    for (final tap in _taps.values) {
      tap.dispose();
    }
    super.dispose();
  }

  TapGestureRecognizer _tap(String path, String id) =>
      _taps.putIfAbsent('$path/$id', () => TapGestureRecognizer())
        ..onTap = () => widget.onOpenRecord(path, id);

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final base = TextStyle(color: theme.ink, height: 1.45, fontSize: 14);
    return Text.rich(
      textDirection: assistantTextDirection(
        widget.spans.whereType<AssistantTextSpan>().map((s) => s.text).join(),
      ),
      TextSpan(
        style: base,
        children: [
          for (final span in widget.spans) _inline(context, span, base),
          if (widget.caret)
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: ExcludeSemantics(
                child: Container(
                  width: 2,
                  height: 16,
                  margin: const EdgeInsetsDirectional.only(start: 2),
                  color: theme.accent,
                ),
              ),
            ),
        ],
      ),
    );
  }

  InlineSpan _inline(BuildContext context, AssistantSpan span, TextStyle base) {
    final theme = context.inTheme;
    switch (span) {
      case AssistantTextSpan(:final text):
        return TextSpan(children: _boldRuns(text));
      case AssistantRecordSpan(:final type, :final id):
        final path = _entityPaths[type];
        final label = widget.labels(type, id) ?? context.tr(type);
        return TextSpan(
          // Isolated: a record's number reads left to right in every locale.
          text: '\u2066$label\u2069',
          // On touch an inline link can't be hit by a finger: the records
          // are chips under the reply, and the name here reads as text — a
          // link the paint promises and the hit test refuses is worse.
          style: Env.isTouchPrimary || path == null
              ? const TextStyle(fontWeight: FontWeight.w500)
              : TextStyle(
                  color: theme.accentInk,
                  fontWeight: FontWeight.w500,
                  decoration: TextDecoration.underline,
                  decorationColor: theme.accentInk.withValues(alpha: 0.4),
                ),
          recognizer: path == null || Env.isTouchPrimary
              ? null
              : _tap(path, id),
        );
      case AssistantMoneySpan(:final amount, :final currencyId):
        final value = Decimal.tryParse(amount);
        final shown = value == null
            ? amount
            : widget.formatter?.money(value, currencyId: currencyId) ?? amount;
        return TextSpan(
          text: '\u2066$shown\u2069',
          style: const TextStyle(fontWeight: FontWeight.w600),
        );
      case AssistantDateSpan(:final iso):
        return TextSpan(
          text: '\u2066${widget.formatter?.date(iso) ?? iso}\u2069',
        );
      case AssistantResultsSpan():
        return const TextSpan();
    }
  }

  /// `**bold**` runs; everything else is plain text (no images, no HTML).
  static List<TextSpan> _boldRuns(String raw) {
    // A list the model writes with `- ` or `* ` reads as bullets.
    final text = raw.replaceAllMapped(
      RegExp(r'(^|\n)[ \t]*[-*] '),
      (m) => '${m[1]}\u2022 ',
    );
    // `code` (a product key, an invoice number) in the mono face; inside
    // it nothing else is read. An unpaired backtick stays as typed.
    final code = text.split('`');
    return [
      for (final (i, piece) in code.indexed)
        if (i.isOdd && i < code.length - 1)
          TextSpan(
            text: piece,
            style: const TextStyle(fontFamily: kMonoFontFamily, fontSize: 13),
          )
        else
          ..._bold(i.isOdd ? '`$piece' : piece),
    ];
  }

  static List<TextSpan> _bold(String text) {
    final parts = text.split('**');
    return [
      for (final (i, part) in parts.indexed)
        if (part.isNotEmpty)
          TextSpan(
            text: part,
            style: i.isOdd && i < parts.length - 1
                ? const TextStyle(fontWeight: FontWeight.w600)
                : null,
          ),
    ];
  }
}

/// A result set's rows: five, then all (at most a page), with the totals
/// only when the read was complete.
class AssistantResultRows extends StatefulWidget {
  const AssistantResultRows({
    super.key,
    required this.projection,
    required this.formatter,
    required this.onOpenRecord,
    this.expanded = false,
    this.onExpand,
  });

  /// Shown in full (Show all was tapped), as the reply remembers it.
  final bool expanded;

  /// Records Show all on the reply, so a rebuilt row stays expanded.
  final VoidCallback? onExpand;

  final AssistantProjection projection;
  final Formatter? formatter;
  final AssistantOpenRecord onOpenRecord;

  @override
  State<AssistantResultRows> createState() => _AssistantResultRowsState();
}

class _AssistantResultRowsState extends State<AssistantResultRows> {
  late bool _all = widget.expanded;

  @override
  Widget build(BuildContext context) {
    final p = widget.projection;
    final rows = [
      for (final r in p.rows) _rowFor(context, p.entity, r),
    ].whereType<Widget>().toList();
    if (rows.isEmpty) return const SizedBox.shrink();
    final shown = _all ? rows : rows.take(5).toList();
    final theme = context.inTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: theme.border),
            borderRadius: BorderRadius.circular(InRadii.r2),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(InRadii.r2),
            child: DashboardRecordRows(rows: shown),
          ),
        ),
        if (!_all && rows.length > 5)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              style: TextButton.styleFrom(foregroundColor: theme.accentInk),
              onPressed: () {
                widget.onExpand?.call();
                setState(() => _all = true);
              },
              child: Text(
                context.tr('assistant_show_all', {'count': '${rows.length}'}),
              ),
            ),
          ),
        // Per currency, the column the rows show — only for a complete read
        // whose totals count every row (never a figure that silently leaves
        // a cancelled or draft row out).
        if (p.complete && p.totalsCoverRows && p.rows.length > 1)
          for (final e in p.totals!.entries)
            if (e.value[_totalField(p.entity)] case final sum?)
              Padding(
                padding: const EdgeInsetsDirectional.only(
                  top: InSpacing.xs,
                  end: 12,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        context.tr(
                          p.entity == 'payments' ? 'total' : 'balance',
                        ),
                        style: TextStyle(color: theme.ink2, fontSize: 13),
                      ),
                    ),
                    LtrText(
                      _formatTotal(sum, e.key),
                      style: TextStyle(
                        color: theme.ink,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
        if (!p.complete)
          Padding(
            padding: const EdgeInsets.only(top: InSpacing.xs),
            child: Text(
              context.tr('assistant_partial_read', {
                'shown': '${p.rows.length}',
                'total': '${p.total}',
              }),
              style: TextStyle(color: theme.ink3, fontSize: 12.5),
            ),
          ),
      ],
    );
  }

  /// The totals field matching the column a row shows.
  static String _totalField(String entity) =>
      entity == 'payments' ? 'net' : 'balance';

  String _formatTotal(String sum, String currencyId) {
    final d = Decimal.tryParse(sum);
    if (d == null) return sum;
    return widget.formatter?.money(d, currencyId: currencyId) ?? d.toString();
  }

  Widget? _rowFor(BuildContext context, String entity, Map<String, Object?> r) {
    final f = widget.formatter;
    final id = r['id'];
    if (id is! String) return null;
    String money(Object? value) {
      final d = Decimal.tryParse('${value ?? ''}');
      if (d == null) return '';
      final currency = r['currency_id'];
      return f?.money(d, currencyId: currency == null ? null : '$currency') ??
          d.toString();
    }

    String date(Object? iso) =>
        iso is String && iso.isNotEmpty ? (f?.date(iso) ?? iso) : '';

    final path =
        _entityPaths[switch (entity) {
          'invoices' => 'invoice',
          'clients' => 'client',
          'payments' => 'payment',
          'products' => 'product',
          _ => '',
        }];
    if (path == null) return null;
    void open() => widget.onOpenRecord(path, id);

    return switch (entity) {
      'invoices' => DashboardRecordRow(
        number: '${r['number'] ?? ''}',
        client: '${r['client_name'] ?? ''}',
        lead: date(r['due_date'] ?? r['date']),
        amount: money(r['balance'] ?? r['amount']),
        onTap: open,
        compact: true,
      ),
      'clients' => DashboardRecordRow(
        number: '${r['number'] ?? ''}',
        client: '${r['name'] ?? ''}',
        lead: '',
        amount: money(r['balance']),
        onTap: open,
        compact: true,
      ),
      'payments' => DashboardRecordRow(
        number: '${r['number'] ?? ''}',
        client: '${r['client_name'] ?? ''}',
        lead: date(r['date']),
        amount: money(r['amount']),
        onTap: open,
        compact: true,
      ),
      'products' => DashboardRecordRow(
        number: '${r['product_key'] ?? ''}',
        client: '${r['notes'] ?? ''}',
        lead: '',
        amount: money(r['price']),
        onTap: open,
        compact: true,
      ),
      _ => null,
    };
  }
}

/// The tools whose "done" line counts rows, and so has a singular.
const _countedTools = {
  'find_invoices',
  'find_clients',
  'find_payments',
  'find_products',
};

class _ToolRowView extends StatelessWidget {
  const _ToolRowView({required this.tool});

  final AssistantToolRow tool;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final label = switch (tool.state) {
      AssistantToolState.running => context.tr('assistant_tool_${tool.name}'),
      AssistantToolState.done => context.tr(
        tool.count == 1 && _countedTools.contains(tool.name)
            ? 'assistant_tool_${tool.name}_done_one'
            : 'assistant_tool_${tool.name}_done',
        {'count': '${tool.count ?? 0}'},
      ),
      AssistantToolState.failed => context.tr('assistant_tool_failed'),
    };
    final icon = switch (tool.state) {
      AssistantToolState.running => SizedBox(
        width: 12,
        height: 12,
        child: CircularProgressIndicator(strokeWidth: 2, color: theme.accent),
      ),
      AssistantToolState.done => Icon(
        Icons.check_circle,
        size: 14,
        color: theme.paid,
      ),
      AssistantToolState.failed => Icon(
        Icons.error_outline,
        size: 14,
        color: theme.warning,
      ),
    };
    final fade = InMotion.of(context)(InMotion.fast);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(
            width: 16,
            child: Center(
              child: AnimatedSwitcher(
                duration: fade,
                child: KeyedSubtree(key: ValueKey(tool.state), child: icon),
              ),
            ),
          ),
          const SizedBox(width: InSpacing.sm),
          Flexible(
            child: Text(
              label,
              style: TextStyle(color: theme.ink3, fontSize: 12.5),
            ),
          ),
        ],
      ),
    );
  }
}

class _NoticeView extends StatelessWidget {
  const _NoticeView({
    required this.notice,
    this.onContinue,
    this.onRetry,
    this.resetsAt,
    this.military = false,
  });

  /// When a spent allowance resets, which the limit notice names.
  final DateTime? resetsAt;
  final bool military;

  final AssistantNotice notice;
  final VoidCallback? onContinue;
  final VoidCallback? onRetry;

  /// The limit notice with the local time the allowance resets: today's
  /// time, or tomorrow's.

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final quiet = notice == AssistantNotice.stopped;
    final message = assistantNoticeMessage(
      context,
      notice,
      resetsAt: resetsAt,
      military: military,
    );
    if (quiet) {
      return Text(message, style: TextStyle(color: theme.ink3, fontSize: 12.5));
    }
    return Container(
      padding: const EdgeInsets.all(InSpacing.sm + 2),
      decoration: BoxDecoration(
        color: theme.warningSoft,
        borderRadius: BorderRadius.circular(InRadii.r2),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 16, color: theme.warning),
          const SizedBox(width: InSpacing.sm),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: theme.ink, height: 1.4),
            ),
          ),
          if (notice == AssistantNotice.roundCap && onContinue != null) ...[
            const SizedBox(width: InSpacing.sm),
            TextButton(
              onPressed: onContinue,
              child: Text(context.tr('assistant_continue_button')),
            ),
          ],
          if (notice != AssistantNotice.roundCap && onRetry != null) ...[
            const SizedBox(width: InSpacing.sm),
            TextButton(onPressed: onRetry, child: Text(context.tr('retry'))),
          ],
        ],
      ),
    );
  }
}

/// The copy deck key for a notice.
/// What a notice says on screen, and to a screen reader: the limit names
/// the local time the allowance resets — today's, or tomorrow's.
String assistantNoticeMessage(
  BuildContext context,
  AssistantNotice notice, {
  DateTime? resetsAt,
  bool military = false,
}) {
  final at = resetsAt?.toLocal();
  if (notice == AssistantNotice.limit && at != null) {
    final now = DateTime.now();
    final time = formatTimeOfDay(at.hour, at.minute, military: military);
    final sameDay =
        at.year == now.year && at.month == now.month && at.day == now.day;
    return context.tr(
      sameDay ? 'assistant_limit_at' : 'assistant_limit_tomorrow',
      {'time': time},
    );
  }
  return context.tr(assistantNoticeKey(notice));
}

String assistantNoticeKey(AssistantNotice notice) => switch (notice) {
  AssistantNotice.roundCap => 'assistant_continue',
  AssistantNotice.stopped => 'assistant_stopped',
  AssistantNotice.interrupted => 'assistant_interrupted',
  AssistantNotice.refusal => 'assistant_refusal',
  AssistantNotice.tooLong => 'assistant_long',
  AssistantNotice.limit => 'assistant_limit',
  AssistantNotice.busy => 'assistant_busy',
  AssistantNotice.off => 'assistant_off',
  AssistantNotice.consentRequired => 'assistant_consent_title',
  AssistantNotice.planRequired => 'assistant_plan',
  AssistantNotice.updateApp => 'assistant_update_app',
  AssistantNotice.offline => 'assistant_offline',
  AssistantNotice.companySwitched => 'assistant_company_switched',
  AssistantNotice.toolsChanged => 'assistant_tools_changed',
  AssistantNotice.error => 'assistant_error',
};

/// A reply as plain text: records by their labels, amounts and dates as
/// they read on screen, result sets left out.
String assistantPlainText(
  String text, {
  required String? Function(String type, String id) labels,
  required Formatter? formatter,
  String Function(String type)? typeLabel,
}) {
  final out = StringBuffer();
  for (final span in parseAssistantMarkup(text)) {
    switch (span) {
      case AssistantTextSpan(:final text):
        out.write(text.replaceAll('**', '').replaceAll('`', ''));
      case AssistantRecordSpan(:final type, :final id):
        out.write(labels(type, id) ?? typeLabel?.call(type) ?? type);
      case AssistantMoneySpan(:final amount, :final currencyId):
        final value = Decimal.tryParse(amount);
        out.write(
          value == null
              ? amount
              : formatter?.money(value, currencyId: currencyId) ?? amount,
        );
      case AssistantDateSpan(:final iso):
        out.write(formatter?.date(iso) ?? iso);
      case AssistantResultsSpan():
        break;
    }
  }
  return out.toString().replaceAll(RegExp(r'[ \t]+\n'), '\n').trim();
}
