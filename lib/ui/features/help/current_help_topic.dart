import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/help_topic.dart';
import 'package:admin/domain/help/help_dialogs.dart';
import 'package:admin/domain/help/help_topics.dart';
import 'package:admin/ui/core/detail/help_tab_tracker.dart';

/// The help topic of the screen the router shows now, with its record tab,
/// or of [dialog] open over it. Reads the router's current match, so it works
/// from a dialog's or the command palette's context, which sit outside any
/// route. [kHelpTopicApp] with no router.
String currentHelpTopic(
  BuildContext context, {
  HelpDialog? dialog,
  String? detail,
}) {
  final router = GoRouter.maybeOf(context);
  if (router == null) {
    return dialog?.topicOver(kHelpTopicApp, detail: detail) ?? kHelpTopicApp;
  }
  final match = router.routerDelegate.currentConfiguration;
  if (match.isEmpty) {
    return dialog?.topicOver(kHelpTopicApp, detail: detail) ?? kHelpTopicApp;
  }
  final location = match.uri.path;
  return topicForRoute(
    match.fullPath,
    pathParameters: match.pathParameters,
    query: match.uri.queryParameters,
    tab: HelpTabTracker.instance.tabAt(location),
    dialog: dialog,
    detail: detail,
  );
}
