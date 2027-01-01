import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/app/env.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/field_action_button.dart';
import 'package:admin/ui/features/dashboard/widgets/card_shell.dart';
import 'package:admin/utils/notes_html.dart';

/// The document's items, at the foot of the narrow form's Details tab: how
/// many, what they are, and "+ Add Items".
///
/// A new document opens on Details, where its client is picked, and the
/// previous app had a `+` on every tab; here nothing on Details said where the
/// lines are added. A floating button is what the old app used and what this
/// form gave up, because it covered the totals (`BillingDocEditFab`), so this
/// is a card in the page. The row goes to the Items tab, where a line is also
/// typed, edited and removed; the button opens the picker over this tab and
/// comes back to it. The amount is not repeated: the totals bar is under it.
class BillingDocItemsSummaryCard extends StatelessWidget {
  const BillingDocItemsSummaryCard({
    super.key,
    required this.lineItems,
    required this.onOpenItems,
    required this.onPickItems,
  });

  final List<LineItem> lineItems;
  final VoidCallback onOpenItems;
  final VoidCallback onPickItems;

  /// What a line is called: its product, else its description's first words.
  static String nameOf(LineItem item) {
    final key = item.productKey.trim();
    return key.isNotEmpty
        ? key
        : plainTextFromHtml(item.notes, singleLine: true).trim();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final theme = Theme.of(context);
    final lines = [
      for (final line in lineItems)
        if (!line.isBlank) line,
    ];
    final names = [
      for (final line in lines)
        if (nameOf(line) case final name when name.isNotEmpty) name,
    ].join(', ');
    return DashboardCardShell(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          MergeSemantics(
            child: Semantics(
              button: true,
              child: InkWell(
                onTap: onOpenItems,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: Env.isTouchPrimary ? InSizes.touchTarget : 36,
                  ),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: InSpacing.lg(context),
                      vertical: InSpacing.md(context),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                context.tr('items'),
                                style: theme.textTheme.titleSmall?.copyWith(
                                  color: tokens.ink,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                lines.isEmpty
                                    ? context.tr('no_line_items')
                                    : names,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: tokens.ink2,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (lines.isNotEmpty) ...[
                          SizedBox(width: InSpacing.md(context)),
                          Text(
                            '${lines.length}',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: tokens.ink2,
                            ),
                          ),
                        ],
                        const SizedBox(width: InSpacing.xs),
                        Icon(Icons.chevron_right, size: 20, color: tokens.ink3),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          Divider(height: 1, color: tokens.border),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: InSpacing.xs),
            child: FieldActionButton(
              icon: Icons.add,
              label: context.tr('add_items'),
              onPressed: onPickItems,
            ),
          ),
        ],
      ),
    );
  }
}
