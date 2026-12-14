import 'package:admin/domain/tasks/budget_standing.dart';
import 'package:admin/domain/tasks/timer_panel_rules.dart';
import 'package:admin/utils/formatting.dart';

/// How the budget figures are written everywhere: time to the nearest minute
/// ("8h", not "7h 59m" a few seconds into a session), money through the
/// company's [formatter] in the project's client's currency.
BudgetFormat budgetFormat(
  Formatter? formatter, {
  String clientCurrencyId = '',
}) => BudgetFormat(
  time: (d) => timerHoursMinutes(Duration(minutes: (d.inSeconds / 60).round())),
  money: (v) {
    final text = formatter?.money(
      v,
      clientCurrencyId: clientCurrencyId.isEmpty ? null : clientCurrencyId,
    );
    return text == null || text.isEmpty ? v.toStringAsFixed(2) : text;
  },
);
