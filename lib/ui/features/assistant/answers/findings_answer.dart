import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/services.dart';
import 'package:admin/domain/assistant/assistant_account_review.dart';
import 'package:admin/domain/assistant/assistant_findings_answer.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/features/assistant/answers/assistant_answer_view.dart';
import 'package:admin/ui/features/assistant/answers/links_answer.dart';
import 'package:admin/ui/features/assistant/assistant_reply.dart';
import 'package:admin/ui/features/assistant/tools/account_tools.dart';
import 'package:admin/utils/formatting.dart';

/// How the account review is drawn, copied and read aloud.
final AssistantAnswerSpec kAssistantFindingsSpec = AssistantAnswerSpec(
  build: (context, answer, scope) => AssistantFindingsView(
    answer: answer as AssistantFindingsAnswer,
    scope: scope,
  ),
  copyText: (l10n, answer, formatter) {
    final review = answer as AssistantFindingsAnswer;
    return [
      _headline(l10n, review),
      for (final f in review.findings)
        [
          _title(l10n, f),
          _amounts(f, formatter).join(', '),
          _why(l10n, f),
        ].where((s) => s.isNotEmpty).join(' · '),
      if (review.passed.isNotEmpty) _passed(l10n, review.passed.length),
      if (review.unproven.isNotEmpty) _unproven(l10n, review.unproven.length),
    ].join('\n');
  },
  announce: (l10n, answer, _) {
    final review = answer as AssistantFindingsAnswer;
    return [
      _headline(l10n, review),
      for (final f in review.findings) _title(l10n, f),
      if (review.passed.isNotEmpty) _passed(l10n, review.passed.length),
      if (review.unproven.isNotEmpty) _unproven(l10n, review.unproven.length),
    ].join('. ');
  },
);

String _counted(Localization l10n, String key, int count) =>
    l10n.lookup(count == 1 ? '${key}_one' : '${key}_many', {'count': '$count'});

String _headline(Localization l10n, AssistantFindingsAnswer a) =>
    a.findings.isEmpty
    ? l10n.lookup(
        a.suggestions
            ? 'assistant_usage_none'
            : a.unproven.isEmpty
            ? 'assistant_review_clear'
            : 'assistant_review_clear_here',
      )
    : a.suggestions
    ? l10n.lookup('assistant_findings_helps')
    : _counted(l10n, 'assistant_review_found', a.findings.length);

String _passed(Localization l10n, int count) =>
    _counted(l10n, 'assistant_review_passed', count);

String _unproven(Localization l10n, int count) =>
    _counted(l10n, 'assistant_review_unproven', count);

String _title(Localization l10n, AssistantFinding f) =>
    l10n.lookup(f.titleKey, {'count': '${f.count}'});

/// Why it matters, or what it is suggested from; a name in it is isolated, so
/// that it never reorders the sentence around it.
String _why(Localization l10n, AssistantFinding f) => l10n.lookup(f.whyKey, {
  'count': '${f.count}',
  'client': '\u2068${f.name}\u2069',
});

/// Who it is about: "Acme, +2".
String _who(AssistantFinding f) => f.name.isEmpty || f.check.isSuggestion
    ? ''
    : f.others == 0
    ? f.name
    : '${f.name}, +${f.others}';

List<String> _amounts(AssistantFinding f, Formatter? formatter) => [
  if (formatter != null)
    for (final e in f.tally.amounts.entries)
      formatter.money(e.value, currencyId: e.key),
];

/// The findings shown before Show all.
const int _kShown = 6;

/// The account looked over: what is worth doing something about, by section,
/// each with its one button; the rest of the checks, put away.
class AssistantFindingsView extends StatefulWidget {
  const AssistantFindingsView({
    super.key,
    required this.answer,
    this.scope = const AssistantAnswerScope(),
  });

  final AssistantFindingsAnswer answer;
  final AssistantAnswerScope scope;

  @override
  State<AssistantFindingsView> createState() => _AssistantFindingsViewState();
}

class _AssistantFindingsViewState extends State<AssistantFindingsView> {
  AssistantFindingsAnswer get _answer => widget.answer;

  late bool _all = widget.scope.expanded;

  void _showAll() {
    widget.scope.onExpand?.call();
    setState(() => _all = true);
  }

  /// "Not for me", or taking that back: here at once, and on the user's other
  /// devices.
  void _dismiss(AssistantCheck check, {required bool dismissed}) {
    setState(() {
      dismissed
          ? _answer.dismissed.add(check)
          : _answer.dismissed.remove(check);
    });
    unawaited(
      context.read<Services>().userSettings.patchSettings(
        companyId: _answer.companyId,
        patch: {
          '$kAssistantDismissedPath.${check.id}': dismissed ? true : null,
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final findings = _answer.findings;
    final shown = _all ? findings : findings.take(_kShown).toList();
    final say = widget.scope.onSay;
    final rule = Divider(height: 1, thickness: 1, color: theme.border);
    return Material(
      color: theme.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(InRadii.r2),
        side: BorderSide(color: theme.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (findings.isEmpty)
            _AllClear(answer: _answer)
          else
            _Headline(answer: _answer),
          if (_answer.suggestions) const SizedBox(height: InSpacing.xs),
          for (final (i, f) in shown.indexed) ...[
            if (!_answer.suggestions &&
                (i == 0 || shown[i - 1].check.section != f.check.section))
              _SectionHeading(f.check.section),
            if (_answer.dismissed.contains(f.check))
              _Dismissed(
                finding: f,
                onUndo: () => _dismiss(f.check, dismissed: false),
              )
            else
              _FindingRow(
                finding: f,
                fix: _answer.fixes[f.check],
                scope: widget.scope,
                onDismiss: f.check.isSuggestion
                    ? () => _dismiss(f.check, dismissed: true)
                    : null,
              ),
          ],
          if (findings.isNotEmpty) const SizedBox(height: InSpacing.sm),
          if (shown.length < findings.length) ...[
            rule,
            AssistantShowAllRow(count: findings.length, onTap: _showAll),
          ],
          if (_answer.passed.isNotEmpty) ...[
            rule,
            _Checks(
              icon: Icons.check_circle_outline,
              color: theme.paid,
              text: (l10n, n) => _passed(l10n, n),
              checks: _answer.passed,
              open: _answer.showsPassed,
              onToggle: () =>
                  setState(() => _answer.showsPassed = !_answer.showsPassed),
            ),
          ],
          if (_answer.unproven.isNotEmpty) ...[
            rule,
            _Checks(
              icon: Icons.radio_button_unchecked,
              color: theme.ink3,
              text: (l10n, n) => _unproven(l10n, n),
              checks: _answer.unproven,
              open: _answer.showsUnproven,
              onToggle: () => setState(
                () => _answer.showsUnproven = !_answer.showsUnproven,
              ),
            ),
          ],
          // Nothing wrong is when there is time for something new.
          if (_answer.offersSuggestions &&
              !_answer.suggestions &&
              say != null) ...[
            rule,
            _TapRow(
              icon: Icons.lightbulb_outline,
              text: context.tr('assistant_starter_usage'),
              onTap: () => say(context.tr('assistant_starter_usage')),
            ),
          ],
        ],
      ),
    );
  }
}

/// How many things there are to look at.
class _Headline extends StatelessWidget {
  const _Headline({required this.answer});

  final AssistantFindingsAnswer answer;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final pad = InSpacing.lg(context);
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(pad, pad, pad, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            answer.suggestions
                ? Icons.lightbulb_outline
                : Icons.fact_check_outlined,
            size: 18,
            color: theme.accentInk,
          ),
          const SizedBox(width: InSpacing.sm + 2),
          Expanded(
            child: Semantics(
              header: true,
              headingLevel: 2,
              child: Text(
                _headline(Localization.of(context)!, answer),
                style: TextStyle(
                  color: theme.ink,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Nothing to look at, which is good news and looks it.
class _AllClear extends StatelessWidget {
  const _AllClear({required this.answer});

  final AssistantFindingsAnswer answer;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return Padding(
      padding: EdgeInsets.all(InSpacing.lg(context)),
      child: Row(
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: theme.paidSoft,
              borderRadius: BorderRadius.circular(InRadii.r2),
            ),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Icon(
                answer.suggestions
                    ? Icons.thumb_up_outlined
                    : Icons.check_circle_outline,
                size: 24,
                color: theme.paid,
              ),
            ),
          ),
          const SizedBox(width: InSpacing.sm + 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  headingLevel: 2,
                  child: Text(
                    _headline(Localization.of(context)!, answer),
                    style: TextStyle(
                      color: theme.ink,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  context.tr(
                    answer.suggestions
                        ? 'assistant_usage_none_why'
                        : 'assistant_review_clear_why',
                  ),
                  style: TextStyle(color: theme.ink2, fontSize: 13),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading(this.section);

  final AssistantFindingSection section;

  @override
  Widget build(BuildContext context) {
    final pad = InSpacing.lg(context);
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(pad, InSpacing.sm + 4, pad, 0),
      child: Semantics(
        header: true,
        headingLevel: 3,
        child: Text(
          context.tr('assistant_findings_${section.name}'),
          style: TextStyle(
            color: context.inTheme.ink3,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

/// One finding: what, how much, why it matters, and the way to deal with it.
/// One node to a screen reader, whose action is that way; "Not for me" is its
/// own.
class _FindingRow extends StatelessWidget {
  const _FindingRow({
    required this.finding,
    required this.fix,
    required this.scope,
    required this.onDismiss,
  });

  final AssistantFinding finding;
  final AssistantFix? fix;
  final AssistantAnswerScope scope;
  final VoidCallback? onDismiss;

  /// The button: its words, and what it does; null where it can do nothing.
  (String, VoidCallback)? _button(BuildContext context) {
    final fix = this.fix;
    final say = scope.onSay;
    final open = scope.onOpenLink;
    if (fix is AssistantSayFix && say != null) {
      final text = context.tr(fix.textKey);
      return (fix.labelKey, () => say(text));
    }
    if (fix == null || open == null) return null;
    final shown = fix is AssistantSayFix ? fix.otherwise : fix;
    return (shown.labelKey, () => open(shown.link));
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final l10n = Localization.of(context)!;
    final title = _title(l10n, finding);
    final why = _why(l10n, finding);
    final who = _who(finding);
    final amounts = _amounts(finding, scope.formatter);
    final button = _button(context);
    final plan = fix?.link.plan;

    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // The amount beside the title, or under it where there's no room.
        Wrap(
          spacing: InSpacing.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              title,
              style: TextStyle(
                color: theme.ink,
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
            for (final amount in amounts)
              LtrText(
                amount,
                style: moneyTextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: theme.ink,
                ),
              ),
            if (plan != null) AssistantPlanBadge(plan),
          ],
        ),
        Text(why, style: TextStyle(color: theme.ink2, fontSize: 13)),
        if (who.isNotEmpty)
          Text(
            who,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: theme.ink3, fontSize: 12.5),
          ),
      ],
    );
    final style = OutlinedButton.styleFrom(
      minimumSize: Size(64, Env.isTouchPrimary ? InSizes.touchTarget : 32),
      padding: const EdgeInsets.symmetric(horizontal: 12),
    );
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        InSpacing.lg(context),
        InSpacing.sm,
        InSpacing.lg(context),
        InSpacing.xs,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              assistantCheckIcon(finding.check),
              size: 18,
              color: theme.accentInk,
            ),
          ),
          const SizedBox(width: InSpacing.sm + 2),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // The button says all of it: read here too, the row would be
                // two nodes saying one thing.
                if (button == null)
                  MergeSemantics(child: words)
                else
                  ExcludeSemantics(child: words),
                if (button != null || onDismiss != null)
                  Padding(
                    padding: const EdgeInsets.only(top: InSpacing.xs + 2),
                    child: Wrap(
                      spacing: InSpacing.sm,
                      runSpacing: InSpacing.xs,
                      children: [
                        if (button case (final labelKey, final onTap))
                          OutlinedButton(
                            style: style,
                            onPressed: onTap,
                            child: Text(
                              context.tr(labelKey),
                              // On the text: a button's own `textStyle` would
                              // lose the app's font.
                              style: const TextStyle(fontSize: 13),
                              semanticsLabel: [
                                title,
                                ...amounts,
                                if (plan != null)
                                  context.tr(
                                    plan.name == 'enterprise'
                                        ? 'enterprise'
                                        : 'pro',
                                  ),
                                why,
                                who,
                                context.tr(labelKey),
                              ].where((s) => s.isNotEmpty).join('. '),
                            ),
                          ),
                        if (onDismiss case final dismiss?)
                          TextButton(
                            style: TextButton.styleFrom(
                              minimumSize: style.minimumSize?.resolve(const {}),
                              padding: const EdgeInsets.symmetric(
                                horizontal: InSpacing.sm,
                              ),
                              foregroundColor: theme.ink3,
                            ),
                            onPressed: dismiss,
                            child: Text(
                              context.tr('assistant_not_for_me'),
                              style: const TextStyle(fontSize: 13),
                              semanticsLabel:
                                  '${context.tr('assistant_not_for_me')}, '
                                  '$title',
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A suggestion the user said is not for them, until they leave: with the way
/// back, since the tap is remembered everywhere.
class _Dismissed extends StatelessWidget {
  const _Dismissed({required this.finding, required this.onUndo});

  final AssistantFinding finding;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        InSpacing.lg(context),
        InSpacing.xs,
        InSpacing.lg(context) - InSpacing.sm,
        InSpacing.xs,
      ),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(
                context.tr('assistant_dismissed', {
                  'feature': _title(Localization.of(context)!, finding),
                }),
                style: TextStyle(color: theme.ink3, fontSize: 13),
              ),
            ),
          ),
          TextButton(
            style: TextButton.styleFrom(
              minimumSize: Size(
                64,
                Env.isTouchPrimary ? InSizes.touchTarget : 32,
              ),
            ),
            onPressed: onUndo,
            child: Text(context.tr('undo')),
          ),
        ],
      ),
    );
  }
}

/// Checks that found nothing: how many, and, opened, which.
class _Checks extends StatelessWidget {
  const _Checks({
    required this.icon,
    required this.color,
    required this.text,
    required this.checks,
    required this.open,
    required this.onToggle,
  });

  final IconData icon;
  final Color color;
  final String Function(Localization l10n, int count) text;
  final List<AssistantCheck> checks;
  final bool open;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final pad = InSpacing.lg(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TapRow(
          icon: icon,
          iconColor: color,
          text: text(Localization.of(context)!, checks.length),
          onTap: onToggle,
          open: open,
        ),
        if (open)
          Padding(
            // Under the words, not the icon.
            padding: EdgeInsetsDirectional.fromSTEB(
              pad + 18 + InSpacing.sm + 2,
              0,
              pad,
              InSpacing.sm + 2,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final check in checks)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Text(
                      context.tr(check.nameKey),
                      style: TextStyle(color: theme.ink2, fontSize: 13),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// A row of the card that is one button; [open] where it opens and closes.
class _TapRow extends StatelessWidget {
  const _TapRow({
    required this.icon,
    required this.text,
    required this.onTap,
    this.iconColor,
    this.open,
  });

  final IconData icon;
  final Color? iconColor;
  final String text;
  final VoidCallback onTap;
  final bool? open;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final open = this.open;
    return MergeSemantics(
      child: Semantics(
        button: true,
        expanded: open,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: Env.isTouchPrimary ? 48 : 36,
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: InSpacing.lg(context),
                vertical: InSpacing.xs + 2,
              ),
              child: Row(
                children: [
                  Icon(icon, size: 18, color: iconColor ?? theme.accentInk),
                  const SizedBox(width: InSpacing.sm + 2),
                  Expanded(
                    child: Text(
                      text,
                      style: TextStyle(color: theme.ink2, fontSize: 13),
                    ),
                  ),
                  const SizedBox(width: InSpacing.xs),
                  Icon(
                    switch (open) {
                      null => Icons.chevron_right,
                      true => Icons.expand_less,
                      false => Icons.expand_more,
                    },
                    size: 18,
                    color: theme.ink3,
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

/// What a check looks at, as the app draws it elsewhere.
IconData assistantCheckIcon(AssistantCheck check) => switch (check) {
  AssistantCheck.overdue => Icons.schedule,
  AssistantCheck.failedPayments => Icons.credit_card_off_outlined,
  AssistantCheck.undelivered => Icons.unsubscribe_outlined,
  AssistantCheck.drafts => Icons.drafts_outlined,
  AssistantCheck.tasks || AssistantCheck.useTasks => Icons.timer_outlined,
  AssistantCheck.expenses ||
  AssistantCheck.useExpenses => Icons.receipt_outlined,
  AssistantCheck.expiringQuotes ||
  AssistantCheck.expiredQuotes ||
  AssistantCheck.useQuotes => Icons.request_quote_outlined,
  AssistantCheck.deletedClients => Icons.person_off_outlined,
  AssistantCheck.onlinePayments ||
  AssistantCheck.testPayments ||
  AssistantCheck.useOnlinePayments => Icons.credit_card_outlined,
  AssistantCheck.reminders ||
  AssistantCheck.useReminders => Icons.notifications_outlined,
  AssistantCheck.bankConnections ||
  AssistantCheck.useBankFeeds => Icons.account_balance_outlined,
  AssistantCheck.logo => Icons.image_outlined,
  AssistantCheck.address => Icons.business_outlined,
  AssistantCheck.taxNumber => Icons.badge_outlined,
  AssistantCheck.unsynced => Icons.cloud_off_outlined,
  AssistantCheck.unapplied => Icons.payments_outlined,
  AssistantCheck.credits => Icons.credit_score_outlined,
  AssistantCheck.clientEmails => Icons.alternate_email,
  AssistantCheck.pausedRecurring => Icons.pause_circle_outline,
  AssistantCheck.endingRecurring => Icons.event_busy_outlined,
  AssistantCheck.useRecurring => Icons.autorenew,
  AssistantCheck.useEInvoicing => Icons.electric_bolt_outlined,
};
