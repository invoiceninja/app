import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/tasks/widgets/task_actions.dart';

/// One-tap play/stop timer button shared by every inline task surface —
/// list rows, kanban cards, and the detail KPI strip. Self-gating: renders
/// nothing when [TaskActions.canTimeTask] is false (invoiced / deleted /
/// unsynced `tmp_`, or a task this user may not edit), so callers drop it in
/// unconditionally.
///
/// Idle → a muted `play_circle_outlined` that lifts to the accent color on
/// desktop hover (touch keeps the muted resting state). Running → an accent
/// `stop_circle_outlined`. The circular pair keeps a constant footprint
/// across states. A tap routes through the shared [TaskActions.toggleTimer].
///
/// [InlineTimerToggleButton.capsule] is the phone task row's variant: the
/// row's time and the glyph in one tinted rounded rectangle, one target that
/// reads "Start, 2:42" (docs/tasks-views.md § The phone task row joins its
/// time and its Start into one control).
class InlineTimerToggleButton extends StatefulWidget {
  const InlineTimerToggleButton({
    super.key,
    required this.task,
    required this.companyId,
    this.iconSize = 18,
    this.minTapTarget,
  }) : capsule = false,
       label = null;

  /// The time and the Start / Stop glyph as one control. [label] is the row's
  /// time — the running clock, the logged total or the booked slot, already
  /// styled — or null for the glyph alone (nothing logged, nothing booked).
  const InlineTimerToggleButton.capsule({
    super.key,
    required this.task,
    required this.companyId,
    this.label,
  }) : capsule = true,
       iconSize = 20,
       minTapTarget = null;

  final Task task;
  final String companyId;
  final double iconSize;

  /// Draw [label] and the glyph in one tinted rounded rectangle.
  final bool capsule;

  /// The time drawn before the glyph in a [capsule]; null draws none.
  final Widget? label;

  /// Minimum square hit area. Null is [InSizes.touchTarget], for list and
  /// detail; the denser kanban cards pass a smaller value.
  final double? minTapTarget;

  @override
  State<InlineTimerToggleButton> createState() =>
      _InlineTimerToggleButtonState();
}

class _InlineTimerToggleButtonState extends State<InlineTimerToggleButton> {
  bool _hovering = false;

  /// Re-tap guard. `toggleTimer` awaits a Drift read and a save before the row
  /// rebuilds, and two taps inside that window both read `isRunning == false`
  /// from the same stale copy — two outbox rows, two toasts, two Undo buttons
  /// pointing at the same snapshot. `TaskDailyActions.duplicateYesterday`
  /// carries the same guard for the same reason.
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final task = widget.task;
    if (!TaskActions.canTimeTask(context, task)) return const SizedBox.shrink();

    final tokens = context.inTheme;
    final services = context.read<Services>();
    final running = task.isRunning;
    if (widget.capsule) return _capsule(context, tokens, services, running);
    // Running is always accent; idle is muted but lifts to accent on desktop
    // hover so a mouse user learns the row is actionable without adding
    // resting noise to dense tables.
    final color = running || _hovering ? tokens.accent : tokens.ink3;

    return MouseRegion(
      onEnter: (_) {
        if (!_hovering) setState(() => _hovering = true);
      },
      onExit: (_) {
        if (_hovering) setState(() => _hovering = false);
      },
      child: IconButton(
        // `play_circle_outlined`, pairing with `stop_circle_outlined`. Every
        // task timer control in the app uses this pair — the list row, the
        // kanban card, the detail KPI strip, the daily timeline, the edit
        // screen, the bulk toolbar and the ⋮ menu. They used to split between
        // a circled play here and a bare `play_arrow_outlined` on Daily and
        // the edit form, which is invoiceninja/app#153: the same verb
        // wearing two glyphs one tab apart. The circled pair wins because the
        // stop glyph has no un-circled sibling in Material, so the other
        // direction leaves Start and Stop mismatched wherever they alternate
        // in one slot — which is every slot here.
        // `test/lint/task_start_rules_test.dart` fails the build on a bare
        // `play_arrow` under `lib/ui/features/tasks/`.
        tooltip: context.tr(running ? 'stop' : 'start'),
        icon: Icon(
          running ? Icons.stop_circle_outlined : Icons.play_circle_outlined,
        ),
        iconSize: widget.iconSize,
        color: color,
        padding: EdgeInsets.zero,
        // `compact` takes 8 off the constraints below, so a 44 asked for
        // drew 36 — under a finger the density goes and the floor holds
        // (docs/touch-targets.md, trap 2); shrinkWrap keeps `padded` from
        // inflating the layout past it (trap 3).
        visualDensity: Env.isTouchPrimary
            ? VisualDensity.standard
            : VisualDensity.compact,
        style: const ButtonStyle(
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        constraints: BoxConstraints(
          minWidth: widget.minTapTarget ?? InSizes.touchTarget,
          minHeight: widget.minTapTarget ?? InSizes.touchTarget,
        ),
        onPressed: _busy ? null : () => _toggle(services),
      ),
    );
  }

  Future<void> _toggle(Services services) async {
    setState(() => _busy = true);
    try {
      await TaskActions.toggleTimer(
        context,
        services,
        widget.companyId,
        widget.task,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The phone row's time + glyph: a `TextButton` so a touch device gets
  /// Material's padded 48 px target around a 36 px drawing, and so the whole
  /// capsule is one node — "Start" then the time — with one tap action.
  Widget _capsule(
    BuildContext context,
    InTheme tokens,
    Services services,
    bool running,
  ) {
    final touch = Env.isTouchPrimary;
    final verb = context.tr(running ? 'stop' : 'start');
    // Running is the accent family — `accentInk` for what is drawn on
    // `accentSoft`, since the accent itself is user-chosen and may be white.
    final fill = running ? tokens.accentSoft : tokens.surfaceAlt;
    final ink = running ? tokens.accentInk : tokens.ink;
    final glyph = running ? tokens.accentInk : tokens.ink2;
    final label = widget.label;
    return Tooltip(
      message: verb,
      // The label below already says it; a tooltip would say it twice.
      excludeFromSemantics: true,
      child: TextButton(
        onPressed: _busy ? null : () => _toggle(services),
        style: TextButton.styleFrom(
          backgroundColor: fill,
          foregroundColor: ink,
          // A tap in flight keeps the capsule's look; only the re-tap is off.
          disabledBackgroundColor: fill,
          disabledForegroundColor: ink,
          // The glyph alone is 48 wide, not square: `padded` would widen a
          // narrower one's layout to 48 around it and pull its end edge 6 px
          // in from every other row's capsule.
          minimumSize: Size(label == null ? 48 : 36, touch ? 36 : 32),
          padding: EdgeInsetsDirectional.only(
            start: label == null ? 6 : 10,
            end: 6,
          ),
          visualDensity: VisualDensity.standard,
          tapTargetSize: touch
              ? MaterialTapTargetSize.padded
              : MaterialTapTargetSize.shrinkWrap,
          // Never a pill (CLAUDE.md § Design system).
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(InRadii.r2),
          ),
        ),
        child: Semantics(
          label: verb,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (label != null) ...[
                DefaultTextStyle.merge(
                  style: TextStyle(
                    color: ink,
                    fontWeight: FontWeight.w500,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                  child: label,
                ),
                const SizedBox(width: 6),
              ],
              // See the glyph note in `build` — the circled pair, always.
              Icon(
                running
                    ? Icons.stop_circle_outlined
                    : Icons.play_circle_outlined,
                size: widget.iconSize,
                color: glyph,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
