import 'package:logging/logging.dart';

import 'package:admin/data/db/open_failure.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/prefs/device_pref.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/domain/tasks/timesheet_learning.dart';

final _log = Logger('LocalDataDisposer');

/// What ending a session does with this device's copy of the user's data.
/// `AuthRepository.logout` takes it as a REQUIRED argument: the old
/// `preserveLocalData = false` default meant a caller that never thought
/// about it destroyed every company's unsynced work.
enum LocalDataPolicy {
  /// Keep the database, the outbox and the on-disk tokens, and set the
  /// re-lock gate so the next `restore()` demands re-auth: an involuntary end
  /// — a 401, an idle timeout with unsynced work.
  keep,

  /// [keep] without the re-lock gate — for an end where nothing was unlocked
  /// (`restore()`'s own bounce, a Danger Zone fallback).
  keepUnlocked,

  /// Wipe everything. Only once the user has been shown the unsynced work
  /// this destroys (`confirmPendingOutboxIfAny(checkAllCompanies: true)`), or
  /// when there is none.
  destroy,
}

/// Why local data is being destroyed — logged with every wipe, so the
/// diagnostics log names the cause next to what went with it.
enum DisposalReason {
  /// A session ended with [LocalDataPolicy.destroy].
  sessionEnded,

  /// A different user, account or server is signing in on this device. The
  /// outgoing identity's rows could never be sent under the new token, and
  /// leaving them would show one user's data to another
  /// (`AuthRepository._wipeIfIdentityChanged`).
  identityChanged,

  /// The company was purged or deleted on the server, so its local rows —
  /// unsynced changes included — describe nothing (the Danger Zone).
  companyGoneOnServer,
}

/// The one owner of destroying local data: the whole database, or one
/// company's rows. The store is the only home of the user's unsynced work
/// (the outbox, `id_remap`, dirty and `tmp_` rows), so every wipe goes through
/// here, says why, and logs what it takes with it.
/// `test/lint/local_data_disposal_test.dart` fails the build on a wipe — or a
/// destructive outbox delete — anywhere this file and the sync engine don't
/// own.
class LocalDataDisposer {
  /// [prefs] is the in-memory mirror of `device_prefs`; without it (tests of
  /// the wipe alone) only the rows are forgotten.
  ///
  /// [onWipeAll] removes what the account keeps beside the database: the
  /// copies of files shared into the app (`SharedIntakeFiles.purgeAll`), which
  /// are receipts and invoices of the user being wiped. Not a database wipe,
  /// so `local_data_disposal_test` has nothing to say about it.
  ///
  /// [onWipeCompany] does the same for one company's rows: its records leave
  /// the device's search index (docs/system-search.md).
  LocalDataDisposer(
    this._db, {
    DevicePrefsStore? prefs,
    Future<void> Function()? onWipeAll,
    Future<void> Function(String companyId)? onWipeCompany,
  }) : _prefs = prefs,
       _onWipeAll = onWipeAll,
       _onWipeCompany = onWipeCompany;

  final AppDatabase _db;
  final DevicePrefsStore? _prefs;
  final Future<void> Function()? _onWipeAll;
  final Future<void> Function(String companyId)? _onWipeCompany;

  /// Everything but the device's own preferences: `AppDatabase.wipe` keeps
  /// the device keys (theme, language, …) and forgets the account ones, and
  /// the store follows — so every preference controller is back on its
  /// default the moment the data it described is gone.
  ///
  /// [keepPrefsFor] names the identity being signed out: its account
  /// preferences are put aside first, for that same user's return
  /// ([restorePrefsFor], invoiceninja/app#209).
  Future<void> wipeAll(DisposalReason reason, {String? keepPrefsFor}) async {
    await _logWhatGoes(reason);
    if (keepPrefsFor != null) {
      try {
        await _prefs?.keepForReturningUser(keepPrefsFor);
      } catch (e, st) {
        // Never in the way of the wipe.
        _log.warning(
          'wipeAll: keeping preferences aside failed',
          dbErrorText(e),
          st,
        );
      }
    }
    await _db.wipe();
    _prefs?.forgetWiped();
    // After the rows: a file an outbox row still pointed at is only safe to
    // delete once that row is gone. Best-effort — files must never fail the
    // wipe that the user asked for.
    try {
      await _onWipeAll?.call();
    } catch (e, st) {
      _log.warning('wipeAll: removing shared files failed', e, st);
    }
  }

  /// Hand back the account preferences [wipeAll] put aside for [identity] —
  /// called when that identity signs in (`AuthRepository`).
  Future<void> restorePrefsFor(String identity) async =>
      _prefs?.restoreForReturningUser(identity);

  /// Drop what [wipeAll] kept aside for [identity] — a stale copy, when that
  /// identity signed in with its data kept.
  Future<void> forgetKeptPrefsFor(String identity) async =>
      _prefs?.forgetKeptFor(identity);

  Future<void> wipeCompany(String companyId, DisposalReason reason) async {
    await _logWhatGoes(reason, companyId: companyId);
    await _db.wipeForCompany(companyId);
    // Best-effort, as for a whole wipe: never fails the wipe.
    try {
      await _onWipeCompany?.call(companyId);
    } catch (e, st) {
      _log.warning('wipeCompany: removing what it kept outside failed', e, st);
    }
  }

  /// Automatic timesheets' "Delete everything recorded": every row of the
  /// activity record and every review, in every company, and the learned
  /// choices in [learning] (its owner, `Services.autoTimesheetsLearning`),
  /// which hold title keys and meeting series taken from that record: this
  /// user's, and those kept for every signed-out one's return, since the
  /// dialog says everything recorded on this computer. Each user's own rules
  /// stay: they wrote them (docs/automatic-timesheets.md).
  /// Never unsynced work, so there is nothing to count first. How many rows
  /// went.
  Future<int> forgetRecordedActivity({DevicePref<String>? learning}) async {
    final n = await _db.activityRecordsDao.deleteAllActivity();
    if (learning != null) {
      await learning.set(
        TimesheetLearningStore.decode(learning.value).withoutLearned().encode(),
      );
    }
    await _prefs?.editKept(DevicePrefKeys.autoTimesheetsLearning, (raw) {
      final rules = TimesheetLearningStore.decode(raw).withoutLearned();
      return rules.byCompany.isEmpty ? null : rules.encode();
    });
    _log.info('Deleted everything recorded for automatic timesheets: $n rows');
    return n;
  }

  /// Automatic timesheets' Never recorded gained [appId]: everything
  /// already recorded of it goes, in every company ("not even the name is
  /// kept"), with the choices learned from it in [learning]. Never unsynced
  /// work. How many rows went.
  Future<int> forgetRecordedApp(
    String appId, {
    DevicePref<String>? learning,
  }) async {
    final n = await _db.activityRecordsDao.deleteAllOfApp(appId);
    if (learning != null && learning.value.isNotEmpty) {
      await learning.set(
        TimesheetLearningStore.decode(
          learning.value,
        ).withoutApp(appId).encode(),
      );
    }
    _log.info('Deleted what automatic timesheets recorded of an app: $n rows');
    return n;
  }

  /// WARNING, so it reaches the diagnostics log: a wipe that took unsynced
  /// work is the first thing to look for when a user says their changes
  /// vanished. Best-effort — counting must never block the wipe.
  Future<void> _logWhatGoes(DisposalReason reason, {String? companyId}) async {
    try {
      final rows = await _db.select(_db.outbox).get();
      final byState = <String, int>{};
      for (final row in rows) {
        if (companyId != null && row.companyId != companyId) continue;
        byState[row.state] = (byState[row.state] ?? 0) + 1;
      }
      _log.warning(
        'Wiping local data (${reason.name})'
        '${companyId == null ? '' : ' for company $companyId'}; '
        'unsynced outbox rows going with it: '
        '${byState.isEmpty ? 'none' : byState}',
      );
    } catch (e) {
      _log.warning(
        'Wiping local data (${reason.name}); counting failed: ${dbErrorText(e)}',
      );
    }
  }
}
