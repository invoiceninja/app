import 'package:flutter/foundation.dart';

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
/// that builds it (the Android Live Update, the iPhone Live Activity); until
/// then the card would be a switch for nothing.
@visibleForTesting
bool? debugTimerSurfaceShipped;

bool timerSurfaceShipped() {
  final override = debugTimerSurfaceShipped;
  if (override != null) return override;
  if (!timerSurfacePlatform()) return false;
  return switch (defaultTargetPlatform) {
    TargetPlatform.iOS => false,
    TargetPlatform.android => false,
    _ => false,
  };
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

  List<Listenable> get listenables => [
    enabled,
    lockScreenNames,
    animate,
    stillOnItAfter,
    keepGoing,
    inForm,
  ];

  StillOnItAfter get stillOnIt => StillOnItAfter.parse(stillOnItAfter.value);
  Map<String, DateTime> get keepGoings => parseKeepGoing(keepGoing.value);
}
