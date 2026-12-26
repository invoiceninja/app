import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/data/models/domain/recurring_invoice_status.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_invoice_row.dart';
import 'package:admin/domain/assistant/assistant_markup.dart';
import 'package:admin/domain/assistant/assistant_quote_row.dart';
import 'package:admin/domain/assistant/assistant_recurring.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/domain/payment_status.dart';
import 'package:admin/domain/recurring_frequency.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/app_selection_area.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/features/assistant/answers/assistant_answer_view.dart';
import 'package:admin/ui/features/assistant/assistant_motion.dart';
import 'package:admin/ui/features/assistant/assistant_style.dart';
import 'package:admin/ui/features/assistant/assistant_view_model.dart';
import 'package:admin/ui/features/dashboard/helpers/when_text.dart';
import 'package:admin/ui/features/invoices/widgets/invoice_status_pill.dart';
import 'package:admin/ui/features/payments/widgets/payment_status_pill.dart';
import 'package:admin/ui/features/quotes/widgets/quote_status_pill.dart';
import 'package:admin/ui/features/recurring_invoices/widgets/recurring_invoice_status_pill.dart';
import 'package:admin/utils/formatting.dart';
import 'package:decimal/decimal.dart';
import 'package:flutter/gestures.dart';
import 'package:intl/intl.dart' as intl show Bidi, TextDirection;
import 'package:material_ui/material_ui.dart';
import 'package:admin/utils/number_label.dart';

/// Opens a record: `('invoices', id)`.
typedef AssistantOpenRecord = void Function(String entityPath, String id);

const _entityPaths = {
  'invoice': 'invoices',
  'quote': 'quotes',
  'recurring_invoice': 'recurring_invoices',
  'client': 'clients',
  'payment': 'payments',
  'product': 'products',
  'vendor': 'vendors',
  'expense': 'expenses',
  'project': 'projects',
  'task': 'tasks',
};

/// What a link reads for a record that nothing names — not the rows read,
/// not the device, not the model: "this invoice", never the bare type.
String assistantUnnamedRecord(BuildContext context, String type) =>
    context.tr('assistant_this_$type');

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
    this.onWhatCan,
    this.followUps,
    this.onOpenLink,
    this.onSay,
    this.busy = false,
    this.onNewChat,
    this.onExpand,
  });

  /// A list now shows all it has ([assistantHidesRows]).
  final VoidCallback? onExpand;

  /// Starts a new chat, the way on when this one is refused for good.
  final VoidCallback? onNewChat;

  /// Goes to a place in the app an answer links.
  final void Function(AssistantLink link)? onOpenLink;

  /// Sends what an answer offers as the user's own message; null when none
  /// can be sent.
  final void Function(String text)? onSay;

  /// See [AssistantAnswerScope.busy].
  final bool busy;

  /// Opens "What can the assistant do?", the way on from a refusal.
  final VoidCallback? onWhatCan;

  /// What to ask next, under the reply (`AssistantFollowUpChips`).
  final Widget? followUps;

  /// Tries the message again after a reply that failed (connection, busy).
  final VoidCallback? onRetry;

  final AssistantReplyItem reply;
  final AssistantProjection? Function(String ref) results;

  /// A record's label by id, as the app knows it; null when it doesn't.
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
    final text = reply.shownText;
    final answers = reply.unplacedAnswers;
    final done =
        !reply.streaming && (text.trim().isNotEmpty || answers.isNotEmpty);
    final children = <Widget>[
      if (reply.tools.isNotEmpty)
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [for (final tool in reply.tools) _ToolRowView(tool: tool)],
        ),
      ..._body(context, text),
      for (final p in answers) _answer(p),
      if (cardBuilder != null)
        for (final card in reply.writes) cardBuilder!(card),
      // Thinking, or between a lookup and the words: the dots say it is
      // still going. While a lookup runs, its own row does.
      if (reply.streaming &&
          text.isEmpty &&
          !reply.tools.any((t) => t.state == AssistantToolState.running))
        AssistantWaiting(heard: reply.waitsHeard),
      if (reply.notice != null)
        _NoticeView(
          notice: reply.notice!,
          onContinue: onContinue,
          onRetry: onRetry,
          onWhatCan: onWhatCan,
          onNewChat: onNewChat,
          resetsAt: reply.resetsAt,
          formatter: formatter,
        ),
      ?followUps,
      if (done && (onCopy != null || onReport != null))
        Row(
          children: [
            if (onCopy != null)
              _ReplyAction(
                icon: Icons.copy_outlined,
                tooltip: context.tr('assistant_copy_reply'),
                onPressed: onCopy,
              ),
            if (onReport != null)
              _ReplyAction(
                icon: Icons.outlined_flag,
                tooltip: context.tr('assistant_report_reply'),
                onPressed: onReport,
              ),
          ],
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, child) in children.indexed) ...[
          if (i > 0) const SizedBox(height: InSpacing.sm + 4),
          child,
        ],
      ],
    );
  }

  Widget _answer(AssistantProjection p) => AssistantAnswerView(
    answer: p.answer!,
    scope: AssistantAnswerScope(
      formatter: formatter,
      onOpenRecord: onOpenRecord,
      onOpenLink: onOpenLink,
      onSay: onSay,
      busy: busy,
      expanded: reply.expandedResults.contains(p.ref),
      onExpand: () => reply.expandedResults.add(p.ref),
    ),
  );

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
        if (projection?.answer case final answer?) {
          if (!answer.isEmpty) out.add(_answer(projection!));
        } else if (projection != null) {
          out.add(
            AssistantResultRows(
              projection: projection,
              formatter: formatter,
              onOpenRecord: onOpenRecord,
              onOpenLink: onOpenLink,
              expanded: reply.expandedResults.contains(projection.ref),
              onExpand: (all) {
                all
                    ? reply.expandedResults.add(projection.ref)
                    : reply.expandedResults.remove(projection.ref);
                onExpand?.call();
              },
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
      final records = <(String, String), String?>{
        for (final span in parseAssistantMarkup(text))
          if (span case AssistantRecordSpan(
            :final type,
            :final id,
            :final anchor,
          ) when _entityPaths.containsKey(type))
            (type, id): anchor,
      };
      if (records.isNotEmpty) records.removeWhere((r, _) => _listed(text, r));
      if (records.isNotEmpty) {
        out.add(
          Wrap(
            spacing: InSpacing.sm,
            runSpacing: InSpacing.sm / 2,
            children: [
              for (final MapEntry(key: (type, id), value: anchor)
                  in records.entries)
                ActionChip(
                  label: LtrText(
                    labels(type, id) ??
                        anchor ??
                        assistantUnnamedRecord(context, type),
                  ),
                  onPressed: () => onOpenRecord(_entityPaths[type]!, id),
                ),
            ],
          ),
        );
      }
    }
    return out;
  }

  /// Whether the rows above already show [record], or (a client) whose they
  /// are: a button for it would only say it again.
  bool _listed(String text, (String, String) record) {
    final (type, id) = record;
    bool inRows(AssistantProjection p) => p.rows
        .take(
          reply.expandedResults.contains(p.ref)
              ? p.rows.length
              : assistantRowsShown(p.rows.length, _kRowsShown),
        )
        .any(
          (r) =>
              r['id'] == id && p.entity == _entityPaths[type] ||
              r['client_id'] == id && type == 'client',
        );
    return [
      for (final span in parseAssistantMarkup(text))
        if (span is AssistantResultsSpan) ?results(span.ref),
      ...reply.unplacedAnswers,
    ].any((p) => p.answer?.records.contains((type: type, id: id)) ?? inRows(p));
  }
}

/// What can be done with a reply: an icon, quiet under the words, that lines
/// up with where they start.
class _ReplyAction extends StatelessWidget {
  const _ReplyAction({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  static const double _kGlyph = 16;

  @override
  Widget build(BuildContext context) {
    // A finger needs all of its target, so there the glyph starts it; under a
    // pointer the highlight around the glyph reaches into the margin.
    final touch = Env.isTouchPrimary;
    final extent = touch ? InSizes.touchTarget : 28.0;
    final start = touch ? 0.0 : (_kGlyph - extent) / 2;
    return Transform.translate(
      offset: Offset(
        Directionality.of(context) == TextDirection.rtl ? -start : start,
        0,
      ),
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon, size: _kGlyph),
        style: IconButton.styleFrom(
          foregroundColor: context.inTheme.ink3,
          alignment: touch
              ? AlignmentDirectional.centerStart
              : Alignment.center,
          fixedSize: Size.square(extent),
          minimumSize: Size.square(extent),
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.standard,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(InRadii.r1),
          ),
        ),
      ),
    );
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
    final base = TextStyle(color: theme.ink, height: 1.5, fontSize: 16);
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
      case AssistantRecordSpan(:final type, :final id, :final anchor):
        final path = _entityPaths[type];
        final label =
            widget.labels(type, id) ??
            anchor ??
            assistantUnnamedRecord(context, type);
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
            style: const TextStyle(fontFamily: kMonoFontFamily, fontSize: 15),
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
    this.onOpenLink,
    this.expanded = false,
    this.onExpand,
  });

  /// Goes to the app's own list of all of them.
  final void Function(AssistantLink link)? onOpenLink;

  /// Shown in full (Show all was tapped), as the reply remembers it.
  final bool expanded;

  /// Records Show all on the reply, so a rebuilt row stays expanded.
  final ValueChanged<bool>? onExpand;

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
    final today = Date.today();
    final rows = [
      for (final r in p.rows) _rowFor(context, p.entity, r, today),
    ].whereType<Widget>().toList();
    if (rows.isEmpty) return const SizedBox.shrink();
    final few = assistantRowsShown(rows.length, _kRowsShown);
    final shown = _all ? rows : rows.take(few).toList();
    final theme = context.inTheme;
    final rule = Divider(height: 1, thickness: 1, color: theme.border);
    final openAll = switch ((p.list, widget.onOpenLink)) {
      (final list?, final open?) when !p.complete => () => open(list),
      _ => null,
    };
    // Per currency, the column the rows show — only for a complete read whose
    // totals count every row (never a figure that silently leaves a cancelled
    // or draft row out).
    final totals = [
      if (p.complete &&
          p.totalsCoverRows &&
          rows.length == p.rows.length &&
          rows.length > 1)
        if (_totalField(p) case final field?)
          for (final e in p.totals!.entries)
            if (e.value[field] case final sum?)
              _total(context, field, _formatTotal(sum, e.key)),
    ];
    // One row is in no order.
    final oldest = rows.length > 1 && _oldestFirst(p, today);
    final headed = oldest || !p.complete || few < rows.length;
    return AssistantCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // In what order, and how much of it this is.
          if (headed)
            _ListHead(
              title: oldest
                  ? context.tr('assistant_oldest_first')
                  : context.tr(p.entity),
              // All of it needs no count.
              count: p.complete && shown.length == rows.length
                  ? ''
                  : context.tr('assistant_rows_of', {
                      'shown': p.first == 1
                          ? '${shown.length}'
                          // Isolated, so that it reads from low to high in
                          // every locale.
                          : '\u2066${p.first}–'
                                '${p.first + shown.length - 1}\u2069',
                      'total': '${p.complete ? rows.length : p.total}',
                    }),
            ),
          for (final (i, row) in shown.indexed) ...[
            if (i > 0 || headed) rule,
            row,
          ],
          for (final total in totals) ...[rule, total],
          if (few < rows.length || openAll != null) ...[
            rule,
            _ListFoot(
              more: rows.length - shown.length,
              onMore: few == rows.length
                  ? null
                  : () {
                      final all = !_all;
                      widget.onExpand?.call(all);
                      setState(() => _all = all);
                    },
              openAllLabel: context.tr('assistant_all_in', {
                'count': '${p.total}',
                'list': context.tr(p.entity),
              }),
              onOpenAll: openAll,
            ),
          ],
        ],
      ),
    );
  }

  /// Whether the rows are late invoices, the longest first.
  static bool _oldestFirst(AssistantProjection p, Date today) {
    if (p.entity != 'invoices') return false;
    final due = [
      for (final r in p.rows)
        if (AssistantInvoiceRow(r) case final i when i.isOverdue(today)) i.due,
    ].whereType<Date>().toList();
    if (due.length < p.rows.length || due.length < 2) return false;
    for (var i = 1; i < due.length; i++) {
      if (due[i].differenceInDays(due[i - 1]) < 0) return false;
    }
    return true;
  }

  Widget _total(BuildContext context, String field, String amount) {
    final theme = context.inTheme;
    return ColoredBox(
      color: theme.assistantPage,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: _kRowPad,
          vertical: InSpacing.sm + 4,
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                context.tr(
                  field == 'balance' ? 'assistant_total_due' : 'total',
                ),
                style: TextStyle(color: theme.ink2, fontSize: 14),
              ),
            ),
            LtrText(amount, style: assistantAmountStyle(color: theme.ink)),
          ],
        ),
      ),
    );
  }

  /// The totals field that adds up what the rows show; null when none does,
  /// and no total is drawn.
  static String? _totalField(AssistantProjection p) {
    switch (p.entity) {
      case 'invoices':
        final owed = p.rows.where((r) => AssistantInvoiceRow(r).showsBalance);
        if (owed.length == p.rows.length) return 'balance';
        return owed.isEmpty ? 'amount' : null;
      case 'quotes':
        return 'amount';
      case 'expenses':
        return 'total';
      case 'payments':
        // A row shows what was paid, the total what wasn't refunded of it.
        bool refunded(Map<String, Object?> r) =>
            (Decimal.tryParse('${r['refunded'] ?? ''}') ?? Decimal.zero) !=
            Decimal.zero;
        return p.rows.any(refunded) ? null : 'net';
      default:
        return 'balance';
    }
  }

  String _formatTotal(String sum, String currencyId) {
    final d = Decimal.tryParse(sum);
    if (d == null) return sum;
    return widget.formatter?.money(d, currencyId: currencyId) ?? d.toString();
  }

  /// When an invoice is due and how late it is. The pill beside it names the
  /// status, so a closed or draft invoice only needs its date.
  ({String lead, String? late}) _when(
    BuildContext context,
    AssistantInvoiceRow i,
    Date today,
  ) {
    // Until the company's formats load, a date can't be written.
    String date(Date d) => widget.formatter?.date(d.toIso()) ?? '';
    String dueOn(Date d) => switch (date(d)) {
      '' => '',
      final day => context.tr('due_on_date_label', {'date': day}),
    };
    final due = i.due;
    if (due != null && (i.isUnpaid || i.statusId.isEmpty)) {
      final days = due.differenceInDays(today);
      if (!i.isUnpaid || days > kRowWhenWindowDays) {
        return (lead: dueOn(due), late: null);
      }
      if (days < 0) {
        return (lead: dueOn(due), late: lateText(context, -days));
      }
      return (
        lead: switch (days) {
          0 => context.tr('assistant_due_today'),
          1 => context.tr('assistant_due_in_one'),
          _ => context.tr('assistant_due_in_many', {'count': '$days'}),
        },
        late: null,
      );
    }
    final dated = i.date;
    return (lead: dated == null ? '' : date(dated), late: null);
  }

  Widget? _rowFor(
    BuildContext context,
    String entity,
    Map<String, Object?> r,
    Date today,
  ) {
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
        iso is String && iso.isNotEmpty ? (f?.date(iso) ?? '') : '';

    final path =
        _entityPaths[switch (entity) {
          'invoices' => 'invoice',
          'quotes' => 'quote',
          'recurring_invoices' => 'recurring_invoice',
          'clients' => 'client',
          'payments' => 'payment',
          'products' => 'product',
          'vendors' => 'vendor',
          'expenses' => 'expense',
          'projects' => 'project',
          'tasks' => 'task',
          _ => '',
        }];
    if (path == null) return null;
    void open() => widget.onOpenRecord(path, id);
    final pillStyle = TextStyle(color: context.inTheme.ink, fontSize: 11);
    String text(String key) => '${r[key] ?? ''}';
    // Isolated, so that its digits never reorder what follows.
    String hash(String number) =>
        number.isEmpty ? '' : '\u2066${numberLabel(number)}\u2069';
    Widget row({
      required String title,
      required List<String> sub,
      String amount = '',
      String? late,
      Widget? badge,
    }) => _RecordRow(
      title: title,
      sub: sub.where((v) => v.isNotEmpty).join(' · '),
      amount: amount,
      late: late,
      badge: badge,
      onTap: open,
    );
    // What it is for, or its number where that is nobody.
    Widget record({
      required String number,
      required String name,
      List<String> sub = const [],
      String amount = '',
      String? late,
      Widget? badge,
    }) => row(
      title: name.isEmpty ? number : name,
      sub: [if (name.isNotEmpty) hash(number), ...sub],
      amount: amount,
      late: late,
      badge: badge,
    );

    if (entity == 'invoices') {
      final i = AssistantInvoiceRow(r);
      final when = _when(context, i, today);
      final status = i.pillStatus(today);
      return record(
        number: i.number,
        name: i.clientName,
        sub: [when.lead],
        late: when.late,
        amount: money(r[i.showsBalance ? 'balance' : 'amount']),
        // How late says it is past due.
        badge: status == null || when.late != null
            ? null
            : InvoiceStatusPill(
                statusId: status,
                dotSize: 5,
                textStyle: pillStyle,
              ),
      );
    }
    if (entity == 'quotes') {
      final q = AssistantQuoteRow(r);
      final status = q.pillStatus(today);
      final until = q.validUntil;
      // One the client can still accept says until when; the pill says the
      // rest, so any other only needs its date.
      final isOpen = q.isOpen(today);
      final when = isOpen
          ? quoteRowWhen(validUntil: until, today: today)
          : null;
      return record(
        number: q.number,
        name: q.clientName,
        sub: [
          isOpen && until != null && f != null
              ? context.tr('valid_until_date_label', {
                  'date': date(until.toIso()),
                })
              : date(r['date']),
          if (when != null) rowWhenText(context, when),
        ],
        amount: money(r['amount']),
        badge: status == null
            ? null
            : QuoteStatusPill(
                statusId: status,
                dotSize: 5,
                textStyle: pillStyle,
              ),
      );
    }
    if (entity == 'recurring_invoices') {
      final frequency =
          kRecurringFrequencyLabelKey[kAssistantFrequencies[r['frequency']]];
      final status = RecurringInvoiceStatus.values.asNameMap()[r['status']];
      return record(
        number: text('number'),
        name: text('client_name'),
        // How often, and when the next one goes out (or the first would).
        sub: [
          if (frequency != null) context.tr(frequency),
          date(r['next_send_date'] ?? r['first_send_date']),
        ],
        amount: money(r['amount']),
        badge: status == null
            ? null
            : RecurringInvoiceStatusPill(
                // As the app's own list calls one that hasn't made any yet.
                statusId:
                    status == RecurringInvoiceStatus.active &&
                        r['last_sent_date'] == null
                    ? RecurringInvoiceStatusComputed.pending
                    : status.wireId,
                dotSize: 5,
                textStyle: pillStyle,
              ),
      );
    }
    return switch (entity) {
      'clients' => record(
        number: text('number'),
        name: text('name'),
        amount: money(r['balance']),
      ),
      'payments' => record(
        number: text('number'),
        name: text('client_name'),
        sub: [
          switch (date(r['date'])) {
            '' => '',
            final d when _received.contains('${r['status_id']}') => context.tr(
              'paid_on_date_label',
              {'date': d},
            ),
            final d => d,
          },
        ],
        amount: money(r['amount']),
        // "Paid Oct 2" says a completed one; the rest need their status.
        badge: switch (text('status_id')) {
          kPaymentStatusCompleted => null,
          final s when kPaymentStatusLabels.containsKey(s) => PaymentStatusPill(
            statusId: s,
            dotSize: 5,
            textStyle: pillStyle,
          ),
          _ => null,
        },
      ),
      // What it came to, taxes included, which is what they are totalled by.
      'expenses' => record(
        number: text('number'),
        name: '${r['vendor_name'] ?? r['category_name'] ?? ''}',
        sub: [
          date(r['date']),
          if (r['vendor_name'] != null) text('category_name'),
        ],
        amount: money(r['total'] ?? r['amount']),
      ),
      'vendors' => record(number: text('number'), name: text('name')),
      'projects' => row(title: text('name'), sub: [text('client_name')]),
      // How long was worked on it, and what that is of.
      'tasks' => record(
        number: text('number'),
        name: text('description'),
        sub: [
          if (r['running'] == true) context.tr('running'),
          text('client_name'),
          text('project_name'),
        ],
        amount: text('time'),
      ),
      'products' => row(
        title: text('product_key'),
        sub: [text('notes')],
        amount: money(r['price']),
      ),
      _ => null,
    };
  }
}

/// A list's and its rows' inset.
const double _kRowPad = 16;

/// What a list is, and how much of it shows.
class _ListHead extends StatelessWidget {
  const _ListHead({required this.title, required this.count});

  final String title;
  final String count;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(_kRowPad, 14, _kRowPad, 10),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Expanded(child: AssistantCaps(title)),
        if (count.isNotEmpty) ...[
          const SizedBox(width: 12),
          Text(
            count,
            style: TextStyle(
              color: context.inTheme.ink2,
              fontSize: 13,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ],
    ),
  );
}

/// A record of a list: who and how much, then which and how it stands.
class _RecordRow extends StatelessWidget {
  const _RecordRow({
    required this.title,
    required this.sub,
    required this.amount,
    required this.onTap,
    this.late,
    this.badge,
  });

  final String title;
  final String sub;
  final String amount;

  /// How late it is; else its status, where that says something.
  final String? late;
  final Widget? badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final late = this.late;
    final end = late == null
        ? badge
        : Text(
            late,
            style: TextStyle(
              color: theme.overdue,
              fontSize: 13,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          );
    // At a large text size there is no room beside the words.
    Widget line(Widget start, Widget? end) => end == null
        ? start
        : MediaQuery.textScalerOf(context).scale(14) > 20
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [start, end],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(child: start),
              const SizedBox(width: 12),
              end,
            ],
          );
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: Env.isTouchPrimary ? 48 : 40,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: _kRowPad,
                vertical: 12,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 2,
                children: [
                  line(
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: theme.ink,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        height: 1.35,
                      ),
                    ),
                    amount.isEmpty
                        ? null
                        : LtrText(
                            amount,
                            style: assistantAmountStyle(color: theme.ink),
                          ),
                  ),
                  if (sub.isNotEmpty || end != null)
                    line(
                      Text(
                        sub,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: theme.ink2, fontSize: 13),
                      ),
                      end,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The foot of a list: the rest of its rows, and the app's own list of all
/// there are.
class _ListFoot extends StatelessWidget {
  const _ListFoot({
    required this.more,
    required this.onMore,
    required this.openAllLabel,
    required this.onOpenAll,
  });

  /// The rows still to show; none, and they can be put away again.
  final int more;
  final VoidCallback? onMore;
  final String openAllLabel;
  final VoidCallback? onOpenAll;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final style = TextButton.styleFrom(
      foregroundColor: theme.accentInk,
      minimumSize: Size(0, Env.isTouchPrimary ? InSizes.touchTarget : 36),
      padding: const EdgeInsets.symmetric(horizontal: InSpacing.sm),
      visualDensity: VisualDensity.standard,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return ColoredBox(
      color: theme.assistantPage,
      child: Padding(
        // The words of a button start where the rows' do.
        padding: const EdgeInsets.symmetric(
          horizontal: _kRowPad - InSpacing.sm,
          vertical: InSpacing.xs,
        ),
        child: SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (onMore != null)
                TextButton(
                  style: style,
                  onPressed: onMore,
                  child: Text(
                    more > 0
                        ? context.tr('assistant_show_more', {'count': '$more'})
                        : context.tr('assistant_show_fewer'),
                    style: const TextStyle(fontSize: 14),
                  ),
                ),
              if (onOpenAll != null)
                TextButton(
                  style: style,
                  onPressed: onOpenAll,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          openAllLabel,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      const SizedBox(width: 2),
                      const Icon(Icons.chevron_right, size: 18),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The rows a list starts with.
const int _kRowsShown = 5;

/// Whether a list of [reply]'s that has a next page still hides rows of this
/// one: the next is not offered before them.
bool assistantHidesRows(AssistantReplyItem reply) => reply.results.values.any(
  (p) =>
      p.next > 0 &&
      !reply.expandedResults.contains(p.ref) &&
      assistantRowsShown(p.rows.length, _kRowsShown) < p.rows.length,
);

/// How many of [count] rows a list starts with: [most], or all of them where
/// that would hide only one or two.
int assistantRowsShown(int count, int most) => count < most + 3 ? count : most;

/// The last row of a list cut short: the rest of it.
class AssistantShowAllRow extends StatelessWidget {
  const AssistantShowAllRow({
    super.key,
    required this.count,
    required this.onTap,
  });

  final int count;
  final VoidCallback onTap;

  // An InkWell is no button to a screen reader on its own.
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: Env.isTouchPrimary ? 48 : 36),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: InSpacing.lg(context)),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            heightFactor: 1,
            child: Text(
              context.tr('assistant_show_all', {'count': '$count'}),
              style: TextStyle(
                color: context.inTheme.accentInk,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// The payment statuses of money that came in.
const _received = {
  kPaymentStatusCompleted,
  kPaymentStatusPartiallyRefunded,
  kPaymentStatusRefunded,
};

/// The tools whose "done" line counts rows, and so has a singular.
const _countedTools = {
  'find_invoices',
  'find_quotes',
  'find_recurring_invoices',
  'find_clients',
  'find_payments',
  'find_products',
  'find_vendors',
  'find_expenses',
  'find_projects',
  'find_tasks',
};

/// The words for a tool: its own, or (two that do the same) the ones it shares.
String _toolKey(String name) => switch (name) {
  'explain_invoice' || 'explain_quote' => 'assistant_tool_total',
  _ => 'assistant_tool_$name',
};

class _ToolRowView extends StatelessWidget {
  const _ToolRowView({required this.tool});

  final AssistantToolRow tool;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final label = switch (tool.state) {
      // One this app doesn't know (a newer server's) has no words of its own.
      AssistantToolState.running when assistantTool(tool.name) == null =>
        context.tr('assistant_working'),
      AssistantToolState.running => context.tr(_toolKey(tool.name)),
      AssistantToolState.done => context.tr(
        tool.count == 1 && _countedTools.contains(tool.name)
            ? '${_toolKey(tool.name)}_done_one'
            : '${_toolKey(tool.name)}_done',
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
        size: 16,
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
              style: TextStyle(color: theme.ink2, fontSize: 13),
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
    this.onWhatCan,
    this.onNewChat,
    this.resetsAt,
    this.formatter,
  });

  /// Opens "What can the assistant do?": the way on from a notice that
  /// otherwise leads nowhere ([_deadEnds]).
  final VoidCallback? onWhatCan;

  static const _deadEnds = {
    AssistantNotice.refusal,
    AssistantNotice.off,
    AssistantNotice.planRequired,
    AssistantNotice.updateApp,
  };

  /// What went wrong; the others are only how things are.
  static const _warnings = {
    AssistantNotice.interrupted,
    AssistantNotice.offline,
    AssistantNotice.error,
  };

  /// When a spent allowance resets, which the limit notice names.
  final DateTime? resetsAt;
  final Formatter? formatter;

  final AssistantNotice notice;
  final VoidCallback? onContinue;
  final VoidCallback? onRetry;
  final VoidCallback? onNewChat;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final quiet = notice == AssistantNotice.stopped;
    final message = assistantNoticeMessage(
      context,
      notice,
      resetsAt: resetsAt,
      formatter: formatter,
    );
    if (quiet) {
      return Text(message, style: TextStyle(color: theme.ink2, fontSize: 12.5));
    }
    final warns = _warnings.contains(notice);
    // The one way on.
    final (String, VoidCallback)? action = switch (notice) {
      AssistantNotice.roundCap when onContinue != null => (
        'assistant_continue_button',
        onContinue!,
      ),
      AssistantNotice.chatEnded when onNewChat != null => (
        'assistant_new_chat',
        onNewChat!,
      ),
      AssistantNotice.otherReply when onRetry != null => (
        'assistant_stop_and_send',
        onRetry!,
      ),
      AssistantNotice.roundCap => null,
      _ when _deadEnds.contains(notice) && onWhatCan != null => (
        'assistant_what_can',
        onWhatCan!,
      ),
      _ when onRetry != null => ('retry', onRetry!),
      _ => null,
    };
    return Container(
      padding: EdgeInsetsDirectional.fromSTEB(
        InSpacing.sm + 2,
        InSpacing.sm + 2,
        InSpacing.sm + 2,
        // The action has room of its own.
        action == null ? InSpacing.sm + 2 : InSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: warns ? theme.warningSoft : theme.assistantCard,
        border: warns ? null : Border.all(color: theme.border),
        borderRadius: BorderRadius.circular(InRadii.r3),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              Icons.info_outline,
              size: 16,
              color: warns ? theme.warning : theme.ink2,
            ),
          ),
          const SizedBox(width: InSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(message, style: TextStyle(color: theme.ink, height: 1.4)),
                // Under the message, so that it is always in one place.
                if (action case (final key, final onPressed))
                  _InlineButton(label: context.tr(key), onPressed: onPressed),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// "What can the assistant do?": under every answer that otherwise leads
/// nowhere.
class AssistantWhatCanButton extends StatelessWidget {
  const AssistantWhatCanButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => _InlineButton(
    label: context.tr('assistant_what_can'),
    onPressed: onPressed,
  );
}

/// A button that starts where the words above it do.
class _InlineButton extends StatelessWidget {
  const _InlineButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => TextButton(
    style: TextButton.styleFrom(
      foregroundColor: context.inTheme.accentInk,
      padding: EdgeInsets.zero,
      minimumSize: Size(0, Env.isTouchPrimary ? InSizes.touchTarget : 32),
    ),
    onPressed: onPressed,
    child: Text(label),
  );
}

/// What a notice says on screen, and to a screen reader: the limit names
/// the local time the allowance resets, today's or tomorrow's, or the day a
/// longer one does; a pause, the time it ends.
String assistantNoticeMessage(
  BuildContext context,
  AssistantNotice notice, {
  DateTime? resetsAt,
  Formatter? formatter,
}) {
  final at = resetsAt?.toLocal();
  final now = DateTime.now();
  String time(DateTime at) => formatTimeOfDay(
    at.hour,
    at.minute,
    military: formatter?.settings.enableMilitaryTime ?? false,
  );
  bool today(DateTime at) =>
      at.year == now.year && at.month == now.month && at.day == now.day;
  if (notice == AssistantNotice.paused && at != null) {
    return context.tr(
      today(at) ? 'assistant_paused_at' : 'assistant_paused_tomorrow',
      {'time': time(at)},
    );
  }
  if (notice == AssistantNotice.limit && at != null) {
    // From the start of the day after tomorrow.
    if (!at.isBefore(DateTime(now.year, now.month, now.day + 2))) {
      final iso = Date(at.year, at.month, at.day).toIso();
      return context.tr('assistant_limit_on', {
        'date': formatter?.date(iso) ?? iso,
      });
    }
    return context.tr(
      today(at) ? 'assistant_limit_at' : 'assistant_limit_tomorrow',
      {'time': time(at)},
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
  AssistantNotice.paused => 'assistant_paused',
  AssistantNotice.otherReply => 'assistant_other_reply',
  AssistantNotice.off => 'assistant_off',
  AssistantNotice.consentRequired => 'assistant_consent_title',
  AssistantNotice.planRequired => 'assistant_plan',
  AssistantNotice.updateApp => 'assistant_update_app',
  AssistantNotice.offline => 'assistant_offline',
  AssistantNotice.companySwitched => 'assistant_company_switched',
  AssistantNotice.toolsChanged => 'assistant_tools_changed',
  AssistantNotice.chatEnded => 'assistant_chat_ended',
  AssistantNotice.error => 'assistant_error',
};

/// A reply as plain text: records by their labels, amounts and dates as
/// they read on screen, result sets left out, or as [answers] words one.
String assistantPlainText(
  String text, {
  required String? Function(String type, String id) labels,
  required Formatter? formatter,
  String Function(String type)? unnamed,
  String Function(String ref)? answers,
}) {
  final out = StringBuffer();
  for (final span in parseAssistantMarkup(text)) {
    switch (span) {
      case AssistantTextSpan(:final text):
        out.write(text.replaceAll('**', '').replaceAll('`', ''));
      case AssistantRecordSpan(:final type, :final id, :final anchor):
        out.write(labels(type, id) ?? anchor ?? unnamed?.call(type) ?? type);
      case AssistantMoneySpan(:final amount, :final currencyId):
        final value = Decimal.tryParse(amount);
        out.write(
          value == null
              ? amount
              : formatter?.money(value, currencyId: currencyId) ?? amount,
        );
      case AssistantDateSpan(:final iso):
        out.write(formatter?.date(iso) ?? iso);
      case AssistantResultsSpan(:final ref):
        final words = answers?.call(ref) ?? '';
        if (words.isNotEmpty) out.write('\n$words\n');
    }
  }
  return out.toString().replaceAll(RegExp(r'[ \t]+\n'), '\n').trim();
}
