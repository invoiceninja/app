import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A repaint boundary that can hand out an image of what it painted on the
/// **previous** frame — even once the widgets that painted it are gone.
///
/// A navigation tears a screen down in the same build that has to start
/// animating it away, so there is nothing live left to animate. The layer the
/// boundary painted last frame is still there until the next paint, and that is
/// what [captureLastFrame] reads: the phone's record sliding away on a back
/// press, and the screen a record is opened over (docs/page-transitions.md).
class LastFrameBoundary extends SingleChildRenderObjectWidget {
  const LastFrameBoundary({super.key, super.child});

  @override
  RenderLastFrameBoundary createRenderObject(BuildContext context) =>
      RenderLastFrameBoundary();

  /// The last frame of the nearest [LastFrameBoundary] above [context], or
  /// null when there is none or it has not painted yet (the first frame).
  static ui.Image? captureAncestor(BuildContext context, double pixelRatio) =>
      context
          .findAncestorRenderObjectOfType<RenderLastFrameBoundary>()
          ?.captureLastFrame(pixelRatio);

  /// The last frame of the [LastFrameBoundary] carrying [key], or null.
  static ui.Image? captureKeyed(GlobalKey key, double pixelRatio) {
    final ro = key.currentContext?.findRenderObject();
    return ro is RenderLastFrameBoundary
        ? ro.captureLastFrame(pixelRatio)
        : null;
  }
}

class RenderLastFrameBoundary extends RenderRepaintBoundary {
  /// What this boundary painted last, or null. Unlike
  /// [RenderRepaintBoundary.toImageSync] this does not insist that nothing is
  /// waiting to repaint — a pending repaint is exactly the case it is for: the
  /// retained layer still holds the old pixels.
  ui.Image? captureLastFrame(double pixelRatio) {
    final offsetLayer = layer;
    if (!attached || !hasSize || size.isEmpty) return null;
    if (offsetLayer is! OffsetLayer || !offsetLayer.attached) return null;
    try {
      return offsetLayer.toImageSync(
        Offset.zero & size,
        pixelRatio: pixelRatio,
      );
    } catch (_) {
      // A renderer that cannot rasterise a layer synchronously: the caller
      // snaps instead of animating.
      return null;
    }
  }
}
