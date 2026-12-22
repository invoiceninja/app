import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/services/device_calendar.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/tasks/meetings/device_meetings_model.dart';
import 'package:admin/ui/features/tasks/meetings/meetings_views.dart';

/// Meetings as one of the things a day is drafted from: the switch is Show
/// meetings to log itself (docs/device-meetings.md), so there is one to turn
/// off. [builder] gets it; nothing shows where there is no calendar to read.
class MeetingsSource extends StatefulWidget {
  const MeetingsSource({required this.builder, super.key});

  final Widget Function(BuildContext context, Widget control) builder;

  @override
  State<MeetingsSource> createState() => _MeetingsSourceState();
}

class _MeetingsSourceState extends State<MeetingsSource> {
  late final DeviceMeetingsModel? _model = switch (context.read<Services?>()) {
    final services? => buildDeviceMeetingsModel(services),
    null => null,
  };

  @override
  void dispose() {
    _model?.dispose();
    super.dispose();
  }

  Future<void> _set(DeviceMeetingsModel model, bool on) async {
    if (on && model.access == DeviceCalendarAccess.notAsked) {
      // Says what is read, then macOS asks; a grant turns it on.
      await showMeetingsExplanation(context, model);
      return;
    }
    await model.setShown(on);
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
          return const SizedBox.shrink();
        }
        return widget.builder(
          context,
          access == DeviceCalendarAccess.denied
              ? OutlinedButton(
                  key: const Key('auto_timesheets_meetings_settings'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(64, 40),
                  ),
                  onPressed: () => unawaited(openCalendarSettings()),
                  child: Text(openCalendarSettingsLabel(context)),
                )
              : Semantics(
                  label: context.tr('auto_timesheets_note_meetings'),
                  child: Switch(
                    key: const Key('auto_timesheets_meetings_switch'),
                    value:
                        model.shown && access == DeviceCalendarAccess.granted,
                    onChanged: (on) => unawaited(_set(model, on)),
                  ),
                ),
        );
      },
    );
  }
}
