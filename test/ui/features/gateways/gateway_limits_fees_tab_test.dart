import 'dart:async';

import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/company_gateway.dart';
import 'package:admin/data/repositories/company_gateway_repository.dart';
import 'package:admin/data/repositories/company_repository.dart';
import 'package:admin/data/repositories/statics_repository.dart';
import 'package:admin/data/services/statics_service.dart';
import 'package:admin/domain/gateway_constants.dart';
import 'package:admin/ui/features/gateways/view_models/company_gateway_edit_view_model.dart';
import 'package:admin/ui/features/gateways/widgets/edit/gateway_limits_fees_tab.dart';
import 'package:admin/utils/formatting.dart';

import '../../../_localization_helper.dart';

/// The tab reads statics, the company (for its tax slots and decimal comma)
/// and the formatter; everything else throws.
class _FakeServices implements Services {
  _FakeServices(this.statics);
  @override
  final StaticsRepository statics;
  @override
  final CompanyRepository company = _FakeCompanyRepo();
  @override
  Formatter? formatterIfReady(String companyId) => null;
  @override
  Future<Formatter> formatterFor(String companyId) =>
      Completer<Formatter>().future;
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeCompanyRepo implements CompanyRepository {
  @override
  Stream<Company?> watchCompany(String companyId) => Stream.value(null);
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeStaticsService implements StaticsService {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeGatewayRepo implements CompanyGatewayRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

void main() {
  late AppDatabase db;
  late StaticsRepository statics;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    statics = StaticsRepository(db: db, service: _FakeStaticsService());
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> pump(
    WidgetTester tester,
    String typeId, {
    FeesAndLimits fees = const FeesAndLimits(isEnabled: true),
  }) async {
    final vm = CompanyGatewayEditViewModel(
      repo: _FakeGatewayRepo(),
      companyId: 'co-1',
      existing: CompanyGateway(
        id: 'g1',
        gatewayKey: 'k_test',
        feesAndLimits: {typeId: fees},
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Provider<Services>.value(
          value: _FakeServices(statics),
          child: Scaffold(body: GatewayLimitsFeesTab(vm: vm)),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('a card type has its limits and its fees', (tester) async {
    await pump(tester, '1');
    expect(tester.takeException(), isNull);
    expect(find.text('Limits'), findsOneWidget);
    expect(find.text('Fees'), findsOneWidget);
  });

  group('the fee preview matches what the server charges', () {
    testWidgets('a Fee Amount alone is the fee', (tester) async {
      await pump(
        tester,
        '1',
        fees: const FeesAndLimits(isEnabled: true, feeAmount: 2),
      );
      expect(
        find.text(r'On a $100 payment: total $102.00, fee $2.00'),
        findsOneWidget,
      );
    });

    testWidgets('Adjust Fee Percent with no percent charges nothing '
        '(calcGatewayFee only grosses up a percent)', (tester) async {
      await pump(
        tester,
        '1',
        fees: const FeesAndLimits(
          isEnabled: true,
          feeAmount: 2,
          adjustFeePercent: true,
        ),
      );
      expect(
        find.text(r'On a $100 payment: total $100.00, fee $0.00'),
        findsOneWidget,
      );
    });
  });

  testWidgets('Card present has limits but no fees: the server charges '
      'exactly the amount asked for (invoiceninja/invoiceninja#13435)', (
    tester,
  ) async {
    await pump(tester, kGatewayTypeCardPresent);
    expect(tester.takeException(), isNull);
    expect(find.text('Limits'), findsOneWidget);
    expect(find.text('Fees'), findsNothing);
    expect(find.text('Adjust Fee Percent'), findsNothing);
  });
}
