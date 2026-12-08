import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/domain/assistant/assistant_suggestions.dart';
import 'package:admin/l10n/localization.dart';
import 'package:material_ui/material_ui.dart';

/// Reminders, which a tap only drafts: their card asks before any goes out.
const _drafts = {
  'assistant_next_remind_one': 'assistant_draft_one',
  'assistant_next_remind_all': 'assistant_draft_all',
  'assistant_next_remind_some': 'assistant_draft_some',
};

/// What a suggestion shows, and what it sends (or fills in) when tapped.
extension AssistantSuggestionWords on AssistantSuggestion {
  String label(BuildContext context) =>
      context.tr(_drafts[labelKey] ?? labelKey, params);
  String text(BuildContext context) => context.tr(textKey, params);

  IconData get icon => switch (kind) {
    AssistantSuggestionKind.overdue => Icons.schedule,
    AssistantSuggestionKind.remind => Icons.notifications_outlined,
    AssistantSuggestionKind.email => Icons.mail_outline,
    AssistantSuggestionKind.markSent => Icons.outgoing_mail,
    AssistantSuggestionKind.markPaid => Icons.check_circle_outline,
    AssistantSuggestionKind.convert => Icons.post_add,
    AssistantSuggestionKind.records => Icons.receipt_long_outlined,
    AssistantSuggestionKind.create => Icons.add_circle_outline,
    AssistantSuggestionKind.payments => Icons.payments_outlined,
    AssistantSuggestionKind.topDebtor => Icons.trending_up,
    AssistantSuggestionKind.explain => Icons.help_outline,
    AssistantSuggestionKind.review => Icons.fact_check_outlined,
    AssistantSuggestionKind.findSetting => Icons.settings_outlined,
    AssistantSuggestionKind.report => Icons.bar_chart_outlined,
    AssistantSuggestionKind.start => Icons.play_circle_outline,
    AssistantSuggestionKind.stop => Icons.stop_circle_outlined,
    AssistantSuggestionKind.usage => Icons.lightbulb_outline,
    AssistantSuggestionKind.cashflow => Icons.savings_outlined,
    AssistantSuggestionKind.payers => Icons.event_outlined,
  };
}

/// The next steps under a reply or a receipt, the first of them picked out:
/// tapping one sends its words as the user's message, and the normal card
/// follows. Nothing when there are none, or ([onSend] null) nothing can be
/// sent.
class AssistantFollowUpChips extends StatelessWidget {
  const AssistantFollowUpChips({
    super.key,
    required this.suggestions,
    required this.onSend,
    this.onFill,
    this.padding = EdgeInsets.zero,
  });

  /// Puts a suggestion's words in the composer, for the user to finish.
  final void Function(String text)? onFill;

  final List<AssistantSuggestion> suggestions;
  final void Function(String text)? onSend;

  /// Around the chips, and gone with them.
  final EdgeInsetsGeometry padding;

  /// The next step most likely wanted. A record's own questions are each as
  /// likely as the next.
  bool _leads(int i) => i == 0 && !suggestions.first.aboutScreen;

  @override
  Widget build(BuildContext context) {
    final send = onSend;
    if (suggestions.isEmpty || send == null) return const SizedBox.shrink();
    return Padding(
      padding: padding,
      child: Wrap(
        spacing: InSpacing.sm,
        runSpacing: InSpacing.sm / 2,
        children: [
          for (final (i, s) in suggestions.indexed)
            AssistantChip(
              label: s.label(context),
              // Its words say that it only drafts, so it can stand out.
              filled: _leads(i) && _drafts.containsKey(s.labelKey),
              leads: _leads(i),
              onPressed: () => switch (onFill) {
                final fill? when s.fills => fill('${s.text(context)} '),
                _ => send(s.text(context)),
              },
            ),
        ],
      ),
    );
  }
}

/// Something to say next, as a button.
class AssistantChip extends StatelessWidget {
  const AssistantChip({
    super.key,
    required this.label,
    required this.onPressed,
    this.leads = false,
    this.filled = false,
  });

  final String label;

  /// Null where nothing can be said just now.
  final VoidCallback? onPressed;

  /// The one most likely wanted.
  final bool leads;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final style = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(
        Size(0, Env.isTouchPrimary ? InSizes.touchTarget : 36),
      ),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      ),
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(InRadii.r3)),
      ),
      visualDensity: VisualDensity.standard,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    // All of it, over as many lines as it takes: what a tap sends as the
    // user's words is never out of sight.
    final words = Text(
      label,
      style: TextStyle(
        fontSize: 14,
        fontWeight: filled ? FontWeight.w600 : FontWeight.w400,
      ),
    );
    if (filled) {
      return FilledButton(style: style, onPressed: onPressed, child: words);
    }
    return OutlinedButton(
      style: style.copyWith(
        backgroundColor: WidgetStatePropertyAll(
          theme.accentSoft.withValues(alpha: leads ? 1 : 0.5),
        ),
        foregroundColor: WidgetStatePropertyAll(theme.accentInk),
        side: WidgetStatePropertyAll(
          BorderSide(color: theme.accent.withValues(alpha: leads ? 0.4 : 0.25)),
        ),
      ),
      onPressed: onPressed,
      child: words,
    );
  }
}
