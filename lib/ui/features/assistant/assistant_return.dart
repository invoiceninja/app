import 'dart:async';

import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/scheduler.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/assistant_controller.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/nav_history_controller.dart';
import 'package:admin/app/nav_state_persister.dart';
import 'package:admin/domain/assistant/assistant_availability.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/assistant/assistant_host.dart';

/// The way back to the chat after it closed to open something: a record, a
/// list, a settings page, a draft's editor (docs/ai-assistant.md § Back to the
/// chat).
///
/// The chat says what it is [leaving] for. From then the shell draws
/// [AssistantReturnButton], and on a phone Back from that place brings the chat
/// back, over the place it was open on. Both go for good once
///
///  * the chat is open again, however that was done;
///  * the user goes back past what it opened;
///  * they go to another part of the app — its record's client, or a payment
///    for it, is not one; another list, the dashboard, Settings is;
///  * they have opened [places] more places;
///  * they sign out, switch company or turn the assistant off.
class AssistantReturn extends ChangeNotifier {
  AssistantReturn({
    required AssistantController assistant,
    required NavHistoryController history,
  }) : _assistant = assistant,
       _history = history {
    _assistant.addListener(_onAssistant);
    _history
      ..addListener(_onHistory)
      ..reopens = _reopens;
  }

  /// How many places further on the way back still shows.
  static const places = 3;

  final AssistantController _assistant;
  final NavHistoryController _history;

  /// The chat has closed and what it opens is on its way.
  bool _opening = false;

  /// Where in the history what the chat opened is; null where there is no way
  /// back.
  int? _entry;

  /// The part of the app that is in (`invoices`).
  String _section = '';

  int _index = 0;
  int _opened = 0;
  bool _wasOpen = false;

  /// Whether there is a chat to go back to.
  bool get isOffered =>
      _entry != null &&
      _assistant.entry == AssistantEntry.chat &&
      !_assistant.isOpen;

  /// The user is reading down the page: the button is only its icon.
  bool get isCompact => _compact;
  bool _compact = false;

  set isCompact(bool value) {
    if (_compact == value) return;
    _compact = value;
    notifyListeners();
  }

  /// A sheet, a menu or the drawer is over the page, and the button would be
  /// over it.
  bool get isCovered => _sheet || _drawers > 0;
  bool _sheet = false;
  int _drawers = 0;

  set hasSheet(bool value) {
    if (_sheet == value) return;
    _sheet = value;
    notifyListeners();
  }

  void _drawer(int by) {
    _drawers += by;
    // It comes and goes while the tree is being built.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!_disposed) notifyListeners();
    });
  }

  /// The chat is closing to open [route].
  void leaving(String route) {
    _wasOpen = true;
    _entry = null;
    final to = stripTransientQuery(route);
    _section = _sectionOf(to);
    if (to == _history.location) {
      _land();
    } else {
      _opening = true;
    }
  }

  void _land() {
    _opening = false;
    _entry = _index = _history.place;
    _opened = 0;
    _compact = _sheet = false;
    notifyListeners();
  }

  void _onHistory() {
    final at = _history.location;
    if (_opening) {
      _opening = false;
      // The router may have sent it on (a settings page to its first tab).
      if (_sectionOf(at) == _section) _land();
      return;
    }
    final entry = _entry;
    if (entry == null) return;
    final index = _history.place;
    if (index > _index) _opened++;
    _index = index;
    if (index < entry || _opened > places || !_isNear(at)) {
      _forget();
      return;
    }
    isCompact = false;
  }

  void _onAssistant() {
    final open = _assistant.isOpen;
    if ((open && !_wasOpen) || _assistant.entry != AssistantEntry.chat) {
      _forget();
    }
    _wasOpen = open;
    if (_entry != null) notifyListeners();
  }

  void _forget() {
    _opening = false;
    if (_entry == null) return;
    _entry = null;
    notifyListeners();
  }

  static String _sectionOf(String location) =>
      Uri.parse(location).pathSegments.firstOrNull ?? '';

  /// Still about what the chat opened: its own part of the app, or a record
  /// reached from it.
  bool _isNear(String location) {
    final segments = Uri.parse(location).pathSegments;
    final section = segments.firstOrNull ?? '';
    return section == _section ||
        (segments.length > 1 &&
            !const {'settings', 'reports'}.contains(section));
  }

  /// Back from what the chat opened, on a phone, where it was a page.
  VoidCallback? _reopens() {
    final context = _assistant.contextOf?.call();
    if (!isOffered || _history.place != _entry || context == null) return null;
    if (!context.mounted || !assistantOpensAsPage(context)) return null;
    return () => unawaited(
      AssistantPhonePage.open(context, _assistant, goingBack: true),
    );
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _history
      ..removeListener(_onHistory)
      ..reopens = null;
    _assistant.removeListener(_onAssistant);
    super.dispose();
  }
}

/// Tells [AssistantReturn] what happens on the pages of [child], the shell's:
/// something opening over one, the user scrolling one.
class AssistantReturnScope extends StatelessWidget {
  const AssistantReturnScope({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return NotificationListener<Notification>(
      onNotification: (n) {
        // Nearly always: there is nothing to come back to.
        final back = context.read<AssistantReturn?>();
        if (back == null || !back.isOffered) return false;
        if (n is NavigationNotification) {
          back.hasSheet = _sheetOver(context);
        } else if (n is UserScrollNotification &&
            n.metrics.axis == Axis.vertical &&
            n.metrics.maxScrollExtent > 0 &&
            n.direction != ScrollDirection.idle) {
          back.isCompact = n.direction == ScrollDirection.reverse;
        }
        return false;
      },
      child: child,
    );
  }

  /// Whether a sheet or a menu is open on one of the shell's own navigators,
  /// which the button is drawn over. One on the root's covers the button.
  static bool _sheetOver(BuildContext context) {
    final router = GoRouter.maybeOf(context);
    var match = router?.routerDelegate.currentConfiguration.matches.lastOrNull;
    while (match is ShellRouteMatch) {
      Route<dynamic>? top;
      match.navigatorKey.currentState?.popUntil((route) {
        top = route;
        return true;
      });
      if (top is PopupRoute) return true;
      match = match.matches.lastOrNull;
    }
    return false;
  }
}

/// The phone's drawer, which the button would otherwise be drawn over.
class AssistantReturnCover extends StatefulWidget {
  const AssistantReturnCover({super.key, required this.child});

  final Widget child;

  @override
  State<AssistantReturnCover> createState() => _AssistantReturnCoverState();
}

class _AssistantReturnCoverState extends State<AssistantReturnCover> {
  AssistantReturn? _back;

  @override
  void initState() {
    super.initState();
    _back = context.read<AssistantReturn?>()?.._drawer(1);
  }

  @override
  void dispose() {
    _back?._drawer(-1);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The floating "AI assistant" button that goes back to the chat; nothing
/// where there is none to go back to. The shell places it.
class AssistantReturnButton extends StatefulWidget {
  const AssistantReturnButton({super.key});

  @override
  State<AssistantReturnButton> createState() => _AssistantReturnButtonState();
}

class _AssistantReturnButtonState extends State<AssistantReturnButton>
    with WidgetsBindingObserver {
  /// The keyboard leaves little room, and the button would be on the field.
  /// Read from the `View`, as the timer pill does: a `Scaffold` takes the
  /// inset out of its body's `MediaQuery`.
  bool _keyboardUp = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _keyboardUp = _readKeyboardUp();
  }

  @override
  void didChangeMetrics() {
    if (!mounted) return;
    final up = _readKeyboardUp();
    if (up != _keyboardUp) setState(() => _keyboardUp = up);
  }

  bool _readKeyboardUp() {
    if (!Env.isTouchPrimary) return false;
    final view = View.of(context);
    // More than the bar a hardware keyboard leaves.
    return view.viewInsets.bottom / view.devicePixelRatio > 150;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final back = context.watch<AssistantReturn?>();
    final assistant = context.watch<AssistantController?>();
    if (back == null ||
        assistant == null ||
        !back.isOffered ||
        back.isCovered ||
        _keyboardUp) {
      return const SizedBox.shrink();
    }
    final theme = context.inTheme;
    final motion = InMotion.of(context);
    final label = context.tr('assistant');
    final status = switch (assistant.activity) {
      AssistantActivity.waiting => context.tr('assistant_awaiting'),
      AssistantActivity.working => context.tr('assistant_working'),
      AssistantActivity.idle => null,
    };
    // At a large text size the words would reach a phone's FAB.
    final compact =
        back.isCompact ||
        (assistantOpensAsPage(context) &&
            MediaQuery.textScalerOf(context).scale(14) > 14 * 1.3);
    final radius = BorderRadius.circular(InRadii.r3);
    final extent = Env.isTouchPrimary ? InSizes.touchTarget : 36.0;
    void open() => showAssistant(context, assistant);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: motion(InMotion.base),
      curve: InMotion.out,
      builder: (context, t, child) => Opacity(opacity: t, child: child),
      child: TooltipVisibility(
        // The icon's name; the words showing say as much.
        visible: compact,
        child: Tooltip(
          message: label,
          child: Semantics(
            button: true,
            label: [label, ?status].join(' · '),
            onTap: open,
            excludeSemantics: true,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: radius,
                boxShadow: theme.shadow2,
              ),
              child: Material(
                color: theme.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: radius,
                  side: BorderSide(color: theme.borderStrong),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: open,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minWidth: extent,
                      minHeight: extent,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Badge(
                            isLabelVisible: status != null,
                            smallSize: 8,
                            backgroundColor:
                                assistant.activity == AssistantActivity.waiting
                                ? theme.accentInk
                                : theme.ink3,
                            child: Icon(
                              Icons.auto_awesome_outlined,
                              size: 20,
                              color: theme.accentInk,
                            ),
                          ),
                          Flexible(
                            child: AnimatedSize(
                              duration: motion(InMotion.base),
                              curve: InMotion.out,
                              alignment: AlignmentDirectional.centerStart,
                              child: compact
                                  ? const SizedBox.shrink()
                                  : Padding(
                                      padding: const EdgeInsetsDirectional.only(
                                        start: InSpacing.sm,
                                      ),
                                      child: Text(
                                        label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: theme.ink,
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
