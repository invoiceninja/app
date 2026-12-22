import 'package:flutter/widgets.dart';

/// Whether [context] is what the user sees: in the tab in front, with no route
/// over its own, here or in a navigator around it. A screen in a shell's tab
/// stays mounted behind both, and its own route is current there.
bool isInFront(BuildContext context) {
  if (!TickerMode.valuesOf(context).enabled) return false;
  BuildContext? at = context;
  while (at != null) {
    final route = ModalRoute.of(at);
    if (route == null) return true;
    if (!route.isCurrent) return false;
    at = route.navigator?.context;
  }
  return true;
}
