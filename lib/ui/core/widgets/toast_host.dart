import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/native_window.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/utils/platform_modifier.dart';
import 'package:admin/ui/core/utils/store_safe_server_text.dart';
import 'package:admin/ui/core/widgets/key_cap.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';

/// Single global renderer for [ToastController]. Mounted once near the app
/// root (see `main.dart`), it floats above every route AND modal dialog/sheet
/// because it's a later sibling in the root `Stack` (Flutter compositing is
/// tree-order; a dialog living inside the route navigator can't escape above
/// it). It lays out only a small corner column, so taps outside a toast fall
/// through to whatever is behind (including a dialog barrier).
///
/// Responsive:
/// * **Wide (≥ [Breakpoints.wide])** — top-end (top-right, or top-left in a
///   right-to-left locale), newest nearest the corner,
///   older stacking downward; each card carries a close button (mouse users
///   can't swipe) and pauses its auto-dismiss timer while hovered.
/// * **Narrow** — a single bottom toast, swipe-to-dismiss.
/// The wide (top-end) card's width cap.
const double kToastMaxWidth = 480;

/// How many lines a toast's title wraps to before it is cut with an
/// ellipsis. Two cut a two-sentence notice mid-sentence.
const int kToastTitleMaxLines = 4;

class ToastHost extends StatefulWidget {
  const ToastHost({required this.controller, super.key});

  final ToastController controller;

  @override
  State<ToastHost> createState() => _ToastHostState();
}

class _ToastHostState extends State<ToastHost> with WidgetsBindingObserver {
  /// Rendered toasts — a superset of the controller's live list: a toast
  /// removed from the controller lingers here (flagged in [_exiting]) until
  /// its exit animation finishes, so it can animate out instead of snapping.
  final List<ToastData> _rendered = [];
  final Set<int> _exiting = {};

  /// Ids painted in the previous frame. `_sync` only animates out a departed
  /// toast that was actually on screen; toasts dismissed while unpainted
  /// (queued past the cap, or any non-newest toast on mobile) have no entry to
  /// drive their exit, so they're dropped immediately instead of lingering.
  final Set<int> _painted = {};

  @override
  void initState() {
    super.initState();
    // Holds every toast's timer while the app is in the background
    // ([ToastController.appActive]). An observer, not an
    // `AppLifecycleListener`: that one asserts on a state it considers a
    // skipped step, and nothing here needs the steps.
    WidgetsBinding.instance.addObserver(this);
    _onLifecycle(SchedulerBinding.instance.lifecycleState);
    _rendered.addAll(widget.controller.toasts);
    widget.controller.addListener(_sync);
    widget.controller.bottomInset.addListener(_onBottomInset);
    // The macOS caption clearance below follows the traffic lights, which
    // come and go with fullscreen.
    NativeWindow.instance.chrome.addListener(_onChrome);
    SemanticsBinding.instance.addSemanticsEnabledListener(_holdUndo);
  }

  /// A screen reader or switch access reaches a toast's Undo only after
  /// walking to it, so an Undo toast waits to be dismissed rather than timing
  /// out (docs/toast-messages.md). `accessibleNavigation` is what TalkBack,
  /// VoiceOver and switch access set. NVDA and Narrator on Windows turn on
  /// semantics without it, so off the phones semantics counts too — but not
  /// on Android or iOS, where any accessibility service (a password manager's
  /// autofill, an automation app) turns semantics on, and every Undo toast
  /// sat over the FAB for good.
  void _holdUndo() {
    if (!mounted) return;
    final hold =
        MediaQuery.accessibleNavigationOf(context) ||
        (!Env.isMobile && SemanticsBinding.instance.semanticsEnabled);
    if (hold == widget.controller.holdActionable) return;
    widget.controller.holdActionable = hold;
    // A held toast shows a close button on a phone too.
    if (_rendered.isNotEmpty) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      _onLifecycle(state);

  void _onLifecycle(AppLifecycleState? state) {
    // No state yet (a test binding, or before the engine reports one) counts
    // as in the foreground.
    widget.controller.appActive =
        state == null || state == AppLifecycleState.resumed;
  }

  void _onChrome() {
    if (mounted && _rendered.isNotEmpty) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _holdUndo();
  }

  /// Pinned actions came, went or changed height under a showing toast. A
  /// `ToastBottomInset` reports after a frame, but gives its height up from
  /// `dispose`, mid-frame — when nothing may be marked dirty — so that one
  /// waits for the frame to end.
  void _onBottomInset() {
    if (!mounted || _rendered.isEmpty) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
      return;
    }
    setState(() {});
  }

  @override
  void didUpdateWidget(ToastHost old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_sync);
      old.controller.bottomInset.removeListener(_onBottomInset);
      widget.controller.addListener(_sync);
      widget.controller.bottomInset.addListener(_onBottomInset);
      _onLifecycle(SchedulerBinding.instance.lifecycleState);
      _sync();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_sync);
    widget.controller.bottomInset.removeListener(_onBottomInset);
    NativeWindow.instance.chrome.removeListener(_onChrome);
    SemanticsBinding.instance.removeSemanticsEnabledListener(_holdUndo);
    // The host is the sole renderer and is mounted once at the app root, so it
    // only unmounts at teardown — cancel pending auto-dismiss timers so they
    // don't outlive the tree (and so widget tests don't trip the pending-timer
    // check). `removeListener` above means this clear won't re-enter `_sync`.
    widget.controller.clearAll();
    super.dispose();
  }

  void _sync() {
    final live = widget.controller.toasts;
    final liveIds = {for (final t in live) t.id};
    setState(() {
      for (final t in live) {
        final i = _rendered.indexWhere((e) => e.id == t.id);
        if (i == -1) {
          _rendered.add(t);
        } else {
          _rendered[i] = t; // pick up a dedup ×N bump
          _exiting.remove(t.id);
        }
      }
      // Departed toasts: animate out the ones that were on screen last frame;
      // drop the rest immediately (no `_ToastEntry` exists to call `_onExited`,
      // so keeping them would leak in `_rendered` and could resurface as a
      // stale ghost on mobile).
      _rendered.removeWhere((r) {
        if (liveIds.contains(r.id)) return false;
        if (_painted.contains(r.id)) {
          _exiting.add(r.id);
          return false;
        }
        _exiting.remove(r.id);
        return true;
      });
    });
  }

  void _onExited(int id) {
    if (!mounted) return;
    setState(() {
      _rendered.removeWhere((e) => e.id == id);
      _exiting.remove(id);
    });
  }

  /// Record which toast ids are painted this frame, and schedule removal of any
  /// `_exiting` toast that has no painted entry to animate it out (the rare
  /// case where a card is pushed past the cap by newer toasts mid-exit). Without
  /// this its `_ToastEntry` unmounts before firing `_onExited`, so it would
  /// linger in `_rendered`.
  void _trackPainted(Set<int> ids) {
    _painted
      ..clear()
      ..addAll(ids);
    final orphans = _exiting.where((id) => !ids.contains(id)).toList();
    if (orphans.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() {
        for (final id in orphans) {
          _rendered.removeWhere((e) => e.id == id);
          _exiting.remove(id);
        }
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_rendered.isEmpty) {
      _painted.clear();
      return const SizedBox.shrink();
    }
    final isWide = MediaQuery.sizeOf(context).width >= Breakpoints.wide;
    final padding = MediaQuery.paddingOf(context);
    final viewInsets = MediaQuery.viewInsetsOf(context);
    // On the frameless desktop runners the app paints its own title bar, and
    // this host is a LATER sibling of it in the root `Stack` — so a top-right
    // toast would sit on top of the drawn minimize/maximize/close cluster and,
    // being opaque, swallow their clicks. Clear the band. macOS's traffic
    // lights stay at the physical top-left, which is the toast corner in a
    // right-to-left locale, so clear their caption there too — while they are
    // shown (fullscreen moves them into the menu bar). Zero everywhere else.
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final chrome = NativeWindow.instance.chrome.value;
    final captionBand = paintsAppTitleBar()
        ? kAppTitleBarHeight
        : rtl && hostsMacCaptionRow() && chrome.hasWindowButtons
        ? chrome.captionHeight
        : 0.0;

    if (isWide) {
      // Top-end, newest at the top. Cap how many we actually paint to the
      // available height so a tall stack can't run off-screen (the controller
      // bounds its own list too).
      final maxCards = ((MediaQuery.sizeOf(context).height - 120) / 76)
          .floor()
          .clamp(1, _rendered.length);
      final newestFirst = _rendered.reversed.take(maxCards).toList();
      _trackPainted({for (final t in newestFirst) t.id});
      return Stack(
        clipBehavior: Clip.none,
        children: [
          PositionedDirectional(
            top: 16 + padding.top + captionBand,
            end: 16,
            child: ConstrainedBox(
              // Wide enough for a two-sentence notice in a few lines.
              constraints: const BoxConstraints(maxWidth: kToastMaxWidth),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final t in newestFirst)
                    Padding(
                      key: ValueKey(t.id),
                      padding: const EdgeInsets.only(bottom: InSpacing.sm),
                      child: _ToastEntry(
                        data: t,
                        isWide: true,
                        exiting: _exiting.contains(t.id),
                        onExited: () => _onExited(t.id),
                        controller: widget.controller,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    // Narrow: a single bottom toast (the newest), swipe-to-dismiss.
    final current = _rendered.last;
    _trackPainted({current.id});
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: 12,
          right: 12,
          // Above any actions pinned to the bottom (`ToastBottomInset`): a
          // toast never covers a checkout's pay button.
          bottom:
              12 +
              padding.bottom +
              viewInsets.bottom +
              widget.controller.bottomInset.value,
          child: Dismissible(
            key: ValueKey('toast_${current.id}'),
            direction: DismissDirection.horizontal,
            // Dismissible owns the swipe-out animation and requires the widget
            // gone from the tree afterward — drop it from `_rendered` right
            // away (don't route through the exit-animation path) and cancel
            // its timer.
            onDismissed: (_) {
              _onExited(current.id);
              widget.controller.dismiss(current.id);
            },
            child: _ToastEntry(
              key: ValueKey(current.id),
              data: current,
              isWide: false,
              exiting: _exiting.contains(current.id),
              onExited: () => _onExited(current.id),
              controller: widget.controller,
            ),
          ),
        ),
      ],
    );
  }
}

const Duration _kEnterExit = Duration(milliseconds: 120);

/// One animated toast card: grows + fades + slides in on mount, and reverses
/// when [exiting] flips true, then calls [onExited]. Honors reduced motion.
class _ToastEntry extends StatefulWidget {
  const _ToastEntry({
    required this.data,
    required this.isWide,
    required this.exiting,
    required this.onExited,
    required this.controller,
    super.key,
  });

  final ToastData data;
  final bool isWide;
  final bool exiting;
  final VoidCallback onExited;
  final ToastController controller;

  @override
  State<_ToastEntry> createState() => _ToastEntryState();
}

class _ToastEntryState extends State<_ToastEntry>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: _kEnterExit,
    value: 0,
  );
  // Built once, not per build: a `CurvedAnimation` registers a status listener
  // on its parent, so re-creating one every rebuild leaks a listener each time.
  // Assigned in `initState` rather than as a lazy field initializer so it is
  // always constructed before `dispose` reads it — a `late final` initializer
  // would otherwise make `dispose` build the object just to tear it down when
  // the entry is removed before its first `build`.
  late final CurvedAnimation _curved;
  bool _announced = false;

  @override
  void initState() {
    super.initState();
    _curved = CurvedAnimation(parent: _anim, curve: Curves.easeOut);
    _anim.addStatusListener((status) {
      if (status == AnimationStatus.dismissed && widget.exiting) {
        widget.onExited();
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !widget.exiting) _anim.forward();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Screen-reader announcement once per toast — a custom overlay (unlike
    // SnackBar) has no built-in a11y signal; errors are sometimes the only
    // notice a background save failed.
    if (!_announced) {
      _announced = true;
      final d = widget.data;
      final message = storeSafeServerText(context, d.message);
      final text = d.detail == null || d.detail!.isEmpty
          ? message
          : '$message. ${storeSafeServerText(context, d.detail!)}';
      SemanticsService.sendAnnouncement(
        View.of(context),
        text,
        Directionality.of(context),
      );
    }
  }

  @override
  void didUpdateWidget(_ToastEntry old) {
    super.didUpdateWidget(old);
    if (widget.exiting && !old.exiting) {
      if (_anim.status == AnimationStatus.dismissed) {
        // The entry is being removed before its post-frame `forward()` ever
        // ran, so the controller still reports `dismissed` — `reverse()` would
        // resolve to a zero-length simulation and `_checkStatusChanged()` would
        // see no change, meaning the status listener below never fires and the
        // host keeps this entry in `_rendered` forever as an invisible ghost.
        // Report the exit ourselves. Deferred because `onExited` calls
        // `setState` on the host, which is illegal from `didUpdateWidget`.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onExited();
        });
      } else {
        _anim.reverse();
      }
    } else if (!widget.exiting && old.exiting) {
      _anim.forward();
    }
  }

  @override
  void dispose() {
    _curved.dispose();
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _anim.duration = reduceMotion ? Duration.zero : _kEnterExit;
    // The wide slide comes in from the end edge: `SlideTransition` mirrors a
    // horizontal offset under a right-to-left `textDirection` (below).
    final slide = widget.isWide
        ? Tween<Offset>(begin: const Offset(0.12, 0), end: Offset.zero)
        : Tween<Offset>(begin: const Offset(0, 0.2), end: Offset.zero);

    // A held toast (an Undo while a screen reader is on) has no timer, and a
    // swipe is hard under TalkBack or VoiceOver: on a phone it gets the close
    // button the wide cards always carry.
    final held =
        widget.controller.holdActionable && (widget.data.action?.undo ?? false);
    Widget card = _NotifyCard(
      data: widget.data,
      showClose: widget.isWide || held,
      // Gated on the platform, never the viewport: a tablet's wide card is
      // still closed by a finger (docs/touch-targets.md).
      touchClose: Env.isTouchPrimary,
      // The chord runs the newest Undo only, so only that toast shows it,
      // and only where a keyboard is the norm.
      undoChord:
          !Env.isTouchPrimary &&
              widget.controller.newestUndo?.id == widget.data.id
          ? [platformModifierLabel(), 'Z']
          : null,
      onClose: () => widget.controller.dismiss(widget.data.id),
      onAction: widget.data.action == null
          ? null
          : () {
              widget.controller.dismiss(widget.data.id);
              widget.data.action!.onPressed();
            },
    );

    // A screen reader's own dismiss gesture (TalkBack's actions menu,
    // VoiceOver's two-finger scrub) closes it, as the close button does.
    card = Semantics(
      onDismiss: () => widget.controller.dismiss(widget.data.id),
      child: card,
    );

    if (widget.isWide) {
      card = MouseRegion(
        onEnter: (_) => widget.controller.pause(widget.data.id),
        onExit: (_) => widget.controller.resume(widget.data.id),
        child: card,
      );
    }

    return SizeTransition(
      sizeFactor: _curved,
      alignment: Alignment.topCenter,
      child: FadeTransition(
        opacity: _curved,
        child: SlideTransition(
          position: slide.animate(_curved),
          textDirection: Directionality.of(context),
          child: card,
        ),
      ),
    );
  }
}

extension _VariantStyle on NotifyVariant {
  IconData get icon {
    switch (this) {
      case NotifyVariant.success:
        return Icons.check_circle_outline;
      case NotifyVariant.error:
        return Icons.error_outline;
      case NotifyVariant.warning:
        return Icons.warning_amber_outlined;
      case NotifyVariant.info:
        return Icons.info_outline;
    }
  }

  Color accent(InTheme t) {
    switch (this) {
      case NotifyVariant.success:
        return t.paid;
      case NotifyVariant.error:
        return t.overdue;
      case NotifyVariant.warning:
        return t.sent;
      case NotifyVariant.info:
        return t.partial;
    }
  }
}

/// The toast card visual — ported from the old `_NotifyCard` in `notify.dart`
/// (same tokens), plus a `×N` dedup badge and an optional desktop close button.
class _NotifyCard extends StatelessWidget {
  const _NotifyCard({
    required this.data,
    required this.showClose,
    required this.onClose,
    required this.onAction,
    this.touchClose = false,
    this.undoChord,
  });

  final ToastData data;
  final bool showClose;

  /// The close button is a finger's target, not the compact desktop one.
  final bool touchClose;

  /// The keys of the chord that runs this toast's Undo, one per cap, shown
  /// beside the button (docs/keyboard.md); null hides them.
  final List<String>? undoChord;
  final VoidCallback onClose;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final accent = data.variant.accent(t);
    final textTheme = Theme.of(context).textTheme;
    final titleStyle = textTheme.bodyMedium?.copyWith(
      color: t.ink,
      fontWeight: FontWeight.w600,
    );
    final detailStyle = textTheme.bodySmall?.copyWith(color: t.ink3);
    final action = data.action;

    return Material(
      type: MaterialType.transparency,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: t.surface,
          borderRadius: BorderRadius.circular(InRadii.r2),
          border: Border.all(color: t.border),
          boxShadow: t.shadow2,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(InRadii.r2),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(width: 4, color: accent),
                Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: InSpacing.md(context),
                    vertical: InSpacing.md(context),
                  ),
                  child: Icon(data.variant.icon, color: accent, size: 20),
                ),
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      vertical: InSpacing.md(context),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                // A server's "please upgrade" in the app's
                                // words on a store build.
                                storeSafeServerText(context, data.message),
                                style: titleStyle,
                                maxLines: kToastTitleMaxLines,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (data.count > 1) ...[
                              const SizedBox(width: InSpacing.sm),
                              _CountBadge(count: data.count, accent: accent),
                            ],
                          ],
                        ),
                        // `trim()`, not `isNotEmpty`: a whitespace-only detail
                        // ("\n\n", "   ") passes an emptiness check and then
                        // paints blank rows that stretch the card
                        // (invoiceninja/flutter#30). `ToastController` already
                        // normalizes; this is the backstop for a `ToastData`
                        // built directly.
                        if (data.detail?.trim().isNotEmpty ?? false) ...[
                          const SizedBox(height: 2),
                          Text(
                            storeSafeServerText(context, data.detail!),
                            style: detailStyle,
                            maxLines: kToastDetailMaxLines,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (action != null)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(
                      start: InSpacing.xs,
                    ),
                    child: TextButton(
                      onPressed: onAction,
                      style: TextButton.styleFrom(
                        foregroundColor: accent,
                        textStyle: textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      child: Text(action.label.toUpperCase()),
                    ),
                  ),
                if (action != null && undoChord != null)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(
                      end: InSpacing.xs,
                    ),
                    child: Center(
                      child: KeyCapRow(
                        keys: undoChord!,
                        dense: true,
                        keyColor: t.ink3,
                      ),
                    ),
                  ),
                if (showClose)
                  Padding(
                    padding: const EdgeInsets.only(
                      right: InSpacing.xs,
                      left: InSpacing.xs,
                    ),
                    // No IconButton `tooltip:` here — ToastHost mounts ABOVE
                    // the root Navigator (Stack sibling of the router child in
                    // MaterialApp.builder), so there is no Overlay ancestor and
                    // Material's Tooltip asserts in debug / throws on hover in
                    // release. Semantics carries the accessibility label
                    // instead.
                    child: Semantics(
                      label: MaterialLocalizations.of(
                        context,
                      ).closeButtonTooltip,
                      button: true,
                      child: IconButton(
                        onPressed: onClose,
                        iconSize: touchClose ? 20 : 16,
                        // On touch: no compact density, which would take 8
                        // off the target (docs/touch-targets.md).
                        visualDensity: touchClose
                            ? null
                            : VisualDensity.compact,
                        style: IconButton.styleFrom(
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        constraints: touchClose
                            ? const BoxConstraints.tightFor(
                                width: 44,
                                height: 44,
                              )
                            : const BoxConstraints(minWidth: 32, minHeight: 32),
                        color: t.ink3,
                        icon: const Icon(Icons.close),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CountBadge extends StatelessWidget {
  const _CountBadge({required this.count, required this.accent});

  final int count;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(InRadii.r1),
      ),
      child: Text(
        '×$count',
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: t.ink3,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Wraps a bar or actions pinned to the bottom of a screen (a checkout's pay
/// button, the billing editors' sticky totals, the list selection bar, the
/// phone's running-timer dock) so what floats over the bottom of the screen
/// is lifted above it instead of covering it: the narrow bottom toast, and on
/// a wide layout the floating running-timer pill (the shell adds
/// [ToastController.bottomInset] to `runningTimerPillBottom`).
///
/// It reports its own height to [ToastController.setBottomInset] after each
/// frame, only while its route is the one on top **and** its subtree is not
/// in a hidden navigation branch (`TickerMode` off — the shell keeps every
/// branch's stack mounted, so an editor left open on another tab would
/// otherwise go on lifting everything), and gives it up when it goes. Does
/// nothing where no [controller] is given.
class ToastBottomInset extends StatefulWidget {
  const ToastBottomInset({
    required this.controller,
    required this.child,
    this.paysBottomPadding = false,
    super.key,
  });

  final ToastController? controller;
  final Widget child;

  /// True when [child] pays the bottom safe inset itself (a `SafeArea` at
  /// the bottom of a screen). The toast host already adds that inset, so it
  /// is taken off the reported height rather than counted twice.
  final bool paysBottomPadding;

  @override
  State<ToastBottomInset> createState() => _ToastBottomInsetState();
}

class _ToastBottomInsetState extends State<ToastBottomInset> {
  final _owner = Object();
  bool _scheduled = false;

  void _report() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted) return;
      final box = context.findRenderObject();
      final current =
          (ModalRoute.of(context)?.isCurrent ?? true) &&
          TickerMode.valuesOf(context).enabled;
      final paid = widget.paysBottomPadding
          ? MediaQuery.paddingOf(context).bottom
          : 0.0;
      widget.controller?.setBottomInset(
        _owner,
        current && box is RenderBox && box.hasSize
            ? box.size.height - paid
            : null,
      );
    });
  }

  @override
  void didUpdateWidget(ToastBottomInset old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller?.setBottomInset(_owner, null);
    }
  }

  @override
  void dispose() {
    widget.controller?.setBottomInset(_owner, null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Depends on the route and the branch's ticker mode, so covering or
    // uncovering it — or switching tabs — reports again.
    ModalRoute.of(context);
    TickerMode.valuesOf(context);
    _report();
    return NotificationListener<SizeChangedLayoutNotification>(
      onNotification: (_) {
        _report();
        return false;
      },
      child: SizeChangedLayoutNotifier(child: widget.child),
    );
  }
}
