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
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/features/assistant/answers/answer_parts.dart';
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

/// What the card says where it lists nothing: never more than was checked.
String _clearKey(AssistantFindingsAnswer a) => a.suggestions
    ? a.isNew
          ? 'assistant_usage_new'
          : 'assistant_usage_none'
    : a.unchecked.isEmpty
    ? 'assistant_review_clear'
    : 'assistant_review_clear_here';

/// What it says under that.
String _clearWhyKey(AssistantFindingsAnswer a) {
  if (a.suggestions) {
    return a.isPartial
        ? 'assistant_review_clear_here_why'
        : '${_clearKey(a)}_why';
  }
  if (a.unchecked.isEmpty) return 'assistant_review_clear_why';
  return switch (a.gap) {
    AssistantGap.sync => 'assistant_review_clear_here_why',
    AssistantGap.owing => 'assistant_review_clear_owing_why',
    AssistantGap.archived => 'assistant_review_clear_archived_why',
  };
}

String _headline(Localization l10n, AssistantFindingsAnswer a) =>
    a.findings.isEmpty
    ? l10n.lookup(_clearKey(a))
    : a.suggestions
    ? l10n.lookup('assistant_findings_helps')
    : _counted(l10n, 'assistant_review_found', a.findings.length);

String _passed(Localization l10n, int count) =>
    _counted(l10n, 'assistant_review_passed', count);

String _unproven(Localization l10n, int count) =>
    _counted(l10n, 'assistant_review_unproven', count);

String _notForThem(Localization l10n, int count) =>
    _counted(l10n, 'assistant_review_hidden', count);

String _title(Localization l10n, AssistantFinding f) =>
    l10n.lookup(f.titleKey, {'count': '${f.count}'});

/// Why it matters, or what it is suggested from; a name in it is isolated, so
/// that it never reorders the sentence around it.
String _why(Localization l10n, AssistantFinding f) => l10n.lookup(f.whyKey, {
  'count': '${f.count}',
  'client': '\u2068${f.name}\u2069',
});

/// Who it is about: "Acme, +2", the name isolated so that it never reorders
/// what follows it.
String _who(AssistantFinding f) => f.name.isEmpty || f.check.isSuggestion
    ? ''
    : f.others == 0
    ? f.name
    : '\u2068${f.name}\u2069, \u2066+${f.others}\u2069';

List<String> _amounts(AssistantFinding f, Formatter? formatter) => [
  if (formatter != null)
    for (final e in f.tally.amounts.entries)
      formatter.money(e.value, currencyId: e.key),
];

/// The findings shown before Show all.
const int _kShown = 6;

/// The account looked over: what is worth doing something about, by section,
/// each with its one button, or (there is only something to look at) opening
/// when tapped; the rest of the checks, put away.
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
  /// devices. Put back as it was where that couldn't be saved.
  Future<void> _dismiss(AssistantCheck check, {required bool dismissed}) async {
    void show(bool dismissed) => dismissed
        ? _answer.dismissed.add(check)
        : _answer.dismissed.remove(check);
    setState(() => show(dismissed));
    final settings = context.read<Services>().userSettings;
    final companyId = _answer.companyId;
    bool saved;
    try {
      saved =
          await settings.patchSettings(
            companyId: companyId,
            patch: {
              '$kAssistantDismissedPath.${check.id}': dismissed ? true : null,
              // Having it back undoes what was said of it as a suggestion too.
              if (check.twin case final twin? when !dismissed)
                '$kAssistantDismissedPath.${twin.id}': null,
            },
          ) ||
          // Nothing to change is as good, where that is what it already says.
          check.isDismissed(
                assistantDismissed(await settings.getSettings(companyId)),
              ) ==
              dismissed;
    } catch (_) {
      saved = false;
    }
    if (saved) return;
    show(!dismissed);
    if (!mounted) return;
    setState(() {});
    Notify.error(context, context.tr('assistant_not_saved'));
  }

  bool _hasButton(AssistantFinding f) => _FindingRow.buttonOf(
    _answer.fixes[f.check],
    widget.scope,
    f.check.isOptional,
  );

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final findings = _answer.findings;
    final shown = _all
        ? findings
        : findings.take(assistantRowsShown(findings.length, _kShown)).toList();
    final say = widget.scope.onSay;
    // The one button that stands out: the first there is.
    final first = [
      for (final f in shown)
        if (!_answer.dismissed.contains(f.check) && _hasButton(f)) f,
    ].firstOrNull;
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
                onUndo: () => unawaited(_dismiss(f.check, dismissed: false)),
              )
            else
              _FindingRow(
                finding: f,
                fix: _answer.fixes[f.check],
                scope: widget.scope,
                leads: identical(f, first),
                onDismiss: f.check.isOptional
                    ? () => _dismiss(f.check, dismissed: true)
                    : null,
              ),
          ],
          if (findings.isNotEmpty) const SizedBox(height: InSpacing.sm),
          if (shown.length < findings.length) ...[
            rule,
            AssistantShowAllRow(count: findings.length, onTap: _showAll),
          ],
          if (_answer.passed.isNotEmpty || _answer.unproven.isNotEmpty) ...[
            rule,
            _Checks(
              answer: _answer,
              onToggle: () =>
                  setState(() => _answer.showsChecks = !_answer.showsChecks),
            ),
          ],
          if (_answer.notForThem.isNotEmpty) ...[
            rule,
            AssistantTapRow(
              icon: Icons.visibility_off_outlined,
              iconColor: theme.ink3,
              text: _notForThem(
                Localization.of(context)!,
                _answer.notForThem.length,
              ),
              onTap: () => setState(
                () => _answer.showsNotForThem = !_answer.showsNotForThem,
              ),
              open: _answer.showsNotForThem,
            ),
            if (_answer.showsNotForThem)
              for (final f in _answer.notForThem)
                if (_answer.dismissed.contains(f.check))
                  _PutAway(
                    finding: f,
                    onShow: () => _dismiss(f.check, dismissed: false),
                  )
                else
                  _FindingRow(
                    finding: f,
                    fix: _answer.fixes[f.check],
                    scope: widget.scope,
                    onDismiss: () => _dismiss(f.check, dismissed: true),
                  ),
          ],
          // Nothing wrong is when there is time for something new.
          if (_answer.offersSuggestions &&
              !_answer.suggestions &&
              say != null) ...[
            rule,
            AssistantTapRow(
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

/// Nothing to look at: good news, as far as it goes.
class _AllClear extends StatelessWidget {
  const _AllClear({required this.answer});

  final AssistantFindingsAnswer answer;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    // Only what was all checked gets the green tick.
    final clear = answer.suggestions
        ? !answer.isNew && !answer.isPartial
        : answer.unchecked.isEmpty;
    return Padding(
      padding: EdgeInsets.all(InSpacing.lg(context)),
      child: Row(
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: clear ? theme.paidSoft : theme.surfaceAlt,
              borderRadius: BorderRadius.circular(InRadii.r2),
            ),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Icon(
                answer.suggestions
                    ? Icons.lightbulb_outline
                    : clear
                    ? Icons.check_circle_outline
                    : Icons.devices_outlined,
                size: 24,
                color: clear ? theme.paid : theme.ink3,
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
                  context.tr(_clearWhyKey(answer)),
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
            color: context.inTheme.ink2,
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
    this.leads = false,
  });

  final AssistantFinding finding;
  final AssistantFix? fix;
  final AssistantAnswerScope scope;
  final VoidCallback? onDismiss;

  /// Its button is the one that stands out.
  final bool leads;

  /// What [fix] comes to in [scope], where it can be had.
  static AssistantFix? _fixIn(AssistantFix? fix, AssistantAnswerScope scope) =>
      switch (fix) {
        AssistantSayFix() when scope.onSay != null => fix,
        AssistantSayFix(:final otherwise) when scope.onOpenLink != null =>
          otherwise,
        AssistantOpenFix() when scope.onOpenLink != null => fix,
        _ => null,
      };

  /// Whether [fix] is a button, rather than somewhere the whole row goes to
  /// look. A row with a second button ([dismissible]) has both.
  static bool buttonOf(
    AssistantFix? fix,
    AssistantAnswerScope scope,
    bool dismissible,
  ) => switch (_fixIn(fix, scope)) {
    null => false,
    final fix => dismissible || fix.labelKey != 'view',
  };

  /// What it does when tapped: its words, and nothing just now where it can't;
  /// null where there is nothing to do.
  (String, VoidCallback?)? _action(BuildContext context) {
    switch (_fixIn(fix, scope)) {
      case AssistantSayFix(:final labelKey, :final textKey, :final params):
        final text = context.tr(textKey, params);
        return (labelKey, scope.busy ? null : () => scope.onSay!(text));
      case AssistantOpenFix(:final labelKey, :final link):
        return (labelKey, () => scope.onOpenLink!(link));
      case null:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final l10n = Localization.of(context)!;
    final title = _title(l10n, finding);
    final why = _why(l10n, finding);
    final who = _who(finding);
    final amounts = _amounts(finding, scope.formatter);
    final action = _action(context);
    final button = buttonOf(fix, scope, onDismiss != null) ? action : null;
    final open = button == null ? action?.$2 : null;
    final plan = fix?.link.plan;

    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // The amounts in a column at the end, or under the title where there's
        // no room beside it.
        SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: InSpacing.sm,
            children: [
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
                  if (plan != null) AssistantPlanBadge(plan),
                ],
              ),
              if (amounts.isNotEmpty)
                Wrap(
                  spacing: InSpacing.sm,
                  children: [
                    for (final amount in amounts)
                      LtrText(
                        amount,
                        style: moneyTextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: theme.ink,
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
        Text(why, style: TextStyle(color: theme.ink2, fontSize: 13)),
        if (who.isNotEmpty)
          Text(
            who,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: theme.ink2, fontSize: 12.5),
          ),
      ],
    );
    final height = Size(64, Env.isTouchPrimary ? InSizes.touchTarget : 32);
    final buttonStyle = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(height),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 12),
      ),
      // A desktop's density would make it a pill.
      visualDensity: VisualDensity.standard,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    final chevron = Icon(Icons.chevron_right, size: 18, color: theme.ink3);
    final row = Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        InSpacing.lg(context),
        InSpacing.sm,
        InSpacing.lg(context),
        button == null ? InSpacing.sm : InSpacing.xs,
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
                // The chevron's room on every row, so that the amounts line
                // up.
                Row(
                  children: [
                    Expanded(
                      // The button says all of it: read here too, the row
                      // would be two nodes saying one thing.
                      child: button == null
                          ? MergeSemantics(child: words)
                          : ExcludeSemantics(child: words),
                    ),
                    SizedBox(
                      width: 18 + InSpacing.xs,
                      child: open == null
                          ? null
                          : Align(
                              alignment: AlignmentDirectional.centerEnd,
                              child: chevron,
                            ),
                    ),
                  ],
                ),
                if (button != null || onDismiss != null)
                  Padding(
                    padding: const EdgeInsets.only(top: InSpacing.xs + 2),
                    child: Wrap(
                      spacing: InSpacing.sm,
                      runSpacing: InSpacing.xs,
                      children: [
                        if (button case (final labelKey, final onTap))
                          OutlinedButton(
                            // Picked out as the first follow-up is: filled
                            // is for what happens at the tap, and this only
                            // leads there.
                            style: leads
                                ? buttonStyle.copyWith(
                                    backgroundColor: WidgetStatePropertyAll(
                                      theme.accentSoft,
                                    ),
                                    foregroundColor: WidgetStatePropertyAll(
                                      theme.accentInk,
                                    ),
                                    side: WidgetStatePropertyAll(
                                      BorderSide(
                                        color: theme.accent.withValues(
                                          alpha: 0.4,
                                        ),
                                      ),
                                    ),
                                  )
                                : buttonStyle,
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
                              minimumSize: height,
                              padding: const EdgeInsets.symmetric(
                                horizontal: InSpacing.sm,
                              ),
                              visualDensity: VisualDensity.standard,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              foregroundColor: theme.ink2,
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
    if (open == null) return row;
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(onTap: open, child: row),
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
                finding.check.isSuggestion
                    ? context.tr('assistant_dismissed', {
                        'feature': _title(Localization.of(context)!, finding),
                      })
                    : context.tr('assistant_dismissed_check', {
                        'check': context.tr(finding.check.nameKey),
                      }),
                style: TextStyle(color: theme.ink2, fontSize: 13),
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

/// A finding the user said before is not for them, and the way to have it
/// back.
class _PutAway extends StatelessWidget {
  const _PutAway({required this.finding, required this.onShow});

  final AssistantFinding finding;
  final VoidCallback onShow;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final title = _title(Localization.of(context)!, finding);
    final pad = InSpacing.lg(context);
    return Padding(
      // Under the words, not the icon.
      padding: EdgeInsetsDirectional.fromSTEB(
        pad + 18 + InSpacing.sm + 2,
        0,
        pad - InSpacing.sm,
        InSpacing.xs,
      ),
      // Beside it, or under it at a large text size.
      child: Wrap(
        spacing: InSpacing.sm,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(title, style: TextStyle(color: theme.ink2, fontSize: 13)),
          TextButton(
            style: TextButton.styleFrom(
              minimumSize: Size(
                64,
                Env.isTouchPrimary ? InSizes.touchTarget : 32,
              ),
              padding: const EdgeInsets.symmetric(horizontal: InSpacing.sm),
            ),
            onPressed: onShow,
            child: Text(
              context.tr('assistant_show_again'),
              style: const TextStyle(fontSize: 13),
              semanticsLabel: '${context.tr('assistant_show_again')}, $title',
            ),
          ),
        ],
      ),
    );
  }
}

/// The checks that found nothing: how many passed, and, opened, which. Those
/// that found nothing here and prove nothing by it are never counted with
/// them: inside, they are said to be what they are.
class _Checks extends StatelessWidget {
  const _Checks({required this.answer, required this.onToggle});

  final AssistantFindingsAnswer answer;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final l10n = Localization.of(context)!;
    final pad = InSpacing.lg(context);
    final passed = answer.passed;
    final unproven = answer.unproven;
    // A note under the card already says what a Sync would do for them.
    final why = answer.unchecked.isEmpty || answer.isPartial
        ? ''
        : context.tr(_clearWhyKey(answer));
    Widget line(String text, {bool strong = false}) => Padding(
      padding: EdgeInsets.only(top: strong ? InSpacing.sm : 2, bottom: 2),
      child: Text(
        text,
        style: TextStyle(
          color: theme.ink2,
          fontSize: 13,
          fontWeight: strong ? FontWeight.w600 : null,
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AssistantTapRow(
          icon: passed.isEmpty
              ? Icons.radio_button_unchecked
              : Icons.check_circle_outline,
          iconColor: passed.isEmpty ? theme.ink3 : theme.paid,
          text: passed.isEmpty
              ? _unproven(l10n, unproven.length)
              : _passed(l10n, passed.length),
          onTap: onToggle,
          open: answer.showsChecks,
        ),
        if (answer.showsChecks)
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
                for (final check in passed) line(context.tr(check.nameKey)),
                if (passed.isNotEmpty && unproven.isNotEmpty)
                  line(_unproven(l10n, unproven.length), strong: true),
                for (final check in unproven) line(context.tr(check.nameKey)),
                if (why.isNotEmpty) line(why),
              ],
            ),
          ),
      ],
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
