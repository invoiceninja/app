import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/api/group_setting_api_model.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/ui/features/clients/view_models/client_edit_view_model.dart'
    show emptyClient;
import 'package:admin/ui/features/projects/view_models/project_edit_view_model.dart';
import 'package:admin/ui/features/projects/widgets/project_task_rate_seed.dart';

import '../shell/_shell_test_helpers.dart';

/// The rate a new project takes from the client just picked for it.
void main() {
  testWidgets('its own, else its group\'s, and 0 takes the company\'s off', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final fixture = await buildFixture(
        companies: [const FakeCompany(id: 'co1', name: 'Co')],
        closeStreamsSynchronously: true,
      );
      addTearDown(() => tester.runAsync(fixture.dispose));
      final services = fixture.services;
      for (final (id, rate) in [('paid', 60), ('free', 0), ('none', null)]) {
        await services.groupSettings.applyUpdateResponse(
          companyId: 'co1',
          serverResponse: GroupSettingApi(
            id: id,
            name: id,
            settings: {'default_task_rate': rate},
            updatedAt: 1700000000,
          ),
        );
      }

      // What the form holds after the company's 100 was put in and a client
      // was picked.
      Future<Decimal> seeded({
        Object? rate,
        String group = '',
        bool edited = false,
      }) async {
        final vm = ProjectEditViewModel(
          repo: services.projects,
          companyId: 'co1',
          nameRequiredMessage: '',
          clientRequiredMessage: '',
        )..seedDefaultTaskRate(Decimal.fromInt(100));
        final Client client = emptyClient().copyWith(
          id: 'c1',
          groupSettingsId: group,
          settings: {'default_task_rate': rate},
        );
        vm.setClientId('c1');
        await seedClientTaskRate(
          services,
          'co1',
          vm,
          client,
          rateEdited: () => edited,
        );
        final result = vm.draft.taskRate;
        vm.dispose();
        return result;
      }

      expect(await seeded(rate: 80, group: 'paid'), Decimal.fromInt(80));
      expect(await seeded(group: 'paid'), Decimal.fromInt(60));
      expect(await seeded(rate: 0, group: 'paid'), Decimal.zero);
      expect(await seeded(group: 'free'), Decimal.zero);
      expect(await seeded(group: 'none'), Decimal.fromInt(100));
      expect(await seeded(), Decimal.fromInt(100));
      expect(await seeded(rate: 80, edited: true), Decimal.fromInt(100));
    });
  });
}
