import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_settings_answer.dart';
import 'package:admin/ui/features/assistant/answers/assistant_answer_view.dart';
import 'package:admin/ui/features/assistant/answers/links_answer.dart';
import 'package:admin/ui/features/assistant/assistant_reply.dart';

/// How the company's settings are drawn, copied and read aloud.
final AssistantAnswerSpec kAssistantSettingsSpec = AssistantAnswerSpec(
  build: (context, answer, scope) => AssistantSettingsView(
    settings: (answer as AssistantSettingsAnswer).settings,
    onOpen: scope.onOpenLink,
    expanded: scope.expanded,
    onExpand: scope.onExpand,
  ),
  copyText: (l10n, answer, _) => [
    for (final s in (answer as AssistantSettingsAnswer).settings)
      '${s.link.title}: ${s.value}',
  ].join('\n'),
  announce: (l10n, answer, _) => l10n.lookup('assistant_settings_heard', {
    'settings': [
      for (final s in (answer as AssistantSettingsAnswer).settings.take(
        _kShown,
      ))
        '${s.link.title}: ${s.value.split('\n').first}',
    ].join(', '),
  }),
);

/// The rows shown before Show all.
const int _kShown = 6;

/// Settings with their values, under the page each is changed on; a tap opens
/// it there.
class AssistantSettingsView extends StatefulWidget {
  const AssistantSettingsView({
    super.key,
    required this.settings,
    this.onOpen,
    this.expanded = false,
    this.onExpand,
  });

  final List<AssistantSetting> settings;

  /// Null where nothing can be opened.
  final void Function(AssistantLink link)? onOpen;

  /// Shown in full, as the reply remembers it, and how it is told.
  final bool expanded;
  final VoidCallback? onExpand;

  @override
  State<AssistantSettingsView> createState() => _AssistantSettingsViewState();
}

class _AssistantSettingsViewState extends State<AssistantSettingsView> {
  late bool _all = widget.expanded;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final settings = widget.settings;
    final shown = _all
        ? settings
        : settings.take(assistantRowsShown(settings.length, _kShown)).toList();
    return Material(
      color: theme.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(InRadii.r2),
        side: BorderSide(color: theme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, setting) in shown.indexed) ...[
            // Its page, once over the settings that are on it.
            if (i == 0 || shown[i - 1].link.crumb != setting.link.crumb)
              _Page(link: setting.link, first: i == 0),
            _SettingRow(setting: setting, onOpen: widget.onOpen),
          ],
          if (shown.length < settings.length) ...[
            Divider(height: 1, thickness: 1, color: theme.border),
            AssistantShowAllRow(
              count: settings.length,
              onTap: () {
                widget.onExpand?.call();
                setState(() => _all = true);
              },
            ),
          ],
        ],
      ),
    );
  }
}

/// The page a run of settings is changed on.
class _Page extends StatelessWidget {
  const _Page({required this.link, required this.first});

  final AssistantLink link;
  final bool first;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: first ? null : Border(top: BorderSide(color: theme.border)),
      ),
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(
          InSpacing.lg(context),
          InSpacing.sm + 2,
          InSpacing.lg(context),
          InSpacing.xs,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(assistantLinkIcon(link.route), size: 16, color: theme.ink3),
            const SizedBox(width: InSpacing.sm),
            Expanded(
              child: Text(
                link.crumb,
                style: TextStyle(color: theme.ink2, fontSize: 12.5),
              ),
            ),
            if (link.plan case final plan?) ...[
              const SizedBox(width: InSpacing.sm),
              AssistantPlanBadge(plan),
            ],
          ],
        ),
      ),
    );
  }
}

class _SettingRow extends StatelessWidget {
  const _SettingRow({required this.setting, required this.onOpen});

  final AssistantSetting setting;
  final void Function(AssistantLink link)? onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final open = onOpen;
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: open == null ? null : () => open(setting.link),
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
                  Expanded(
                    // The label over its value, not beside it: either can be
                    // long, at any text size.
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          setting.link.title,
                          style: TextStyle(color: theme.ink2, fontSize: 12.5),
                        ),
                        Text(
                          // Terms run to pages; the row opens them whole. On
                          // end, so that a cut after any line shows.
                          setting.value.replaceAll(RegExp(r'\s*\n\s*'), ' '),
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                          textDirection: assistantTextDirection(setting.value),
                          style: TextStyle(
                            color: theme.ink,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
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
