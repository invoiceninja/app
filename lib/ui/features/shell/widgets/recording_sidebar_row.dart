import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/activity_recorder.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/domain/tasks/activity_recording.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/back_dismissible_menu_anchor.dart';
import 'package:admin/utils/formatting.dart' show formatTimeOfDay;

/// Automatic timesheets' indicator in the app (design 2a, 2b): a red dot and
/// Pause while recording, "titles off" when Screen Recording isn't granted,
/// Paused and Resume while paused, and nothing while it is off
/// (docs/automatic-timesheets.md § The recording indicator). Pinned chrome,
/// above the rows that come and go.
class RecordingSidebarRow extends StatelessWidget {
  const RecordingSidebarRow({
    super.key,
    required this.compact,
    required this.touch,
  });

  final bool compact;
  final bool touch;

  @override
  Widget build(BuildContext context) {
    final recorder = context.read<ActivityRecorder?>();
    if (recorder == null) return const SizedBox.shrink();
    return ValueListenableBuilder<RecordingStatus>(
      valueListenable: recorder,
      builder: (context, status, _) => status.isOn
          ? _Row(
              recorder: recorder,
              status: status,
              compact: compact,
              touch: touch,
            )
          : const SizedBox.shrink(),
    );
  }
}

/// "Recording", or "Paused" with when it ends: the row's label, also the
/// collapsed rail's tooltip.
String recordingLabel(BuildContext context, RecordingStatus status) {
  if (status.mode != RecordingMode.paused) return context.tr('recording');
  return context.tr('paused');
}

String? recordingDetail(BuildContext context, RecordingStatus status) {
  switch (status.mode) {
    case RecordingMode.titlesOff:
      return context.tr('recording_titles_off');
    case RecordingMode.paused when status.forReview:
      return context.tr('recording_review_to_resume');
    case RecordingMode.paused:
      final until = status.pausedUntil?.toLocal();
      if (until == null) return null;
      if (until.hour == 0 && until.minute == 0) {
        return context.tr('recording_until_tomorrow');
      }
      final companyId = context
          .read<Services?>()
          ?.auth
          .session
          .value
          ?.currentCompanyId;
      final military =
          companyId != null &&
          (context
                  .read<Services?>()
                  ?.formatterIfReady(companyId)
                  ?.settings
                  .enableMilitaryTime ??
              false);
      return context.tr('recording_until', {
        'time': formatTimeOfDay(until.hour, until.minute, military: military),
      });
    case RecordingMode.recording:
    case RecordingMode.off:
      return null;
  }
}

/// The button's: Pause, Resume, or Review where only that resumes.
String recordingActionKey(RecordingStatus status) => status.forReview
    ? 'review'
    : status.mode == RecordingMode.paused
    ? 'resume'
    : 'pause';

class _Row extends StatelessWidget {
  const _Row({
    required this.recorder,
    required this.status,
    required this.compact,
    required this.touch,
  });

  final ActivityRecorder recorder;
  final RecordingStatus status;
  final bool compact;
  final bool touch;

  bool get _paused => status.mode == RecordingMode.paused;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final label = recordingLabel(context, status);
    final detail = recordingDetail(context, status);
    final mark = _paused
        ? Icon(Icons.pause, size: 14, color: t.ink3)
        : Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: t.overdue, shape: BoxShape.circle),
          );
    final minHeight = touch ? InSizes.sidebarTouchTarget : 36.0;
    if (compact) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: RecordingPauseMenu(
          recorder: recorder,
          paused: _paused,
          builder: (open) => Semantics(
            label: [label, ?detail].join(', '),
            button: true,
            child: IconButton(
              tooltip: [label, ?detail].join(' · '),
              constraints: BoxConstraints.tightFor(
                width: minHeight,
                height: minHeight,
              ),
              padding: EdgeInsets.zero,
              icon: mark,
              onPressed: open,
            ),
          ),
        ),
      );
    }
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Container(
        constraints: BoxConstraints(minHeight: minHeight),
        padding: const EdgeInsetsDirectional.only(start: 12, end: 4),
        decoration: BoxDecoration(
          border: Border.all(color: t.border),
          borderRadius: BorderRadius.circular(InRadii.r2),
        ),
        child: Row(
          children: [
            Semantics(label: label, child: mark),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodyMedium?.copyWith(color: t.ink),
                  ),
                  if (detail != null)
                    Text(
                      detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(color: t.ink3),
                    ),
                ],
              ),
            ),
            RecordingPauseMenu(
              recorder: recorder,
              paused: _paused,
              builder: (open) => TextButton.icon(
                style: TextButton.styleFrom(
                  minimumSize: Size(0, touch ? InSizes.sidebarTouchTarget : 32),
                  foregroundColor: t.accentInk,
                ),
                onPressed: open,
                icon: Icon(_paused ? Icons.play_arrow : Icons.pause, size: 16),
                label: Text(context.tr(recordingActionKey(status))),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Pause offers the menu bar's three choices; Resume resumes at once, or opens
/// the day to review where that is what it waits for.
class RecordingPauseMenu extends StatelessWidget {
  const RecordingPauseMenu({
    super.key,
    required this.recorder,
    required this.paused,
    required this.builder,
  });

  final ActivityRecorder recorder;
  final bool paused;
  final Widget Function(VoidCallback open) builder;

  @override
  Widget build(BuildContext context) {
    if (paused) return builder(() => recorder.resume());
    return BackDismissibleMenuAnchor(
      menuChildren: [
        for (final pause in RecordingPause.values)
          MenuItemButton(
            onPressed: () => recorder.pause(pause),
            child: Text(context.tr(pause.labelKey)),
          ),
      ],
      builder: (context, controller, _) => builder(
        () => controller.isOpen ? controller.close() : controller.open(),
      ),
    );
  }
}
