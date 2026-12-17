import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

/// Reading the widget tree for the user guide's screenshot hooks
/// (`guide_shot_hooks.dart`): finding a control by its stable key, its box
/// on screen, the text it shows. Capture builds only — nothing outside the
/// hooks calls these, and the hooks are behind `GuideShotFlags.enabled`.
abstract final class GuideShotTree {
  /// Every mounted element, depth first, below the root. [skipHidden] leaves
  /// out what an `Offstage` or an invisible `Visibility` hides.
  static Iterable<Element> elements({bool skipHidden = true}) sync* {
    final root = WidgetsBinding.instance.rootElement;
    if (root == null) return;
    final stack = <Element>[root];
    while (stack.isNotEmpty) {
      final e = stack.removeLast();
      final w = e.widget;
      if (skipHidden) {
        if (w is Offstage && w.offstage) continue;
        if (w is Visibility && !w.visible) continue;
      }
      yield e;
      final children = <Element>[];
      e.visitChildren(children.add);
      stack.addAll(children.reversed);
    }
  }

  /// The elements below [root], depth first, [root] included.
  static Iterable<Element> below(Element root) sync* {
    final stack = <Element>[root];
    while (stack.isNotEmpty) {
      final e = stack.removeLast();
      final w = e.widget;
      if (w is Offstage && w.offstage) continue;
      if (w is Visibility && !w.visible) continue;
      yield e;
      final children = <Element>[];
      e.visitChildren(children.add);
      stack.addAll(children.reversed);
    }
  }

  /// The laid-out box of [element] (its own or its first descendant's).
  static RenderBox? boxOf(Element element) {
    final ro = element.renderObject;
    if (ro is RenderBox && ro.attached && ro.hasSize) return ro;
    return null;
  }

  /// [element]'s rectangle on screen, in logical pixels (CSS pixels on the
  /// web), or null when it is not laid out.
  static Rect? rectOf(Element element) {
    final box = boxOf(element);
    if (box == null) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  /// The first laid-out element keyed `ValueKey(key)`, on the topmost route
  /// when several are (a dialog over a page).
  static Element? keyed(String key) {
    Element? found;
    for (final e in elements()) {
      final k = e.widget.key;
      if (k is ValueKey && k.value == key && rectOf(e) != null) found = e;
    }
    return found;
  }

  /// All the text [element] draws, joined.
  static String textOf(Element element) {
    final out = StringBuffer();
    for (final e in below(element)) {
      final w = e.widget;
      if (w is RichText) {
        if (out.isNotEmpty) out.write(' ');
        out.write(w.text.toPlainText());
      }
    }
    return out.toString();
  }

  /// The screen's size in logical pixels.
  static Size get screen {
    final view = WidgetsBinding.instance.platformDispatcher.implicitView;
    return view == null
        ? Size.infinite
        : view.physicalSize / view.devicePixelRatio;
  }

  /// Whether a tap at the middle of [element] reaches it: it is laid out,
  /// painted and on top there. A control a bar measured but hid (an overflow
  /// menu's spare "More") is laid out and still not hittable.
  static bool hittable(Element element) {
    final box = boxOf(element);
    final rect = rectOf(element);
    final view = WidgetsBinding.instance.platformDispatcher.implicitView;
    if (box == null || rect == null || rect.isEmpty || view == null) {
      return false;
    }
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(result, rect.center, view.viewId);
    for (final entry in result.path) {
      final target = entry.target;
      if (target is! RenderObject) continue;
      for (RenderObject? o = target; o != null; o = o.parent) {
        if (identical(o, box)) return true;
      }
    }
    return false;
  }

  /// The JSON a rectangle is reported in.
  static Map<String, double> rectJson(Rect r) => {
    'x': r.left,
    'y': r.top,
    'width': r.width,
    'height': r.height,
  };

  /// Whether [r] is inside the window.
  static bool onScreen(Rect r) {
    final size = screen;
    return r.width > 0 &&
        r.height > 0 &&
        r.left >= 0 &&
        r.top >= 0 &&
        r.right <= size.width + 0.5 &&
        r.bottom <= size.height + 0.5;
  }
}
