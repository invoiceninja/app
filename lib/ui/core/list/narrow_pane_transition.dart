import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoPageTransition, CupertinoRouteTransitionMixin;
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';

/// How a phone-width entity screen moves between its list and a record
/// (docs/page-transitions.md). The list and the record are not two pages of
/// one Navigator — the list sits *beside* the pane's Navigator — so the
/// platform's page transition is replayed here by hand, from one controller:
/// the record as the incoming page ([NarrowPanePrimary]), the list as the page
/// it covers ([NarrowPaneSecondary]). Both read the same animation, so they
/// cannot drift apart.
enum NarrowPaneStyle {
  /// iOS: the record slides in from the end edge over a third-of-a-width
  /// parallax of the list, casting the edge shadow; an edge swipe drags it.
  cupertino,

  /// Android: Material's fade-forwards — the record fades in a quarter-width
  /// from the end, the list fades out a quarter-width to the start.
  fadeForwards,

  /// A pointer in a narrow window: the record fades in over the list, as the
  /// wide pane's record does ([kPaneRouteFade]).
  fade;

  static NarrowPaneStyle of(BuildContext context) {
    if (!Env.isTouchPrimary) return NarrowPaneStyle.fade;
    return switch (defaultTargetPlatform) {
      TargetPlatform.iOS => NarrowPaneStyle.cupertino,
      _ => NarrowPaneStyle.fadeForwards,
    };
  }

  /// The open's length — the same as the platform push the record's own
  /// editor plays inside the pane, so the two read as one system.
  Duration get openDuration => switch (this) {
    cupertino => CupertinoRouteTransitionMixin.kTransitionDuration,
    fadeForwards => const Duration(
      milliseconds: FadeForwardsPageTransitionsBuilder.kTransitionMilliseconds,
    ),
    fade => const Duration(milliseconds: 90),
  };

  Duration get closeDuration => switch (this) {
    fade => const Duration(milliseconds: 120),
    _ => openDuration,
  };
}

/// A swipe released on iOS settles over this, on this curve — Flutter's own
/// figures for a dropped back swipe (`_kDroppedSwipePageAnimationDuration`).
const Duration kNarrowSwipeSettle = Duration(milliseconds: 350);
const Curve kNarrowSwipeSettleCurve = Curves.fastEaseInToSlowEaseOut;

/// The record: the page coming in. [animation] is 0 with the list showing and
/// 1 with the record in place.
class NarrowPanePrimary extends StatelessWidget {
  const NarrowPanePrimary({
    super.key,
    required this.style,
    required this.animation,
    required this.linear,
    required this.child,
  });

  final NarrowPaneStyle style;
  final Animation<double> animation;

  /// A finger is driving [animation]: follow it one-to-one, no curve.
  final bool linear;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    switch (style) {
      case NarrowPaneStyle.cupertino:
        return CupertinoPageTransition(
          primaryRouteAnimation: animation,
          secondaryRouteAnimation: kAlwaysDismissedAnimation,
          linearTransition: linear,
          child: child,
        );
      case NarrowPaneStyle.fadeForwards:
        return FadeForwardsPageTransitionsBuilder(
          backgroundColor: context.inTheme.bg,
        ).buildTransitions<void>(
          null,
          context,
          animation,
          kAlwaysDismissedAnimation,
          child,
        );
      case NarrowPaneStyle.fade:
        return FadeTransition(
          opacity: CurvedAnimation(
            parent: animation,
            curve: InMotion.out,
            reverseCurve: InMotion.in_,
          ),
          child: child,
        );
    }
  }
}

/// The list: the page being covered. Same [animation] as [NarrowPanePrimary].
class NarrowPaneSecondary extends StatelessWidget {
  const NarrowPaneSecondary({
    super.key,
    required this.style,
    required this.animation,
    required this.linear,
    required this.child,
  });

  final NarrowPaneStyle style;
  final Animation<double> animation;
  final bool linear;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    switch (style) {
      case NarrowPaneStyle.cupertino:
        return CupertinoPageTransition(
          primaryRouteAnimation: kAlwaysCompleteAnimation,
          secondaryRouteAnimation: animation,
          linearTransition: linear,
          child: child,
        );
      case NarrowPaneStyle.fadeForwards:
        return FadeForwardsPageTransitionsBuilder(
          backgroundColor: context.inTheme.bg,
        ).buildTransitions<void>(
          null,
          context,
          kAlwaysCompleteAnimation,
          animation,
          child,
        );
      case NarrowPaneStyle.fade:
        return child;
    }
  }
}
