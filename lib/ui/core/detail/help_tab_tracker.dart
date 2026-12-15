import 'package:flutter/foundation.dart';

/// The record tab each record screen shows, for its help topic.
///
/// Record tabs are not in the URL, so the strip on screen (`EntityDetailTabs`)
/// reports its tab here, keyed by the location it was built for. A topic is
/// read for the location the router is on now (`currentHelpTopic`), so a strip
/// left behind by a navigation never names a tab on another screen. Ephemeral
/// UI state: nothing here is persisted.
class HelpTabTracker {
  HelpTabTracker._();

  static final HelpTabTracker instance = HelpTabTracker._();

  final Map<String, ({Object owner, String tabId})> _byLocation = {};

  /// [owner]'s strip at [location] now shows [tabId]; null for its landing
  /// tab, which sends the bare view.
  void note(String location, String? tabId, {required Object owner}) {
    if (tabId == null) {
      _byLocation.remove(location);
    } else {
      _byLocation[location] = (owner: owner, tabId: tabId);
    }
  }

  /// [owner]'s strip at [location] is gone. A newer strip at the same
  /// location (a re-keyed record) keeps what it noted.
  void forget(String location, {required Object owner}) {
    if (identical(_byLocation[location]?.owner, owner)) {
      _byLocation.remove(location);
    }
  }

  /// The non-landing tab shown at [location], or null.
  String? tabAt(String location) => _byLocation[location]?.tabId;

  @visibleForTesting
  void reset() => _byLocation.clear();
}
