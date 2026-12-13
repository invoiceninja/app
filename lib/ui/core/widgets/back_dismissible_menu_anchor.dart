import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// A [MenuAnchor] that Android's **back** gesture closes, instead of navigating
/// away from the screen underneath it.
///
/// `MenuAnchor` binds Escape (`DismissMenuAction`, `raw_menu_anchor.dart`) and
/// Flutter wraps its panel in a `TapRegion` that closes on an outside tap — so
/// desktop and touch-tap both work. But it is **not a route** and carries no
/// back handling whatsoever: there is no `PopScope`, `BackButtonListener` or
/// `NavigatorPopHandler` anywhere in `menu_anchor.dart` or
/// `raw_menu_anchor.dart`. `PopupMenuButton`, which these menus replaced, is a
/// `_PopupMenuRoute extends PopupRoute`, so back closed it for free. Matching
/// its outside-tap semantics (`consumeOutsideTap: true`) while silently
/// dropping its back semantics is what left every entity list row's `⋮` in a
/// state where Android's back navigated off the list rather than closing the
/// menu — invisible on a reviewer's desktop, which has Escape.
///
/// **A `PopScope` cannot fix this.** `ModalRoute.onPopInvokedWithResult`
/// notifies *every* registered `PopEntry`, so a `canPop: false` entry here
/// would stop nothing: `SystemBackGate`'s entry (`system_back_gate.dart`) is
/// registered on the same route and its handler would still run
/// `NavHistoryController.back()`. The fix has to sit **above** route popping,
/// which is what a `ChildBackButtonDispatcher` is: `Router` consults its
/// children before it calls `popRoute()` at all.
///
/// Registered only while the menu is open, and **imperatively rather than
/// through `BackButtonListener`**. That widget registers in
/// `didChangeDependencies`, which leaves two bad options: mount it always and
/// every visible list row puts a dispatcher in the parent's child list (each
/// re-taking priority on any `Router` notification, since `Router.of`
/// establishes a dependency), or mount it only while open and the tree depth
/// around `MenuAnchor` changes — which re-inflates its element, disposing the
/// very menu the listener exists to close.
///
/// The `Router` is looked up with `maybeOf`, so a host without one (a widget
/// test that pumps a bare `MaterialApp`, a widget preview) degrades to plain
/// `MenuAnchor` behaviour rather than throwing.
///
/// `test/lint/menu_anchor_back_dismiss_test.dart` fails the build on a bare
/// `MenuAnchor` in `lib/`.
class BackDismissibleMenuAnchor extends StatefulWidget {
  const BackDismissibleMenuAnchor({
    super.key,
    required this.menuChildren,
    required this.builder,
    this.consumeOutsideTap = false,
    this.childFocusNode,
  });

  /// Passed through to [MenuAnchor.menuChildren].
  final List<Widget> menuChildren;

  /// Passed through to [MenuAnchor.builder]. The `MenuController` handed to it
  /// is this widget's own, so the usual
  /// `controller.isOpen ? controller.close() : controller.open()` trigger works
  /// unchanged.
  final MenuAnchorChildBuilder builder;

  /// Passed through to [MenuAnchor.consumeOutsideTap] — `true` where an outside
  /// tap should only dismiss the menu rather than also activating whatever it
  /// landed on.
  final bool consumeOutsideTap;

  /// Passed through to [MenuAnchor.childFocusNode]. With none, opening the
  /// menu moves the focus into it (a post-frame `setFirstFocus`); with one,
  /// the anchor asks *that* node for the focus instead. A menu on a text
  /// editor's toolbar passes the editor's own node, so opening it leaves the
  /// caret and the selection where they are (`MarkdownTextField`'s format
  /// menu: a blurred editor drops back to its reader, toolbar and menu with
  /// it).
  final FocusNode? childFocusNode;

  @override
  State<BackDismissibleMenuAnchor> createState() =>
      _BackDismissibleMenuAnchorState();
}

class _BackDismissibleMenuAnchorState extends State<BackDismissibleMenuAnchor> {
  final MenuController _controller = MenuController();

  /// Cached in [didChangeDependencies] rather than read on open: `Router.of`
  /// depends on an inherited widget, and taking that dependency lazily from a
  /// callback is what makes the framework complain about it.
  BackButtonDispatcher? _root;
  ChildBackButtonDispatcher? _child;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _root = Router.maybeOf(context)?.backButtonDispatcher;
  }

  @override
  void dispose() {
    // A menu open at dispose never gets its `onClose`.
    _release();
    super.dispose();
  }

  void _claim() {
    // A menu whose focus stays on its child ([BackDismissibleMenuAnchor
    // .childFocusNode]) never sees Esc: the anchor's own dismiss shortcut
    // wraps only the anchor's subtree, and the focused child (a text editor)
    // is not in it. So Esc is listened for directly while such a menu is open.
    if (widget.childFocusNode != null && !_listeningForEscape) {
      HardwareKeyboard.instance.addHandler(_onKey);
      _listeningForEscape = true;
    }
    if (_child != null) return;
    final root = _root;
    if (root == null) return;
    _child = root.createChildBackButtonDispatcher()
      ..addCallback(_onBack)
      ..takePriority();
  }

  void _release() {
    if (_listeningForEscape) {
      HardwareKeyboard.instance.removeHandler(_onKey);
      _listeningForEscape = false;
    }
    // `removeCallback` is what un-registers us: the child forgets itself from
    // its parent once it has no callbacks left.
    _child?.removeCallback(_onBack);
    _child = null;
  }

  bool _listeningForEscape = false;

  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        !_controller.isOpen) {
      return false;
    }
    _controller.close();
    return true;
  }

  Future<bool> _onBack() async {
    // Defensive: `onClose` should always have released us first, but a stale
    // registration must never swallow the user's back.
    if (!_controller.isOpen) return false;
    _controller.close();
    return true; // handled — the Router does not pop
  }

  @override
  Widget build(BuildContext context) {
    // A menu taller than the screen starts at the safe area's top but is
    // sized to the whole window (`_MenuLayout`), so its end ran off the bottom
    // of a notched phone, past where it can be scrolled: a quote's Delete.
    // Reserving the safe area and the keyboard sizes it to the room it has
    // (docs/upstream-workarounds.md, entry 33).
    final reserved =
        const EdgeInsets.all(_kMenuViewPadding) +
        MediaQuery.paddingOf(context) +
        MediaQuery.viewInsetsOf(context);
    return MenuAnchor(
      reservedPadding: reserved,
      controller: _controller,
      consumeOutsideTap: widget.consumeOutsideTap,
      childFocusNode: widget.childFocusNode,
      menuChildren: widget.menuChildren,
      onOpen: _claim,
      onClose: _release,
      builder: widget.builder,
    );
  }
}

/// `MenuAnchor`'s own default `reservedPadding`.
const double _kMenuViewPadding = 8;
