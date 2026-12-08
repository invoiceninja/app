import 'package:admin/app/design_tokens.dart';
import 'package:admin/domain/assistant/assistant_cashflow_answer.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/charts/bar_list.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/features/assistant/answers/answer_parts.dart';
import 'package:admin/ui/features/assistant/answers/assistant_answer_view.dart';
import 'package:admin/ui/features/assistant/assistant_style.dart';
import 'package:admin/utils/formatting.dart';
import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';

/// How the cash-flow outlook is drawn, copied and read aloud.
final AssistantAnswerSpec kAssistantCashflowSpec = AssistantAnswerSpec(
  build: (context, answer, scope) => AssistantCashflowView(
    answer: answer as AssistantCashflowAnswer,
    scope: scope,
  ),
  copyText: (l10n, answer, formatter) {
    final outlook = answer as AssistantCashflowAnswer;
    String line(String key, AssistantCashflowSum sum) =>
        '${l10n.lookup(key)}: ${_money(outlook, sum.amount, formatter)}';
    return [
      _headline(l10n, outlook, formatter),
      if (outlook.invoices == 0)
        l10n.lookup('assistant_cashflow_none')
      else
        for (final e in outlook.spans.entries) line(_spanKey(e.key), e.value),
      for (final (key, sum) in _apart(outlook)) line(key, sum),
      _how(l10n, outlook, formatter).join(' '),
    ].join('\n');
  },
  announce: (l10n, answer, formatter) {
    final outlook = answer as AssistantCashflowAnswer;
    return outlook.invoices == 0
        ? l10n.lookup('assistant_cashflow_none')
        : _headline(l10n, outlook, formatter);
  },
);

String _money(AssistantCashflowAnswer a, Decimal amount, Formatter? f) =>
    f?.money(amount, currencyId: a.currencyId) ?? amount.toString();

/// "Expected by Mar 6, 2027: $24,300".
String _headline(Localization l10n, AssistantCashflowAnswer a, Formatter? f) =>
    '${_until(l10n, a, f)}: ${_money(a, a.total, f)}';

String _until(Localization l10n, AssistantCashflowAnswer a, Formatter? f) =>
    l10n.lookup('assistant_cashflow_until', {
      'date': f?.date(a.until.toIso()) ?? '',
    });

String _spanKey(AssistantCashflowSpan span) => 'assistant_cashflow_${span.id}';

/// What isn't owed yet, where there is any of it.
List<(String, AssistantCashflowSum)> _apart(AssistantCashflowAnswer a) => [
  for (final (key, sum) in [
    ('assistant_cashflow_recurring', a.recurring),
    ('assistant_cashflow_quotes', a.quotes),
    ('assistant_cashflow_expenses', a.expenses),
  ])
    if (sum.count > 0) (key, sum),
];

/// What the figures rest on.
List<String> _how(Localization l10n, AssistantCashflowAnswer a, Formatter? f) =>
    [
      l10n.lookup('assistant_cashflow_how'),
      if (f?.currencyCodeFor(currencyId: a.currencyId) case final code?)
        l10n.lookup('assistant_cashflow_currency', {'currency': code}),
      if (a.ownRecordsOnly) l10n.lookup('assistant_own_records'),
    ];

/// What unpaid invoices should bring in over the next three months, and by what
/// reckoning.
class AssistantCashflowView extends StatelessWidget {
  const AssistantCashflowView({
    super.key,
    required this.answer,
    this.scope = const AssistantAnswerScope(),
  });

  final AssistantCashflowAnswer answer;
  final AssistantAnswerScope scope;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final l10n = Localization.of(context)!;
    final f = scope.formatter;
    final pad = InSpacing.lg(context);
    final apart = _apart(answer);
    final say = scope.onSay;
    final late = answer.spans[AssistantCashflowSpan.byNow]?.count ?? 0;
    return AssistantAnswerCard(
      children: [
        AssistantAnswerHeading(
          icon: Icons.savings_outlined,
          title: context.tr('assistant_cashflow_title'),
        ),
        Padding(
          padding: EdgeInsets.all(pad),
          child: answer.invoices == 0
              ? Text(
                  context.tr('assistant_cashflow_none'),
                  style: TextStyle(color: theme.ink2),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    MergeSemantics(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _until(l10n, answer, f),
                            style: TextStyle(color: theme.ink2, fontSize: 12.5),
                          ),
                          LtrText(
                            _money(answer, answer.total, f),
                            style: assistantAmountStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              color: theme.ink,
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(height: InSpacing.md(context)),
                    _Spans(answer: answer, formatter: f),
                  ],
                ),
        ),
        if (apart.isNotEmpty) ...[
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(pad, 0, pad, InSpacing.xs),
            child: Text(
              context.tr('assistant_cashflow_apart'),
              style: TextStyle(
                color: theme.ink2,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(pad, 0, pad, pad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (key, sum) in apart)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: AssistantFigureRow(
                      label: context.tr(key),
                      value: _money(answer, sum.amount, f),
                      quiet: true,
                    ),
                  ),
              ],
            ),
          ),
        ],
        AssistantAnswerFootnote(_how(l10n, answer, f)),
        if (late > 0 && say != null) ...[
          const AssistantAnswerRule(),
          AssistantTapRow(
            icon: Icons.schedule,
            text: context.tr('assistant_starter_overdue'),
            onTap: scope.busy
                ? null
                : () => say(context.tr('assistant_starter_overdue')),
          ),
        ],
      ],
    );
  }
}

/// A bar for each stretch of time, the soonest first.
class _Spans extends StatelessWidget {
  const _Spans({required this.answer, required this.formatter});

  final AssistantCashflowAnswer answer;
  final Formatter? formatter;

  @override
  Widget build(BuildContext context) {
    final longest = answer.spans.values.fold(
      Decimal.zero,
      (best, s) => s.amount > best ? s.amount : best,
    );
    return BarList(
      stacked: true,
      valueStyle: assistantAmountStyle(
        fontSize: 14,
        color: context.inTheme.ink,
      ),
      items: [
        for (final e in answer.spans.entries)
          BarListItem(
            label: context.tr(_spanKey(e.key)),
            valueText: _money(answer, e.value.amount, formatter),
            fraction: longest == Decimal.zero || e.value.amount < Decimal.zero
                ? 0
                : (e.value.amount / longest).toDouble(),
            // Nothing then: no bar worth a colour.
            muted: e.value.amount <= Decimal.zero,
          ),
      ],
    );
  }
}
