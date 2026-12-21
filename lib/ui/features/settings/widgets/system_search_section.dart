import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/system_search/system_search_indexer.dart';
import 'package:admin/data/services/system_search_bridge.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';
import 'package:admin/ui/features/settings/widgets/setting_row.dart';
import 'package:admin/utils/formatting.dart' show formatRelativeTime;

/// Search keys for the settings sidebar search; offered only where the card
/// renders ([systemSearchSectionShown]).
const kSystemSearchSearchKeys = <String>['show_records_in_spotlight'];

/// Whether [SystemSearchSection] renders: iPhone, iPad and Mac, natively.
bool systemSearchSectionShown() => systemSearchSupported;

/// "this iPhone", "this iPad" or "this Mac": which variant of a string to
/// read, by the device the copy is about.
String systemSearchDeviceSuffix(BuildContext context) =>
    switch (Theme.of(context).platform) {
      TargetPlatform.macOS => 'mac',
      _ => MediaQuery.sizeOf(context).shortestSide >= 600 ? 'ipad' : 'iphone',
    };

/// Whether the device's search holds the user's records right now: the
/// switch on and App Lock off. Read by the two App Lock settings before they
/// turn the lock on, for [notifyRecordsRemovedFromSpotlight].
bool spotlightShowingRecords(Services services) {
  if (!systemSearchSupported) return false;
  final indexer = services.systemSearch;
  return indexer != null &&
      services.systemSearchEnabled.value &&
      !indexer.appLocked;
}

/// The toast after Biometric Authentication or Lock after inactivity is
/// turned on while Spotlight held records: the indexer has already emptied it
/// (docs/system-search.md § Privacy); this only says so.
void notifyRecordsRemovedFromSpotlight(BuildContext context) =>
    Notify.info(context, context.tr('records_removed_from_spotlight'));

/// Device Settings → Data → Spotlight (docs/system-search.md § The switch):
/// "Show records in Spotlight", off until the user turns it on.
///
/// Renders only where the platform has a device search the app writes. Under
/// App Lock (Biometric Authentication or Lock after inactivity) the switch is
/// off and disabled, and the card says why, with the way to the Security tab.
class SystemSearchSection extends StatefulWidget {
  const SystemSearchSection({super.key});

  @override
  State<SystemSearchSection> createState() => _SystemSearchSectionState();
}

class _SystemSearchSectionState extends State<SystemSearchSection> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    // Keeps "Last Updated: 2m ago" honest while the screen is open.
    _ticker = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!systemSearchSectionShown()) return const SizedBox.shrink();
    final services = context.read<Services>();
    final indexer = services.systemSearch;
    if (indexer == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: Listenable.merge([
        services.systemSearchEnabled,
        services.auth.session,
        services.lockAfterInactivity,
        indexer.status,
        services.fullDownload.enabled,
      ]),
      builder: (context, _) => _card(context, services, indexer),
    );
  }

  Widget _card(
    BuildContext context,
    Services services,
    SystemSearchIndexer indexer,
  ) {
    final device = systemSearchDeviceSuffix(context);
    final wanted = services.systemSearchEnabled.value;
    final locked = indexer.appLocked;
    final on = wanted && !locked;
    final toggle = SettingRow.toggle(
      key: const Key('system_search_toggle'),
      icon: const Icon(Icons.manage_search),
      title: context.tr('show_records_in_spotlight'),
      subtitle: context.tr('show_records_in_spotlight_help_$device'),
      value: on,
      onChanged: locked
          ? null
          : (v) async {
              await services.systemSearchEnabled.set(v);
              // The first pass starts at once, not after the usual pause.
              if (v) unawaited(indexer.flush());
            },
    );
    return FormSection(
      title: context.tr('spotlight'),
      children: [
        toggle,
        if (locked) ...[
          const SettingRowDivider(),
          _Note(
            icon: Icons.lock_outline,
            text: [
              context.tr('spotlight_off_under_lock'),
              if (wanted) context.tr('spotlight_comes_back'),
            ].join(' '),
          ),
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 8),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                key: const Key('system_search_security'),
                onPressed: () =>
                    context.go('/settings/device_settings/security'),
                child: Text(context.tr('security_settings')),
              ),
            ),
          ),
        ] else if (on) ...[
          const SettingRowDivider(),
          _StatusLine(status: indexer.status.value),
          _Note(
            icon: Icons.checklist,
            text: context.tr('spotlight_what_goes_in'),
          ),
          if (!services.fullDownload.enabled.value)
            _Note(
              icon: Icons.download_for_offline_outlined,
              text: context.tr('spotlight_keep_all_data_$device'),
            ),
          _Note(
            icon: Icons.auto_delete_outlined,
            text: context.tr('spotlight_removed_when'),
          ),
        ],
      ],
    );
  }
}

/// "Records in Spotlight: 1,284 · Companies: 2 · Last Updated: just now", or
/// "Adding to Spotlight: 400 of 1,284" while a pass adds items.
class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.status});

  final SystemSearchStatus status;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final numbers = NumberFormat.decimalPattern(
      Localizations.localeOf(context).toString(),
    );
    final count = numbers.format(status.count);
    final String text;
    if (status.adding) {
      text = context.tr('spotlight_adding', {
        'done': numbers.format(status.done ?? 0),
        'total': numbers.format(status.total ?? 0),
      });
    } else {
      final updated = status.updatedAt;
      text = [
        context.tr('spotlight_records_count', {'count': count}),
        if (status.companies >= 2)
          context.tr('spotlight_companies_count', {
            'count': '${status.companies}',
          }),
        if (updated != null)
          '${context.tr('last_updated')}: '
              '${formatRelativeTime(context, DateTime.now().difference(updated))}',
      ].join(' · ');
    }
    return Padding(
      padding: EdgeInsetsDirectional.only(
        start: InSpacing.lg(context),
        end: InSpacing.lg(context),
        top: InSpacing.sm,
        bottom: InSpacing.xs,
      ),
      child: Text(
        text,
        key: const Key('system_search_status'),
        style: Theme.of(
          context,
        ).textTheme.bodyMedium?.copyWith(color: tokens.ink),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Padding(
      padding: EdgeInsetsDirectional.only(
        start: InSpacing.lg(context),
        end: InSpacing.lg(context),
        top: InSpacing.xs,
        bottom: InSpacing.xs,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: tokens.ink3),
          const SizedBox(width: InSpacing.sm),
          Expanded(
            child: Text(
              text,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: tokens.ink2),
            ),
          ),
        ],
      ),
    );
  }
}
