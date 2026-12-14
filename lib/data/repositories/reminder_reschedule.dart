import 'package:flutter/foundation.dart' show protected;
import 'package:logging/logging.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/repositories/base_entity_repository.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/companies_api.dart';
import 'package:admin/domain/sync/base_entity_sync_dispatcher.dart';
import 'package:admin/domain/sync/mutation.dart';

final _log = Logger('ReminderReschedule');

/// The settings the server reads when it works out a sent invoice's next
/// reminder date (`App\Services\Invoice\UpdateReminder`), plus
/// `send_reminders`: while it is off, `ReminderJob` skips an invoice without
/// moving its date on, so turning it back on would send every reminder whose
/// date passed meanwhile unless the dates are worked out again.
///
/// Quote reminders are not here: `UpdateReminders` reschedules invoices only.
const Set<String> kReminderSettingKeys = {
  'send_reminders',
  'enable_reminder1',
  'enable_reminder2',
  'enable_reminder3',
  'enable_reminder_endless',
  'num_days_reminder1',
  'num_days_reminder2',
  'num_days_reminder3',
  'schedule_reminder1',
  'schedule_reminder2',
  'schedule_reminder3',
  'endless_reminder_frequency_id',
};

/// Whether a save from [before] to [after] changes any of
/// [kReminderSettingKeys]. Both are a settings blob as stored: the company's
/// full one, or a client's / group's sparse overrides (a missing key means
/// "inherit"). Values compare as text, so `5` and `'5'` are the same.
bool reminderSettingsChanged(
  Map<String, dynamic>? before,
  Map<String, dynamic>? after,
) {
  String? text(Map<String, dynamic>? m, String key) => m?[key]?.toString();
  return kReminderSettingKeys.any((k) => text(before, k) != text(after, k));
}

/// Queues `POST /invoices/update_reminders` behind a settings save.
///
/// The server works out an invoice's reminder dates when it is sent, and a
/// later settings save does not redo them (BACKEND.md § Found writing the user
/// guide, item 4), so reminders turned on afterwards never reached invoices
/// already sent. The endpoint reschedules every sent invoice of the company.
/// Admin-portal called it after Templates & Reminders saved; React does not.
mixin ReminderRescheduling<TDomain, TApi>
    on BaseEntityRepository<TDomain, TApi> {
  /// Called inside the save's transaction, right after it queues its
  /// `update` row for [entityId]. Queues one `update_reminders` row for the
  /// same record — so it waits behind that save and goes once it has landed
  /// — when the save changes a reminder setting ([reminderSettingsChanged]),
  /// or when one is already queued: it moves behind this save, or it would
  /// reschedule before the change it was queued for reached the server.
  @protected
  Future<void> queueReminderReschedule({
    required String companyId,
    required String entityId,
    required Map<String, dynamic>? before,
    required Map<String, dynamic>? after,
  }) async {
    final kind = MutationKind.updateReminders;
    final queued = await db.outboxDao.pendingRowsForEntity(
      companyId: companyId,
      entityType: entityTypeName,
      entityId: entityId,
      mutationKind: kind.wireName,
    );
    if (queued.isEmpty && !reminderSettingsChanged(before, after)) return;
    await dedupPendingMutations(
      companyId: companyId,
      entityId: entityId,
      kind: kind,
    );
    await enqueueMutation(
      companyId: companyId,
      entityId: entityId,
      kind: kind,
      payload: const <String, dynamic>{},
    );
  }
}

/// Sends a queued [MutationKind.updateReminders] row. The settings save it
/// follows has already landed, so only a failure worth retrying (offline, a
/// 5xx, a 429) fails the row; a refusal — a 403 for a user who is not an
/// admin, an older server without the route — is logged and dropped.
Future<void> sendReminderReschedule(CompaniesApi api, OutboxRow row) async {
  try {
    await api.updateReminders(idempotencyKey: row.idempotencyKey);
  } catch (e) {
    if (isTransientError(e)) rethrow;
    _log.warning(
      'update_reminders refused (${row.entityType} ${row.entityId}) — '
      'settings save unaffected, sent invoices keep their reminder dates.',
      e,
    );
  }
}

/// The [MutationKind.updateReminders] handler for the Client and GroupSetting
/// dispatchers' `customActions`; `CompanySyncDispatcher` calls
/// [sendReminderReschedule] itself. Returns no record to upsert.
Map<MutationKind, CustomMutationHandler<TInner>>
updateRemindersHandlers<TInner>(CompaniesApi api) => {
  MutationKind.updateReminders: ({required row, required payload}) async {
    await sendReminderReschedule(api, row);
    return null;
  },
};
