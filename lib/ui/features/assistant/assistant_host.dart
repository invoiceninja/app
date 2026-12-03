import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/router.dart';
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
  if (controller == null || !controller.isOpen || controller.isOnPage) {
    return null;
  }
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
      onEditInvoice: (invoice) {
        if (mode == AssistantPanelMode.sheet) controller.close();
        goEntityCreateFullWidth(context, '/invoices', extra: invoice);
      },
    );
    final framed = DecoratedBox(
      decoration: BoxDecoration(
        border: BorderDirectional(start: BorderSide(color: theme.border)),
        boxShadow: mode == AssistantPanelMode.sheet ? theme.shadow2 : null,
      ),
      // The panel reaches the window's top, bottom and end edges, so it owns
      // their insets: the status bar, the home indicator, a tablet's nav bar.
      child: Builder(
        builder: (context) {
          final rtl = Directionality.of(context) == TextDirection.rtl;
          // rtl: physical — SafeArea's sides are physical; the panel sits
          // at the end edge, the left in a right-to-left locale.
          return SafeArea(left: rtl, right: !rtl, child: panel);
        },
      ),
    );
    // The same wrappers in both modes — what changes is whether they act —
    // so crossing the dock breakpoint never rebuilds the panel (the draft,
    // the scroll position and each reply's state survive it). Over the
    // content, the sheet is the first thing back and Esc close.
    final sheet = mode == AssistantPanelMode.sheet;
    return BackButtonListener(
      onBackButtonPressed: () async {
        if (!sheet) return false;
        // A dialog or menu over the sheet takes back first.
        if (Navigator.of(context, rootNavigator: true).canPop()) return false;
        controller.close();
        return true;
      },
      // Esc closes the sheet; docked, it passes on (a key binding would
      // swallow it even doing nothing).
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (node, event) {
          if (!sheet ||
              event is! KeyDownEvent ||
              event.logicalKey != LogicalKeyboardKey.escape) {
            return KeyEventResult.ignored;
          }
          controller.close();
          return KeyEventResult.handled;
        },
        child: framed,
      ),
    );
  }
}

/// The phone's full-screen assistant: its own route, so the system back
/// closes it.
class AssistantPhonePage extends StatelessWidget {
  const AssistantPhonePage({super.key, required this.controller});

  final AssistantController controller;

  static Future<void> open(BuildContext context, AssistantController c) {
    c
      ..open()
      ..isOnPage = true;
    return Navigator.of(context, rootNavigator: true)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => AssistantPhonePage(controller: c),
          ),
        )
        .whenComplete(() {
          c
            ..isOnPage = false
            ..close();
        });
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
            Expanded(
              child: AssistantPanel(
                controller: controller,
                formatter: services.formatterIfReady(companyId),
                showClose: false,
                onBack: () => Navigator.of(context).pop(),
                onClose: () => Navigator.of(context).pop(),
                onOpenRecord: (path, id) {
                  Navigator.of(context).pop();
                  context.go('/$path/$id');
                },
                onEditInvoice: (invoice) {
                  Navigator.of(context).pop();
                  goEntityCreateFullWidth(context, '/invoices', extra: invoice);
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
    this.onBeforeModal,
  });

  final bool compact;
  final bool touch;

  /// Closes the phone drawer, synchronously, before the page opens.
  final VoidCallback? onBeforeModal;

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
      trailing: controller.isNew ? const _NewDot() : null,
      onTap: () {
        if (Breakpoints.isGlobalNavVisible(context)) {
          controller.toggle();
        } else {
          // The phone drawer: resolve the root first, close the drawer,
          // then open the page on the root navigator.
          final root = Navigator.of(context, rootNavigator: true).context;
          onBeforeModal?.call();
          AssistantPhonePage.open(root, controller);
        }
      },
    );
  }
}

/// The "new" dot on the sidebar row, until the assistant is first opened.
class _NewDot extends StatelessWidget {
  const _NewDot();

  @override
  Widget build(BuildContext context) => Semantics(
    label: context.tr('new'),
    child: Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(
        color: context.inTheme.accentInk,
        shape: BoxShape.circle,
      ),
    ),
  );
}
