import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/entity_modules.dart';
import 'package:admin/app/env.dart';
import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_links_answer.dart';
import 'package:admin/domain/plan_gate.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/assistant/answers/assistant_answer_view.dart';
import 'package:admin/ui/features/dashboard/widgets/dashboard_record_row.dart';
import 'package:admin/ui/features/settings/settings_search_catalog.dart';
import 'package:admin/ui/features/shell/widgets/sidebar_menu_entries.dart';

/// How an answer's links are drawn, copied and read aloud.
final AssistantAnswerSpec kAssistantLinksSpec = AssistantAnswerSpec(
  build: (context, answer, scope) => AssistantLinksView(
    links: (answer as AssistantLinksAnswer).links,
    onOpen: scope.onOpenLink,
  ),
  copyText: (l10n, answer, _) => [
    for (final link in (answer as AssistantLinksAnswer).links)
      [link.crumb, link.title].where((s) => s.isNotEmpty).join(' › '),
  ].join('\n'),
  announce: (l10n, answer, _) => l10n.lookup('assistant_links_heard', {
    'links': [
      for (final link in (answer as AssistantLinksAnswer).links) link.title,
    ].join(', '),
  }),
);

/// The places a reply offers to open, one tappable row each: what it is, and
/// the breadcrumb to it.
class AssistantLinksView extends StatelessWidget {
  const AssistantLinksView({super.key, required this.links, this.onOpen});

  final List<AssistantLink> links;

  /// Null where nothing can be opened.
  final void Function(AssistantLink link)? onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final radius = BorderRadius.circular(InRadii.r2);
    return Material(
      color: theme.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: theme.border),
      ),
      child: DashboardRecordRows(
        rows: [for (final link in links) _LinkRow(link: link, onOpen: onOpen)],
      ),
    );
  }
}

class _LinkRow extends StatelessWidget {
  const _LinkRow({required this.link, required this.onOpen});

  final AssistantLink link;
  final void Function(AssistantLink link)? onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final open = onOpen;
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: open == null ? null : () => open(link),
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
                  Icon(
                    assistantLinkIcon(link.route),
                    size: 18,
                    color: theme.accentInk,
                  ),
                  const SizedBox(width: InSpacing.sm + 2),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          link.title,
                          style: TextStyle(
                            color: theme.ink,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        if (link.crumb.isNotEmpty)
                          Text(
                            link.crumb,
                            style: TextStyle(color: theme.ink3, fontSize: 12.5),
                          ),
                      ],
                    ),
                  ),
                  if (link.plan case final plan?) ...[
                    const SizedBox(width: InSpacing.sm),
                    AssistantPlanBadge(plan),
                  ],
                  const SizedBox(width: InSpacing.xs),
                  Icon(Icons.chevron_right, size: 18, color: theme.ink3),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The plan a page needs and the user lacks. Only ever a fact: the page itself
/// says what there is to do about it.
class AssistantPlanBadge extends StatelessWidget {
  const AssistantPlanBadge(this.plan, {super.key});

  final PlanTier plan;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.lock_outline, size: 14, color: theme.ink3),
        const SizedBox(width: InSpacing.xs),
        Text(
          context.tr(plan == PlanTier.enterprise ? 'enterprise' : 'pro'),
          style: TextStyle(color: theme.ink3, fontSize: 12),
        ),
      ],
    );
  }
}

/// What the sidebar and the settings list draw for [route].
IconData assistantLinkIcon(String route) {
  for (final section in kSettingsSections) {
    if (route == section.route || route.startsWith('${section.route}/')) {
      return section.icon;
    }
  }
  for (final spec in kSidebarMenuFixedSpecs) {
    if (route == '/${spec.id}') return spec.icon;
  }
  for (final module in kWiredEntityModules) {
    if (route == module.routePath) return module.outlinedIcon;
  }
  return route.startsWith('/settings')
      ? Icons.settings_outlined
      : Icons.outbox_outlined;
}
