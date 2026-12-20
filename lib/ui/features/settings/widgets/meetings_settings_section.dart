import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/services/device_calendar.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';
import 'package:admin/ui/features/settings/widgets/setting_row.dart';
import 'package:admin/ui/features/tasks/meetings/device_meetings_model.dart';
import 'package:admin/ui/features/tasks/meetings/meetings_text.dart';
import 'package:admin/ui/features/tasks/meetings/meetings_views.dart';

/// Device Settings → Time Tracking → Meetings from your calendar
/// (docs/device-meetings.md): the switch, the calendars, and where access
/// stands. Only where the device has a calendar to read (iOS, macOS,
/// Android).
class MeetingsSettingsSection extends StatefulWidget {
  const MeetingsSettingsSection({super.key});

  @override
  State<MeetingsSettingsSection> createState() =>
      _MeetingsSettingsSectionState();
}

class _MeetingsSettingsSectionState extends State<MeetingsSettingsSection> {
  late final DeviceMeetingsModel? _model = buildDeviceMeetingsModel(
    context.read<Services>(),
  );

  @override
  void dispose() {
    _model?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final model = _model;
    if (model == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) {
        final access = model.access;
        if (access == null ||
            access == DeviceCalendarAccess.unavailable ||
            access == DeviceCalendarAccess.restricted) {
          if (access != null) meetingsSearchState = (card: false, rows: false);
          return const SizedBox.shrink();
        }
        final tokens = context.inTheme;
        final shown = model.shown;
        meetingsSearchState = (card: true, rows: shown);
        final granted = access == DeviceCalendarAccess.granted;
        final on = model.calendarsOn;
        final names = [
          for (final c in model.calendars)
            if (on.contains(c.id)) c.name,
        ];
        final provider = model.serverCalendar.value?.provider ?? '';
        return FormSection(
          title: context.tr('meetings_settings_title'),
          description: context.tr('meetings_settings_subtitle'),
          flush: true,
          children: withSettingDividers([
            SettingRow.toggle(
              key: const Key('meetings_shown'),
              icon: const Icon(Icons.event),
              title: context.tr('meetings_show_switch'),
              subtitle: context.tr('meetings_show_switch_help', {
                'device': meetingsDevice(context),
              }),
              details: model.serverCalendarConnected
                  ? Text(
                      context.tr('meetings_server_connected_note', {
                        'provider': _providerName(provider),
                      }),
                      style: TextStyle(fontSize: 12, color: tokens.ink2),
                    )
                  : null,
              value: shown,
              onChanged: (v) => unawaited(model.setShown(v)),
            ),
            if (shown && granted)
              SettingRow(
                icon: const Icon(Icons.tune),
                title: context.tr('meetings_calendars'),
                subtitle: context.tr('meetings_calendars_summary', {
                  'names': names.isEmpty ? '—' : names.join(', '),
                  'on': '${names.length}',
                  'total': '${model.calendars.length}',
                }),
                control: OutlinedButton(
                  key: const Key('meetings_choose_calendars'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(64, 40),
                  ),
                  onPressed: () => showCalendarsSheet(context, model),
                  child: Text(context.tr('meetings_choose')),
                ),
              ),
            if (shown)
              SettingRow(
                icon: const Icon(Icons.lock_outline),
                title: context.tr('meetings_access'),
                subtitle: switch (access) {
                  DeviceCalendarAccess.granted => context.tr(switch (Theme.of(
                    context,
                  ).platform) {
                    TargetPlatform.macOS => 'meetings_access_allowed_mac',
                    TargetPlatform.iOS => 'meetings_access_allowed_ios',
                    _ => 'meetings_access_allowed',
                  }),
                  DeviceCalendarAccess.notAsked => context.tr(
                    'meetings_access_not_asked',
                  ),
                  _ => context.tr('meetings_access_off_short'),
                },
                control: OutlinedButton(
                  key: const Key('meetings_access_button'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(64, 40),
                  ),
                  onPressed: access == DeviceCalendarAccess.notAsked
                      ? () => showMeetingsExplanation(context, model)
                      : () => unawaited(openCalendarSettings()),
                  child: Text(
                    access == DeviceCalendarAccess.notAsked
                        ? context.tr('meetings_show')
                        : openCalendarSettingsLabel(context),
                  ),
                ),
              ),
          ]),
        );
      },
    );
  }

  static String _providerName(String provider) => switch (provider) {
    'google' => 'Google',
    'microsoft' || 'outlook' => 'Microsoft',
    '' => 'Google',
    _ => provider[0].toUpperCase() + provider.substring(1),
  };
}

/// What the meetings card last showed, for settings search's gates: a hit
/// must reveal a label the card draws. Null until a meeting screen has read
/// where access stands.
@visibleForTesting
({bool card, bool rows})? meetingsSearchState;

/// The card's title and switch: a platform with a reader, where access is
/// not restricted (as last read).
bool meetingsSettingsShown() =>
    deviceCalendarPlatform() && (meetingsSearchState?.card ?? true);

/// The Calendars and Calendar access rows: the card, with the switch on.
bool meetingsSettingsRowsShown() =>
    meetingsSettingsShown() && (meetingsSearchState?.rows ?? true);

/// What settings search finds of the meetings card.
const kMeetingsSettingsSearchKeys = <String>[
  'meetings_settings_title',
  'meetings_show_switch',
  'meetings_calendars',
  'meetings_access',
];
