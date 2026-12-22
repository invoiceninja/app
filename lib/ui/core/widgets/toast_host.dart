import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/utils/platform_modifier.dart';
import 'package:admin/ui/core/utils/store_safe_server_text.dart';
import 'package:admin/ui/core/widgets/key_cap.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';
import 'package:admin/utils/bidi.dart';

/// Single global renderer for [ToastController]. Mounted once near the app
/// root (see `main.dart`), it floats above every route AND modal dialog/sheet
/// because it's a later sibling in the root `Stack` (Flutter compositing is
/// tree-order; a dialog living inside the route navigator can't escape above
/// it). It lays out only a small corner column, so taps outside a toast fall
/// through to whatever is behind (including a dialog barrier).
///
/// Responsive:
/// * **Wide (≥ [Breakpoints.wide])** — bottom-end (bottom-right, or bottom-left
///   in a right-to-left locale), each only as wide as it needs, newest on top;
///   each card carries a close button (mouse users can't swipe) and pauses the
///   auto-dismiss timers while hovered. Not at the top, which is where nearly
///   every pane has its actions (invoiceninja/app#239).
/// * **Narrow** — a single bottom toast, swipe-to-dismiss.
/// The wide card's width, at most and at least.
const double kToastMaxWidth = 480;
const double kToastMinWidth = 240;

/// The most cards a wide window shows, and one too short for a stack of them.
const int kToastMaxCards = 3;
const double kToastShortWindow = 500;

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
    widget.controller.bottomInset.addListener(_onInset);
    widget.controller.cornerInset.addListener(_onInset);
    SemanticsBinding.instance.addSemanticsEnabledListener(_holdUndo);
  }

  /// A screen reader or switch access reaches a toast's Undo only after
  /// walking to it, so an Undo toast waits to be dismissed rather than timing
  /// out (docs/toast-messages.md). `accessibleNavigation` is what TalkBack,
  /// VoiceOver and switch access set, and on the web only a screen reader, or
  /// the user, turns semantics on. Nowhere else does semantics mean one: Linux
  /// has it on for everybody, and on Windows and the phones any program that
  /// asks (a password manager) turns it on for good, so that every Undo toast
  /// stayed until it was closed (invoiceninja/app#239).
  void _holdUndo() {
    if (!mounted) return;
    final hold =
        MediaQuery.accessibleNavigationOf(context) ||
        (kIsWeb && SemanticsBinding.instance.semanticsEnabled);
    if (hold == widget.controller.holdActionable) return;
    widget.controller.holdActionable = hold;
    // A held toast shows a close button on a phone too.
    if (_rendered.isNotEmpty) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      _onLifecycle(state);

  void _onLifecycle(AppLifecycleState? state) {
    widget.controller.foreground = switch (state) {
      // None yet: a test binding, or before the engine reports one.
      null || AppLifecycleState.resumed => ToastForeground.active,
      // On a desktop, only that another window has the focus.
      AppLifecycleState.inactive when !Env.isMobile => ToastForeground.behind,
      _ => ToastForeground.away,
    };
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
  void _onInset() {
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
      old.controller.bottomInset.removeListener(_onInset);
      old.controller.cornerInset.removeListener(_onInset);
      widget.controller.addListener(_sync);
      widget.controller.bottomInset.addListener(_onInset);
      widget.controller.cornerInset.addListener(_onInset);
      _onLifecycle(SchedulerBinding.instance.lifecycleState);
      _sync();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_sync);
    widget.controller.bottomInset.removeListener(_onInset);
    widget.controller.cornerInset.removeListener(_onInset);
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
        // One of several on a card that stays: only its count changes.
        final shared = live.any(r.groupsWith);
        if (!shared && _painted.contains(r.id)) {
          _exiting.add(r.id);
          return false;
        }
        _exiting.remove(r.id);
        return true;
      });
    });
  }

  void _onExited(List<ToastData> card) {
    if (!mounted) return;
    setState(() {
      for (final t in card) {
        _rendered.removeWhere((e) => e.id == t.id);
        _exiting.remove(t.id);
      }
    });
  }

  /// What is shown, oldest first: a card for each toast, or for each run of
  /// Undos of the same thing ([ToastData.groupsWith]), where its newest is.
  List<List<ToastData>> _cards() {
    final cards = <List<ToastData>>[];
    for (final t in _rendered) {
      final at = cards.indexWhere((c) => c.first.groupsWith(t));
      cards.add([if (at >= 0) ...cards.removeAt(at), t]);
    }
    return cards;
  }

  /// The same one while a card gains and loses Undos, so it stays put.
  Key _keyOf(List<ToastData> card) => card.last.isUndo
      ? ValueKey('undo ${card.last.message} ${card.last.detail}')
      : ValueKey(card.last.id);

  bool _isExiting(List<ToastData> card) =>
      card.every((t) => _exiting.contains(t.id));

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
    final size = MediaQuery.sizeOf(context);
    final isWide = size.width >= Breakpoints.wide;
    final padding = MediaQuery.paddingOf(context);
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final cards = _cards();
    // Above any actions pinned to the bottom (`ToastBottomInset`): a toast
    // never covers a checkout's pay button.
    final bottom =
        padding.bottom +
        viewInsets.bottom +
        widget.controller.bottomInset.value;

    if (isWide) {
      final corner = widget.controller.cornerInset.value;
      final end = 16 + corner.dx;
      final newestFirst = cards.reversed
          .take(size.height < kToastShortWindow ? 1 : kToastMaxCards)
          .toList();
      _trackPainted({
        for (final card in newestFirst)
          for (final t in card) t.id,
      });
      return Stack(
        clipBehavior: Clip.none,
        children: [
          PositionedDirectional(
            end: end,
            bottom: 16 + bottom + corner.dy,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                // Wide enough for a two-sentence notice in a few lines.
                maxWidth: math.max(
                  0,
                  math.min(kToastMaxWidth, size.width - end - 16),
                ),
              ),
              // The oldest in the corner, so that one arriving moves none.
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final (i, card) in newestFirst.indexed)
                    Padding(
                      key: _keyOf(card),
                      padding: EdgeInsets.only(top: i == 0 ? 0 : InSpacing.sm),
                      child: _ToastEntry(
                        card: card,
                        isWide: true,
                        exiting: _isExiting(card),
                        onExited: () => _onExited(card),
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
    final current = cards.last;
    _trackPainted({for (final t in current) t.id});
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: 12,
          right: 12,
          bottom: 12 + bottom,
          child: Dismissible(
            key: ValueKey('toast_${current.last.id}'),
            direction: DismissDirection.horizontal,
            // Dismissible owns the swipe-out animation and requires the widget
            // gone from the tree afterward — drop it from `_rendered` right
            // away (don't route through the exit-animation path) and cancel
            // its timer.
            onDismissed: (_) {
              _onExited(current);
              widget.controller.dismissGroup(current.last.id);
            },
            child: _ToastEntry(
              key: _keyOf(current),
              card: current,
              isWide: false,
              exiting: _isExiting(current),
              onExited: () => _onExited(current),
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
    required this.card,
    required this.isWide,
    required this.exiting,
    required this.onExited,
    required this.controller,
    super.key,
  });

  /// The toasts it shows, oldest first: one, or several Undos of the same thing.
  final List<ToastData> card;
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

  /// The newest toast a screen reader has been told of.
  int? _announced;

  ToastData get _data => widget.card.last;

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
    _announce();
  }

  /// Once per toast — a custom overlay (unlike SnackBar) has no built-in a11y
  /// signal; errors are sometimes the only notice a background save failed.
  void _announce() {
    final d = _data;
    // Not one it goes back to as newer ones are undone.
    if (_announced != null && d.id <= _announced!) return;
    _announced = d.id;
    final apple =
        defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.iOS;
    final parts = [
      storeSafeServerText(context, d.message),
      if (d.detail?.isNotEmpty ?? false)
        storeSafeServerText(context, d.detail!),
      // In words: a reader says nothing for ⌘.
      if (d.isUndo && !Env.isTouchPrimary)
        '${d.action!.label}, ${apple ? 'Command' : 'Control'} Z',
    ];
    SemanticsService.sendAnnouncement(
      View.of(context),
      stripBidiControls(parts.join('. ')),
      Directionality.of(context),
    );
  }

  @override
  void didUpdateWidget(_ToastEntry old) {
    super.didUpdateWidget(old);
    if (!widget.exiting) _announce();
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
    // Gone from under the pointer, which is never said to have left.
    if (_hovered case final id?) widget.controller.resume(id);
    _curved.dispose();
    _anim.dispose();
    super.dispose();
  }

  int? _hovered;
  DateTime? _undone;

  void _close() => widget.controller.dismissGroup(_data.id);

  void _act() {
    final data = _data;
    if (data.isUndo) {
      // A double-click takes back one, not two: the next is under it.
      final now = DateTime.now();
      final last = _undone;
      if (last != null &&
          now.difference(last) < const Duration(milliseconds: 400)) {
        return;
      }
      _undone = now;
    }
    widget.controller.dismiss(data.id);
    data.action!.onPressed();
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
    final data = _data;
    final held = widget.controller.holdActionable && data.isUndo;
    Widget card = _NotifyCard(
      data: data,
      count: math.max(data.count, widget.card.length),
      hug: widget.isWide,
      showClose: widget.isWide || held || !Env.isTouchPrimary,
      // Gated on the platform, never the viewport: a tablet's wide card is
      // still closed by a finger (docs/touch-targets.md).
      touchClose: Env.isTouchPrimary,
      // The chord runs the newest Undo only, so only that toast shows it,
      // and only where a keyboard is the norm.
      undoChord:
          !Env.isTouchPrimary && widget.controller.newestUndo?.id == data.id
          ? [platformModifierLabel(), 'Z']
          : null,
      onClose: _close,
      onAction: data.action == null ? null : _act,
    );

    // A screen reader's own dismiss gesture (TalkBack's actions menu,
    // VoiceOver's two-finger scrub) closes it, as the close button does.
    card = Semantics(onDismiss: _close, child: card);

    if (widget.isWide || !Env.isTouchPrimary) {
      card = MouseRegion(
        // Not `onEnter`, which a card appearing under a pointer at rest is: one
        // that came up where Save had just been clicked stayed there.
        onHover: (_) => widget.controller.pause(_hovered = data.id),
        onExit: (_) {
          if (_hovered case final id?) widget.controller.resume(id);
          _hovered = null;
        },
        child: card,
      );
    }

    return SizeTransition(
      sizeFactor: _curved,
      alignment: widget.isWide
          ? AlignmentDirectional.bottomEnd
          : Alignment.topCenter,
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
    required this.count,
    required this.hug,
    required this.showClose,
    required this.onClose,
    required this.onAction,
    this.touchClose = false,
    this.undoChord,
  });

  final ToastData data;

  /// How many times over.
  final int count;

  /// As wide as it needs, and not as it can be.
  final bool hug;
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

    final card = Material(
      type: MaterialType.transparency,
      child: Container(
        constraints: hug
            ? const BoxConstraints(minWidth: kToastMinWidth)
            : null,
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
                          mainAxisSize: MainAxisSize.min,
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
                            if (count > 1) ...[
                              const SizedBox(width: InSpacing.sm),
                              _CountBadge(count: count, accent: accent),
                            ],
                          ],
                        ),
                        // `trim()`, not `isNotEmpty`: a whitespace-only detail
                        // ("\n\n", "   ") passes an emptiness check and then
                        // paints blank rows that stretch the card
                        // (invoiceninja/app#30). `ToastController` already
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
    return hug ? IntrinsicWidth(child: card) : card;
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
  }) : cornerLift = null,
       inCorner = false,
       atEnd = false;

  /// For what floats in the bottom-end corner, which only a wide layout's
  /// toasts share ([ToastController.cornerInset]): they start above [child]
  /// while [inCorner], and [cornerLift] higher whether or not.
  const ToastBottomInset.corner({
    required this.controller,
    required this.child,
    required double lift,
    required this.inCorner,
    super.key,
  }) : cornerLift = lift,
       paysBottomPadding = false,
       atEnd = false;

  /// For a panel at the end edge, which they start beside.
  const ToastBottomInset.end({
    required this.controller,
    required this.child,
    super.key,
  }) : cornerLift = null,
       inCorner = false,
       paysBottomPadding = false,
       atEnd = true;

  final ToastController? controller;
  final Widget child;
  final double? cornerLift;
  final bool inCorner;
  final bool atEnd;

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
      final size = current && box is RenderBox && box.hasSize ? box.size : null;
      if (widget.atEnd) {
        widget.controller?.setCornerInset(
          _owner,
          size == null ? null : Offset(size.width, 0),
        );
      } else if (widget.cornerLift case final lift?) {
        final over = widget.inCorner && size != null && size.height > 0
            ? size.height + InSpacing.sm
            : 0.0;
        widget.controller?.setCornerInset(
          _owner,
          size == null ? null : Offset(0, lift + over),
        );
      } else {
        widget.controller?.setBottomInset(
          _owner,
          size == null ? null : size.height - paid,
        );
      }
    });
  }

  @override
  void didUpdateWidget(ToastBottomInset old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller?.setBottomInset(_owner, null);
      old.controller?.setCornerInset(_owner, null);
    }
  }

  @override
  void dispose() {
    widget.controller?.setBottomInset(_owner, null);
    widget.controller?.setCornerInset(_owner, null);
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
