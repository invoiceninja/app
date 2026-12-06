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
    AssistantSuggestionKind.records => Icons.receipt_long_outlined,
    AssistantSuggestionKind.create => Icons.add_circle_outline,
    AssistantSuggestionKind.payments => Icons.payments_outlined,
    AssistantSuggestionKind.topDebtor => Icons.trending_up,
    AssistantSuggestionKind.explain => Icons.help_outline,
    AssistantSuggestionKind.review => Icons.fact_check_outlined,
  };
}

/// The next steps under a reply or a receipt: tapping one sends its words as
/// the user's message, and the normal card follows. Nothing when there are
/// none, or ([onSend] null) nothing can be sent.
class AssistantFollowUpChips extends StatelessWidget {
  const AssistantFollowUpChips({
    super.key,
    required this.suggestions,
    required this.onSend,
    this.padding = EdgeInsets.zero,
  });

  final List<AssistantSuggestion> suggestions;
  final void Function(String text)? onSend;

  /// Around the chips, and gone with them.
  final EdgeInsetsGeometry padding;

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
          for (final s in suggestions)
            ActionChip(
              avatar: Icon(s.icon, size: 16, color: theme.accentInk),
              label: Text(s.label(context)),
              labelStyle: TextStyle(color: theme.ink, fontSize: 13),
              backgroundColor: theme.surface,
              side: BorderSide(color: theme.border),
              onPressed: () => send(s.text(context)),
            ),
        ],
      ),
    );
  }
}
