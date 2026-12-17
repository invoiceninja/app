import 'package:material_ui/material_ui.dart';

import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/in_date_field.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/ui/core/fold_geometry.dart';

/// Modal that lets the user pick the day on which to send an email. Returns
/// that day at local midnight, or null if cancelled.
///
/// A day, not a time: the scheduler takes `next_run` as a date only
/// (`StoreSchedulerRequest`: `date:Y-m-d`, `after_or_equal:today`), so
/// `scheduleEmailRecord` sends the day and the email goes out when the
/// server's scheduler next runs on it. A time picked here was dropped on the
/// way, while the confirmation still showed it.
///
/// Used by [BillingDocEmailSheet]'s "Schedule for later" path and the email
/// screen. The caller keeps the LOCAL date (no `.toUtc()`), which is the day
/// the user picked.
Future<DateTime?> showScheduleEmailPicker(
  BuildContext context, {
  required Formatter? formatter,
  DateTime? initial,
}) {
  return showDialog<DateTime>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    builder: (_) =>
        _ScheduleEmailDialog(formatter: formatter, initial: initial),
  );
}

class _ScheduleEmailDialog extends StatefulWidget {
  const _ScheduleEmailDialog({required this.formatter, this.initial});

  final Formatter? formatter;
  final DateTime? initial;

  @override
  State<_ScheduleEmailDialog> createState() => _ScheduleEmailDialogState();
}

class _ScheduleEmailDialogState extends State<_ScheduleEmailDialog> {
  late DateTime? _date;

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  @override
  void initState() {
    super.initState();
    _date = _day(
      widget.initial ?? DateTime.now().add(const Duration(hours: 1)),
    );
  }

  /// Today or later: the server refuses a day before today.
  bool get _isValid {
    final d = _date;
    return d != null && !_day(d).isBefore(_day(DateTime.now()));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(context.tr('schedule_email')),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InDateField(
              value: _date,
              onChanged: (d) => setState(() => _date = d),
              formatter: widget.formatter,
              labelText: context.tr('date'),
              firstDate: _day(DateTime.now()),
            ),
          ],
        ),
      ),
      actions: [
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
              onPressed: () => Navigator.of(context).pop(),
              child: Text(context.tr('cancel')),
            ),
            const SizedBox(width: 8),
            PrimaryDialogAction(
              label: context.tr('schedule'),
              onPressed: () => Navigator.of(context).pop(_day(_date!)),
              enabled: _isValid,
            ),
          ],
        ),
      ],
    );
  }
}
