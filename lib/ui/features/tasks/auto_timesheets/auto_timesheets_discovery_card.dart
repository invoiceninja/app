import 'package:material_ui/material_ui.dart';

import 'package:admin/app/auto_timesheets_controls.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/domain/tasks/recording_platform.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/auto_timesheets_consent.dart';

/// The Day view's "Draft your timesheet automatically" (design 1a): a card in
/// the side column until the user turns it on, says Not now (for two weeks)
/// or closes it (for good). Set up… opens the consent; nothing records from
/// here (docs/automatic-timesheets.md § Recording starts only after consent).
class AutoTimesheetsDiscoveryCard extends StatelessWidget {
  const AutoTimesheetsDiscoveryCard({super.key, required this.controls});

  final AutoTimesheetsControls controls;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final text = Theme.of(context).textTheme;
    Widget line(IconData icon, String key) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: t.ink3),
          const SizedBox(width: 10),
          Expanded(child: Text(context.tr(key), style: text.bodyMedium)),
        ],
      ),
    );
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: t.surface,
        border: Border.all(color: t.border),
        borderRadius: BorderRadius.circular(InRadii.r2),
      ),
      // Scrolls where the window is too short for it.
      child: SingleChildScrollView(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 8, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: t.accentSoft,
                      borderRadius: BorderRadius.circular(InRadii.r1),
                    ),
                    child: Icon(
                      Icons.view_timeline_outlined,
                      color: t.accentInk,
                    ),
                  ),
                ),
                const Spacer(),
                IconButton(
                  key: const Key('auto_timesheets_discovery_close'),
                  tooltip: context.tr('dismiss'),
                  icon: const Icon(Icons.close),
                  onPressed: controls.dismissDiscovery,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    headingLevel: 2,
                    child: Text(
                      context.tr('auto_timesheets_discovery_title'),
                      style: text.titleMedium,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    context.tr(recordingKey('auto_timesheets_discovery_body')),
                    style: text.bodyMedium?.copyWith(color: t.ink2),
                  ),
                  const SizedBox(height: 6),
                  line(
                    Icons.lock_outline,
                    recordingKey('auto_timesheets_stays_on_mac'),
                  ),
                  line(Icons.pause, 'auto_timesheets_always_shown'),
                  line(Icons.check, 'auto_timesheets_nothing_logged'),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: InSpacing.md(context),
                    runSpacing: 8,
                    children: [
                      FilledButton(
                        key: const Key('auto_timesheets_set_up'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(64, 44),
                          // Its edge where the accent is the surface's own
                          // colour.
                          side: BorderSide(color: t.borderStrong),
                        ),
                        onPressed: () => showAutoTimesheetsConsent(
                          context,
                          controls: controls,
                        ),
                        child: Text(context.tr('auto_timesheets_set_up')),
                      ),
                      OutlinedButton(
                        key: const Key('auto_timesheets_not_now'),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(64, 40),
                        ),
                        onPressed: controls.snoozeDiscovery,
                        child: Text(context.tr('not_now')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The Day view's side column: the [drafts], or the offer, above Time check's
/// [panel], each
/// only when given. The offer takes at most half, scrolling inside it, and
/// Time check the rest; where half is too little to show the offer's buttons,
/// the offer has the column and Time check's [banner] stands above it, until
/// the user answers.
class DaySideColumn extends StatelessWidget {
  const DaySideColumn({
    super.key,
    this.drafts,
    this.offer,
    this.panel,
    this.banner,
  });

  /// The day's drafts, once recording is on: they keep the larger share.
  final Widget? drafts;

  final Widget? offer;
  final Widget? panel;

  /// What stands for [panel] over the drafts or the offer where both don't
  /// fit.
  final Widget? banner;

  /// The least height both are shown in.
  static const double _minForBoth = 560;

  /// And beside the offer, whose buttons come last.
  static const double _minForOffer = 720;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight;
        List<Widget> bannerAbove() => [
          if (banner case final banner?) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(InRadii.r2),
              child: banner,
            ),
            const SizedBox(height: 8),
          ],
        ];
        if (drafts case final drafts?) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (height < _minForBoth) ...bannerAbove(),
              Flexible(flex: 3, child: drafts),
              if (panel case final panel? when height >= _minForBoth) ...[
                const SizedBox(height: 12),
                Flexible(flex: 2, child: panel),
              ],
            ],
          );
        }
        final alone = panel == null || height < _minForOffer;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (offer case final offer?)
              if (alone) ...[
                ...bannerAbove(),
                Flexible(child: offer),
              ] else ...[
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: height / 2),
                  child: offer,
                ),
                const SizedBox(height: 12),
              ],
            if (panel case final panel? when offer == null || !alone)
              Flexible(child: panel),
          ],
        );
      },
    );
  }
}
