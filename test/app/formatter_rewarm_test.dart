// invoiceninja/app#251: after a company-settings save (Settings → Custom
// Fields, a Save-as-default on an invoice, any settings page) or a Sync, every
// date input in the app showed `yyyy-MM-dd` until the app was restarted.
//
// The edit screens hand `InDateField` the formatter they read with
// `Services.formatterIfReady(companyId)` on every build. Both of those events
// call `invalidateFormatter`, which used to empty that synchronous mirror and
// leave it empty: nothing rebuilt it until some screen happened to call
// `formatterFor` again (a list mounting for the first time — and the lists the
// user had open stay mounted). Until then every field got a null formatter,
// and `InDateField` falls back to ISO without one.
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/services/connectivity_watcher.dart';
import 'package:admin/data/services/token_storage.dart';
import 'package:admin/ui/core/widgets/in_date_field.dart';

import '../_localization_helper.dart';

const _companyId = 'co1';

/// The two server date formats this test moves between (`DateFormatsSeeder`).
const _statics = <String, dynamic>{
  'date_formats': [
    {'id': '11', 'format_dart': 'dd.MM.yyyy'},
    {'id': '14', 'format_dart': 'dd/MM/yyyy'},
  ],
};

void main() {
  late AppDatabase db;
  late Services services;

  Future<void> setUpServices(WidgetTester tester) async {
    await tester.runAsync(() async {
      db = AppDatabase(NativeDatabase.memory());
      services = Services.build(
        db: db,
        tokenStorage: InMemoryTokenStorage(),
        connectivityWatcher: ConnectivityWatcher.fixed(online: false),
      );
      await services.statics.applyStatic(_statics);
      await db.companiesDao.upsertAll([
        CompaniesCompanion.insert(
          id: _companyId,
          name: 'Co',
          // A German company: dd.mm.yyyy.
          settings: '{"name":"Co","date_format_id":"11"}',
          permissions: '',
          accountId: 'acc',
          token: 'tok',
          updatedAt: 1700000000,
        ),
      ]);
      // What company activation does at sign-in.
      await services.formatterFor(_companyId);
    });
  }

  Future<void> tearDownServices(WidgetTester tester) async {
    await tester.runAsync(() async {
      await services.auth.dispose();
      await db.close();
    });
  }

  /// An edit screen's date field, reading the formatter as the edit screens
  /// do (`billing_doc_edit_layout.dart`): `formatterIfReady` on every build.
  Future<StateSetter> pumpDateField(WidgetTester tester) async {
    late StateSetter rebuild;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              rebuild = setState;
              return SizedBox(
                width: 360,
                child: InDateField(
                  value: DateTime(2026, 5, 14),
                  formatter: services.formatterIfReady(_companyId),
                  onChanged: (_) {},
                  labelText: 'Date',
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();
    return rebuild;
  }

  testWidgets(
    'a date field keeps the company format after a company settings save',
    (tester) async {
      await setUpServices(tester);
      final rebuild = await pumpDateField(tester);
      expect(find.text('14.05.2026'), findsOneWidget);

      // Settings → Custom Fields: make Invoice field 1 a date field.
      await tester.runAsync(() async {
        final company = await services.company.get(_companyId);
        await services.company.updateCompany(
          draft: company!.copyWith(
            customFields: {...company.customFields, 'invoice1': 'Due|date'},
          ),
        );
      });
      // The edit screen rebuilds (a keystroke, a pick) before anything else
      // has asked for a formatter.
      rebuild(() {});
      await tester.pump();

      expect(find.text('2026-05-14'), findsNothing);
      expect(find.text('14.05.2026'), findsOneWidget);
      expect(services.formatterIfReady(_companyId), isNotNull);

      await tester.pumpWidget(const SizedBox());
      await tearDownServices(tester);
    },
  );

  testWidgets('a date format change still reaches the field once rebuilt', (
    tester,
  ) async {
    await setUpServices(tester);
    final rebuild = await pumpDateField(tester);
    expect(find.text('14.05.2026'), findsOneWidget);

    // Settings → Localization → Date Format: dd/mm/yyyy.
    await tester.runAsync(() async {
      final company = await services.company.get(_companyId);
      await services.company.updateCompany(
        draft: company!.copyWith(
          settings: company.settings.copyWith(dateFormatId: '14'),
        ),
      );
      // Let the rebuilt formatter land.
      await services.formatterFor(_companyId);
    });
    rebuild(() {});
    await tester.pump();

    expect(find.text('14/05/2026'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tearDownServices(tester);
  });

  testWidgets('a Sync pass leaves the field formatted', (tester) async {
    await setUpServices(tester);
    final rebuild = await pumpDateField(tester);
    expect(find.text('14.05.2026'), findsOneWidget);

    // `Services.syncNow`'s own invalidation, without its network sweep.
    services.invalidateFormatter(_companyId);
    rebuild(() {});
    await tester.pump();

    expect(find.text('14.05.2026'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tearDownServices(tester);
  });
}
