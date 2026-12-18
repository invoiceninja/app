import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/group_setting.dart';
import 'package:admin/ui/core/widgets/cell_copy_hover.dart';
import 'package:admin/ui/core/widgets/link_text.dart';
import 'package:admin/ui/core/widgets/on_stage_stream_builder.dart';

/// Resolves a group's name from the local `group_settings` table and renders
/// it as a `Text` — or, with [link] and for an admin or owner, a link to the
/// group under Settings, as React's Group column links to the group's edit
/// page. Groups are Settings territory, so for anyone else the name is plain
/// text (the client screen's Group row gates its tap the same way).
///
/// Groups ride the `/login` / `/refresh` bundle (`GroupSettingRepository.
/// applyBundle`), so there is no lazy per-id hydrate and never a network call.
/// A group the table lacks (deleted, or not yet synced) draws the muted em
/// dash, never its hashed id — `Wpmbk5ezJn` under a Group header says nothing.
///
/// Drift dedupes identical watch queries, so N rows in the same group share
/// one subscription.
class GroupNameLabel extends StatelessWidget {
  const GroupNameLabel({
    super.key,
    required this.groupId,
    this.style,
    this.maxLines = 1,
    this.overflow = TextOverflow.ellipsis,
    this.link = false,
  });

  final String groupId;
  final TextStyle? style;
  final int maxLines;
  final TextOverflow overflow;

  /// Draw the resolved name as a link to the group (admins and owners only).
  /// Set it only in a labelled wide-table cell, never in a narrow list row,
  /// whose tap is the row's.
  final bool link;

  @override
  Widget build(BuildContext context) {
    if (groupId.isEmpty) return _dash(context);
    final services = context.read<Services>();
    final session = services.auth.session.value;
    final companyId = session?.currentCompanyId;
    if (companyId == null || companyId.isEmpty) return _dash(context);
    final me = session?.currentCompany;
    final canOpen = (me?.isAdmin ?? false) || (me?.isOwner ?? false);
    return OnStageStreamBuilder<GroupSetting?>(
      initialData: services.groupSettings.peek(
        companyId: companyId,
        id: groupId,
      ),
      stream: services.groupSettings.watch(companyId: companyId, id: groupId),
      builder: (context, snapshot) {
        final name = snapshot.data?.name ?? '';
        // What a table cell's copy icon copies (`CellCopyNameScope`): the name
        // drawn here, never the id or a dash.
        CellCopyNameScope.report(context, name.isEmpty ? null : name);
        if (name.isEmpty) return _dash(context);
        return linkOrText(
          context: context,
          link: link && canOpen,
          label: name,
          onTap: link && canOpen
              // The route the client screen's Group row opens.
              ? () => context.go('/settings/group_settings/$groupId')
              : null,
          style:
              style ??
              TextStyle(fontSize: 13, height: 1.2, color: context.inTheme.ink),
          maxLines: maxLines,
          overflow: overflow,
        );
      },
    );
  }

  Widget _dash(BuildContext context) => Text(
    '—',
    style:
        style ??
        TextStyle(fontSize: 13, height: 1.2, color: context.inTheme.ink3),
    maxLines: maxLines,
    overflow: overflow,
  );
}
