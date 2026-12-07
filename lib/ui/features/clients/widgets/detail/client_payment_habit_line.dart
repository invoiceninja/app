import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:admin/data/models/domain/dashboard/dashboard_forecast.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/detail/standing_card.dart';

/// Under a client's balance: how long they usually take to pay, and how often
/// it is after the due date. Draws nothing until that is known, or when there
/// is too little to go on ([clientPaymentHabits]).
class ClientPaymentHabitLine extends StatefulWidget {
  const ClientPaymentHabitLine({
    super.key,
    required this.clientId,
    required this.watch,
    required this.refresh,
  });

  final String clientId;
  final Stream<ClientPaymentHabit?> Function(String clientId) watch;

  /// May fail: whatever is cached then stands.
  final Future<void> Function() refresh;

  @override
  State<ClientPaymentHabitLine> createState() => _ClientPaymentHabitLineState();
}

class _ClientPaymentHabitLineState extends State<ClientPaymentHabitLine> {
  ClientPaymentHabit? _habit;
  StreamSubscription<ClientPaymentHabit?>? _sub;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(ClientPaymentHabitLine old) {
    super.didUpdateWidget(old);
    if (old.clientId != widget.clientId) _listen();
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }

  void _listen() {
    unawaited(_sub?.cancel());
    _sub = null;
    _habit = null;
    // Nothing the server has heard of yet.
    if (widget.clientId.startsWith('tmp_')) return;
    _sub = widget.watch(widget.clientId).listen((habit) {
      if (mounted && habit != _habit) setState(() => _habit = habit);
    }, onError: (Object _) {});
    unawaited(widget.refresh().catchError((Object _) {}));
  }

  @override
  Widget build(BuildContext context) {
    final habit = _habit;
    if (habit == null) return const SizedBox.shrink();
    final days = habit.averageDays;
    final text = [
      days <= 1
          ? context.tr('client_usually_pays_day')
          : context.tr('client_usually_pays', {'count': '$days'}),
      if (habit.late > 0)
        context.tr('assistant_payers_late', {
          'late': '${habit.late}',
          'count': '${habit.paid}',
        }),
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(top: kStandingFootnoteGap),
      child: Text(
        text,
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: context.inTheme.ink2),
      ),
    );
  }
}
