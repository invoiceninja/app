import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/docs_links.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/help_panel_controller.dart';
import 'package:admin/domain/help/help_dialogs.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/utils/external_url.dart';
import 'package:admin/ui/core/utils/router_state.dart';
import 'package:admin/ui/features/help/current_help_topic.dart';
import 'package:admin/ui/features/help/help_panel.dart';

/// Marks a dialog's subtree with the name the guide gives it, so help opened
/// from inside (F1) answers for the dialog: `invoices.view.@send_email`.
class HelpDialogScope extends InheritedWidget {
  const HelpDialogScope({
    super.key,
    required this.dialog,
    this.detail,
    required super.child,
  });

  final HelpDialog dialog;

  /// The dialog's own sub-topic, when it has one.
  final String? detail;

  /// The nearest dialog above [context], without depending on it.
  static HelpDialogScope? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<HelpDialogScope>();

  @override
  bool updateShouldNotify(HelpDialogScope oldWidget) =>
      dialog != oldWidget.dialog || detail != oldWidget.detail;
}

/// The help topic for [context]: the dialog it sits in, else the screen.
String helpTopicFor(BuildContext context) {
  final scope = HelpDialogScope.maybeOf(context);
  return currentHelpTopic(
    context,
    dialog: scope?.dialog,
    detail: scope?.detail,
  );
}

/// Opens help for where the user is — every entry point comes here: a `?`,
/// F1, the command palette, the sidebar's User Guide, the Mac's Help menu.
///
/// With the new guide on, the panel: docked at a wide window's end edge
/// (sharing it with the AI assistant), a bottom sheet on a phone, and a sheet
/// over a dialog that is open (the dock would sit under its barrier). With the
/// switch off (the default), today's User Guide page in the browser.
///
/// [topic] overrides the one read from [context].
Future<void> openHelp(BuildContext context, {String? topic}) async {
  final resolved = topic ?? helpTopicFor(context);
  final controller = context.read<HelpPanelController?>();
  if (!isNewGuideOn || controller == null) {
    final location = GoRouter.maybeOf(context) == null
        ? ''
        : routerUriForEvent(context).path;
    await openExternalUrl(context, userGuideUrl(location));
    return;
  }
  final root = Navigator.of(context, rootNavigator: true);
  final overDialog = root.canPop();
  final wide =
      Breakpoints.isGlobalNavVisible(context) && !Breakpoints.isPhone(context);
  if (wide && !overDialog) {
    if (controller.isDocked && controller.topic == resolved) {
      controller.close();
    } else {
      controller.open(resolved);
    }
    return;
  }
  controller.open(resolved, presentation: HelpPresentation.sheet);
  final ready = controller.repository.offlineReady;
  if (wide) {
    await showGeneralDialog<void>(
      context: root.context,
      barrierDismissible: true,
      barrierLabel: context.tr('close'),
      barrierColor: Colors.black26,
      anchorPoint: foldAnchorPoint(context),
      pageBuilder: (dialogContext, _, _) => Align(
        alignment: AlignmentDirectional.centerEnd,
        child: SizedBox(
          width: Breakpoints.assistantPanelWidth,
          height: double.infinity,
          child: DecoratedBox(
            decoration: BoxDecoration(boxShadow: dialogContext.inTheme.shadow2),
            child: SafeArea(
              child: HelpDialogScope(
                dialog: HelpDialogs.help,
                child: HelpPanel(
                  controller: controller,
                  offlineReady: ready,
                  onClose: () => Navigator.of(dialogContext).pop(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  } else {
    await showModalBottomSheet<void>(
      context: root.context,
      useSafeArea: true,
      isScrollControlled: true,
      anchorPoint: foldAnchorPoint(context),
      backgroundColor: context.inTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      clipBehavior: Clip.antiAlias,
      builder: (sheetContext) => FractionallySizedBox(
        heightFactor: 0.78,
        child: HelpDialogScope(
          dialog: HelpDialogs.help,
          child: HelpPanel(
            controller: controller,
            sheet: true,
            offlineReady: ready,
            onClose: () => Navigator.of(sheetContext).pop(),
          ),
        ),
      ),
    );
  }
  // Closed by a swipe, the barrier or back as well as its own ✕.
  if (controller.presentation == HelpPresentation.sheet) controller.close();
}

/// The **?** on every screen: opens the help panel at the screen's topic.
/// Shown only while the new guide is on; today's screens keep their own
/// links until Hillel switches.
class HelpButton extends StatelessWidget {
  const HelpButton({super.key, this.topic});

  /// Overrides the topic read from where the button sits.
  final String? topic;

  /// The key every screen's **?** carries (tests, the guide's screenshots).
  static const buttonKey = ValueKey('help_button');

  @override
  Widget build(BuildContext context) {
    if (!isNewGuideOn) return const SizedBox.shrink();
    final theme = context.inTheme;
    final touch = Env.isTouchPrimary;
    final size = touch ? InSizes.touchTarget : 30.0;
    return Tooltip(
      message: context.tr('help'),
      child: Semantics(
        button: true,
        label: context.tr('help'),
        onTap: () => unawaited(openHelp(context, topic: topic)),
        excludeSemantics: true,
        child: SizedBox(
          width: size,
          height: size,
          child: Material(
            color: theme.accentSoft,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(InRadii.r1 + 2),
              side: BorderSide(color: theme.accent),
            ),
            child: InkWell(
              key: buttonKey,
              customBorder: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(InRadii.r1 + 2),
              ),
              onTap: () => unawaited(openHelp(context, topic: topic)),
              child: Center(
                child: Text(
                  '?',
                  style: TextStyle(
                    color: theme.accentInk,
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The help panel docked at a wide window's end edge, or as a sheet over its
/// content below [Breakpoints.assistantDock] — the slot the AI assistant
/// uses, which it shares with one panel at a time.
class HelpPanelHost extends StatelessWidget {
  const HelpPanelHost({
    super.key,
    required this.controller,
    required this.overContent,
  });

  final HelpPanelController controller;

  /// Over the content (a sheet) rather than beside it.
  final bool overContent;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final ready = controller.repository.offlineReady;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      // Esc closes it over the content, as the assistant's sheet.
      onKeyEvent: (node, event) {
        if (!overContent ||
            event is! KeyDownEvent ||
            event.logicalKey != LogicalKeyboardKey.escape) {
          return KeyEventResult.ignored;
        }
        controller.close();
        return KeyEventResult.handled;
      },
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: theme.surface,
          boxShadow: overContent ? theme.shadow2 : null,
        ),
        position: DecorationPosition.background,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: BorderDirectional(start: BorderSide(color: theme.border)),
          ),
          child: Builder(
            builder: (context) {
              final rtl = Directionality.of(context) == TextDirection.rtl;
              // rtl: physical — SafeArea's sides are physical; the panel sits
              // at the end edge, the left in a right-to-left locale.
              return SafeArea(
                left: rtl,
                right: !rtl,
                child: HelpDialogScope(
                  dialog: HelpDialogs.help,
                  child: HelpPanel(
                    controller: controller,
                    offlineReady: ready,
                    onClose: controller.close,
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// [builder] under a [HelpDialogScope] for [dialog]: a named dialog's
/// `builder:`, so F1 inside it answers for the dialog.
WidgetBuilder helpScoped(HelpDialog dialog, WidgetBuilder builder) =>
    (context) => HelpDialogScope(dialog: dialog, child: builder(context));
