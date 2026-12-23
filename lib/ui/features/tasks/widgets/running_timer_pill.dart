import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/data/prefs/device_pref.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/domain/tasks/timer_panel_rules.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/utils/haptics.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/features/tasks/widgets/idle_host.dart';
import 'package:admin/ui/features/tasks/timer_panel/timer_panel.dart';
import 'package:admin/ui/features/tasks/timer_panel/timer_panel_controller.dart';
import 'package:admin/ui/features/tasks/widgets/task_actions.dart';
import 'package:admin/domain/tasks/task_day.dart';
import 'package:admin/app/services.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/tasks/widgets/running_duration_label.dart';
import 'package:admin/ui/core/widgets/toast_host.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/ui/core/guide_keys.dart';

/// Persistent "running timer" surface that lets the user stop the active
/// timer from anywhere — not just from the task edit screen.
///
/// Mount once at the AppShell level (above `NavigationRail` / below
/// `NavigationBar`). Two modes in one slot, and they can never collide —
/// claiming a booking is what makes it running:
///
///  * a timer is running → the description + live duration + stop button;
///  * nothing running, but a booked block's window is open → "Due now" and a
///    start button (invoiceninja/app#149). This is the app's only task
///    control reachable from every screen, which is the point: the alternative
///    is finding the Tasks list, picking a view and scrolling.
///
/// Hidden when neither holds. Both read [TimerPanelController]: the user's own
/// timers in every company, plus any started on this device
/// (docs/mobile-timer-panel.md).
///
/// Tapping the pill body → opens the timer panel, as a popover above the pill
/// (a sheet on a landscape phone) — never a task. With one timer the stop icon
/// stops it in place; with several the pill names the newest and says how
/// many, and each one's Stop and Stop all are in the panel.
///
/// The shell's railed (wide) branch floats it at [runningTimerPillBottom];
/// the narrow branch docks the same two modes under the content instead
/// ([RunningTimerDock]).
///
/// [hiddenTaskId] is the task whose edit screen is open ([taskIdBeingEdited]),
/// and both modes leave it out. That form carries its own timer, and its Stop
/// and Start change only the draft until Save — so the pill went on ticking
/// beside a form that said the timer had stopped, and its own Stop wrote a
/// second, different stop time under the draft (invoiceninja/app#204).
class RunningTimerPill extends StatefulWidget {
  const RunningTimerPill({this.hiddenTaskId, this.atStart, super.key});

  final String? hiddenTaskId;

  /// The shell's own "which corner" preference, which places the pill: shared
  /// so a move redraws it at once (a `DevicePrefsStore` write notifies no
  /// other `DevicePref`). The pill opens its own only where none is passed.
  final DevicePref<bool>? atStart;

  @override
  State<RunningTimerPill> createState() => _RunningTimerPillState();
}

/// How far above the bottom of the content pane the shell pins the pill.
///
/// The shell paints the pill above every screen. So it has to stay out of the
/// bottom-end corner whenever the screen underneath may have a create FAB
/// there. It then sits at 112: the button's 16 px margin, its 56 px height,
/// and a 40 px gap.
///
/// A screen shows that FAB when its own pane is narrower than
/// [Breakpoints.wide] — in the railed shell, the 600–832 px window band. The
/// dashboard also shows one on any phone, including in landscape, where the
/// window is wide enough for the shell's railed layout
/// (invoiceninja/app#164). Anywhere else the corner is free, and the pill
/// sits 16 from the bottom. (Below [Breakpoints.wide] the shell docks the timer
/// instead — [RunningTimerDock] — and this offset is not used.)
///
/// [screenAlwaysHasFab] is the exception to that width rule: the Tasks daily /
/// weekly / calendar views mount their FAB ungated on width **on purpose**
/// (`tasksViewAlwaysShowsFab`), so on a desktop window this returned 16 while
/// there really was a 56 px button underneath. The pill is the later `Stack`
/// child, so it won the hit test: aiming at `+` hit stop/start instead.
///
/// [bottomBar] is the height of whatever the screen pins to its bottom edge —
/// the billing editors' sticky totals, a list's selection bar — as published
/// through `ToastBottomInset` ([ToastController.bottomInset]). It is added on
/// top of either offset: a FAB floats above a `bottomNavigationBar`, and with
/// no FAB the pill would otherwise sit on the bar's trailing figure (the
/// invoice Total, on a desktop editor).
///
/// [atStart]: the user moved the pill to the bottom-start corner
/// (`DevicePrefKeys.timerPillAtStart`), where no screen puts a FAB, so it
/// sits 16 up there whatever the width — clear of a bottom bar still.
double runningTimerPillBottom({
  required double paneWidth,
  required bool isPhone,
  bool screenAlwaysHasFab = false,
  double bottomBar = 0,
  bool atStart = false,
}) =>
    (!atStart && (isPhone || screenAlwaysHasFab || paneWidth < Breakpoints.wide)
        ? 112
        : 16) +
    bottomBar;

/// What the user can do to get the floating pill out of the way
/// (a beta report: it sat over the side pane's last field on a desktop
/// editor). Both choices are device preferences.
///
/// * **Minimize** — the duration, Stop and Stop all only, no description
///   ([DevicePrefKeys.timerPillMinimized]).
/// * **Move** — to the content's other bottom corner
///   ([DevicePrefKeys.timerPillAtStart]); the shell reads the same key to
///   place it. The grip at the pill's start drags it there, or a tap (and
///   Enter / Space, for a keyboard or a screen reader) sends it across.
@immutable
class _PillControls {
  const _PillControls({
    required this.minimized,
    required this.atStart,
    required this.onToggleMinimized,
    required this.onMove,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.onDragCancel,
  });

  final bool minimized;
  final bool atStart;
  final VoidCallback onToggleMinimized;
  final VoidCallback onMove;
  final ValueChanged<double> onDragUpdate;
  final ValueChanged<double> onDragEnd;

  /// A drag the system took away: the pill goes back, never across.
  final VoidCallback onDragCancel;
}

/// How far the grip has to be dragged toward the other corner, or how fast,
/// for the pill to go there on release.
const double _kMoveDragDistance = 64;

/// The pill's icon buttons: compact for a pointer; on a touch platform a full
/// 44 px target with no compact density (it takes 8 px off the constraints)
/// and `shrinkWrap`, so the padded tap size does not grow the layout past it
/// (docs/touch-targets.md, traps 2 and 3).
VisualDensity get _pillButtonDensity =>
    Env.isTouchPrimary ? VisualDensity.standard : VisualDensity.compact;
BoxConstraints get _pillButtonConstraints => Env.isTouchPrimary
    ? BoxConstraints.tightFor(
        width: InSizes.touchTarget,
        height: InSizes.touchTarget,
      )
    : const BoxConstraints(minWidth: 28, minHeight: 28);
ButtonStyle get _pillButtonStyle =>
    const ButtonStyle(tapTargetSize: MaterialTapTargetSize.shrinkWrap);
const double _kMoveFlingVelocity = 600;

/// The task whose edit screen [uri] shows (`/tasks/<id>/edit`), or null — the
/// one task [RunningTimerPill] and [RunningTimerDock] leave out. Not the create
/// route: a new task is not in Drift, so the pill could not show it anyway.
String? taskIdBeingEdited(Uri uri) {
  final segments = uri.pathSegments;
  if (segments.length != 3 ||
      segments[0] != 'tasks' ||
      segments[2] != 'edit' ||
      segments[1].isEmpty ||
      segments[1] == 'new') {
    return null;
  }
  return segments[1];
}

class _RunningTimerPillState extends State<RunningTimerPill>
    with WidgetsBindingObserver {
  late final Services _services = context.read<Services>();
  TimerPanelController get _panel => _services.timerPanel;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _minimized?.dispose();
    if (widget.atStart == null) _atStart?.dispose();
    _dragDx.dispose();
    super.dispose();
  }

  /// The two placement choices ([_PillControls]). Opened on the first
  /// `didChangeDependencies`, when `Services` can be read.
  DevicePref<bool>? _minimized;
  DevicePref<bool>? _atStart;

  /// How far the grip is being dragged, in physical pixels (positive is
  /// right); the pill follows it, and snaps on release.
  final ValueNotifier<double> _dragDx = ValueNotifier(0);

  void _openPrefs() {
    if (_minimized != null) return;
    final prefs = _services.devicePrefs;
    _minimized = DevicePref<bool>(
      prefs,
      DevicePrefKeys.timerPillMinimized,
      fallback: false,
    );
    _atStart =
        widget.atStart ??
        DevicePref<bool>(
          prefs,
          DevicePrefKeys.timerPillAtStart,
          fallback: false,
        );
  }

  _PillControls _controls() {
    final atStart = _atStart!.value;
    return _PillControls(
      minimized: _minimized!.value,
      atStart: atStart,
      onToggleMinimized: () => _minimized!.set(!_minimized!.value),
      onMove: () => _atStart!.set(!atStart),
      onDragUpdate: (dx) => _dragDx.value += dx,
      onDragCancel: () => _dragDx.value = 0,
      onDragEnd: (velocity) {
        // Toward the other corner: right from the start in a left-to-right
        // layout, left from the end; mirrored right-to-left.
        final ltr = Directionality.of(context) == TextDirection.ltr;
        final toward = (atStart == ltr) ? 1.0 : -1.0;
        final moved = _dragDx.value * toward;
        _dragDx.value = 0;
        if (moved >= _kMoveDragDistance ||
            velocity * toward >= _kMoveFlingVelocity) {
          _atStart!.set(!atStart);
        }
      },
    );
  }

  /// "Due now" and "Still on it?" are decided against the clock when the
  /// tasks are read, and Drift only emits on a write — so read again on
  /// resume, the frame that matters to someone between jobs.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      unawaited(_panel.refresh());
    }
  }

  /// Whether the on-screen keyboard is up on a touch device. The pill floats
  /// over the wide shell's content, and an unfolded foldable (or a tablet in
  /// landscape) with the keyboard up has ~330 pt left — the pill would sit on
  /// the field being typed in. The narrow dock already steps aside for the
  /// keyboard (`RunningTimerDock`); this is the wide twin (docs/foldables.md).
  ///
  /// Read from the `View`, not `MediaQuery`: the pill lives in the shell
  /// `Scaffold`'s body, whose `MediaQuery` has the keyboard inset removed.
  bool _keyboardUp = false;

  /// Above the ~55–70 pt shortcut bar an iPad shows over a focused field with
  /// a hardware keyboard attached, and the IME toolbar some Android keyboards
  /// keep up beside a hardware one (up to ~100 dp) — neither covers what the
  /// pill sits on. A soft keyboard is 250 pt and up.
  static const double _softKeyboardMinInset = 150;

  bool _readKeyboardUp() {
    if (!Env.isTouchPrimary) return false;
    final view = View.of(context);
    return view.viewInsets.bottom / view.devicePixelRatio >
        _softKeyboardMinInset;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _keyboardUp = _readKeyboardUp();
    _openPrefs();
  }

  @override
  void didChangeMetrics() {
    if (!mounted) return;
    final up = _readKeyboardUp();
    if (up != _keyboardUp) setState(() => _keyboardUp = up);
  }

  void _openPanel() {
    final box = context.findRenderObject();
    unawaited(
      showTimerPanel(
        context,
        anchor: box is RenderBox && box.hasSize
            ? box.localToGlobal(Offset.zero) & box.size
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Offstage, not removed: the controller keeps reading.
    return ListenableBuilder(
      listenable: Listenable.merge([
        _minimized,
        _atStart,
        _panel,
        _panel.shown,
      ]),
      builder: (context, _) => Offstage(
        // A landscape phone's sheet covers the screen; the pill steps aside
        // under it. A tablet's popover sits above the pill, which stays.
        offstage:
            _keyboardUp || (_panel.shown.value && Breakpoints.isPhone(context)),
        child: ValueListenableBuilder<double>(
          valueListenable: _dragDx,
          // A drag moves the pill under the finger; the corner changes on
          // release, so the shell's `Positioned` never chases the pointer.
          builder: (context, dx, pill) =>
              Transform.translate(offset: Offset(dx, 0), child: pill),
          child: _buildPill(context, _controls()),
        ),
      ),
    );
  }

  Widget _buildPill(BuildContext context, _PillControls controls) {
    final panel = _panel;
    final now = panel.now();
    final hidden = widget.hiddenTaskId;
    final timers = [
      for (final t in panel.running)
        if (!(t.activeCompany && t.taskId == hidden)) t,
    ];
    if (timers.isEmpty) {
      final due = panel.due;
      if (due == null || due.task.id == hidden) return const SizedBox.shrink();
      return _DueNowPill(
        item: due,
        onOpen: _openPanel,
        onStart: () => TaskActions.toggleTimer(
          context,
          _services,
          panel.activeCompanyId ?? '',
          due.task,
        ),
        controls: controls,
      );
    }
    final newest = timers.first;
    return _Pill(
      timer: newest,
      count: timers.length,
      asking: newest.askingAt(now),
      onOpen: _openPanel,
      onStop: timers.length == 1 && newest.canStop && !newest.inForm
          ? () {
              unawaited(InHaptics.light());
              unawaited(panel.stop(newest));
            }
          : null,
      controls: controls,
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
    required this.timer,
    required this.count,
    required this.asking,
    required this.onOpen,
    required this.controls,
    this.onStop,
  });

  final PanelTimer timer;

  /// Timers shown in the panel; with more than one the pill names the newest
  /// and says how many, and Stop all lives in the panel.
  final int count;
  final bool asking;
  final VoidCallback onOpen;
  final VoidCallback? onStop;
  final _PillControls controls;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final label = _runningLabel(context, timer);
    final minimized = controls.minimized;
    final clockColor = asking
        ? tokens.warningOnInverse
        : tokens.runningOnInverse;
    return _FloatingBarShell(
      onTap: onOpen,
      controls: controls,
      // Minimized, the description leaves the row, so the screen reader
      // still hears which task the pill names.
      semanticsLabel: minimized ? label : null,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          RunningDurationLabel(
            start: timer.since,
            dotSize: 6,
            dotColor: clockColor,
            style: _durationStyle(clockColor, fontSize: 13),
          ),
          // Time away put off with Esc: the question waits here.
          AwayChip(color: tokens.warningOnInverse),
          if (!minimized) ...[
            const SizedBox(width: 10),
            // Gives up its room first when the pane is narrow.
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 200),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: tokens.onInverseMuted),
                ),
              ),
            ),
          ],
          if (onStop != null) ...[
            const SizedBox(width: 6),
            IconButton(
              tooltip: context.tr('stop'),
              icon: const Icon(Icons.stop_circle_outlined, size: 20),
              color: tokens.onInverse,
              onPressed: onStop,
              visualDensity: _pillButtonDensity,
              constraints: _pillButtonConstraints,
              style: _pillButtonStyle,
              padding: EdgeInsets.zero,
            ),
          ],
          // Several: how many. The panel (the pill's tap) holds each one's
          // Stop, and Stop all.
          if (count > 1) ...[
            const SizedBox(width: 8),
            Text(
              context.tr('timer_n_timers', {'count': '$count'}),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: tokens.onInverseMuted,
              ),
            ),
            Icon(
              Icons.keyboard_arrow_up,
              size: 18,
              color: tokens.onInverseMuted,
            ),
            const SizedBox(width: 4),
          ],
        ],
      ),
    );
  }
}

/// "Due now" — the shell pill's second mode, shown only when no timer is
/// running and a booked block's window contains the current moment.
///
/// Deliberately the same slot, chrome and geometry as the running pill: one
/// place on screen means one thing ("the job you are on"), and the two states
/// can never collide, since claiming a booking is what makes it running.
class _DueNowPill extends StatelessWidget {
  const _DueNowPill({
    required this.item,
    required this.onOpen,
    required this.onStart,
    required this.controls,
  });

  final PanelStartable item;
  final VoidCallback onOpen;
  final VoidCallback onStart;
  final _PillControls controls;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final label = taskPrimaryLabel(item.task);
    final minimized = controls.minimized;
    return _FloatingBarShell(
      onTap: onOpen,
      controls: controls,
      semanticsLabel: minimized ? label : null,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const _DueNowLabel(fontSize: 13, dotSize: 6),
          if (!minimized) ...[
            const SizedBox(width: 10),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 200),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: tokens.onInverseMuted),
                ),
              ),
            ),
          ],
          // The whole point: start the job without leaving the screen you are
          // on, through `TaskActions.toggleTimer`, so it claims the booking,
          // moves the status and offers Undo as the list row does. The panel
          // offers only bookings this user may edit.
          const SizedBox(width: 6),
          IconButton(
            tooltip: context.tr('start'),
            icon: const Icon(Icons.play_circle_outlined, size: 20),
            // Same box as `_Pill`'s stop button.
            padding: EdgeInsets.zero,
            color: tokens.warningOnInverse,
            onPressed: onStart,
            visualDensity: _pillButtonDensity,
            constraints: _pillButtonConstraints,
            style: _pillButtonStyle,
          ),
        ],
      ),
    );
  }
}

/// The running timer's chrome, shared by the floating pill and the docked bar:
/// an *inverted* surface — the theme's ink as the fill, its card colour as
/// the text — so the one live thing on a screen of white cards reads at a
/// glance, in either brightness (docs/tasks-views.md § The running timer is
/// an inverted bar).
///
/// The duration is in the mono face, in the fixed brand blue
/// ([InTheme.runningOnInverse]) — amber when "Still on it?" is asked: the
/// digits keep one width, so the label does not shimmy as the seconds tick.
TextStyle _durationStyle(Color color, {required double fontSize}) => TextStyle(
  fontFamily: kMonoFontFamily,
  fontFamilyFallback: const [kSansFontFamily],
  fontFeatures: const [FontFeature.tabularFigures()],
  fontSize: fontSize,
  fontWeight: FontWeight.w500,
  color: color,
);

/// The ripple and hover wash on [InTheme.inverseSurface]: the theme's own
/// overlay is ink-on-surface, which on an ink fill paints nothing visible.
WidgetStateProperty<Color?> _inverseOverlay(InTheme tokens) =>
    WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.pressed) ||
          states.contains(WidgetState.focused)) {
        return tokens.onInverse.withValues(alpha: 0.14);
      }
      if (states.contains(WidgetState.hovered)) {
        return tokens.onInverse.withValues(alpha: 0.08);
      }
      return null;
    });

/// "Due now", led by a still dot — both in [InTheme.warningOnInverse], so a
/// booked block never reads as a running timer, whose dot is blue and
/// pulses. The dot holds still on purpose: nothing is ticking yet. "Still on
/// it?" wears the same.
class _DueNowLabel extends StatelessWidget {
  const _DueNowLabel({
    required this.fontSize,
    required this.dotSize,
    this.labelKey = 'due_now',
  });

  final double fontSize;
  final double dotSize;
  final String labelKey;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: dotSize,
          height: dotSize,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: tokens.warningOnInverse,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          context.tr(labelKey),
          style: TextStyle(
            fontSize: fontSize,
            fontWeight: FontWeight.w600,
            color: tokens.warningOnInverse,
          ),
        ),
      ],
    );
  }
}

/// The floating pill's shell: the inverted fill on a local `Material` (the
/// `Ink` idiom, CLAUDE.md — the ripple paints above the fill), [InRadii.r3]
/// corners, never a stadium (CLAUDE.md § Design system (v2)), and `shadow2`,
/// since it floats over the content.
class _FloatingBarShell extends StatelessWidget {
  const _FloatingBarShell({
    required this.onTap,
    required this.controls,
    required this.child,
    this.semanticsLabel,
  });

  final VoidCallback onTap;
  final _PillControls controls;
  final Widget child;

  /// What the body says to a screen reader when the row no longer shows the
  /// task's name (minimized).
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final radius = BorderRadius.circular(InRadii.r3);
    final body = Semantics(
      onTapHint: context.tr('timer_show_timers'),
      child: InkWell(
        onTap: onTap,
        overlayColor: _inverseOverlay(tokens),
        child: Padding(
          padding: const EdgeInsetsDirectional.all(InSpacing.xs),
          child: child,
        ),
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: tokens.shadow2,
      ),
      child: Material(
        color: tokens.inverseSurface,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _MoveGrip(controls: controls),
            Flexible(
              child: semanticsLabel == null
                  ? body
                  : Semantics(label: semanticsLabel, child: body),
            ),
            Padding(
              padding: const EdgeInsetsDirectional.only(end: InSpacing.xs),
              child: IconButton(
                tooltip: context.tr(controls.minimized ? 'expand' : 'minimize'),
                icon: Icon(
                  controls.minimized
                      ? Icons.open_in_full
                      : Icons.close_fullscreen,
                  size: 16,
                ),
                color: tokens.onInverseMuted,
                onPressed: controls.onToggleMinimized,
                visualDensity: _pillButtonDensity,
                constraints: _pillButtonConstraints,
                style: _pillButtonStyle,
                padding: EdgeInsets.zero,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The grip at the pill's start: drag it toward the content's other bottom
/// corner and the pill goes there on release; tap it (or Enter / Space) and
/// it goes at once. Its own gesture, apart from the body's tap that opens the
/// panel.
class _MoveGrip extends StatelessWidget {
  const _MoveGrip({required this.controls});

  final _PillControls controls;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Tooltip(
      message: context.tr('move_to_other_side'),
      waitDuration: InTooltip.labelDelay,
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragUpdate: (d) => controls.onDragUpdate(d.delta.dx),
          onHorizontalDragEnd: (d) =>
              controls.onDragEnd(d.velocity.pixelsPerSecond.dx),
          onHorizontalDragCancel: controls.onDragCancel,
          child: InkWell(
            onTap: controls.onMove,
            overlayColor: _inverseOverlay(tokens),
            child: Semantics(
              button: true,
              label: context.tr('move_to_other_side'),
              // The InkWell's tap lives in the subtree this excludes, so a
              // screen reader activates the button through this node.
              onTap: controls.onMove,
              excludeSemantics: true,
              child: Padding(
                padding: const EdgeInsetsDirectional.only(start: InSpacing.xs),
                // A full touch target on a touch platform.
                child: SizedBox(
                  width: Env.isTouchPrimary
                      ? InSizes.touchTarget - InSpacing.xs
                      : 20,
                  height: Env.isTouchPrimary ? InSizes.touchTarget : 36,
                  child: Icon(
                    Icons.drag_indicator,
                    size: 16,
                    color: tokens.onInverseMuted,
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

/// The running task's one-line name, shared by the pill and the dock.
String _runningLabel(BuildContext context, PanelTimer timer) =>
    timer.title.isEmpty ? context.tr('running') : timer.title;

/// The height of the docked timer bar, before the bottom safe inset it pays
/// beneath itself: a 48 px row under a grabber. A floor (`minHeight`), never a
/// fixed height: at a large text scale the row grows rather than slicing its
/// descenders.
const double kRunningTimerDockHeight = 56;

/// The phone form of [RunningTimerPill], docked as a full-width bar **under**
/// the content instead of floating over it. Its tap — or a flick up — opens
/// the timer panel (docs/mobile-timer-panel.md), whatever it shows; it never
/// opens a task itself.
///
/// What it shows, from [TimerPanelController]:
///
/// * **one timer** — the clock, the name and client, and Stop;
/// * **several** — the newest one's clock and name, and "N timers ⌃": no Stop,
///   which would have to say which timer it stops; Stop all is in the panel;
/// * **Still on it?** — the Lock Screen's question, in amber, past the Device
///   Settings threshold;
/// * **Due now** — nothing running and a booked block's window open: Start;
/// * **Stopped** — its own Stop just ended the last timer: Undo Stop for
///   [kTimerBarUndoTime], paused while a finger is on the bar and with no
///   limit while a screen reader is on; the panel's Just stopped then keeps it
///   for the rest of the 15 minutes.
///
/// The floating pill hid a field or a row on most phone screens. Docked, the
/// bar is layout rather than overlay, so every screen above it is simply
/// shorter — scrollables, FABs, the billing editors' sticky totals bar and the
/// list selection bar all end above it with no per-screen code.
///
/// Wraps the content ([child]) because it has to change what the content sees:
///
/// * **It owns the bottom safe inset.** It is the last thing on the screen, so
///   it paints into the gesture strip and pads its own row above it, and hands
///   [child] a `MediaQuery` with the bottom padding removed — otherwise every
///   `SafeArea`, `BoxScrollView` and FAB above it would pay the inset a second
///   time. `CLAUDE.md` § Design system: one owner, and it is the last thing.
/// * **It hides while the keyboard is up.** The screen's own `Scaffold`
///   subtracts `viewInsets.bottom` from its box; with the bar still below it
///   that box is already the bar's height short, so the field the keyboard is
///   meant to reveal would land that far too high.
/// * **It lifts the bottom toast above itself** through [ToastBottomInset].
///
/// [child] keeps its place in the tree in every state — the bar is a trailing
/// sibling, and the `MediaQuery` around [child] is always mounted — so a timer
/// starting or stopping never remounts the navigator under it.
///
/// Wide layouts keep the floating pill; the shell mounts this only in its
/// narrow branch.
class RunningTimerDock extends StatefulWidget {
  const RunningTimerDock({required this.child, this.hiddenTaskId, super.key});

  final Widget child;

  /// The task whose edit screen is open — left out, as by
  /// [RunningTimerPill.hiddenTaskId].
  final String? hiddenTaskId;

  @override
  State<RunningTimerDock> createState() => _RunningTimerDockState();
}

class _RunningTimerDockState extends State<RunningTimerDock>
    with WidgetsBindingObserver {
  late final Services _services = context.read<Services>();
  TimerPanelController get _panel => _services.timerPanel;

  /// The timer the bar's own Stop just ended, while its Undo Stop shows.
  PanelStopped? _stopped;
  BarUndoClock? _undoClock;
  Timer? _undoTicker;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _panel.addListener(_changed);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _panel.removeListener(_changed);
    _undoTicker?.cancel();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    // A timer started since the bar's Stop: the running state wins.
    if (_stopped != null && _timers.isNotEmpty) {
      _undoTicker?.cancel();
      _undoTicker = null;
      _stopped = null;
      _undoClock = null;
    }
    setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      unawaited(_panel.refresh());
    }
  }

  List<PanelTimer> get _timers => [
    for (final t in _panel.running)
      if (!(t.activeCompany && t.taskId == widget.hiddenTaskId)) t,
  ];

  Future<void> _stop(PanelTimer timer) async {
    unawaited(InHaptics.light());
    final last = _timers.length == 1;
    await _panel.stop(timer);
    if (!mounted || !last) return;
    final stopped = _panel
        .stoppedAt(_panel.now())
        .where((s) => s.key == timer.key)
        .firstOrNull;
    if (stopped == null) return;
    final clock = BarUndoClock()..resume(_panel.now());
    setState(() {
      _stopped = stopped;
      _undoClock = clock;
    });
    // Said once, politely: the row it replaced is gone.
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        context.tr('timer_stopped_announce', {'name': stopped.title}),
        Directionality.of(context),
      ),
    );
    _undoTicker?.cancel();
    _undoTicker = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (!mounted) return;
      final unlimited =
          MediaQuery.maybeAccessibleNavigationOf(context) ?? false;
      if (_undoClock?.expired(_panel.now(), unlimited: unlimited) ?? true) {
        _clearStopped();
      }
    });
  }

  void _clearStopped() {
    _undoTicker?.cancel();
    _undoTicker = null;
    if (_stopped == null) return;
    setState(() {
      _stopped = null;
      _undoClock = null;
    });
  }

  Future<void> _undo(PanelStopped stopped) async {
    _clearStopped();
    final ok = await _panel.undo(stopped);
    if (!mounted) return;
    if (ok) {
      unawaited(InHaptics.light());
    } else {
      Notify.warning(context, context.tr('timer_undo_not_applied'));
    }
  }

  void _openPanel() => unawaited(showTimerPanel(context));

  RunningTimerDockSurface? _surface() {
    final panel = _panel;
    final timers = _timers;
    final now = panel.now();
    if (timers.isNotEmpty) {
      final newest = timers.first;
      return RunningTimerDockSurface.running(
        label: _runningLabel(context, newest),
        detail: newest.client,
        start: newest.since,
        runningCount: timers.length,
        stillOnIt: newest.askingAt(now),
        onOpen: _openPanel,
        onStop: timers.length == 1 && newest.canStop && !newest.inForm
            ? () => _stop(newest)
            : null,
        onOpenTask: newest.activeCompany
            ? () => context.go('/tasks/${newest.taskId}/edit')
            : null,
      );
    }
    final stopped = _stopped;
    if (stopped != null) {
      return RunningTimerDockSurface.stopped(
        label: stopped.title,
        session: stopped.session,
        onOpen: _openPanel,
        onUndo: () => _undo(stopped),
      );
    }
    final due = panel.due;
    if (due == null || due.task.id == widget.hiddenTaskId) return null;
    return RunningTimerDockSurface.dueNow(
      label: taskPrimaryLabel(due.task),
      detail: due.client,
      onOpen: _openPanel,
      onStart: () => TaskActions.toggleTimer(
        context,
        _services,
        panel.activeCompanyId ?? '',
        due.task,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => RunningTimerDockLayout(
    surface: _surface(),
    toasts: _services.toasts,
    // A finger on the bar holds its Undo Stop.
    onHold: (held) {
      final clock = _undoClock;
      if (clock == null) return;
      held ? clock.pause(_panel.now()) : clock.resume(_panel.now());
    },
    child: widget.child,
  );
}

/// What the dock shows — resolved by [RunningTimerDock] from the timer panel's
/// model, and plain data so [RunningTimerDockLayout] can be pumped without
/// `Services`.
@immutable
class RunningTimerDockSurface {
  const RunningTimerDockSurface.running({
    required this.label,
    required DateTime this.start,
    required this.onOpen,
    this.detail = '',
    this.runningCount = 1,
    this.stillOnIt = false,
    this.onStop,
    this.onOpenTask,
  }) : kind = DockKind.running,
       onStart = null,
       onUndo = null,
       session = null;

  const RunningTimerDockSurface.dueNow({
    required this.label,
    required this.onOpen,
    this.detail = '',
    this.onStart,
  }) : kind = DockKind.dueNow,
       start = null,
       runningCount = 0,
       stillOnIt = false,
       onStop = null,
       onOpenTask = null,
       onUndo = null,
       session = null;

  const RunningTimerDockSurface.stopped({
    required this.label,
    required Duration this.session,
    required this.onOpen,
    required VoidCallback this.onUndo,
  }) : kind = DockKind.stopped,
       detail = '',
       start = null,
       runningCount = 0,
       stillOnIt = false,
       onStop = null,
       onStart = null,
       onOpenTask = null;

  final DockKind kind;
  bool get dueNow => kind == DockKind.dueNow;

  /// The task's name.
  final String label;

  /// The client, after the name.
  final String detail;

  /// The running entry's start; null unless running.
  final DateTime? start;

  /// The stopped session's length.
  final Duration? session;

  /// Running timers; more than one shows "N timers" and no Stop.
  final int runningCount;

  /// Past the "Still on it?" threshold: the question, in amber.
  final bool stillOnIt;

  /// Opens the timer panel: the bar's tap and its flick up.
  final VoidCallback onOpen;

  /// Null with several timers or no permission — no Stop then.
  final VoidCallback? onStop;
  final VoidCallback? onStart;
  final VoidCallback? onUndo;

  /// The screen reader's direct way to the one timer's task.
  final VoidCallback? onOpenTask;
}

/// The dock's states.
enum DockKind { running, dueNow, stopped }

/// The dock's layout: [child] above, the bar below it owning the bottom safe
/// inset. See [RunningTimerDock] for the three rules it keeps.
class RunningTimerDockLayout extends StatelessWidget {
  const RunningTimerDockLayout({
    required this.surface,
    required this.child,
    this.toasts,
    this.onHold,
    super.key,
  });

  /// Null renders no bar, and [child] keeps the whole box and the inset.
  final RunningTimerDockSurface? surface;
  final ToastController? toasts;

  /// A finger went down on the bar (true) or came up (false).
  final ValueChanged<bool>? onHold;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final keyboardUp = MediaQuery.viewInsetsOf(context).bottom > 0;
    final s = surface;
    final docked = s != null && !keyboardUp;
    return Column(
      children: [
        Expanded(
          // Always mounted, so docking never changes [child]'s position in
          // the tree; only whether the inset is handed down.
          child: MediaQuery.removePadding(
            context: context,
            removeBottom: docked,
            child: child,
          ),
        ),
        if (docked)
          // A stable key the user guide's screenshots ring (`GuideKeys`).
          KeyedSubtree(
            key: const ValueKey(GuideKeys.timerBar),
            child: _DockBar(surface: s, toasts: toasts, onHold: onHold),
          ),
      ],
    );
  }
}

class _DockBar extends StatelessWidget {
  const _DockBar({required this.surface, required this.toasts, this.onHold});

  final RunningTimerDockSurface surface;
  final ToastController? toasts;
  final ValueChanged<bool>? onHold;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final s = surface;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    // `Ink` idiom (CLAUDE.md): the inverted fill rides on the `Material`
    // itself, so the `InkWell` ripple shows over it. It paints into the
    // gesture strip too — the bar is the last thing on screen, like a bottom
    // navigation bar. No top rule: the fill is the edge.
    return Listener(
      onPointerDown: (_) => onHold?.call(true),
      onPointerUp: (_) => onHold?.call(false),
      onPointerCancel: (_) => onHold?.call(false),
      child: Material(
        color: tokens.inverseSurface,
        child: Padding(
          padding: EdgeInsets.only(bottom: bottomInset),
          child: ToastBottomInset(
            controller: toasts,
            child: GestureDetector(
              // A flick up opens the panel, as a tap does. A drag that began
              // on Stop never stops the timer: the button loses the arena.
              onVerticalDragEnd: (d) {
                if ((d.primaryVelocity ?? 0) < -300) {
                  unawaited(InHaptics.selection());
                  s.onOpen();
                }
              },
              child: Semantics(
                label: _semanticsLabel(context),
                onTapHint: context.tr('timer_show_timers'),
                customSemanticsActions: {
                  if (s.onStop != null)
                    CustomSemanticsAction(label: context.tr('stop')): s.onStop!,
                  if (s.onOpenTask != null)
                    CustomSemanticsAction(label: context.tr('timer_open_task')):
                        s.onOpenTask!,
                },
                child: InkWell(
                  onTap: s.onOpen,
                  overlayColor: _inverseOverlay(tokens),
                  child: Stack(
                    children: [
                      // The grabber: an affordance only.
                      PositionedDirectional(
                        top: 6,
                        start: 0,
                        end: 0,
                        child: Center(
                          child: Container(
                            width: 32,
                            height: 4,
                            decoration: BoxDecoration(
                              color: tokens.onInverseLine,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                      ),
                      ConstrainedBox(
                        constraints: const BoxConstraints(
                          minHeight: kRunningTimerDockHeight,
                        ),
                        child: Padding(
                          padding: const EdgeInsetsDirectional.only(
                            start: 16,
                            end: 6,
                            top: 8,
                          ),
                          child: Row(children: _row(context, tokens)),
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
    );
  }

  String _semanticsLabel(BuildContext context) {
    final s = surface;
    return switch (s.kind) {
      DockKind.running when s.runningCount > 1 =>
        '${context.tr('timer_running_count', {'count': '${s.runningCount}'})}, ${s.label}',
      DockKind.running when s.stillOnIt =>
        '${context.tr('timer_still_on_it')}, ${s.label}',
      DockKind.running => '${context.tr('timer_running')}, ${s.label}',
      DockKind.dueNow => '${context.tr('due_now')}, ${s.label}',
      DockKind.stopped => context.tr('timer_stopped_named', {'name': s.label}),
    };
  }

  List<Widget> _row(BuildContext context, InTheme tokens) {
    final s = surface;
    final nameStyle = TextStyle(
      fontSize: 14,
      height: 20 / 14,
      fontWeight: FontWeight.w600,
      color: tokens.onInverse,
    );
    final detailStyle = TextStyle(
      fontSize: 14,
      height: 20 / 14,
      color: tokens.onInverseMuted,
    );
    Widget name({bool bold = true}) => Expanded(
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(text: s.label, style: bold ? nameStyle : detailStyle),
            if (s.detail.isNotEmpty)
              TextSpan(text: ' · ${s.detail}', style: detailStyle),
          ],
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
    const gap = SizedBox(width: 10);
    switch (s.kind) {
      case DockKind.stopped:
        return [
          Icon(Icons.check, size: 20, color: tokens.onInverse),
          gap,
          Text(context.tr('stopped'), style: nameStyle),
          gap,
          // Expanded, not a Flexible and a Spacer: those two split the room, and
          // the half the time left over ended up after Undo Stop.
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: LtrText(
                formatDuration(s.session, compactDays: true),
                style: _durationStyle(tokens.onInverseMuted, fontSize: 15),
              ),
            ),
          ),
          gap,
          _TonalButton(
            icon: Icons.undo,
            label: context.tr('timer_undo_stop'),
            semanticsLabel: context.tr('timer_undo_stop_named', {
              'name': s.label,
            }),
            onPressed: s.onUndo!,
          ),
        ];
      case DockKind.dueNow:
        return [
          const _DueNowLabel(fontSize: 14, dotSize: 8),
          gap,
          name(),
          if (s.onStart != null)
            _DockSquare(
              tooltip: context.tr('start'),
              onPressed: s.onStart!,
              child: Icon(
                Icons.play_circle_outlined,
                size: 20,
                color: tokens.warningOnInverse,
              ),
            ),
        ];
      case DockKind.running:
        final clockColor = s.stillOnIt
            ? tokens.warningOnInverse
            : tokens.runningOnInverse;
        return [
          // The clock takes what it needs and the name all the rest, so Stop
          // sits at the bar's end. Two flexible children would split the room
          // in half and leave the clock's spare half after Stop. At a large
          // text size the clock scales down once it reaches its share, so the
          // name keeps some room, and Stop never shrinks.
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) => Row(
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: box.maxWidth * (s.stillOnIt ? 0.65 : 0.55),
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerStart,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (s.stillOnIt) ...[
                            const _DueNowLabel(
                              fontSize: 14,
                              dotSize: 8,
                              labelKey: 'timer_still_on_it',
                            ),
                            gap,
                          ],
                          RunningDurationLabel(
                            start: s.start!,
                            dotSize: 8,
                            showDot: !s.stillOnIt,
                            dotColor: tokens.runningOnInverse,
                            style: _durationStyle(clockColor, fontSize: 16),
                          ),
                        ],
                      ),
                    ),
                  ),
                  gap,
                  name(bold: !s.stillOnIt),
                ],
              ),
            ),
          ),
          if (s.runningCount > 1)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 8, end: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    context.tr('timer_n_timers', {
                      'count': '${s.runningCount}',
                    }),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: tokens.onInverseMuted,
                    ),
                  ),
                  Icon(
                    Icons.keyboard_arrow_up,
                    size: 20,
                    color: tokens.onInverseMuted,
                  ),
                ],
              ),
            )
          else if (s.onStop != null)
            _DockSquare(
              tooltip: context.tr('stop'),
              onPressed: s.onStop!,
              child: Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: tokens.onInverse,
                  borderRadius: BorderRadius.circular(InRadii.r0 - 0.5),
                ),
              ),
            ),
        ];
    }
  }
}

/// The bar's Stop / Start: a tonal rounded square, 36 in a 44 target.
class _DockSquare extends StatelessWidget {
  const _DockSquare({
    required this.tooltip,
    required this.onPressed,
    required this.child,
  });

  final String tooltip;
  final VoidCallback onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      padding: EdgeInsets.zero,
      constraints: BoxConstraints.tightFor(
        width: InSizes.touchTarget,
        height: InSizes.touchTarget,
      ),
      style: const ButtonStyle(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
      icon: Container(
        width: 36,
        height: 36,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: tokens.onInverseTonal,
          borderRadius: BorderRadius.circular(InRadii.r2),
        ),
        child: child,
      ),
    );
  }
}

/// The Stopped bar's Undo Stop: tonal, a full 44 tall.
class _TonalButton extends StatelessWidget {
  const _TonalButton({
    required this.icon,
    required this.label,
    required this.semanticsLabel,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final String semanticsLabel;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Semantics(
      button: true,
      label: semanticsLabel,
      onTap: onPressed,
      excludeSemantics: true,
      child: TextButton.icon(
        onPressed: onPressed,
        icon: Icon(icon, size: 18),
        label: Text(label),
        style: TextButton.styleFrom(
          backgroundColor: tokens.onInverseTonal,
          foregroundColor: tokens.onInverse,
          minimumSize: Size(64, InSizes.touchTarget),
          padding: const EdgeInsetsDirectional.only(start: 12, end: 14),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          textStyle: _buttonText(context, 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(InRadii.r2),
          ),
        ),
      ),
    );
  }
}

/// A button label's style: the theme's (so the app's font family), at
/// [size] and semibold. A bare `TextStyle` here would drop the family.
TextStyle? _buttonText(BuildContext context, double size) => Theme.of(
  context,
).textTheme.labelLarge?.copyWith(fontSize: size, fontWeight: FontWeight.w600);
