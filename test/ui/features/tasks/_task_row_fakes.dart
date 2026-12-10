import 'package:decimal/decimal.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/task_status.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/domain/user.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/repositories/client_repository.dart';
import 'package:admin/data/repositories/ensure_loaded_outcome.dart';
import 'package:admin/data/repositories/task_status_repository.dart';
import 'package:admin/data/repositories/user_repository.dart';

import '../../../_localization_helper.dart';

/// A `Services` for pumping a narrow task row with everything its second line
/// resolves — status, client and assignee — answered from maps, so nothing
/// waits on a Drift watch stream (which wedges a widget test).

class _Statuses implements TaskStatusRepository {
  _Statuses(this.byId);
  final Map<String, TaskStatus> byId;
  @override
  Stream<TaskStatus?> watch({required String companyId, required String id}) =>
      Stream<TaskStatus?>.value(byId[id]);
  @override
  TaskStatus? peek({required String companyId, required String id}) => byId[id];
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Clients implements ClientRepository {
  _Clients(this.byId);
  final Map<String, Client> byId;
  @override
  Stream<Client?> watch({required String companyId, required String id}) =>
      Stream<Client?>.value(byId[id]);
  @override
  Client? peek({required String companyId, required String id}) => byId[id];
  @override
  Future<EnsureLoadedOutcome> ensureLoaded({
    required String companyId,
    required String id,
  }) async => EnsureLoadedOutcome.cached;
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Users implements UserRepository {
  _Users(this.byId);
  final Map<String, User> byId;
  @override
  Stream<User?> watch({required String companyId, required String id}) =>
      Stream<User?>.value(byId[id]);
  @override
  User? peek({required String companyId, required String id}) => byId[id];
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Auth implements AuthRepository {
  _Auth(this.session);
  @override
  final ValueListenable<AuthSession?> session;
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class TaskRowFakeServices implements Services {
  TaskRowFakeServices({
    required this.auth,
    required this.taskStatuses,
    required this.clients,
    required this.user,
  });
  @override
  final AuthRepository auth;
  @override
  final TaskStatusRepository taskStatuses;
  @override
  final ClientRepository clients;
  @override
  final UserRepository user;
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final _epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

TaskStatus _status(String id, String name, String color) => TaskStatus(
  id: id,
  name: name,
  color: color,
  statusOrder: 1,
  updatedAt: _epoch,
  createdAt: _epoch,
  archivedAt: null,
  isDeleted: false,
);

Client _client(String id, String name) => Client.fromApi(
  ClientApi(id: id, name: name, displayName: name, updatedAt: 1),
);

/// Services whose company `co1` lets the user time every task, with the
/// server's four default statuses, three clients and two users.
TaskRowFakeServices taskRowFakeServices() {
  final session = ValueNotifier<AuthSession?>(
    const AuthSession(
      baseUrl: '',
      isHosted: false,
      accountId: 'acct1',
      companies: [
        AuthCompany(
          id: 'co1',
          name: 'Co',
          displayName: 'Co',
          permissions: '',
          isAdmin: true,
          isOwner: true,
          enabledModules: 32767,
        ),
      ],
      currentCompanyId: 'co1',
    ),
  );
  return TaskRowFakeServices(
    auth: _Auth(session),
    taskStatuses: _Statuses({
      's_backlog': _status('s_backlog', 'Backlog', '#fff'),
      's_ready': _status('s_ready', 'Ready to do', '#fff'),
      's_progress': _status('s_progress', 'In progress', '#fff'),
      's_done': _status('s_done', 'Done', '#fff'),
    }),
    clients: _Clients({
      'c_george': _client('c_george', 'George Harrison'),
      'c_john': _client('c_john', 'John Lennon'),
      'c_long': _client(
        'c_long',
        'Featherstonehaugh, Cholmondeley & Marjoribanks Ltd',
      ),
    }),
    user: _Users({
      'u1': const User().copyWith(
        id: 'u1',
        firstName: 'Ada',
        lastName: 'Lovelace',
      ),
    }),
  );
}

/// A task for a narrow-row test. [log] defaults to one stopped hour.
Task taskRowTask({
  String id = 't1',
  String number = '0022',
  String description = '',
  String statusId = '',
  String clientId = '',
  String assignedUserId = '',
  String invoiceId = '',
  List<TimeEntry>? log,
}) => Task(
  id: id,
  number: number,
  description: description,
  rate: Decimal.zero,
  invoiceId: invoiceId,
  clientId: clientId,
  projectId: '',
  statusId: statusId,
  statusOrder: 0,
  assignedUserId: assignedUserId,
  timeLog:
      log ??
      [
        TimeEntry(
          start: DateTime.utc(2026, 1, 1, 9),
          stop: DateTime.utc(2026, 1, 1, 10),
        ),
      ],
  customValue1: '',
  customValue2: '',
  customValue3: '',
  customValue4: '',
  updatedAt: _epoch,
  createdAt: _epoch,
  archivedAt: null,
  isDeleted: false,
);

/// [child] in a `MaterialApp` over [services], themed [theme], laid out
/// [textDirection].
Widget taskRowHost(
  Services services,
  Widget child, {
  InTheme theme = InTheme.light,
  TextDirection textDirection = TextDirection.ltr,
  double textScale = 1,
}) => Provider<Services>.value(
  value: services,
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: buildInTheme(theme),
    localizationsDelegates: kTestLocalizationsDelegates,
    supportedLocales: kTestSupportedLocales,
    home: Directionality(
      textDirection: textDirection,
      child: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: Scaffold(body: child),
        ),
      ),
    ),
  ),
);
