import 'package:decimal/decimal.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/group_setting_api_model.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/group_setting.dart';
import 'package:admin/data/models/value/country.dart';
import 'package:admin/data/models/value/currency.dart';
import 'package:admin/data/models/value/language.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/repositories/group_setting_repository.dart';
import 'package:admin/data/repositories/statics_repository.dart';
import 'package:admin/domain/columns/client_columns.dart';
import 'package:admin/ui/core/widgets/cell_copy_hover.dart';

import '../../_localization_helper.dart';

/// The Clients list's settings-like columns (invoiceninja/app#254): Country,
/// Currency, Language, Group and Classification. Each shows a name resolved
/// locally — the static catalog, the `group_settings` table, a translation —
/// never the id behind it, and a dash for an id nothing resolves.
class _FakeStatics implements StaticsRepository {
  @override
  final Map<String, Country> countries = const {
    '124': Country(
      id: '124',
      name: 'Canada',
      iso2: 'CA',
      iso3: 'CAN',
      swapCurrencySymbol: false,
      thousandSeparator: ',',
      decimalSeparator: '.',
      swapPostalCode: false,
    ),
  };

  @override
  final Map<String, Currency> currencies = {
    '1': Currency(
      id: '1',
      name: 'US Dollar',
      code: 'USD',
      symbol: r'$',
      precision: 2,
      thousandSeparator: ',',
      decimalSeparator: '.',
      swapCurrencySymbol: false,
      exchangeRate: Decimal.one,
    ),
  };

  @override
  final Map<String, Language> languages = const {
    '2': Language(id: '2', name: 'Italian', locale: 'it'),
  };

  @override
  Country? country(String id) => countries[id];
  @override
  Currency? currency(String id) => currencies[id];
  @override
  Language? language(String id) => languages[id];

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeGroups implements GroupSettingRepository {
  final byId = <String, GroupSetting>{
    'g1': GroupSetting.fromApi(const GroupSettingApi(id: 'g1', name: 'Retail')),
  };

  @override
  Stream<GroupSetting?> watch({
    required String companyId,
    required String id,
  }) => Stream<GroupSetting?>.value(byId[id]);

  // Cold peek cache: keeps the tests on the watch path.
  @override
  GroupSetting? peek({required String companyId, required String id}) => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeAuth implements AuthRepository {
  _FakeAuth({required bool isAdmin})
    : session = ValueNotifier<AuthSession?>(
        AuthSession(
          baseUrl: '',
          isHosted: false,
          accountId: '',
          currentCompanyId: 'co',
          companies: [
            AuthCompany(
              id: 'co',
              name: 'Co',
              displayName: 'Co',
              permissions: '',
              isAdmin: isAdmin,
              isOwner: false,
            ),
          ],
        ),
      );

  @override
  final ValueListenable<AuthSession?> session;

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeServices implements Services {
  _FakeServices({bool isAdmin = true}) : auth = _FakeAuth(isAdmin: isAdmin);

  @override
  final AuthRepository auth;
  @override
  final StaticsRepository statics = _FakeStatics();
  @override
  final GroupSettingRepository groupSettings = _FakeGroups();

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

Client _client({
  String countryId = '',
  String currencyId = '',
  String languageId = '',
  String groupId = '',
  String classification = '',
}) => Client.fromApi(
  ClientApi(
    id: 'c1',
    name: 'Acme',
    countryId: countryId,
    groupSettingsId: groupId,
    classification: classification,
    settings: {
      if (currencyId.isNotEmpty) 'currency_id': currencyId,
      if (languageId.isNotEmpty) 'language_id': languageId,
    },
  ),
);

void main() {
  Future<void> pumpCell(
    WidgetTester tester,
    String columnId,
    Client client, {
    _FakeServices? services,
    void Function(String?)? onCopyName,
  }) async {
    final column = clientColumnsById[columnId]!;
    final copied = CellCopyName();
    await tester.pumpWidget(
      Provider<Services>.value(
        value: services ?? _FakeServices(),
        child: MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: Scaffold(
            body: Center(
              child: CellCopyNameScope(
                name: copied,
                child: Builder(
                  builder: (ctx) => column.cellBuilder(client, ctx),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    onCopyName?.call(copied.value);
  }

  test('the ids are the ones admin-portal and React store', () {
    expect(ClientFieldIds.country, 'country');
    expect(ClientFieldIds.currency, 'currency');
    expect(ClientFieldIds.language, 'language');
    expect(ClientFieldIds.group, 'group');
    expect(ClientFieldIds.classification, 'classification');
    for (final id in const [
      'country',
      'currency',
      'language',
      'group',
      'classification',
    ]) {
      expect(clientColumnsById[id], isNotNull, reason: id);
      expect(clientColumnsById[id]!.copiesCellName, isTrue, reason: id);
    }
  });

  test('a real Drift column sorts; a settings value does not', () {
    expect(clientColumnsById['country']!.sortable, isTrue);
    expect(clientColumnsById['group']!.sortable, isTrue);
    expect(clientColumnsById['classification']!.sortable, isTrue);
    expect(clientColumnsById['currency']!.sortable, isFalse);
    expect(clientColumnsById['language']!.sortable, isFalse);
  });

  group('Country', () {
    testWidgets('shows the country name, and copies it', (tester) async {
      String? copied;
      await pumpCell(
        tester,
        'country',
        _client(countryId: '124'),
        onCopyName: (v) => copied = v,
      );
      expect(find.text('Canada'), findsOneWidget);
      expect(find.text('124'), findsNothing);
      expect(copied, 'Canada');
    });

    testWidgets('an unknown id is a dash, never the id', (tester) async {
      String? copied = 'unset';
      await pumpCell(
        tester,
        'country',
        _client(countryId: '999'),
        onCopyName: (v) => copied = v,
      );
      expect(find.text('—'), findsOneWidget);
      expect(find.text('999'), findsNothing);
      expect(copied, isNull);
    });

    testWidgets('no country is a dash', (tester) async {
      await pumpCell(tester, 'country', _client());
      expect(find.text('—'), findsOneWidget);
    });
  });

  group('Currency', () {
    testWidgets('shows the client\'s own currency code', (tester) async {
      await pumpCell(tester, 'currency', _client(currencyId: '1'));
      expect(find.text('USD'), findsOneWidget);
    });

    testWidgets('an unknown id is a dash, never the id', (tester) async {
      await pumpCell(tester, 'currency', _client(currencyId: '777'));
      expect(find.text('—'), findsOneWidget);
      expect(find.text('777'), findsNothing);
    });

    testWidgets('an inherited currency is a dash', (tester) async {
      await pumpCell(tester, 'currency', _client());
      expect(find.text('—'), findsOneWidget);
    });
  });

  group('Language', () {
    testWidgets('shows the client\'s own language name', (tester) async {
      await pumpCell(tester, 'language', _client(languageId: '2'));
      expect(find.text('Italian'), findsOneWidget);
    });

    testWidgets('an unknown id is a dash, never the id', (tester) async {
      await pumpCell(tester, 'language', _client(languageId: '55'));
      expect(find.text('—'), findsOneWidget);
      expect(find.text('55'), findsNothing);
    });

    testWidgets('an inherited language is a dash', (tester) async {
      await pumpCell(tester, 'language', _client());
      expect(find.text('—'), findsOneWidget);
    });
  });

  group('Group', () {
    testWidgets('shows the group name from the local table, and copies it', (
      tester,
    ) async {
      String? copied;
      await pumpCell(
        tester,
        'group',
        _client(groupId: 'g1'),
        onCopyName: (v) => copied = v,
      );
      expect(find.text('Retail'), findsOneWidget);
      expect(find.text('g1'), findsNothing);
      expect(copied, 'Retail');
    });

    testWidgets('is a link for an admin, plain text for anyone else', (
      tester,
    ) async {
      await pumpCell(tester, 'group', _client(groupId: 'g1'));
      expect(
        tester.getSemantics(find.text('Retail')),
        isSemantics(isLink: true),
      );

      await pumpCell(
        tester,
        'group',
        _client(groupId: 'g1'),
        services: _FakeServices(isAdmin: false),
      );
      expect(
        tester.getSemantics(find.text('Retail')),
        isNot(isSemantics(isLink: true)),
      );
    });

    testWidgets('a group the table lacks is a dash, never its id', (
      tester,
    ) async {
      await pumpCell(tester, 'group', _client(groupId: 'gone'));
      expect(find.text('—'), findsOneWidget);
      expect(find.text('gone'), findsNothing);
    });

    testWidgets('no group is a dash', (tester) async {
      await pumpCell(tester, 'group', _client());
      expect(find.text('—'), findsOneWidget);
    });
  });

  group('Classification', () {
    testWidgets('shows the translated label, not the stored key', (
      tester,
    ) async {
      String? copied;
      await pumpCell(
        tester,
        'classification',
        _client(classification: 'partnership'),
        onCopyName: (v) => copied = v,
      );
      expect(find.text('Partnership'), findsOneWidget);
      expect(find.text('partnership'), findsNothing);
      expect(copied, 'Partnership');
    });

    testWidgets('none is a dash', (tester) async {
      await pumpCell(tester, 'classification', _client());
      expect(find.text('—'), findsOneWidget);
    });
  });
}
