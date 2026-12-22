import 'dart:async';

import 'package:collection/collection.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/app/timesheets_reminder.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/services/local_notifications.dart';
import 'package:admin/domain/tasks/timesheet_review_reminder.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/shell/widgets/switch_company_guarded.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/timesheet_drafts_builder.dart';
import 'package:admin/ui/features/tasks/widgets/reminder_host.dart';

const kReviewReminderId = 7104;

/// Automatic timesheets' evening reminder: its timer while somebody is signed
/// in, and what a click on it opens (docs/automatic-timesheets.md § The
/// evening reminder shows only when time is left to review). A gate of its
/// own, not the other reminders' `kRemindersShipped`. Mounted once, around the
/// shell, where automatic timesheets are.
class TimesheetsReminderHost extends StatefulWidget {
  const TimesheetsReminderHost({super.key, required this.child});

  final Widget child;

  @override
  State<TimesheetsReminderHost> createState() => _TimesheetsReminderHostState();
}

class _TimesheetsReminderHostState extends State<TimesheetsReminderHost> {
  late final Services _services = context.read<Services>();
  late final TimesheetsReminder _reminder = TimesheetsReminder(
    at: _services.autoTimesheetsReminder,
    shown: _services.autoTimesheetsReminded,
    active: () =>
        _services.autoTimesheets.available &&
        _services.autoTimesheets.consented &&
        _services.auth.session.value != null,
    changes: Listenable.merge([
      _services.autoTimesheetsConsent,
      _services.auth.session,
    ]),
    leftOn: (day) => timesheetsLeftToReview(_services, day),
    show: _show,
    withdraw: () => _services.localNotifications.cancel(kReviewReminderId),
  );
  StreamSubscription<LocalNotificationResponse>? _responses;

  @override
  void initState() {
    super.initState();
    _responses = _services.localNotifications.responses.listen(_onResponse);
    // After the first frame: starting reads the localized strings.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _reminder.attach();
      // A click that opened the app is told of once they are started; for a
      // user who asked for none nothing touches notifications.
      if (reviewReminderOf(_services.autoTimesheetsReminder.value) != null) {
        unawaited(
          startTrackingNotifications(context, _services.localNotifications),
        );
      }
    });
  }

  @override
  void dispose() {
    _responses?.cancel();
    _reminder.dispose();
    super.dispose();
  }

  Future<bool> _show(Date day, String companyId) async {
    if (!mounted) return false;
    final title = context.tr('auto_timesheets_reminder_title');
    final body = context.tr('auto_timesheets_nothing_logged');
    final notifications = _services.localNotifications;
    await startTrackingNotifications(context, notifications);
    if (!await notifications.permitted()) return false;
    // No app, title, client or length: a notification shows on a locked
    // screen, and to whoever stands by.
    return notifications.show(
      id: kReviewReminderId,
      title: title,
      body: body,
      payload: '$kReviewReminderPayload${day.toIso()}:$companyId',
    );
  }

  Future<void> _onResponse(LocalNotificationResponse r) async {
    if (!r.payload.startsWith(kReviewReminderPayload) || !mounted) return;
    // Its own day: it may be clicked the next morning.
    final said = r.payload.substring(kReviewReminderPayload.length).split(':');
    final day = Date.tryParse(said.first) ?? Date.today();
    // The day is the same in every company that has Tasks; from one without,
    // only the one it waits in can show it.
    final companies = _services.autoTimesheetsCompanies;
    final open = _services.auth.session.value?.currentCompanyId;
    if (companies.every((c) => c.id != open)) {
      final to = companies.firstWhereOrNull((c) => c.id == said.last);
      if (to == null) return;
      await switchCompanyGuarded(context, to.id, companyName: to.displayName);
      if (!mounted || _services.auth.session.value?.currentCompanyId != to.id) {
        return;
      }
    }
    GoRouter.of(context).go('/tasks?view=daily');
    // Once the Day view is there, or in front again.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _services.draftsReview.ask(day),
    );
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
