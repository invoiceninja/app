import 'dart:async';

import 'package:admin/data/repositories/settings_repository.dart';
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart';

/// The settings cascade's `default_task_description` (Settings → Task
/// Settings, overridable per group and client), read leniently: the settings
/// blob is raw JSON. Absent means no default.
String defaultTaskDescriptionSetting(Map<String, dynamic> settings) =>
    switch (settings['default_task_description']) {
      null => '',
      final String v => v,
      final Object v => '$v',
    };

/// Seed a new task's description from the settings cascade's
/// `default_task_description`: the client's (client → group → company) once
/// the task has a client, the company's before.
///
/// The server stores the setting and nothing else — a task created without a
/// description stays blank — so the app fills it on the create form, where
/// the user sees it and can change it before saving.
///
/// The synchronous [SettingsRepository.resolvedIfReady] answer seeds the
/// first frame; the awaited `resolved()` — always run — then corrects it. Both
/// go through [TaskEditViewModel.seedDefaultDescription], so neither lands on
/// an edit form, mid-save, after a save or a discard, or over a description
/// the user typed or the draft arrived with; and neither makes an untouched
/// form dirty. A clone is not seeded at all — the edit screen never calls
/// this for one, since a copy keeps its source's description, blank or not.
///
/// The task re-resolves when its client changes (picked, seeded from a
/// project, cleared), so the new client's default replaces the old one's
/// while the user has not edited it. A request token drops a late answer for
/// a client the user has already moved away from.
void seedTaskCreateDefaults({
  required SettingsRepository settings,
  required String companyId,
  required TaskEditViewModel vm,
}) {
  // A draft that arrived with its own description keeps it for good.
  if (!vm.canSeedDescription) return;
  var token = 0;

  void resolve() {
    final clientId = vm.draft.clientId.isEmpty ? null : vm.draft.clientId;
    final companyLevel = clientId == null;
    final request = ++token;
    final guess = settings.resolvedIfReady(
      companyId: companyId,
      clientId: clientId,
    );
    if (guess != null) {
      vm.seedDefaultDescription(
        defaultTaskDescriptionSetting(guess),
        companyLevel: companyLevel,
      );
    }
    unawaited(
      settings
          .resolved(companyId: companyId, clientId: clientId)
          .then((resolved) {
            if (request != token || vm.isDisposed) return;
            vm.seedDefaultDescription(
              defaultTaskDescriptionSetting(resolved),
              companyLevel: companyLevel,
            );
          })
          .catchError((Object _) {}),
    );
  }

  resolve();
  var lastClientId = vm.draft.clientId;
  vm.addListener(() {
    final clientId = vm.draft.clientId;
    if (clientId == lastClientId) return;
    lastClientId = clientId;
    // Whatever was asked for the previous client is stale now.
    token++;
    if (vm.isDisposed || !vm.canSeedDescription) return;
    resolve();
  });
}
