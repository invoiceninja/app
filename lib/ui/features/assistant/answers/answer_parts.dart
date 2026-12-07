import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/ui/core/charts/bar_list.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';

/// The card an answer is drawn on.
class AssistantAnswerCard extends StatelessWidget {
  const AssistantAnswerCard({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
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
        children: children,
      ),
    );
  }
}

/// The line between two parts of a card.
class AssistantAnswerRule extends StatelessWidget {
  const AssistantAnswerRule({super.key});

  @override
  Widget build(BuildContext context) =>
      Divider(height: 1, thickness: 1, color: context.inTheme.border);
}

/// What a card is, at its top: a heading to a screen reader.
class AssistantAnswerHeading extends StatelessWidget {
  const AssistantAnswerHeading({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle = '',
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final pad = InSpacing.lg(context);
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(pad, pad, pad, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: theme.accentInk),
          const SizedBox(width: InSpacing.sm + 2),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  headingLevel: 2,
                  child: Text(
                    title,
                    style: TextStyle(
                      color: theme.ink,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (subtitle.isNotEmpty)
                  Text(
                    subtitle,
                    style: TextStyle(color: theme.ink2, fontSize: 12.5),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// How a card's figures come about, under them, in plain sight.
class AssistantAnswerFootnote extends StatelessWidget {
  const AssistantAnswerFootnote(this.sentences, {super.key});

  final List<String> sentences;

  @override
  Widget build(BuildContext context) {
    final pad = InSpacing.lg(context);
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(pad, 0, pad, pad),
      child: Text(
        sentences.where((s) => s.isNotEmpty).join(' '),
        style: TextStyle(
          color: context.inTheme.ink2,
          fontSize: 12.5,
          height: 1.4,
        ),
      ),
    );
  }
}

/// A figure and what it is, at the two ends of a line; one node to a screen
/// reader.
class AssistantFigureRow extends StatelessWidget {
  const AssistantFigureRow({
    super.key,
    required this.label,
    required this.value,
    this.strong = false,
    this.quiet = false,
    this.subtitle = '',
    this.mark,
  });

  final String label;
  final String value;
  final bool strong;
  final bool quiet;

  /// Under [label].
  final String subtitle;

  /// Beside [label], so that the figures stay in line.
  final Widget? mark;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final ink = quiet ? theme.ink2 : theme.ink;
    final weight = strong ? FontWeight.w600 : FontWeight.w400;
    return MergeSemantics(
      child: LabelledFigure(
        label: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 13,
                      color: ink,
                      fontWeight: weight,
                    ),
                  ),
                ),
                ?mark,
              ],
            ),
            if (subtitle.isNotEmpty)
              Text(subtitle, style: TextStyle(fontSize: 12, color: theme.ink2)),
          ],
        ),
        figure: LtrText(
          value,
          style: moneyTextStyle(fontSize: 13, color: ink, fontWeight: weight),
        ),
      ),
    );
  }
}

/// A row of a card that is one button; [open] where it opens and closes.
class AssistantTapRow extends StatelessWidget {
  const AssistantTapRow({
    super.key,
    required this.icon,
    required this.text,
    required this.onTap,
    this.iconColor,
    this.open,
  });

  final IconData icon;
  final Color? iconColor;
  final String text;

  /// Null while it can't be tapped.
  final VoidCallback? onTap;
  final bool? open;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final open = this.open;
    return MergeSemantics(
      child: Semantics(
        button: true,
        enabled: onTap != null,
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
