// Settings → Account Management → QuickBooks, connected: what the sync
// settings card offers must be what the server keeps.
//
// The server patches `company.quickbooks.settings` through
// `QuickbooksSettings::with` (app/DataMapper/QuickbooksSettings.php), which
// keeps the client / invoice / product / payment directions and the income
// account, and nothing else the user sends. `automatic_taxes` is mirrored from
// QuickBooks' own Automated Sales Tax preference on every connect and import
// (`QuickbooksService::companySync`), and React shows it read-only
// (QuickBooksDetails.tsx).

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/repositories/company_repository.dart';
import 'package:admin/data/services/companies_api.dart';
import 'package:admin/ui/core/widgets/searchable_dropdown_field.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/ui/features/settings/views/basic/account_management/quickbooks_screen.dart';

import '../../../../../../_localization_helper.dart';

class _StubCompanyRepo extends CompanyRepository {
  _StubCompanyRepo({
    required super.db,
    required super.api,
    required this.company,
  });

  final Company company;
  final saved = <Company>[];
  final _controller = StreamController<Company?>.broadcast();

  @override
  Stream<Company?> watchCompany(String companyId) {
    Future.microtask(() {
      if (!_controller.isClosed) _controller.add(company);
    });
    return _controller.stream;
  }

  @override
  Future<void> updateCompany({
    required Company draft,
    Map<String, dynamic>? extraOutboxPayload,
  }) async {
    saved.add(draft);
  }
}

class _FakeCompaniesApi implements CompaniesApi {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeAuth implements AuthRepository {
  _FakeAuth(this._session);
  final ValueNotifier<AuthSession?> _session;
  @override
  ValueListenable<AuthSession?> get session => _session;
  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeServices implements Services {
  _FakeServices({
    required this.auth,
    required this.company,
    required this.settingsLevel,
  });
  @override
  final AuthRepository auth;
  @override
  final CompanyRepository company;
  @override
  final SettingsLevelController settingsLevel;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

const _session = AuthSession(
  baseUrl: 'https://example.test',
  isHosted: false,
  accountId: 'acct',
  companies: [],
  currentCompanyId: 'co-A',
  plan: 'pro',
);

/// A connected company, as `CompanyTransformer::transformQuickbooks` sends it.
Company _connected({bool automaticTaxes = false}) => Company(
  id: 'co-A',
  quickbooks: {
    'realmID': '9130',
    'companyName': 'Acme QB',
    'baseURL': 'https://quickbooks.api.intuit.com',
    'requires_reconnect': false,
    'settings': {
      for (final e in const [
        'client',
        'vendor',
        'invoice',
        'sales',
        'quote',
        'purchase_order',
        'product',
        'payment',
        'expense',
        'expense_category',
      ])
        e: {'direction': 'none'},
      'income_account_map': [
        {'id': '79', 'name': 'Income', 'fully_qualified_name': 'Income'},
        {'id': '80', 'name': 'Services', 'fully_qualified_name': 'Services'},
      ],
      'tax_rate_map': <Object>[],
      'qb_income_account_id': '79',
      'automatic_taxes': automaticTaxes,
      'default_taxable_code': 'TAX',
      'default_exempt_code': 'NON',
    },
  },
);

void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  Future<_StubCompanyRepo> pumpScreen(
    WidgetTester tester,
    Company company,
  ) async {
    tester.view.physicalSize = const Size(900, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = _StubCompanyRepo(
      db: db,
      api: _FakeCompaniesApi(),
      company: company,
    );
    final services = _FakeServices(
      auth: _FakeAuth(ValueNotifier(_session)),
      company: repo,
      settingsLevel: SettingsLevelController(),
    );
    final router = GoRouter(
      initialLocation: '/settings/quickbooks',
      routes: [
        GoRoute(
          path: '/settings/quickbooks',
          builder: (_, _) => const QuickbooksScreen(),
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp.router(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        routerConfig: router,
        builder: (_, child) => MultiProvider(
          providers: [
            Provider<Services>.value(value: services),
            ChangeNotifierProvider<SettingsLevelController>.value(
              value: services.settingsLevel,
            ),
          ],
          child: child ?? const SizedBox.shrink(),
        ),
      ),
    );
    await tester.pump(); // drain the watchCompany microtask
    await tester.pumpAndSettle();
    return repo;
  }

  testWidgets('Automatic Taxes is shown read-only, never as a switch', (
    tester,
  ) async {
    await pumpScreen(tester, _connected(automaticTaxes: false));

    expect(find.text('Automatic Taxes'), findsOneWidget);
    expect(
      find.widgetWithText(SwitchListTile, 'Automatic Taxes'),
      findsNothing,
    );
    expect(find.widgetWithText(ListTile, 'Automatic Taxes'), findsOneWidget);
    expect(
      find.descendant(
        of: find.widgetWithText(ListTile, 'Automatic Taxes'),
        matching: find.text('No'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a save sends the server\'s Automatic Taxes back unchanged', (
    tester,
  ) async {
    final repo = await pumpScreen(tester, _connected(automaticTaxes: true));
    expect(
      find.descendant(
        of: find.widgetWithText(ListTile, 'Automatic Taxes'),
        matching: find.text('Yes'),
      ),
      findsOneWidget,
    );

    // Change a direction the server keeps, so Save is enabled.
    await tester.tap(find.text('Client').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(RadioListTile<String>, 'Push'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    expect(repo.saved, hasLength(1));
    final settings = repo.saved.single.quickbooks!['settings'] as Map;
    expect(settings['automatic_taxes'], isTrue);
    expect((settings['client'] as Map)['direction'], 'push');
  });

  testWidgets('offers only the four sync directions the server keeps', (
    tester,
  ) async {
    await pumpScreen(tester, _connected());

    for (final kept in const ['Client', 'Invoice', 'Product', 'Payment']) {
      expect(find.text(kept), findsOneWidget, reason: kept);
    }
    // `QuickbooksSettings::with` drops every other direction it is sent.
    for (final dropped in const [
      'Vendor',
      'Quote',
      'Sales',
      'Purchase Order',
      'Expense',
      'Expense Category',
    ]) {
      expect(find.text(dropped), findsNothing, reason: dropped);
    }
  });

  testWidgets('offers no tax code fields, which the server sets itself', (
    tester,
  ) async {
    final repo = await pumpScreen(tester, _connected());

    expect(find.text('Default taxable code'), findsNothing);
    expect(find.text('Default exempt code'), findsNothing);

    await tester.tap(find.text('Invoice').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(RadioListTile<String>, 'Pull'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    final settings = repo.saved.single.quickbooks!['settings'] as Map;
    expect((settings['invoice'] as Map)['direction'], 'pull');
    expect(settings['default_taxable_code'], 'TAX');
    expect(settings['default_exempt_code'], 'NON');
    expect(settings['qb_income_account_id'], '79');
  });

  testWidgets('the income account offers no blank the server cannot save', (
    tester,
  ) async {
    await pumpScreen(tester, _connected());

    final dynamic picker = tester.widget(
      find.byWidgetPredicate((w) => w is SearchableDropdownField),
    );
    // `with` keeps the stored account when sent none, so a "Default" pick
    // saved and changed nothing.
    expect(picker.clearable, isFalse);
    expect(
      [for (final dynamic a in picker.items as List) a.name],
      ['Income', 'Services'],
    );
    expect((picker.initialValue as dynamic).name, 'Income');
  });
}
