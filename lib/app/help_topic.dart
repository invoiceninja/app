import 'package:go_router/go_router.dart';

import 'package:admin/domain/help/help_dialogs.dart';
import 'package:admin/domain/help/help_topics.dart';

/// The help topic of the screen go_router matched in [state]: its route's id
/// (`helpTopicForRoute`), plus the active record [tab], a settings [field],
/// or a [dialog] open over it (`invoices.view.@send_email`). A dialog drops
/// the tab: the guide names dialogs by screen.
///
/// [detail] is a dialog's own sub-topic (a Health Check row).
String topicFor(
  GoRouterState state, {
  String? tab,
  HelpDialog? dialog,
  String? detail,
  String? field,
}) => topicForRoute(
  state.fullPath ?? state.matchedLocation,
  pathParameters: state.pathParameters,
  query: state.uri.queryParameters,
  tab: tab,
  dialog: dialog,
  detail: detail,
  field: field,
);

/// [topicFor] from the pieces of a match, for a caller with no
/// [GoRouterState] (the router delegate's current configuration).
String topicForRoute(
  String pattern, {
  Map<String, String> pathParameters = const {},
  Map<String, String> query = const {},
  String? tab,
  HelpDialog? dialog,
  String? detail,
  String? field,
}) {
  if (dialog != null) {
    final screen = helpTopicForRoute(
      pattern,
      pathParameters: pathParameters,
      query: query,
    );
    return dialog.topicOver(screen, detail: detail);
  }
  return helpTopicForRoute(
    pattern,
    pathParameters: pathParameters,
    query: query,
    tab: tab,
    field: field,
  );
}
