import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/domain/assistant/assistant_payers_answer.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/assistant/answers/answer_parts.dart';
import 'package:admin/ui/features/assistant/answers/assistant_answer_view.dart';
import 'package:admin/ui/features/assistant/assistant_reply.dart';
import 'package:admin/ui/features/dashboard/widgets/dashboard_record_row.dart';

/// How the clients who pay late are drawn, copied and read aloud.
final AssistantAnswerSpec kAssistantPayersSpec = AssistantAnswerSpec(
  build: (context, answer, scope) => AssistantPayersView(
    answer: answer as AssistantPayersAnswer,
    scope: scope,
  ),
  copyText: (l10n, answer, _) {
    final payers = answer as AssistantPayersAnswer;
    return [
      _title(l10n, payers),
      if (payers.payers.isEmpty) _none(l10n, payers),
      for (final p in payers.payers)
        '${_name(l10n, p)}: ${_habits(l10n, p).join('; ')}',
      _how(l10n, payers).join(' '),
    ].where((s) => s.isNotEmpty).join('\n');
  },
  announce: (l10n, answer, _) {
    final payers = answer as AssistantPayersAnswer;
    if (payers.payers.isEmpty) return _none(l10n, payers);
    if (payers.oneClient) {
      final p = payers.payers.single;
      return [_name(l10n, p), ..._habits(l10n, p)].join('. ');
    }
    return l10n.lookup('assistant_payers_heard', {
      'clients': [for (final p in payers.payers) _name(l10n, p)].join(', '),
    });
  },
);

String _title(Localization l10n, AssistantPayersAnswer a) => l10n.lookup(
  a.oneClient ? 'assistant_payers_one' : 'assistant_payers_title',
);

String _none(Localization l10n, AssistantPayersAnswer a) => l10n.lookup(
  a.oneClient ? 'assistant_payers_unknown' : 'assistant_payers_none',
);

/// What the app calls the client; never the server's name for it.
String _name(Localization l10n, AssistantPayer p) =>
    p.label.isEmpty ? l10n.lookup('client') : p.label;

/// "Pays in 41 days on average", "7 of 12 paid after the due date".
List<String> _habits(Localization l10n, AssistantPayer p) => [
  p.averageDays <= 1
      ? l10n.lookup('assistant_payers_day')
      : l10n.lookup('assistant_payers_days', {'count': '${p.averageDays}'}),
  p.paid == 1
      ? l10n.lookup(
          p.late == 0
              ? 'assistant_payers_on_time'
              : 'assistant_payers_late_one',
        )
      : l10n.lookup('assistant_payers_late', {
          'late': '${p.late}',
          'count': '${p.paid}',
        }),
];

List<String> _how(Localization l10n, AssistantPayersAnswer a) => [
  if (!a.oneClient) l10n.lookup('assistant_payers_how'),
  if (a.payers.isNotEmpty) l10n.lookup('assistant_payers_days_how'),
  if (a.ownRecordsOnly) l10n.lookup('assistant_own_records'),
];

/// The clients who have paid after the due date, the most often first: what
/// happened, and nothing of what it might say about them.
class AssistantPayersView extends StatelessWidget {
  const AssistantPayersView({
    super.key,
    required this.answer,
    this.scope = const AssistantAnswerScope(),
  });

  final AssistantPayersAnswer answer;
  final AssistantAnswerScope scope;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final l10n = Localization.of(context)!;
    final pad = InSpacing.lg(context);
    final say = scope.onSay;
    final average = answer.averageDays;
    final how = _how(l10n, answer);
    return AssistantAnswerCard(
      children: [
        AssistantAnswerHeading(
          icon: Icons.event_outlined,
          title: _title(l10n, answer),
          subtitle: average == null || average <= 1
              ? ''
              : context.tr('assistant_payers_average', {'count': '$average'}),
        ),
        const SizedBox(height: InSpacing.sm),
        if (answer.payers.isEmpty)
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(pad, 0, pad, InSpacing.sm),
            child: Text(
              _none(l10n, answer),
              style: TextStyle(color: theme.ink2),
            ),
          )
        else
          DashboardRecordRows(
            rows: [
              for (final p in answer.payers)
                _Payer(payer: p, onOpen: scope.onOpenRecord),
            ],
          ),
        const SizedBox(height: InSpacing.sm),
        if (how.isNotEmpty) AssistantAnswerFootnote(how),
        // Who hasn't paid at all isn't here: these are.
        if (!answer.oneClient && say != null) ...[
          const AssistantAnswerRule(),
          AssistantTapRow(
            icon: Icons.schedule,
            text: context.tr('assistant_starter_overdue'),
            onTap: () => say(context.tr('assistant_starter_overdue')),
          ),
        ],
      ],
    );
  }
}

class _Payer extends StatelessWidget {
  const _Payer({required this.payer, required this.onOpen});

  final AssistantPayer payer;
  final AssistantOpenRecord? onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final l10n = Localization.of(context)!;
    final open = onOpen;
    return MergeSemantics(
      child: Semantics(
        button: open != null,
        child: InkWell(
          onTap: open == null ? null : () => open('clients', payer.clientId),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: Env.isTouchPrimary ? 48 : 36,
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: InSpacing.lg(context),
                vertical: InSpacing.sm,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _name(l10n, payer),
                          style: TextStyle(
                            color: theme.ink,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        for (final habit in _habits(l10n, payer))
                          Text(
                            habit,
                            style: TextStyle(color: theme.ink2, fontSize: 13),
                          ),
                      ],
                    ),
                  ),
                  if (open != null) ...[
                    const SizedBox(width: InSpacing.xs),
                    Icon(Icons.chevron_right, size: 18, color: theme.ink3),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
