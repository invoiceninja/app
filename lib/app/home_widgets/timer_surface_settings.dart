import 'package:flutter/foundation.dart';

import 'package:admin/app/host_system.dart';
import 'package:admin/domain/home_widgets/timer_surface.dart';

/// Whether this platform has a running timer outside the app at all: the
/// iPhone's Live Activity, Android's timer notification
/// (docs/timer-everywhere.md). The snapshot's `timer` block is written only
/// here.
bool timerSurfacePlatform() =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.android);

/// Whether this platform's native half has shipped, and so whether Device
/// Settings offers its Running timer card. Flipped per platform by the step
/// that builds it: both have (the iPhone's Live Activity from iOS 17, the
/// Android Live Update). Elsewhere the card would be a switch for nothing.
@visibleForTesting
bool? debugTimerSurfaceShipped;

/// [system] is the OS's own description (`hostSystemDescription`).
bool timerSurfaceShipped({String Function() system = hostSystemDescription}) {
  final override = debugTimerSurfaceShipped;
  if (override != null) return override;
  if (!timerSurfacePlatform()) return false;
  return switch (defaultTargetPlatform) {
    // The Live Activity with a working Stop needs iOS 17 (its
    // LiveActivityIntent); below it there is nothing to switch.
    TargetPlatform.iOS => liveActivitiesSupported(system()),
    // The timer notification (Live Update) and its Stop that syncs at once.
    TargetPlatform.android => true,
    _ => false,
  };
}

/// Whether Siri, the App Shortcuts and the Task Timer Control read the timer
/// block here (docs/timer-everywhere.md § Siri and the Task Timer Control):
/// the iPhone from iOS 17, the App Shortcuts' first version. The block is
/// then filled with the Live Activity off too.
bool timerIntentsSupported({String Function() system = hostSystemDescription}) {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return false;
  return liveActivitiesSupported(system());
}

/// Whether the iOS version in [description] (`Platform.operatingSystemVersion`,
/// e.g. `Version 17.2 (Build 21C52)`) runs the Live Activity: 17 or later.
/// Unreadable counts as yes — the native side does nothing where it can't.
@visibleForTesting
bool liveActivitiesSupported(String description) {
  final match = RegExp(r'^Version (\d+)\.').firstMatch(description);
  final major = match == null ? null : int.tryParse(match.group(1)!);
  return major == null || major >= 17;
}

/// The device preferences the timer block follows, each owned by its
/// `DevicePref` in `Services`, plus the task open in its edit form.
class TimerSurfaceSettings {
  const TimerSurfaceSettings({
    required this.enabled,
    required this.lockScreenNames,
    required this.animate,
    required this.stillOnItAfter,
    required this.keepGoing,
    required this.inForm,
    this.pins,
  });

  /// Device Settings → Running timer → Live Activity / Timer notification.
  final ValueListenable<bool> enabled;

  /// Show names on the iPhone's Lock Screen.
  final ValueListenable<bool> lockScreenNames;

  /// Animate the Icon, the Mac's switch (`DevicePrefKeys.menuBarAnimations`).
  final ValueListenable<bool> animate;

  /// `StillOnItAfter.stored`.
  final ValueListenable<String> stillOnItAfter;

  /// The stored Keep goings (`parseKeepGoing`).
  final ValueListenable<String> keepGoing;

  /// The active company's task open in its edit form, or null.
  final ValueListenable<String?> inForm;

  /// The stored pinned timers (`DevicePrefKeys.pinnedTimers`), so a pin
  /// change rewrites the block's `pins`.
  final ValueListenable<String>? pins;

  List<Listenable> get listenables => [
    enabled,
    lockScreenNames,
    animate,
    stillOnItAfter,
    keepGoing,
    inForm,
    if (pins != null) pins!,
  ];

  StillOnItAfter get stillOnIt => StillOnItAfter.parse(stillOnItAfter.value);
  Map<String, DateTime> get keepGoings => parseKeepGoing(keepGoing.value);
}
