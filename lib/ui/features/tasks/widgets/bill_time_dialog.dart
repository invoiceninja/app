import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/time_up_to.dart';
import 'package:admin/domain/tasks/timer_panel_rules.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/utils/formatting.dart';

/// Asks which of the tasks' time goes on the invoice: all of it, or only
/// [upTo] the end of last month (docs/invoice-task-lines.md § Billing a task
/// up to the month's end). Completes with the tasks to bill, null when
/// called off. [split] moves the time of [TimeUpTo.parts] to tasks of their
/// own, the dialog waiting for it; it says itself when it can't, and answers
/// null.
Future<List<Task>?> showBillTimeDialog(
  BuildContext context, {
  required List<Task> all,
  required TimeUpTo upTo,
  required Decimal Function(List<Task> tasks) amountOf,
  required Formatter formatter,
  required String currencyId,
  required String actionLabel,
  required DateTime now,
  required Future<List<Task>?> Function() split,
}) => showDialog<List<Task>>(
  context: context,
  anchorPoint: foldAnchorPoint(context),
  builder: (_) => _BillTimeDialog(
    all: all,
    upTo: upTo,
    amountOf: amountOf,
    formatter: formatter,
    currencyId: currencyId,
    actionLabel: actionLabel,
    now: now,
    split: split,
  ),
);

class _BillTimeDialog extends StatefulWidget {
  const _BillTimeDialog({
    required this.all,
    required this.upTo,
    required this.amountOf,
    required this.formatter,
    required this.currencyId,
    required this.actionLabel,
    required this.now,
    required this.split,
  });

  final List<Task> all;
  final TimeUpTo upTo;
  final Decimal Function(List<Task> tasks) amountOf;
  final Formatter formatter;
  final String currencyId;
  final String actionLabel;
  final DateTime now;
  final Future<List<Task>?> Function() split;

  @override
  State<_BillTimeDialog> createState() => _BillTimeDialogState();
}

class _BillTimeDialogState extends State<_BillTimeDialog> {
  bool _upTo = false;
  bool _busy = false;

  Future<void> _submit() async {
    if (_upTo) setState(() => _busy = true);
    final result = _upTo ? await widget.split() : widget.all;
    if (mounted) Navigator.of(context).pop(result);
  }

  String _figures(List<Task> tasks) {
    final time = tasks.fold(
      Duration.zero,
      (sum, t) => sum + t.billableDuration(widget.now),
    );
    final amount = widget.formatter.money(
      widget.amountOf(tasks),
      currencyId: widget.currencyId.isEmpty ? null : widget.currencyId,
    );
    return '${timerHoursMinutes(time)} · $amount';
  }

  /// The hours and the money are what is being chosen between: [help] is
  /// only said of them.
  Widget _choice(List<Task> tasks, {String? help}) {
    final tokens = context.inTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _figures(tasks),
          style: TextStyle(
            color: tokens.ink,
            fontSize: 14,
            fontWeight: FontWeight.w500,
          ),
        ),
        if (help != null) ...[
          const SizedBox(height: InSpacing.xs),
          Text(help, style: TextStyle(color: tokens.ink2, fontSize: 13)),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final upTo = widget.upTo;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        scrollable: true,
        title: Text(context.tr('bill_time_title')),
        contentPadding: const EdgeInsets.symmetric(vertical: 12),
        content: SizedBox(
          width: 420,
          child: RadioGroup<bool>(
            groupValue: _upTo,
            onChanged: (v) {
              if (!_busy) setState(() => _upTo = v ?? false);
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RadioListTile<bool>(
                  key: const Key('bill_time_all'),
                  value: false,
                  titleAlignment: ListTileTitleAlignment.top,
                  title: Text(context.tr('bill_time_all')),
                  subtitle: _choice(widget.all),
                ),
                RadioListTile<bool>(
                  key: const Key('bill_time_up_to'),
                  value: true,
                  titleAlignment: ListTileTitleAlignment.top,
                  title: Text(
                    context.tr('bill_time_up_to', {
                      'date': widget.formatter.date(
                        Date(
                          upTo.lastDay.year,
                          upTo.lastDay.month,
                          upTo.lastDay.day,
                        ).toIso(),
                      ),
                    }),
                  ),
                  subtitle: _choice(
                    upTo.tasks,
                    help: [
                      context.tr('bill_time_later', {
                        'duration': timerHoursMinutes(upTo.later),
                      }),
                      if (upTo.parts.isNotEmpty) context.tr('bill_time_moves'),
                    ].join(' '),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: Text(context.tr('cancel')),
          ),
          PrimaryDialogAction(
            label: widget.actionLabel,
            busy: _busy,
            onPressed: _submit,
          ),
        ],
      ),
    );
  }
}
