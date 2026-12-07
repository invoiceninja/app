import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/domain/assistant/assistant_suggestions.dart';
import 'package:admin/l10n/localization.dart';

/// What a suggestion shows, and what it sends (or fills in) when tapped.
extension AssistantSuggestionWords on AssistantSuggestion {
  String label(BuildContext context) => context.tr(labelKey, params);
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
    final theme = context.inTheme;
    return Padding(
      padding: padding,
      child: Wrap(
        spacing: InSpacing.sm,
        runSpacing: InSpacing.sm / 2,
        children: [
          for (final (i, s) in suggestions.indexed)
            ActionChip(
              // All of it, over as many lines as it takes: what a tap sends
              // as the user's words is never out of sight. The icon and the
              // padding are the label's own, since a chip with either sizes
              // its label as if they took no room, and cuts the last line.
              padding: EdgeInsets.zero,
              labelPadding: EdgeInsets.zero,
              label: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(s.icon, size: 16, color: theme.accentInk),
                    const SizedBox(width: InSpacing.sm),
                    Flexible(
                      child: Text(
                        s.label(context),
                        softWrap: true,
                        maxLines: 20,
                      ),
                    ),
                  ],
                ),
              ),
              labelStyle: TextStyle(
                color: _leads(i) ? theme.accentInk : theme.ink,
                fontSize: 13,
              ),
              backgroundColor: _leads(i) ? theme.accentSoft : theme.surface,
              side: BorderSide(
                color: _leads(i)
                    ? theme.accent.withValues(alpha: 0.4)
                    : theme.border,
              ),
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
