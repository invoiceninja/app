// A client's or group's gateway order is a whitelist: the reorder screen shows
// and saves only the gateways it names, so a drag can't turn back on a
// gateway taken away from that client (`PaymentMethod::getGateways`).

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/company_gateway.dart';
import 'package:admin/data/models/domain/group_setting.dart';
import 'package:admin/data/models/value/gateway.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/repositories/company_gateway_repository.dart';
import 'package:admin/data/repositories/company_repository.dart';
import 'package:admin/data/repositories/group_setting_repository.dart';
import 'package:admin/data/repositories/statics_repository.dart';
import 'package:admin/domain/entity_state.dart';
import 'package:admin/ui/features/gateways/views/gateway_reorder_screen.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';

import '../../../_localization_helper.dart';

class _FakeAuth implements AuthRepository {
  final ValueNotifier<AuthSession?> _session = ValueNotifier(
    const AuthSession(
      baseUrl: 'https://test',
      isHosted: false,
      accountId: 'a',
      currentCompanyId: 'co',
      companies: [
        AuthCompany(
          id: 'co',
          name: 'Co',
          displayName: 'Co',
          permissions: '',
          isAdmin: true,
          isOwner: true,
        ),
      ],
    ),
  );
  @override
  ValueListenable<AuthSession?> get session => _session;
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeGateways implements CompanyGatewayRepository {
  _FakeGateways(this.rows);
  final List<CompanyGateway> rows;
  @override
  Stream<List<CompanyGateway>> watchPage({
    required String companyId,
    int loadedPages = 1,
    String? search,
    Set<EntityState> states = const {EntityState.active},
    String sortField = '',
    bool sortAscending = false,
  }) => Stream.value(rows);
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeCompany implements CompanyRepository {
  @override
  Stream<Company?> watchCompany(String companyId) => Stream.value(null);
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeGroups implements GroupSettingRepository {
  _FakeGroups(this.group);
  final GroupSetting group;
  @override
  Stream<GroupSetting?> watchByRealId({
    required String companyId,
    required String id,
  }) => Stream.value(group);
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeStatics implements StaticsRepository {
  @override
  Gateway? gateway(String id) => null;
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeServices implements Services {
  _FakeServices({required this.companyGateways, required this.groupSettings});
  @override
  final AuthRepository auth = _FakeAuth();
  @override
  final CompanyRepository company = _FakeCompany();
  @override
  final StaticsRepository statics = _FakeStatics();
  @override
  final CompanyGatewayRepository companyGateways;
  @override
  final GroupSettingRepository groupSettings;
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

GroupSetting _group(String? csv) => GroupSetting(
  id: 'grp',
  name: 'VIP',
  customValue1: '',
  customValue2: '',
  customValue3: '',
  customValue4: '',
  updatedAt: DateTime.utc(2026),
  createdAt: DateTime.utc(2026),
  archivedAt: null,
  isDeleted: false,
  settings: csv == null ? null : {'company_gateway_ids': csv},
);

void main() {
  const stripe = CompanyGateway(id: 'gs', gatewayKey: 'k1', label: 'Stripe');
  const paypal = CompanyGateway(id: 'gp', gatewayKey: 'k2', label: 'PayPal');
  const square = CompanyGateway(id: 'gq', gatewayKey: 'k3', label: 'Square');

  Future<void> pump(WidgetTester tester, String? csv) async {
    final services = _FakeServices(
      companyGateways: _FakeGateways(const [stripe, paypal, square]),
      groupSettings: _FakeGroups(_group(csv)),
    );
    final scope = SettingsLevelController()
      ..setLevel(SettingsLevel.group, targetId: 'grp', targetName: 'VIP');
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<Services>.value(value: services),
          ChangeNotifierProvider<SettingsLevelController>.value(value: scope),
        ],
        child: MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: const GatewayReorderScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('a group that names two gateways shows those two, in its '
      'order, not the one taken away from it', (tester) async {
    await pump(tester, 'gp,gs');
    expect(tester.takeException(), isNull);
    expect(find.text('PayPal'), findsOneWidget);
    expect(find.text('Stripe'), findsOneWidget);
    expect(find.text('Square'), findsNothing);
    expect(
      tester.getTopLeft(find.text('PayPal')).dy,
      lessThan(tester.getTopLeft(find.text('Stripe')).dy),
    );
  });

  testWidgets("'0' (every gateway turned off) shows none", (tester) async {
    await pump(tester, '0');
    expect(tester.takeException(), isNull);
    expect(find.text('PayPal'), findsNothing);
    expect(find.text('Stripe'), findsNothing);
    expect(find.text('Square'), findsNothing);
    // The company has gateways; this group offers none of them. "No
    // gateways yet" would send the user off to add one.
    expect(find.text('No gateways yet'), findsNothing);
    expect(find.text('No gateways are offered here'), findsOneWidget);
    expect(
      find.text(
        "Clients here can't pay online. Reset to default to offer the "
        'inherited gateways again.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('with no order set anywhere, every gateway', (tester) async {
    await pump(tester, null);
    expect(tester.takeException(), isNull);
    expect(find.text('PayPal'), findsOneWidget);
    expect(find.text('Stripe'), findsOneWidget);
    expect(find.text('Square'), findsOneWidget);
  });
}
