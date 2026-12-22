import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/domain/tasks/task_rounding.dart';

/// [taskRoundUpSeconds] for a task of [clientId], read from the rows the app
/// already holds — the client, its group, the company — so it makes no
/// request. A row not loaded yet is skipped, so a client or group override
/// the app has not seen falls back to the next level down; the server reads
/// the real rows. That errs safe: a missed interval only leaves a Start in
/// the tail blocked, as before. Never throws: 1 (no rounding) on failure.
Future<int> lookupTaskRoundUpSeconds(
  Services services, {
  required String companyId,
  required String clientId,
}) async {
  final r = await lookupLocalTaskRounding(
    services,
    companyId: companyId,
    clientId: clientId,
  );
  return r.up ? r.seconds : 1;
}

/// How the server rounds the time of a task of [clientId], as far as the rows
/// on this device say: no request, a missing row skipped as in
/// [lookupTaskRoundUpSeconds], no rounding on failure.
Future<TaskRounding> lookupLocalTaskRounding(
  Services services, {
  required String companyId,
  required String clientId,
}) async {
  try {
    final company = await services.company.get(companyId);
    final client = clientId.isEmpty
        ? null
        : await services.clients
              .watch(companyId: companyId, id: clientId)
              .first;
    final groupId = client?.groupSettingsId ?? '';
    final group = groupId.isEmpty
        ? null
        : await services.groupSettings
              .watchByRealId(companyId: companyId, id: groupId)
              .first;
    return taskRounding(client: client, group: group, company: company);
  } catch (_) {
    return TaskRounding.none;
  }
}

/// How the server rounds the time of a task of [clientId], or null when that
/// can't be told: the client isn't on this device and couldn't be fetched, or
/// its group is missing. Unlike [lookupTaskRoundUpSeconds] it never falls back
/// to the company, for a caller that must not guess (Time check's fixes).
Future<TaskRounding?> lookupTaskRounding(
  Services services, {
  required String companyId,
  required String clientId,
}) async {
  try {
    final company = await services.company.get(companyId);
    if (company == null) return null;
    if (clientId.isEmpty) return taskRounding(company: company);
    Future<Client?> read() =>
        services.clients.watch(companyId: companyId, id: clientId).first;
    var client = await read();
    if (client == null) {
      await services.clients.ensureLoaded(companyId: companyId, id: clientId);
      client = await read();
    }
    if (client == null) return null;
    final groupId = client.groupSettingsId;
    final group = groupId.isEmpty
        ? null
        : await services.groupSettings
              .watchByRealId(companyId: companyId, id: groupId)
              .first;
    if (groupId.isNotEmpty && group == null) return null;
    return taskRounding(client: client, group: group, company: company);
  } catch (_) {
    return null;
  }
}
