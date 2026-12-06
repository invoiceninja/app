import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/assistant_controller.dart';
import 'package:admin/app/env.dart';
import 'package:admin/domain/assistant/assistant_device_records.dart';
import 'package:admin/domain/assistant/assistant_record_in_view.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/detail/entity_detail_actions_row.dart';
import 'package:admin/ui/features/assistant/assistant_host.dart';

/// "Ask about this" on a record's menu: the assistant, with that record
/// attached (docs/ai-assistant.md § Ask about this).
///
/// Null — there is no such item — wherever the assistant isn't this user's to
/// use, and for a record the server doesn't have yet, which it couldn't read.
/// A menu item on the record and its list row, never a button of its own, and
/// not in the editor: a tap there would save the form first.
EntityActionItem<A>? askAssistantActionItem<A>({
  required BuildContext context,
  required A kind,
  required AssistantRecordRef record,
  required VoidCallback onTap,
}) {
  if (!_mayAsk(context.read<AssistantController?>(), record)) return null;
  return EntityActionItem(
    kind: kind,
    icon: Icons.auto_awesome_outlined,
    label: context.tr('assistant_ask_about'),
    enabled: true,
    isNavigationOnly: true,
    menuOnly: true,
    onTap: onTap,
  );
}

bool _mayAsk(AssistantController? assistant, AssistantRecordRef record) =>
    assistant != null &&
    assistant.entry.offersShortcut &&
    record.id.isNotEmpty &&
    !record.id.startsWith('tmp_') &&
    // A server from before the assistant read quotes.
    (record.type != 'quote' || assistant.offers('get_quote'));

/// Opens the assistant with [record] attached: the panel on a wide window, its
/// page on a phone. The conversation goes on if there is one.
void askAssistantAbout(BuildContext context, AssistantRecordRef record) {
  final assistant = context.read<AssistantController?>();
  // It may have been turned off since the menu was drawn.
  if (assistant == null || !_mayAsk(assistant, record)) return;
  final path = GoRouter.maybeOf(
    context,
  )?.routeInformationProvider.value.uri.path;
  assistant.conversation.attach(
    record,
    over: path == null ? null : assistantRecordInView(path),
  );
  // As the sidebar's entry: a phone on its side is still a phone.
  if (Breakpoints.isGlobalNavVisible(context) &&
      !Breakpoints.isPhone(context)) {
    assistant.open();
    if (!Env.isTouchPrimary) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => assistant.conversation.focusComposer?.call(),
      );
    }
  } else if (!assistant.isOnPage) {
    unawaited(
      AssistantPhonePage.open(
        Navigator.of(context, rootNavigator: true).context,
        assistant,
      ),
    );
  }
}
