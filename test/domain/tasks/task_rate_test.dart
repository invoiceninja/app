import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/company_settings_api_model.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/group_setting.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/domain/tasks/task_rate.dart';

void main() {
  final epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

  Task taskWithRate(Decimal rate) => Task(
    id: 't',
    number: '',
    description: '',
    rate: rate,
    invoiceId: '',
    clientId: '',
    projectId: '',
    statusId: '',
    statusOrder: 0,
    assignedUserId: '',
    timeLog: const <TimeEntry>[],
    customValue1: '',
    customValue2: '',
    customValue3: '',
    customValue4: '',
    updatedAt: epoch,
    createdAt: epoch,
    archivedAt: null,
    isDeleted: false,
  );

  Company companyWithRate(double? rate) => Company(
    id: 'co',
    settings: CompanySettingsApi(defaultTaskRate: rate),
  );

  test('explicit task rate wins over the company default', () {
    expect(
      resolveTaskRate(
        task: taskWithRate(Decimal.fromInt(50)),
        company: companyWithRate(100),
      ),
      Decimal.fromInt(50),
    );
  });

  test('rate 0 falls back to company default_task_rate (the A2 bug)', () {
    expect(
      resolveTaskRate(
        task: taskWithRate(Decimal.zero),
        company: companyWithRate(100),
      ),
      Decimal.fromInt(100),
    );
  });

  group('a client or a group whose rate is 0 is not charged', () {
    final company = companyWithRate(100);
    GroupSetting groupWith(Object? rate) => GroupSetting(
      id: 'g',
      name: 'Friends',
      customValue1: '',
      customValue2: '',
      customValue3: '',
      customValue4: '',
      updatedAt: epoch,
      createdAt: epoch,
      archivedAt: null,
      isDeleted: false,
      settings: {'default_task_rate': rate},
    );
    ({Decimal rate, TaskRateSource source}) resolve({
      Object? client,
      Object? group,
      int task = 0,
    }) => resolveTaskRateWithSource(
      task: taskWithRate(Decimal.fromInt(task)),
      client: Client.fromApi(
        ClientApi(id: 'c', settings: {'default_task_rate': client}),
      ),
      group: groupWith(group),
      company: company,
    );

    test('0 stops the cascade, as a number or as text', () {
      for (final zero in [0, 0.0, '0', '0.00']) {
        expect(resolve(client: zero, group: 60), (
          rate: Decimal.zero,
          source: TaskRateSource.client,
        ));
        expect(resolve(group: zero), (
          rate: Decimal.zero,
          source: TaskRateSource.group,
        ));
      }
    });

    test('a client with a rate in a group with none is charged', () {
      expect(resolve(client: 50, group: 0).rate, Decimal.fromInt(50));
    });

    test('missing and blank still inherit, and so does what is no rate', () {
      for (final unset in [null, '', 'x', -5]) {
        expect(resolve(client: unset, group: unset), (
          rate: Decimal.fromInt(100),
          source: TaskRateSource.company,
        ));
      }
    });

    test('the task\'s own rate still wins', () {
      expect(resolve(client: 0, task: 40).rate, Decimal.fromInt(40));
    });
  });

  test('rate 0 with no inherited default stays 0', () {
    expect(resolveTaskRate(task: taskWithRate(Decimal.zero)), Decimal.zero);
    expect(
      resolveTaskRate(
        task: taskWithRate(Decimal.zero),
        company: companyWithRate(null),
      ),
      Decimal.zero,
    );
    expect(
      resolveTaskRate(
        task: taskWithRate(Decimal.zero),
        company: companyWithRate(0),
      ),
      Decimal.zero,
    );
  });
}
