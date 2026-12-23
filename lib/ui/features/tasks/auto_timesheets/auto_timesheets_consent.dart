import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/auto_timesheets_controls.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/services/device_calendar.dart';
import 'package:admin/domain/tasks/recording_platform.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/meetings_source.dart';
import 'package:admin/utils/formatting.dart' show formatTimeOfDay;

/// Automatic timesheets' consent (design 1b, then 1c on the Mac): what it
/// notes and never records, then what this Mac can see
/// (docs/automatic-timesheets.md § Recording starts only after consent).
///
/// Consent is explicit: there is no default button, focus starts on Cancel,
/// so Enter cancels, and Turn on is the tonal button with no ↵ hint. Only
/// Turn on writes the consent record ([AutoTimesheetsControls
/// .consentAndTurnOn]); the second step only shows, and asks for Screen
/// Recording when its button is pressed. True when it was turned on.
Future<bool> showAutoTimesheetsConsent(
  BuildContext context, {
  AutoTimesheetsControls? controls,
}) async {
  final c = controls ?? context.read<Services>().autoTimesheets;
  final military = _military(context);
  final turnedOn = await showDialog<bool>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    builder: (_) => AutoTimesheetsConsentDialog(
      controls: c,
      military: military,
      opened: DateTime.now(),
    ),
  );
  // Step 2 closed with Esc or a click outside: it was turned on already.
  return turnedOn ?? (c.consented && c.tracking.value);
}

bool _military(BuildContext context) {
  final services = context.read<Services?>();
  final companyId = services?.auth.session.value?.currentCompanyId;
  if (services == null || companyId == null) return false;
  return services.formatterIfReady(companyId)?.settings.enableMilitaryTime ??
      false;
}

/// The two steps in one route, so Done after Turn on is the same dialog.
class AutoTimesheetsConsentDialog extends StatefulWidget {
  const AutoTimesheetsConsentDialog({
    super.key,
    required this.controls,
    required this.military,
    required this.opened,
  });

  final AutoTimesheetsControls controls;
  final bool military;

  /// When the dialog opened: the live example's "since".
  final DateTime opened;

  @override
  State<AutoTimesheetsConsentDialog> createState() =>
      _AutoTimesheetsConsentDialogState();
}

class _AutoTimesheetsConsentDialogState
    extends State<AutoTimesheetsConsentDialog> {
  bool _on = false;
  bool _busy = false;

  Future<void> _turnOn() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.controls.consentAndTurnOn();
      _on = true;
    } finally {
      _busy = false;
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: _on
            ? _PermissionsStep(controls: widget.controls)
            : _ConsentStep(
                controls: widget.controls,
                military: widget.military,
                opened: widget.opened,
                busy: _busy,
                onTurnOn: _turnOn,
              ),
      ),
    );
  }
}

class _ConsentStep extends StatelessWidget {
  const _ConsentStep({
    required this.controls,
    required this.military,
    required this.opened,
    required this.busy,
    required this.onTurnOn,
  });

  final AutoTimesheetsControls controls;
  final bool military;
  final DateTime opened;
  final bool busy;
  final VoidCallback onTurnOn;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final text = Theme.of(context).textTheme;
    final since = formatTimeOfDay(
      opened.hour,
      opened.minute,
      military: military,
    );
    // No calendar to read on a PC, so no meetings to speak of.
    final meetings = deviceCalendarPlatform();
    final notes = _Card(
      icon: Icon(Icons.check, size: 18, color: t.paid),
      title: context.tr('auto_timesheets_what_it_notes'),
      items: [
        _Item(Icons.web_asset, context.tr('auto_timesheets_note_apps')),
        _Item(
          Icons.notes,
          context.tr('auto_timesheets_note_titles'),
          context.tr('auto_timesheets_note_titles_help'),
        ),
        if (meetings)
          _Item(
            Icons.event_outlined,
            context.tr('auto_timesheets_note_meetings'),
            context.tr('auto_timesheets_note_meetings_help'),
          ),
        _Item(
          Icons.hourglass_empty,
          context.tr('auto_timesheets_note_away'),
          context.tr(recordingKey('auto_timesheets_note_away_help')),
        ),
      ],
    );
    final never = _Card(
      icon: Icon(Icons.block, size: 18, color: t.overdue),
      title: context.tr('auto_timesheets_never_records'),
      items: [
        _Item(Icons.block, context.tr('auto_timesheets_never_screen')),
        _Item(Icons.block, context.tr('auto_timesheets_never_keys')),
        _Item(Icons.block, context.tr('auto_timesheets_never_files')),
        _Item(
          Icons.block,
          context.tr('auto_timesheets_never_sites'),
          context.tr('auto_timesheets_never_sites_help'),
        ),
        _Item(
          Icons.block,
          context.tr('auto_timesheets_never_excluded'),
          context.tr('auto_timesheets_never_excluded_help'),
        ),
      ],
    );
    final withTitles = _Example(
      title: context.tr('auto_timesheets_with_titles'),
      example: context.tr('auto_timesheets_with_titles_example'),
    );
    final without = _Example(
      title: context.tr('auto_timesheets_without_titles'),
      example: context.tr('auto_timesheets_without_titles_example'),
    );
    return _StepFrame(
      step: 1,
      title: context.tr('automatic_timesheets'),
      intro: context.tr('auto_timesheets_consent_intro'),
      body: [
        _Pair(start: notes, end: never),
        SizedBox(height: InSpacing.md(context)),
        _Pair(start: withTitles, end: without),
        SizedBox(height: InSpacing.md(context)),
        Container(
          padding: EdgeInsets.all(InSpacing.md(context)),
          decoration: BoxDecoration(
            color: t.accentSoft,
            borderRadius: BorderRadius.circular(InRadii.r1),
          ),
          child: Row(
            children: [
              Icon(Icons.info_outline, size: 18, color: t.accentInk),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  context.tr('auto_timesheets_right_now', {
                    'app': 'Invoice Ninja',
                    'time': since,
                  }),
                  style: text.bodyMedium?.copyWith(color: t.ink),
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: InSpacing.lg(context)),
        _Promise(
          icon: Icons.lock_outline,
          lead: context.tr(recordingKey('auto_timesheets_stays_title')),
          body: [
            context.tr('auto_timesheets_stays_body', {
              'days': '${controls.retention}',
            }),
            if (controls.severalCompanies?.call() ?? false)
              context.tr('auto_timesheets_keep_companies'),
          ].join(' '),
        ),
        SizedBox(height: InSpacing.md(context)),
        _Promise(
          icon: Icons.pause,
          lead: context.tr('auto_timesheets_see_title'),
          body: context.tr(recordingKey('auto_timesheets_see_body')),
        ),
      ],
      footerNote: context.tr('auto_timesheets_change_later'),
      // No default button: focus starts on Cancel, so Enter cancels, and
      // Turn on is tonal with no ↵ hint (UX review must-fix 6).
      actions: [
        OutlinedButton(
          key: const Key('auto_timesheets_cancel'),
          autofocus: true,
          style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(context.tr('cancel')),
        ),
        SizedBox(width: InSpacing.md(context)),
        FilledButton.tonal(
          key: const Key('auto_timesheets_turn_on'),
          style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
          onPressed: busy ? null : onTurnOn,
          child: Text(context.tr('auto_timesheets_turn_on')),
        ),
      ],
    );
  }
}

class _PermissionsStep extends StatefulWidget {
  const _PermissionsStep({required this.controls});

  final AutoTimesheetsControls controls;

  @override
  State<_PermissionsStep> createState() => _PermissionsStepState();
}

class _PermissionsStepState extends State<_PermissionsStep> {
  bool? _titles;

  /// Back from System Settings, where titles may just have been allowed.
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _check);
    _check();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final readable = await widget.controls.titlesReadable();
    if (mounted) setState(() => _titles = readable ?? false);
  }

  Future<void> _ask() async {
    final granted = await widget.controls.askForTitles();
    if (!mounted) return;
    if (granted) {
      setState(() => _titles = true);
    } else {
      await _check();
    }
  }

  @override
  Widget build(BuildContext context) {
    return _StepFrame(
      step: 2,
      title: context.tr(recordingKey('auto_timesheets_permissions_title')),
      intro: context.tr('auto_timesheets_permissions_intro'),
      body: [
        _Source(
          icon: Icons.web_asset,
          title: context.tr('auto_timesheets_apps_in_front'),
          help: context.tr('auto_timesheets_apps_in_front_help'),
          trailing: _Chip(context.tr('auto_timesheets_on')),
        ),
        const Divider(height: 1),
        _Source(
          icon: Icons.notes,
          title: context.tr('auto_timesheets_window_titles'),
          help: context.tr(recordingKey('auto_timesheets_window_titles_help')),
          // Allowed by macOS already (by an earlier user of this Mac, say) is
          // not wanted by this one: a switch, off until they turn it on.
          trailing: switch (_titles) {
            null => const SizedBox.shrink(),
            true => ValueListenableBuilder(
              valueListenable: widget.controls.titles,
              builder: (context, wanted, _) => Semantics(
                label: context.tr('auto_timesheets_window_titles'),
                child: Switch(
                  key: const Key('auto_timesheets_consent_titles_switch'),
                  value: wanted,
                  onChanged: widget.controls.setTitles,
                ),
              ),
            ),
            false => OutlinedButton(
              key: const Key('auto_timesheets_ask_titles'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
              onPressed: _ask,
              child: Text(context.tr('auto_timesheets_open_system_settings')),
            ),
          },
        ),
        MeetingsSource(
          builder: (context, control) => Column(
            children: [
              const Divider(height: 1),
              _Source(
                icon: Icons.event_outlined,
                title: context.tr('auto_timesheets_note_meetings'),
                help: context.tr('auto_timesheets_note_meetings_help'),
                trailing: control,
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        _Source(
          icon: Icons.hourglass_empty,
          title: context.tr('auto_timesheets_time_away'),
          help: context.tr(recordingKey('auto_timesheets_note_away_help')),
          trailing: _Chip(context.tr('auto_timesheets_on')),
        ),
      ],
      footerNote: context.tr('auto_timesheets_started'),
      actions: [
        PrimaryDialogAction(
          label: context.tr('done'),
          onPressed: () => Navigator.of(context).pop(true),
        ),
      ],
    );
  }
}

/// A step's frame: the eyebrow, its title (the dialog's heading), the intro,
/// the body scrolling, and a footer with its note beside the buttons (above
/// them when narrow).
class _StepFrame extends StatelessWidget {
  const _StepFrame({
    required this.step,
    required this.title,
    required this.intro,
    required this.body,
    required this.footerNote,
    required this.actions,
  });

  final int step;
  final String title;
  final String intro;
  final List<Widget> body;
  final String footerNote;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final text = Theme.of(context).textTheme;
    final pad = InSpacing.lg(context) + 8;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: SingleChildScrollView(
            padding: EdgeInsetsDirectional.fromSTEB(pad, pad, pad, pad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  context.tr('auto_timesheets_step', {
                    'step': '$step',
                    'count': '2',
                  }).toUpperCase(),
                  style: text.labelMedium?.copyWith(
                    color: t.ink3,
                    letterSpacing: 0.4,
                  ),
                ),
                const SizedBox(height: 4),
                Semantics(
                  header: true,
                  headingLevel: 1,
                  child: Text(title, style: text.headlineSmall),
                ),
                const SizedBox(height: 8),
                Text(intro, style: text.bodyLarge?.copyWith(color: t.ink2)),
                SizedBox(height: InSpacing.lg(context)),
                ...body,
              ],
            ),
          ),
        ),
        Divider(height: 1, color: t.border),
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(pad, 16, pad, 16),
          child: LayoutBuilder(
            builder: (context, box) {
              final note = Text(
                footerNote,
                style: text.bodySmall?.copyWith(color: t.ink3),
              );
              final buttons = Row(
                mainAxisSize: MainAxisSize.min,
                children: actions,
              );
              if (box.maxWidth < 520) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    note,
                    const SizedBox(height: 12),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: buttons,
                    ),
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: note),
                  const SizedBox(width: 16),
                  buttons,
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Two cards side by side, stacked when narrow, the same height side by side.
class _Pair extends StatelessWidget {
  const _Pair({required this.start, required this.end});

  final Widget start;
  final Widget end;

  @override
  Widget build(BuildContext context) {
    final gap = InSpacing.md(context);
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth < 520) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              start,
              SizedBox(height: gap),
              end,
            ],
          );
        }
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: start),
              SizedBox(width: gap),
              Expanded(child: end),
            ],
          ),
        );
      },
    );
  }
}

class _Item {
  const _Item(this.icon, this.title, [this.help]);
  final IconData icon;
  final String title;
  final String? help;
}

class _Card extends StatelessWidget {
  const _Card({required this.icon, required this.title, required this.items});

  final Widget icon;
  final String title;
  final List<_Item> items;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final text = Theme.of(context).textTheme;
    return Container(
      padding: EdgeInsets.all(InSpacing.md(context)),
      decoration: BoxDecoration(
        color: t.surfaceAlt,
        border: Border.all(color: t.border),
        borderRadius: BorderRadius.circular(InRadii.r2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              icon,
              const SizedBox(width: 8),
              Expanded(
                child: Semantics(
                  header: true,
                  headingLevel: 2,
                  child: Text(
                    title,
                    style: text.titleSmall?.copyWith(color: t.ink2),
                  ),
                ),
              ),
            ],
          ),
          for (final item in items) ...[
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(item.icon, size: 18, color: t.ink3),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(item.title, style: text.bodyMedium),
                      if (item.help case final help?)
                        Text(
                          help,
                          style: text.bodySmall?.copyWith(color: t.ink3),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _Example extends StatelessWidget {
  const _Example({required this.title, required this.example});

  final String title;
  final String example;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final text = Theme.of(context).textTheme;
    return Container(
      padding: EdgeInsets.all(InSpacing.md(context)),
      decoration: BoxDecoration(
        color: t.surfaceAlt,
        border: Border.all(color: t.border),
        borderRadius: BorderRadius.circular(InRadii.r1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: text.labelLarge),
          const SizedBox(height: 2),
          Text(example, style: text.bodyMedium?.copyWith(color: t.ink2)),
        ],
      ),
    );
  }
}

class _Promise extends StatelessWidget {
  const _Promise({required this.icon, required this.lead, required this.body});

  final IconData icon;
  final String lead;
  final String body;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final text = Theme.of(context).textTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 18, color: t.ink2),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: lead,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const TextSpan(text: ' '),
                TextSpan(text: body),
              ],
            ),
            style: text.bodyMedium?.copyWith(color: t.ink),
          ),
        ),
      ],
    );
  }
}

class _Source extends StatelessWidget {
  const _Source({
    required this.icon,
    required this.title,
    required this.help,
    required this.trailing,
  });

  final IconData icon;
  final String title;
  final String help;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, size: 20, color: t.ink3),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: text.bodyLarge),
                const SizedBox(height: 2),
                Text(help, style: text.bodyMedium?.copyWith(color: t.ink3)),
              ],
            ),
          ),
          const SizedBox(width: 16),
          trailing,
        ],
      ),
    );
  }
}

/// A source that is on: a check and a word, green, never a pill.
class _Chip extends StatelessWidget {
  const _Chip(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: t.paidSoft,
        borderRadius: BorderRadius.circular(InRadii.r1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.check, size: 14, color: t.paid),
          const SizedBox(width: 4),
          Text(
            label,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: t.paid,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
