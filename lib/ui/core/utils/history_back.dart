import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/nav_history_controller.dart';
import 'package:admin/app/services.dart';
import 'package:admin/ui/core/utils/router_state.dart';

/// Goes back, from a mouse's back button or the keyboard. The router asks
/// about unsaved changes itself, but not before the AI assistant would be over
/// its question, where going back brings that back.
void historyBack(BuildContext context) {
  final history = context.read<NavHistoryController>();
  if (history.backReopens) {
    unawaited(historyBackGuarded(context));
  } else {
    history.back();
  }
}

/// Whether the screen showing is a create form opened from somewhere other
/// than its own list — an invoice's Enter Payment, a client's New Quote, the
/// dashboard's `+`. Leaving it goes back there; a form opened from its list,
/// or with nothing behind it (a deep link, a restart), goes to the list
/// ([basePath]). docs/architecture.md § Navigation.
bool createFormReturns(BuildContext context, {required String basePath}) {
  if (routerStateOf(context).uri.path != '$basePath/new') return false;
  final previous = context.read<NavHistoryController?>()?.previousLocation;
  if (previous == null || previous.isEmpty) return false;
  return Uri.parse(previous).path != basePath;
}

/// Goes back through [NavHistoryController], asking first about an editor's
/// unsaved changes.
Future<void> historyBackGuarded(BuildContext context) async {
  final history = context.read<NavHistoryController>();
  // Run the discard prompt up-front on the routes that carry the router's
  // `onExit` guard, exactly as `MasterDetailLayout._closePaneAnimated` does.
  // Letting `onExit` veto mid-navigation instead would strand
  // `NavHistoryController`'s cursor, which moves before it navigates.
  // `uri` (the full location), not `matchedLocation` — at the shell level
  // the latter is only the shell route's own slice of the path.
  final location = routerStateOf(context).uri.path;
  if (location.endsWith('/edit') || location.endsWith('/new')) {
    final guard = context.read<Services>().unsavedChangesGuard;
    if (!await guard.confirmIfDirty(context)) return; // user kept editing
    if (!context.mounted) return;
  }
  history.back();
}
