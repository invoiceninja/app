import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/domain/tasks/task_schedule.dart' show TaskClaimFrom;
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';

/// The booking question for a booking whose window is open now: start it
/// **From the booking** (the booked entry keeps its start and bills the
/// minutes since) or **From now** (its start moves to the tap) —
/// docs/task-scheduling.md § A live booking starts from the booking or from
/// now. The same two answers the watch offers, so the wrist and the phone
/// agree.
///
/// A booking later today has one legal answer and never asks; a booking on
/// another day or a late one goes through `showConfirmStartScheduledDialog`.
///
/// [bookedAt] and [bookedUntil] are the booking's start and end and [nowAt]
/// the tap, each formatted by the caller. Null on Cancel, a barrier tap,
/// Escape or Android back: nothing is written.
Future<TaskClaimFrom?> showBookedStartDialog(
  BuildContext context, {
  required String bookedAt,
  required String bookedUntil,
  required String nowAt,
  String? subject,
}) => showDialog<TaskClaimFrom>(
  context: context,
  anchorPoint: foldAnchorPoint(context),
  builder: (ctx) {
    final tokens = ctx.inTheme;
    final body = Theme.of(ctx).textTheme.bodyMedium;
    final muted = Theme.of(
      ctx,
    ).textTheme.bodySmall?.copyWith(color: tokens.ink3);
    return AlertDialog(
      title: Text(ctx.tr('start_booked_time')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (subject != null && subject.trim().isNotEmpty) ...[
            Text(
              subject,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: body,
            ),
            SizedBox(height: InSpacing.xs),
          ],
          Text(
            ctx.tr('booked_from_to', {'start': bookedAt, 'end': bookedUntil}),
          ),
          SizedBox(height: InSpacing.sm),
          Text(
            '${ctx.tr('start_from_booking')}: '
            '${ctx.tr('start_from_booking_detail', {'time': bookedAt})}',
            style: muted,
          ),
          SizedBox(height: InSpacing.xs),
          Text(
            '${ctx.tr('start_from_now')}: '
            '${ctx.tr('start_from_now_detail', {'time': nowAt})}',
            style: muted,
          ),
        ],
      ),
      actions: [
        OutlinedButton(
          // Autofocus the safe action, as every booking prompt does.
          autofocus: true,
          style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text(ctx.tr('cancel')),
        ),
        OutlinedButton(
          style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
          onPressed: () => Navigator.of(ctx).pop(TaskClaimFrom.now),
          child: Text(ctx.tr('start_from_now')),
        ),
        PrimaryDialogAction(
          label: ctx.tr('start_from_booking'),
          autofocus: false,
          showEnterHint: false,
          onPressed: () => Navigator.of(ctx).pop(TaskClaimFrom.booking),
        ),
      ],
    );
  },
);
