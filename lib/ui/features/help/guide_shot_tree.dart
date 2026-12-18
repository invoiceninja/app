import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart'
    show RenderEditable, RenderSliver, RenderViewportBase;
import 'package:material_ui/material_ui.dart';

/// Reading the widget tree for the user guide's screenshot hooks
/// (`guide_shot_hooks.dart`): finding a control by its stable key, its box
/// on screen, the text it shows. Capture builds only — nothing outside the
/// hooks calls these, and the hooks are behind `GuideShotFlags.enabled`.
abstract final class GuideShotTree {
  /// Every mounted element, depth first, below the root. [skipHidden] leaves
  /// out what is laid out but never drawn ([visibleChildren]).
  static Iterable<Element> elements({bool skipHidden = true}) sync* {
    final root = WidgetsBinding.instance.rootElement;
    if (root == null) return;
    yield* _walk(root, skipHidden: skipHidden);
  }

  /// The elements below [root], depth first, [root] included, leaving out
  /// what is laid out but never drawn.
  static Iterable<Element> below(Element root) => _walk(root, skipHidden: true);

  static Iterable<Element> _walk(
    Element root, {
    required bool skipHidden,
  }) sync* {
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
      if (skipHidden) {
        visibleChildren(e, children.add);
      } else {
        e.visitChildren(children.add);
      }
      stack.addAll(children.reversed);
    }
  }

  /// Visits [element]'s children that are drawn, as `flutter_test`'s finders
  /// ask each element (`debugVisitOnstageChildren`, a plain method in every
  /// build): an `OverflowView` (the record and editor action bars, the
  /// dashboard's create strip) lays out every child to measure what fits and
  /// draws only those and its "More", so a button it hid and a "More" it did
  /// not need keep a box and their text — a second "Archive" beside the
  /// menu's, a second "More"; an `IndexedStack` (a dropdown's chosen item)
  /// lays out every item and draws one; an `Overlay` keeps the pages under a
  /// full-screen one. A screen reader already hears only what is drawn (each
  /// of these gives semantics to it alone), so nothing in the app changes.
  ///
  /// A scroll view is the exception: it calls a row below the fold
  /// offstage, and `scrollTo` and `fillForm` reach it there, so a viewport's
  /// and a sliver's built children are all visited.
  static void visibleChildren(Element element, ElementVisitor visitor) {
    final own = element is RenderObjectElement ? element.renderObject : null;
    if (own is RenderViewportBase || own is RenderSliver) {
      element.visitChildren(visitor);
    } else {
      element.debugVisitOnstageChildren(visitor);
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

  /// Every text drawn on screen, depth first, with its box in logical
  /// pixels: each `Text` (its [RichText]), and the text a field shows — a
  /// picker's chosen value (`SearchableDropdownField`, a client, a currency),
  /// a date, a filled field — which an [EditableText] paints itself, with no
  /// [RichText] to find. A field's box is its text's, not the field's, so a
  /// ring sits where a `Text`'s would. A password field's text is left out,
  /// and so is an empty field (its hint is a `Text`).
  static Iterable<({Element element, String text, Rect rect})> texts() sync* {
    for (final e in elements()) {
      final w = e.widget;
      if (w is RichText) {
        final rect = rectOf(e);
        if (rect != null) {
          yield (element: e, text: plain(w.text.toPlainText()), rect: rect);
        }
      } else if (w is EditableText &&
          !w.obscureText &&
          e is StatefulElement &&
          e.state is EditableTextState) {
        final text = w.controller.text;
        if (text.trim().isEmpty) continue;
        final rect = _editableTextRect(e.state as EditableTextState, text);
        if (rect != null) yield (element: e, text: plain(text), rect: rect);
      }
    }
  }

  /// The box [text] takes in [state]'s field, clipped to the field, in
  /// logical pixels.
  static Rect? _editableTextRect(EditableTextState state, String text) {
    final RenderEditable box;
    try {
      box = state.renderEditable;
    } on Object {
      return null; // Not laid out yet.
    }
    if (!box.attached || !box.hasSize) return null;
    final boxes = box.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: text.length),
    );
    if (boxes.isEmpty) return null;
    var local = boxes.first.toRect();
    for (final b in boxes.skip(1)) {
      local = local.expandToInclude(b.toRect());
    }
    local = local.intersect(Offset.zero & box.size);
    if (local.width <= 0 || local.height <= 0) return null;
    return box.localToGlobal(local.topLeft) & local.size;
  }

  /// [s] without the characters a reader never sees: a widget's placeholder
  /// in a `Text.rich` (U+FFFC) and the marks that keep a value left to right
  /// in a right-to-left language.
  static String plain(String s) =>
      s.replaceAll(RegExp('[\uFFFC\u200E\u200F\u2066-\u2069]'), '');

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
