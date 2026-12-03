import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/assistant_controller.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/features/assistant/assistant_panel.dart';
import 'package:admin/ui/features/shell/widgets/sidebar_nav_item.dart';

/// How the panel sits on a wide window.
enum AssistantPanelMode {
  /// Beside the content, which narrows to make room.
  docked,

  /// Over the content's end edge, which keeps its width.
  sheet,
}

/// The panel's mode for a window [width], or null when it is not open.
AssistantPanelMode? assistantPanelMode(
  AssistantController? controller,
  double width,
) {
  if (controller == null || !controller.isOpen) return null;
  return width >= Breakpoints.assistantDock
      ? AssistantPanelMode.docked
      : AssistantPanelMode.sheet;
}

/// The panel wired to the app: the active company's formats, a record chip
/// that opens the record, Close that closes it.
class AssistantPanelHost extends StatelessWidget {
  const AssistantPanelHost({
    super.key,
    required this.controller,
    required this.mode,
  });

  final AssistantController controller;
  final AssistantPanelMode mode;

  @override
  Widget build(BuildContext context) {
    final services = context.read<Services>();
    final companyId = services.auth.session.value?.currentCompanyId ?? '';
    final theme = context.inTheme;
    final panel = AssistantPanel(
      controller: controller,
      formatter: services.formatterIfReady(companyId),
      onClose: controller.close,
      onOpenRecord: (path, id) {
        // Docked, the record opens beside the chat; as a sheet, the chat
        // gets out of its way and reopens where it was.
        if (mode == AssistantPanelMode.sheet) controller.close();
        context.go('/$path/$id');
      },
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        border: BorderDirectional(start: BorderSide(color: theme.border)),
        boxShadow: mode == AssistantPanelMode.sheet ? theme.shadow2 : null,
      ),
      child: panel,
    );
  }
}

/// The phone's full-screen assistant: its own route, so the system back
/// closes it.
class AssistantPhonePage extends StatelessWidget {
  const AssistantPhonePage({super.key, required this.controller});

  final AssistantController controller;

  static Future<void> open(BuildContext context, AssistantController c) {
    c.open();
    return Navigator.of(context, rootNavigator: true)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => AssistantPhonePage(controller: c),
          ),
        )
        .whenComplete(c.close);
  }

  @override
  Widget build(BuildContext context) {
    final services = context.read<Services>();
    final companyId = services.auth.session.value?.currentCompanyId ?? '';
    return Scaffold(
      backgroundColor: context.inTheme.surface,
      body: SafeArea(
        child: Column(
          children: [
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: BackButton(onPressed: () => Navigator.of(context).pop()),
            ),
            Expanded(
              child: AssistantPanel(
                controller: controller,
                formatter: services.formatterIfReady(companyId),
                showClose: false,
                onClose: () => Navigator.of(context).pop(),
                onOpenRecord: (path, id) {
                  Navigator.of(context).pop();
                  context.go('/$path/$id');
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The sidebar's "AI assistant" row, pinned with Comments, Outbox and
/// Settings; shown only where the assistant is available, upsold or can be
/// turned on.
class AssistantSidebarRow extends StatelessWidget {
  const AssistantSidebarRow({
    super.key,
    required this.compact,
    required this.touch,
  });

  final bool compact;
  final bool touch;

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AssistantController?>();
    if (controller == null || !controller.entry.showsEntry) {
      return const SizedBox.shrink();
    }
    return SidebarNavItem(
      label: context.tr('assistant'),
      icon: Icons.auto_awesome_outlined,
      active: controller.isOpen,
      selection: SidebarNavSelection.neutral,
      compact: compact,
      touch: touch,
      count: controller.isNew ? 1 : null,
      countLabel: context.tr('new'),
      onTap: () {
        if (Breakpoints.isGlobalNavVisible(context)) {
          controller.toggle();
        } else {
          // The phone drawer: close it, then open the page.
          Navigator.of(context).maybePop();
          AssistantPhonePage.open(context, controller);
        }
      },
    );
  }
}
