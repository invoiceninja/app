import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/domain/tasks/budget_standing.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';
import 'package:admin/ui/features/settings/widgets/setting_row.dart';

/// Device Settings → Time Tracking → Budget alerts: whether a task's estimate
/// or a project's budget announces itself as it is used, and at which
/// percentages (docs/budget-alerts.md). On at 80 % and 100 % until changed.
class BudgetAlertsSection extends StatelessWidget {
  const BudgetAlertsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final prefs = context.read<Services>().devicePrefs;
    return ListenableBuilder(
      listenable: prefs,
      builder: (context, _) {
        final current = BudgetAlertPrefs.decode(
          prefs.read(DevicePrefKeys.budgetAlerts),
        );
        Future<void> save(BudgetAlertPrefs next) =>
            prefs.write(DevicePrefKeys.budgetAlerts, next.encode());
        return FormSection(
          title: context.tr('budget_alerts'),
          description: context.tr('budget_alerts_help'),
          flush: true,
          children: withSettingDividers([
            SettingRow.toggle(
              icon: const Icon(Icons.notifications_active_outlined),
              title: context.tr('budget_alerts_alert_me'),
              subtitle: context.tr('budget_alerts_alert_me_help'),
              value: current.enabled,
              onChanged: (on) => save(current.copyWith(enabled: on)),
            ),
            SettingRow(
              icon: const Icon(Icons.percent),
              title: context.tr('budget_alerts_at'),
              subtitle: context.tr('budget_alerts_at_help'),
              control: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final t in kBudgetAlertThresholdChoices)
                    FilterChip(
                      key: ValueKey('budget_alert_threshold_$t'),
                      label: Text('$t%'),
                      selected: current.thresholds.contains(t),
                      onSelected: current.enabled
                          ? (on) {
                              final next = {...current.thresholds};
                              on ? next.add(t) : next.remove(t);
                              // Never none: switching alerts off is the
                              // switch's job.
                              if (next.isEmpty) return;
                              save(current.copyWith(thresholds: next.toList()));
                            }
                          : null,
                    ),
                ],
              ),
            ),
          ]),
        );
      },
    );
  }
}

/// What settings search finds on the Time Tracking tab.
const kBudgetAlertsSearchKeys = <String>[
  'budget_alerts',
  'budget_alerts_help',
  'budget_alerts_alert_me',
  'budget_alerts_at',
];
