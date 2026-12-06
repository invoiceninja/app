import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/domain/assistant/assistant_breakdown_answer.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/assistant/answers/answer_parts.dart';
import 'package:admin/ui/features/assistant/answers/assistant_answer_view.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/utils/notes_html.dart';

/// How a document's total, taken apart, is drawn, copied and read aloud.
final AssistantAnswerSpec kAssistantBreakdownSpec = AssistantAnswerSpec(
  build: (context, answer, scope) => AssistantBreakdownView(
    answer: answer as AssistantBreakdownAnswer,
    scope: scope,
  ),
  copyText: (l10n, answer, formatter) {
    final a = answer as AssistantBreakdownAnswer;
    return [
      _heading(l10n, a),
      for (final step in a.steps)
        '${_label(l10n, step, formatter)}: ${_money(a, step.amount, formatter)}',
      ..._notes(l10n, a, formatter),
    ].join('\n');
  },
  announce: (l10n, answer, formatter) {
    final a = answer as AssistantBreakdownAnswer;
    return [
      _heading(l10n, a),
      for (final step in a.steps)
        if (step.kind.isSum)
          '${_label(l10n, step, formatter)}: '
              '${_money(a, step.amount, formatter)}',
      ..._notes(l10n, a, formatter),
    ].join('. ');
  },
);

/// "Invoice 0042 · Acme", the record's own words isolated so that they never
/// reorder what is around them.
String _heading(Localization l10n, AssistantBreakdownAnswer a) {
  final record = [
    a.number,
    a.clientLabel,
  ].where((s) => s.isNotEmpty).map((s) => '\u2068$s\u2069').join(' · ');
  return [l10n.lookup(a.doc.type), if (record.isNotEmpty) record].join(' ');
}

/// In the document's currency, or (where this device can't tell which that is)
/// as a plain figure, never in another.
String _money(AssistantBreakdownAnswer a, Decimal amount, Formatter? f) =>
    f == null || !a.currencyKnown
    ? amount.toStringAsFixed(a.precision)
    : f.money(amount, currencyId: a.currencyId);

String _percent(Decimal rate, Formatter? f) =>
    f?.percent(rate.toDouble()) ?? '$rate%';

/// What a step is called: its own name, or its kind's, with its percentage.
String _label(Localization l10n, AssistantStep step, Formatter? f) {
  String rated(String name) => [
    name,
    if (step.rate case final rate?) '\u2066${_percent(rate, f)}\u2069',
  ].join(' ');
  String named(String key) =>
      rated(step.label.isEmpty ? l10n.lookup(key) : step.label);
  return switch (step.kind) {
    AssistantStepKind.items => l10n.lookup('items'),
    AssistantStepKind.itemDiscounts => l10n.lookup(
      'assistant_step_item_discounts',
    ),
    AssistantStepKind.gatewayFee => l10n.lookup('assistant_step_gateway_fee'),
    AssistantStepKind.lateFee => l10n.lookup('assistant_step_late_fee'),
    AssistantStepKind.discount => named('discount'),
    AssistantStepKind.tax => named('tax'),
    AssistantStepKind.includedTax => l10n.lookup('assistant_step_included', {
      'tax': named('tax'),
    }),
    AssistantStepKind.surcharge => named('surcharge'),
    AssistantStepKind.rounding => l10n.lookup('assistant_step_rounding'),
    AssistantStepKind.adjustment ||
    AssistantStepKind.settled => l10n.lookup('adjustment'),
    AssistantStepKind.total => l10n.lookup('total'),
    AssistantStepKind.paid => l10n.lookup('paid'),
    AssistantStepKind.balance => l10n.lookup('balance_due'),
  };
}

/// What else decides what is owed.
List<String> _notes(
  Localization l10n,
  AssistantBreakdownAnswer a,
  Formatter? f,
) => [
  if (a.note case final note?) l10n.lookup('assistant_breakdown_${note.name}'),
  if (a.deposit case final deposit?)
    switch (a.depositDue) {
      final due? when f != null => l10n.lookup(
        'assistant_breakdown_deposit_by',
        {'amount': _money(a, deposit, f), 'date': f.date(due.toIso())},
      ),
      _ => l10n.lookup('assistant_breakdown_deposit', {
        'amount': _money(a, deposit, f),
      }),
    },
];

/// A document's total, a step at a time: each with its amount, and a bar from
/// where the sum stood to where it takes it.
class AssistantBreakdownView extends StatefulWidget {
  const AssistantBreakdownView({
    super.key,
    required this.answer,
    this.scope = const AssistantAnswerScope(),
  });

  final AssistantBreakdownAnswer answer;
  final AssistantAnswerScope scope;

  @override
  State<AssistantBreakdownView> createState() => _AssistantBreakdownViewState();
}

class _AssistantBreakdownViewState extends State<AssistantBreakdownView> {
  AssistantBreakdownAnswer get _answer => widget.answer;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final l10n = Localization.of(context)!;
    final f = widget.scope.formatter;
    final pad = InSpacing.lg(context);
    final bars = assistantStepBars(_answer.steps);
    final notes = _notes(l10n, _answer, f);
    final open = widget.scope.onOpenRecord;
    return AssistantAnswerCard(
      children: [
        AssistantAnswerHeading(
          icon: _answer.doc == AssistantDoc.quote
              ? Icons.request_quote_outlined
              : Icons.receipt_long_outlined,
          title: _heading(l10n, _answer),
        ),
        const SizedBox(height: InSpacing.sm),
        for (final (i, step) in _answer.steps.indexed) ...[
          if (step.kind.isSum)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: pad),
              child: const AssistantAnswerRule(),
            ),
          if (step.kind == AssistantStepKind.items && _answer.lines.isNotEmpty)
            ..._items(step, bars[i])
          else
            _padded(_row(step, bars[i])),
        ],
        if (notes.isNotEmpty)
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(pad, InSpacing.xs, pad, 0),
            child: Text(
              notes.join(' '),
              style: TextStyle(color: theme.ink2, fontSize: 13),
            ),
          ),
        const SizedBox(height: InSpacing.sm),
        if (open != null) ...[
          const AssistantAnswerRule(),
          AssistantTapRow(
            icon: Icons.open_in_new,
            text: context.tr('view_${_answer.doc.type}'),
            onTap: () => open(_answer.doc.path, _answer.id),
          ),
        ],
      ],
    );
  }

  Widget _padded(Widget child) => Padding(
    padding: EdgeInsets.symmetric(
      horizontal: InSpacing.lg(context),
      vertical: InSpacing.xs + 1,
    ),
    child: child,
  );

  Widget _row(
    AssistantStep step,
    AssistantStepBar? bar, {
    Widget? mark,
    int? count,
  }) {
    final theme = context.inTheme;
    final l10n = Localization.of(context)!;
    final f = widget.scope.formatter;
    final label = _label(l10n, step, f);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AssistantFigureRow(
          label: count == null ? label : '$label \u2066($count)\u2069',
          value: _money(_answer, step.amount, f),
          strong: step.kind.isSum,
          quiet: step.kind == AssistantStepKind.includedTax,
          mark: mark,
        ),
        if (bar != null) ...[
          const SizedBox(height: 3),
          _StepBar(
            bar: bar,
            color: switch (step.kind) {
              AssistantStepKind.total ||
              AssistantStepKind.balance => theme.accent,
              AssistantStepKind.paid => theme.paid,
              _ when step.amount < Decimal.zero => theme.seriesOther,
              _ => theme.series.first,
            },
          ),
        ],
      ],
    );
  }

  /// The items, which open in place.
  List<Widget> _items(AssistantStep step, AssistantStepBar? bar) {
    final theme = context.inTheme;
    final shown = _answer.showsLines;
    return [
      MergeSemantics(
        child: Semantics(
          button: true,
          expanded: shown,
          child: InkWell(
            onTap: () => setState(() => _answer.showsLines = !shown),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: Env.isTouchPrimary ? 48 : 0,
              ),
              child: Center(
                heightFactor: 1,
                child: _padded(
                  _row(
                    step,
                    bar,
                    count: _answer.lines.length,
                    mark: Icon(
                      shown ? Icons.expand_less : Icons.expand_more,
                      size: 18,
                      color: theme.ink3,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      if (shown)
        for (final line in _answer.lines) _padded(_line(line)),
    ];
  }

  Widget _line(LineItem line) {
    final f = widget.scope.formatter;
    final name = line.productKey.isNotEmpty
        ? line.productKey
        : plainTextFromHtml(line.notes, singleLine: true);
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: InSpacing.sm + 4),
      child: AssistantFigureRow(
        label: name.isEmpty ? context.tr('item') : name,
        subtitle: [
          '\u2066${line.quantity} × ${_money(_answer, line.cost, f)}\u2069',
          if (line.discount != Decimal.zero)
            '\u2066-${_answer.isAmountDiscount ? _money(_answer, line.discount, f) : _percent(line.discount, f)}\u2069',
          if (line.isOptional) context.tr('assistant_step_optional'),
        ].join(' · '),
        value: _money(_answer, _answer.lineTotal(line), f),
        quiet: true,
      ),
    );
  }
}

/// Where a step's bar starts and ends, as parts of the chart's width.
typedef AssistantStepBar = ({double start, double end});

/// The waterfall of [steps]: a bar each from where the sum stood to where the
/// step takes it, or (a sum) from nothing. Null for a step that moves nothing,
/// and for all of them where there is nothing to see.
List<AssistantStepBar?> assistantStepBars(List<AssistantStep> steps) {
  final moves = steps.where((s) => s.kind.adds).length;
  if (moves < 2) return [for (final _ in steps) null];
  var sum = Decimal.zero;
  final spans = <(Decimal, Decimal)?>[];
  for (final s in steps) {
    if (s.kind.isSum) {
      spans.add((Decimal.zero, s.amount));
    } else if (s.kind.adds) {
      spans.add((sum, sum + s.amount));
      sum += s.amount;
    } else {
      spans.add(null);
    }
  }
  var low = Decimal.zero, high = Decimal.zero;
  for (final span in spans) {
    for (final edge in [?span?.$1, ?span?.$2]) {
      if (edge < low) low = edge;
      if (edge > high) high = edge;
    }
  }
  final width = high - low;
  if (width == Decimal.zero) return [for (final _ in steps) null];
  double at(Decimal value) => ((value - low) / width).toDouble();
  return [
    for (final span in spans)
      if (span case (final from, final to))
        (start: at(from < to ? from : to), end: at(from < to ? to : from))
      else
        null,
  ];
}

/// The words beside it say all of it.
class _StepBar extends StatelessWidget {
  const _StepBar({required this.bar, required this.color});

  final AssistantStepBar bar;
  final Color color;

  static const double _kHeight = 4;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: LayoutBuilder(
      builder: (context, constraints) {
        final all = constraints.maxWidth;
        // Never nothing: a cent of rounding is a step too.
        final width = ((bar.end - bar.start) * all).clamp(2.0, all);
        return Padding(
          padding: EdgeInsetsDirectional.only(
            start: (bar.start * all).clamp(0.0, all - width),
          ),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            heightFactor: 1,
            child: Container(
              width: width,
              height: _kHeight,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(1),
              ),
            ),
          ),
        );
      },
    ),
  );
}
