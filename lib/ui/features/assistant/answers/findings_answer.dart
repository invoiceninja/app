import 'dart:async';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/services.dart';
import 'package:admin/domain/assistant/assistant_account_review.dart';
import 'package:admin/domain/assistant/assistant_findings_answer.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/features/assistant/answers/assistant_answer_view.dart';
import 'package:admin/ui/features/assistant/answers/links_answer.dart';
import 'package:admin/ui/features/assistant/assistant_reply.dart';
import 'package:admin/ui/features/assistant/assistant_style.dart';
import 'package:admin/ui/features/assistant/assistant_suggestion_chips.dart';
import 'package:admin/ui/features/assistant/tools/account_tools.dart';
import 'package:admin/utils/formatting.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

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

  /// A new account's: only things to set up, as a list to work through.
  bool get _isSetup =>
      !_answer.suggestions &&
      _answer.findings.isNotEmpty &&
      _answer.findings.every(
        (f) => f.check.section == AssistantFindingSection.setup,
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
    Widget row(AssistantFinding f) => _answer.dismissed.contains(f.check)
        ? _Dismissed(
            finding: f,
            onUndo: () => unawaited(_dismiss(f.check, dismissed: false)),
          )
        : _FindingRow(
            finding: f,
            fix: _answer.fixes[f.check],
            scope: widget.scope,
            leads: identical(f, first),
            ticks: _isSetup,
            onDismiss: f.check.isOptional
                ? () => _dismiss(f.check, dismissed: true)
                : null,
          );
    // The rest of the checks, under the last of the cards.
    final rest = [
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
        _FoldRow(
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
    ];
    final sections = [
      for (final section in AssistantFindingSection.values)
        if (shown.where((f) => f.check.section == section).toList()
            case final some when some.isNotEmpty)
          (section, some),
    ];
    Widget card(List<Widget> children) => AssistantCard(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        if (sections.isEmpty) card([_AllClear(answer: _answer), ...rest]),
        for (final (i, (section, some)) in sections.indexed)
          card([
            if (_isSetup)
              _Progress(answer: _answer)
            else
              _SectionHeading(
                section,
                total: section == AssistantFindingSection.money
                    ? _sum(findings)
                    : '',
              ),
            for (final (j, f) in some.indexed) ...[
              if (j > 0 || _isSetup) rule,
              row(f),
            ],
            if (i == sections.length - 1) ...rest,
          ]),
        // Nothing wrong is when there is time for something new.
        if (_answer.offersSuggestions && !_answer.suggestions && say != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: AssistantChip(
              label: context.tr('assistant_starter_usage'),
              onPressed: widget.scope.busy
                  ? null
                  : () => say(context.tr('assistant_starter_usage')),
            ),
          ),
      ],
    );
  }

  /// What the money at risk comes to; nothing where that is in two currencies,
  /// or is one amount, which its own row says.
  String _sum(List<AssistantFinding> findings) {
    final amounts = [
      for (final f in findings)
        if (f.check.section == AssistantFindingSection.money)
          ...f.tally.amounts.entries,
    ];
    final formatter = widget.scope.formatter;
    if (formatter == null ||
        amounts.length < 2 ||
        {for (final e in amounts) e.key}.length > 1) {
      return '';
    }
    return context.tr('assistant_amount_total', {
      'amount':
          '\u2066${formatter.money(amounts.map((e) => e.value).reduce((a, b) => a + b), currencyId: amounts.first.key)}\u2069',
    });
  }
}

/// How far along a new account is: what is left to set up, of all there is.
class _Progress extends StatelessWidget {
  const _Progress({required this.answer});

  final AssistantFindingsAnswer answer;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final l10n = Localization.of(context)!;
    final left = answer.findings
        .where((f) => !answer.dismissed.contains(f.check))
        .length;
    final done = answer.passed.length;
    final all = done + answer.findings.length;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(_kPad, _kPad, _kPad, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            children: [
              Semantics(
                header: true,
                headingLevel: 2,
                child: Text(
                  left == 0
                      ? l10n.lookup('assistant_review_clear')
                      : _counted(l10n, 'assistant_setup_left', left),
                  style: TextStyle(
                    color: theme.ink,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (done > 0)
                Text(
                  l10n.lookup('assistant_done_of', {
                    'done': '$done',
                    'total': '$all',
                  }),
                  style: TextStyle(
                    color: theme.ink2,
                    fontSize: 13,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
            ],
          ),
          if (done > 0)
            ExcludeSemantics(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(InRadii.r0),
                child: LinearProgressIndicator(
                  value: done / all,
                  minHeight: 6,
                  color: theme.paid,
                  backgroundColor: theme.border,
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
  const _SectionHeading(this.section, {this.total = ''});

  final AssistantFindingSection section;

  /// What all of it comes to.
  final String total;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(_kPad, _kPad, _kPad, 2),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        children: [
          AssistantCaps(
            context.tr('assistant_findings_${section.name}'),
            level: 2,
            color: section == AssistantFindingSection.money
                ? theme.warning
                : null,
          ),
          if (total.isNotEmpty)
            Text(
              total,
              style: TextStyle(
                color: theme.ink2,
                fontSize: 13,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
        ],
      ),
    );
  }
}

/// A card's inset.
const double _kPad = 16;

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
    this.ticks = false,
  });

  final AssistantFinding finding;
  final AssistantFix? fix;

  /// One of a list to work through: worded, and marked, as something to do.
  final bool ticks;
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
    final title = switch (_todo[finding.check]) {
      final key? when ticks => l10n.lookup(key),
      _ => _title(l10n, finding),
    };
    final why = _why(l10n, finding);
    final who = _who(finding);
    final amounts = _amounts(finding, scope.formatter);
    final action = _action(context);
    final button = buttonOf(fix, scope, onDismiss != null) ? action : null;
    final open = button == null ? action?.$2 : null;
    final plan = fix?.link.plan;
    // A question first, where it has both: the list is there to look at.
    final view = switch (fix) {
      AssistantSayFix(:final otherwise)
          when button != null &&
              onDismiss == null &&
              scope.onSay != null &&
              scope.onOpenLink != null &&
              otherwise.labelKey == 'view' =>
        () => scope.onOpenLink!(otherwise.link),
      _ => null,
    };
    final money = finding.check.section == AssistantFindingSection.money;

    final size = leads && money ? 16.0 : 15.0;
    final under =
        amounts.length > 1 || MediaQuery.textScalerOf(context).scale(14) > 20;
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 2,
      children: [
        // The amounts in a column at the end, or under the title at large text,
        // or where there are several.
        Flex(
          direction: under ? Axis.vertical : Axis.horizontal,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Flexible(
              flex: under ? 0 : 1,
              fit: under ? FlexFit.loose : FlexFit.tight,
              child: Wrap(
                spacing: InSpacing.sm,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: theme.ink,
                      fontSize: size,
                      fontWeight: FontWeight.w600,
                      height: 1.35,
                    ),
                  ),
                  if (plan != null) AssistantPlanBadge(plan),
                ],
              ),
            ),
            if (amounts.isNotEmpty) ...[
              if (!under) const SizedBox(width: 12),
              Wrap(
                spacing: InSpacing.sm,
                children: [
                  for (final amount in amounts)
                    LtrText(
                      amount,
                      style: assistantAmountStyle(
                        fontSize: size,
                        color: leads && money ? theme.warning : theme.ink,
                      ).copyWith(height: 1.35),
                    ),
                ],
              ),
            ],
          ],
        ),
        Text(
          why,
          style: TextStyle(color: theme.ink2, fontSize: 14, height: 1.45),
        ),
        if (who.isNotEmpty)
          Text(
            who,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: theme.ink2, fontSize: 13),
          ),
      ],
    );
    final height = Env.isTouchPrimary ? InSizes.touchTarget : 36.0;
    final buttonStyle = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(64, height)),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 16),
      ),
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(InRadii.r3)),
      ),
      // A desktop's density would make it a pill.
      visualDensity: VisualDensity.standard,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    final buttons = [
      if (button case (final labelKey, final onTap))
        (leads ? FilledButton.new : OutlinedButton.new)(
          style: buttonStyle,
          onPressed: onTap,
          child: Text(
            context.tr(labelKey),
            // On the text: a button's own `textStyle` would lose the app's
            // font.
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            semanticsLabel: [
              title,
              ...amounts,
              if (plan != null)
                context.tr(plan.name == 'enterprise' ? 'enterprise' : 'pro'),
              why,
              who,
              context.tr(labelKey),
            ].where((s) => s.isNotEmpty).join('. '),
          ),
        ),
      if (view != null)
        OutlinedButton(
          style: buttonStyle,
          onPressed: view,
          child: Text(
            context.tr('view'),
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
            semanticsLabel: '${context.tr('view')}, $title',
          ),
        ),
      if (onDismiss case final dismiss?)
        TextButton(
          style: buttonStyle.copyWith(
            padding: const WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: 12),
            ),
            foregroundColor: WidgetStatePropertyAll(theme.ink2),
          ),
          onPressed: dismiss,
          child: Text(
            context.tr('skip'),
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
            semanticsLabel: '${context.tr('skip')}, $title',
          ),
        ),
    ];
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: buttons.isEmpty ? 0 : (view == null ? 10 : 12),
      children: [
        Row(
          children: [
            Expanded(
              // The button says all of it: read here too, the row would be
              // two nodes saying one thing.
              child: button == null
                  ? MergeSemantics(child: words)
                  : ExcludeSemantics(child: words),
            ),
            if (open != null) ...[
              const SizedBox(width: 12),
              Icon(Icons.chevron_right, size: 18, color: theme.ink3),
            ],
          ],
        ),
        if (view != null)
          // What it is about takes the line, however the words run.
          Row(
            spacing: InSpacing.sm,
            children: [
              Expanded(child: buttons.first),
              ...buttons.skip(1),
            ],
          )
        else if (buttons.isNotEmpty)
          Wrap(
            spacing: InSpacing.sm,
            runSpacing: InSpacing.xs,
            children: buttons,
          ),
      ],
    );
    final row = Padding(
      padding: EdgeInsets.symmetric(
        horizontal: _kPad,
        vertical: buttons.isEmpty ? 14 : 12,
      ),
      child: !ticks
          ? content
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Nothing to press: the button does it.
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(
                    Icons.radio_button_unchecked,
                    size: 20,
                    color: theme.ink4,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(child: content),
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

  /// What there is to do, where a title only says what is missing.
  static const _todo = {
    AssistantCheck.onlinePayments: 'assistant_todo_online_payments',
    AssistantCheck.reminders: 'assistant_todo_reminders',
    AssistantCheck.logo: 'assistant_todo_logo',
    AssistantCheck.address: 'assistant_todo_address',
    AssistantCheck.taxNumber: 'assistant_todo_tax_number',
  };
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
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(
        _kPad,
        0,
        _kPad - InSpacing.sm,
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

/// A part of a card put away, and the way to open it.
class _FoldRow extends StatelessWidget {
  const _FoldRow({required this.text, required this.onTap, required this.open});

  final String text;
  final VoidCallback onTap;
  final bool open;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return MergeSemantics(
      child: Semantics(
        button: true,
        expanded: open,
        child: Material(
          color: theme.assistantPage,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: Env.isTouchPrimary ? 48 : 40,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: _kPad,
                  vertical: InSpacing.sm,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        text,
                        style: TextStyle(color: theme.ink, fontSize: 14),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      context.tr(open ? 'hide' : 'show'),
                      style: TextStyle(
                        color: theme.accentInk,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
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
        _FoldRow(
          text: passed.isEmpty
              ? _unproven(l10n, unproven.length)
              : _passed(l10n, passed.length),
          onTap: onToggle,
          open: answer.showsChecks,
        ),
        if (answer.showsChecks)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(
              _kPad,
              0,
              _kPad,
              InSpacing.sm + 4,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (passed.isNotEmpty)
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final check in passed)
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: theme.paidSoft,
                            borderRadius: BorderRadius.circular(InRadii.r2),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            child: Text(
                              context.tr(check.nameKey),
                              style: TextStyle(color: theme.ink, fontSize: 13),
                            ),
                          ),
                        ),
                    ],
                  ),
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
