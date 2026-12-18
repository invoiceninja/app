import 'package:flutter/widgets.dart';

import 'package:admin/app/guide_shot_flags.dart';

/// Names the list row below it by its record's id, so the row's `⋮`
/// (`EntityActionsPopupButton`) can carry the stable key the user guide's
/// screenshots ring and open (`GuideKeys.rowMenu`): an icon with no text to
/// find it by, repeated on every row.
///
/// **Capture builds only**: the list scaffold puts it above a row only where
/// `GuideShotFlags.enabled`, a compile-time constant false in every other
/// build, so it compiles out of them and [idOf] answers null there.
class GuideRowScope extends InheritedWidget {
  const GuideRowScope({super.key, required this.id, required super.child});

  /// The id of the record the row shows.
  final String id;

  /// The id of the row [context] is in, or null — always null outside a
  /// capture build.
  static String? idOf(BuildContext context) {
    if (!GuideShotFlags.enabled) return null;
    return context.dependOnInheritedWidgetOfExactType<GuideRowScope>()?.id;
  }

  @override
  bool updateShouldNotify(GuideRowScope oldWidget) => oldWidget.id != id;
}
