import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/terminal_controller.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/company_settings.dart';
import 'package:admin/data/models/domain/payment_term.dart';
import 'package:admin/data/models/value/currency.dart';
import 'package:admin/data/models/value/timezone.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/repositories/company_repository.dart';
import 'package:admin/data/repositories/payment_term_repository.dart';
import 'package:admin/data/services/portal_access_api.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/data/repositories/statics_repository.dart';
import 'package:admin/data/services/connectivity_watcher.dart';
import 'package:admin/data/services/token_storage.dart';
import 'package:admin/domain/assistant/assistant_answer.dart';
import 'package:admin/domain/assistant/assistant_device_tools.dart';
import 'package:admin/domain/assistant/assistant_settings_answer.dart';
import 'package:admin/domain/assistant/assistant_settings_topics.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/ui/features/assistant/answers/settings_answer.dart';
import 'package:admin/ui/features/assistant/tools/company_settings_tool.dart';
import 'package:admin/ui/features/settings/settings_search_catalog.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';

import '../../../_localization_helper.dart';

class _Statics implements StaticsRepository {
  @override
  Currency? currency(String id) => id == '3'
      ? Currency.fromMap({'id': '3', 'name': 'Euro', 'code': 'EUR'})
      : null;
  @override
  Timezone? timezone(String id) =>
      id == '1' ? Timezone.fromMap({'id': '1', 'name': 'Europe/Berlin'}) : null;
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _Auth implements AuthRepository {
  @override
  final ValueNotifier<AuthSession?> session = ValueNotifier(null);
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}

/// The app's services, signed in as whoever a test says.
class _SignedIn implements Services {
  _SignedIn(this._app);
  final Services _app;
  @override
  final _Auth auth = _Auth();
  @override
  CompanyRepository get company => _app.company;
  @override
  PaymentTermRepository get paymentTerms => _app.paymentTerms;
  @override
  AppDatabase get db => _app.db;
  @override
  StaticsRepository get statics => _app.statics;
  @override
  SettingsLevelController get settingsLevel => _app.settingsLevel;
  @override
  PortalAccessApi get portalAccess => _app.portalAccess;
  @override
  TerminalController get terminal => _app.terminal;
  @override
  ValueNotifier<String?> get serverVersion => _app.serverVersion;
  @override
  Future<Formatter> formatterFor(String companyId) async => Formatter(
    settings: CompanyFormatSettings.fallback,
    currencies: const {},
    countries: const {},
    dateFormats: const {},
  );
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}

PaymentTerm _term(String name, int days) => PaymentTerm(
  id: name,
  name: name,
  numDays: days,
  updatedAt: DateTime(2026),
  createdAt: DateTime(2026),
  archivedAt: null,
  isDeleted: false,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final l10n = bundledLocalization();

  AssistantSettingsAnswer read(
    List<AssistantSettingsTopic> topics, {
    Company company = const Company(),
    int modules = 0xFFFFFF,
    int gateways = 0,
    List<PaymentTerm> terms = const [],
  }) => companySettingsAnswer(
    topics,
    l10n,
    company: company,
    scope: SettingsSearchScope(
      enabledModules: modules,
      isAdminOrOwner: true,
      isCascade: false,
      isHosted: true,
      activeGatewayCount: gateways,
    ),
    statics: _Statics(),
    terms: terms,
  );

  Map<String, String> values(AssistantSettingsAnswer answer) => {
    for (final s in answer.settings) s.link.title: s.value,
  };

  group('what it may read', () {
    test('each has a name, and a page the settings search knows it on', () {
      for (final spec in kAssistantSettings) {
        expect(
          spec.tab.keys,
          contains(spec.field),
          reason: '${spec.section}/${spec.path} has no ${spec.field}',
        );
        expect(spec.title(l10n), isNot(contains('_')), reason: spec.field);
      }
      for (final topic in AssistantSettingsTopic.values) {
        expect(
          kAssistantSettings.where((s) => s.topics.contains(topic)),
          isNotEmpty,
          reason: topic.id,
        );
      }
    });

    test('exactly these, and nothing secret or anybody\'s own', () {
      final keys = {for (final s in kAssistantSettings) ?s.key};
      // Adding one is a decision: what is sent to Anthropic.
      expect(keys, {
        ...{'payment_terms', 'valid_until', 'invoice_terms', 'invoice_footer'},
        ...{'quote_terms', 'quote_footer', 'lock_invoices'},
        ...{'auto_email_invoice', 'auto_archive_invoice'},
        ...{'auto_convert_quote', 'auto_archive_quote'},
        ...{'invoice_number_pattern', 'invoice_number_counter'},
        ...{'quote_number_pattern', 'quote_number_counter'},
        ...{'counter_padding', 'counter_number_applied'},
        ...{'reset_counter_frequency_id', 'reset_counter_date'},
        ...{'entity_send_time', 'auto_bill', 'auto_bill_date'},
        ...{'auto_bill_standard_invoices', 'client_initiated_payments'},
        ...{'client_portal_allow_under_payment'},
        ...{'client_portal_allow_over_payment', 'payment_type_id'},
        ...{'inclusive_taxes', 'currency_id', 'language_id', 'timezone_id'},
        ...{'date_format_id', 'enable_client_portal'},
        ...{'client_portal_enable_uploads', 'enable_client_portal_password'},
        ...{'show_accept_invoice_terms', 'require_invoice_signature'},
        ...{'show_accept_quote_terms', 'require_quote_signature'},
        ...{'pdf_email_attachment', 'document_email_attachment'},
        ...{'client_online_payment_notification'},
        ...{'client_manual_payment_notification', 'send_email_on_mark_paid'},
      });
      final banned = RegExp(
        'secret|token|api_?key|access_key|smtp|mailgun|postmark|brevo|ses_|'
        'iban|besr|vat|id_number|address|phone|website|city|postal|'
        'reply_to|bcc|from_name|from_email|sending_email|signature\$|css|'
        'javascript|_js|head\$|gateway_id|classification|logo',
      );
      for (final key in keys.difference({
        'require_invoice_signature',
        'require_quote_signature',
      })) {
        expect(banned.hasMatch(key), isFalse, reason: key);
      }
    });
  });

  group('the questions people ask', () {
    test('what are my payment terms?', () {
      final answer = read(
        [AssistantSettingsTopic.paymentTerms],
        company: const Company(
          settings: CompanySettings(paymentTerms: '30', validUntil: '7'),
        ),
        terms: [_term('Net 30', 30)],
      );
      expect(values(answer), {
        'Invoice Payment Terms': 'Net 30',
        // No term of that length has a name.
        'Quote Valid Until': '7 Days',
      });
      final link = answer.settings.first.link;
      expect(link.route, '/settings/online_payments/defaults');
      expect(link.crumb, 'Settings › Payment Settings › Defaults');
      expect(link.revealKey, 'invoice_payment_terms');
      // Never a client's, whose settings the user may be in by the tap.
      expect(link.companyOnly, isTrue);

      expect(values(read([AssistantSettingsTopic.paymentTerms])), {
        'Invoice Payment Terms': 'Not set',
        'Quote Valid Until': 'Not set',
      });
    });

    test('when do reminders go out?', () {
      const on = CompanySettings(
        enableReminder1: true,
        numDaysReminder1: 7,
        scheduleReminder1: 'after_due_date',
        lateFeePercent1: 2.5,
        enableReminderEndless: true,
        endlessReminderFrequencyId: '5',
        entitySendTime: 9,
      );
      expect(
        values(
          read([
            AssistantSettingsTopic.reminders,
          ], company: const Company(settings: on)),
        ),
        {
          'First Reminder':
              'Enabled · 7 Days · After the due date · Late Fee Percent 2.5%',
          'Second Reminder': 'Off',
          'Third Reminder': 'Off',
          'Endless Reminder': 'Enabled · Monthly',
          'First Quote Reminder': 'Off',
          'Send Time': '9:00 AM',
        },
      );
      // The server sends none at all without this one.
      final off = values(
        read([
          AssistantSettingsTopic.reminders,
        ], company: Company(settings: on.copyWith(sendReminders: false))),
      );
      expect(off['First Reminder'], 'Off');
      expect(off['Endless Reminder'], 'Off');
    });

    test('is online payment on?', () {
      final off = read([AssistantSettingsTopic.onlinePayments]);
      expect(off.settings.first.link.title, 'Online Payments');
      expect(off.settings.first.value, 'Disabled');
      expect(off.settings.first.link.revealKey, 'add_gateway');
      final on = read([AssistantSettingsTopic.onlinePayments], gateways: 2);
      expect(on.settings.first.value, 'Enabled');
      expect(
        on.settings.where((s) => s.link.title == 'Online Payments'),
        hasLength(1),
      );
      expect(values(on)['Auto Bill Recurring Invoices'], 'Off');
      expect(values(on).containsKey('Auto Bill On'), isFalse);
    });

    test('what tax do I charge?', () {
      const taxed = Company(
        enabledTaxRates: 1,
        useCommaAsDecimalPlace: true,
        settings: CompanySettings(
          taxName1: 'MwSt',
          taxRate1: 7.5,
          inclusiveTaxes: true,
        ),
      );
      expect(values(read([AssistantSettingsTopic.taxes], company: taxed)), {
        'Default Tax Rate': 'MwSt 7,5%',
        'Inclusive Taxes': 'Inclusive',
        'Invoice Tax Rates': '1',
        'Invoice Item Tax Rates': 'Off',
      });
      expect(values(read([AssistantSettingsTopic.taxes])), {
        'Invoice Tax Rates': 'Off',
        'Invoice Item Tax Rates': 'Off',
      });
      expect(
        values(
          read([
            AssistantSettingsTopic.taxes,
          ], company: taxed.copyWith(calculateTaxes: true)),
        ),
        {'Calculate Taxes': 'Enabled', 'Invoice Item Tax Rates': 'Off'},
      );
    });

    test('numbers, and where the next one starts', () {
      final company = Company(
        settings: CompanySettings(
          invoiceNumberPattern: r'INV-{$year}-{$counter}',
          invoiceNumberCounter: 58,
          counterPadding: 5,
          sharedInvoiceQuoteCounter: true,
        ),
      );
      expect(
        values(read([AssistantSettingsTopic.numbering], company: company)),
        {
          'Invoice · Number Pattern': r'INV-{$year}-{$counter}',
          'Invoice · Number Counter': '58',
          'Quote · Number Pattern': 'Not set',
          'Number Padding': '00001',
          'Generate Number': 'When Saved',
          'Reset Counter': 'Never',
        },
      );
    });

    test('ids read as names', () {
      final named = values(
        read(
          [AssistantSettingsTopic.localization],
          company: const Company(
            firstMonthOfYear: '4',
            settings: CompanySettings(currencyId: '3', timezoneId: '1'),
          ),
        ),
      );
      expect(named['Currency'], 'EUR — Euro');
      expect(named['Timezone'], 'Europe/Berlin');
      expect(named['First Month of the Year'], 'April');
    });

    test('a topic asked twice, or a setting of two, is there once; a module '
        'that is off has none', () {
      final both = read([
        AssistantSettingsTopic.paymentTerms,
        AssistantSettingsTopic.quotes,
      ]);
      expect(
        both.settings.where((s) => s.link.title == 'Quote Valid Until'),
        hasLength(1),
      );
      final off = read([AssistantSettingsTopic.paymentTerms], modules: 0);
      expect(values(off).containsKey('Quote Valid Until'), isFalse);
    });
  });

  group('what the model reads of it', () {
    AssistantProjection project(AssistantSettingsAnswer answer) =>
        AssistantResultProjector(
          clientLookup: (_) => null,
        ).projectAnswer(answer);

    test('a footer with bank details is on screen and never sent', () {
      for (final secret in [
        // UK, US, Australia: nothing a pattern could be sure of.
        'Barclays, sort code 20-00-00, account 55779911',
        'Chase, routing 021000021, account 000123456789',
        'BSB 062-000, Acct 1234 5678',
        'Call Jane on +44 20 7946 0958',
        'IBAN DE89 3704 0044 0532 0130 00',
      ]) {
        final company = Company(
          settings: CompanySettings(
            invoiceTerms: '<p>$secret</p>',
            invoiceFooter: '<p>$secret</p>',
            quoteTerms: secret,
            quoteFooter: secret,
          ),
        );
        final answer = read([
          AssistantSettingsTopic.invoices,
          AssistantSettingsTopic.quotes,
        ], company: company);
        for (final name in [
          'Invoice Terms',
          'Invoice Footer',
          'Quote Terms',
          'Quote Footer',
        ]) {
          expect(values(answer)[name], secret, reason: name);
        }
        final json = project(answer).modelJson;
        for (final word in secret.split(RegExp('[ ,]+'))) {
          if (word.length < 4) continue;
          expect(json, isNot(contains(word)), reason: '$word of $secret');
        }
        expect(json, contains('Set; its text'));
      }
      // Not set is worth knowing, and says nothing.
      final none = read([AssistantSettingsTopic.invoices]);
      expect(project(none).modelJson, contains('Not set'));

      final answer = read(
        [AssistantSettingsTopic.invoices],
        company: const Company(
          settings: CompanySettings(
            invoiceTerms: '<p>Payment within 30 days.</p>',
            invoiceFooter:
                '<p>Pay to <b>DE89 3704 0044 0532 0130 00</b></p>'
                '<p>billing&#64;acme.com</p>',
          ),
        ),
      );
      expect(
        values(answer)['Invoice Footer'],
        'Pay to DE89 3704 0044 0532 0130 00\n\nbilling@acme.com',
      );
      final p = project(answer);
      for (final leak in [
        'Payment within',
        '3704',
        'billing',
        'acme',
        '/settings',
      ]) {
        expect(p.modelJson, isNot(contains(leak)), reason: leak);
      }
    });

    test('nothing an ordinary company has is taken for a secret', () {
      final answer = read(
        AssistantSettingsTopic.values,
        company: const Company(
          firstMonthOfYear: '4',
          enabledTaxRates: 3,
          settings: CompanySettings(
            invoiceNumberPattern: r'{$client_id_number}.{$year}.{$counter}',
            currencyId: '3',
            timezoneId: '1',
            taxName1: 'U.S. Sales Tax',
            taxRate1: 8.875,
          ),
        ),
      );
      expect(answer.settings.length, greaterThan(40));
      expect(project(answer).modelJson, isNot(contains('"value":"(hidden)"')));
    });
  });

  testWidgets('wired to the app: an admin\'s company, in its words; no one '
      'else\'s', (tester) async {
    late AppDatabase db;
    late Services services;
    await tester.runAsync(() async {
      db = AppDatabase(NativeDatabase.memory());
      services = Services.build(
        db: db,
        tokenStorage: InMemoryTokenStorage(),
        connectivityWatcher: ConnectivityWatcher.fixed(online: false),
      );
      await db.companiesDao.upsertAll([
        CompaniesCompanion.insert(
          id: 'co1',
          name: 'Co',
          settings: '{"name":"Co"}',
          permissions: '',
          accountId: 'acc',
          token: 'tok',
          updatedAt: 1700000000,
        ),
      ]);
    });
    final signedIn = _SignedIn(services);
    final root = GlobalKey();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<Services>.value(value: signedIn),
          ChangeNotifierProvider<SettingsLevelController>.value(
            value: services.settingsLevel,
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: kTestLocalizationsDelegates,
          home: SizedBox(key: root),
        ),
      ),
    );
    Future<AssistantDeviceOutcome> ask({
      bool admin = false,
      bool owner = false,
    }) async {
      signedIn.auth.session.value = AuthSession(
        baseUrl: 'https://example.com',
        isHosted: true,
        accountId: 'acc',
        userId: 'u1',
        currentCompanyId: 'co1',
        companies: [
          AuthCompany(
            id: 'co1',
            name: 'Co',
            displayName: 'Co',
            permissions: 'view_all,edit_all,create_all',
            isAdmin: admin,
            isOwner: owner,
            enabledModules: 0xFFFFFF,
          ),
        ],
      );
      final outcome = await tester.runAsync(
        () => assistantCompanySettingsTools(() => root.currentContext).values
            .single(
              'co1',
              const AssistantDeviceCall('get_settings', {
                'topics': ['payment_terms'],
              }),
              stopped: Completer<void>().future,
            ),
      );
      return outcome!;
    }

    expect(
      await ask(),
      isA<AssistantDeviceRefused>().having(
        (r) => r.message,
        'message',
        contains('Only an admin'),
      ),
    );
    for (final who in [(true, false), (false, true)]) {
      final outcome = await ask(admin: who.$1, owner: who.$2);
      expect(
        ((outcome as AssistantDeviceAnswered).answer as AssistantSettingsAnswer)
            .settings
            .first
            .value,
        'Not set',
      );
    }

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await services.auth.dispose();
      await db.close();
    });
  });

  group('on screen', () {
    AssistantSetting setting(String title, String value, [String page = 'a']) =>
        AssistantSetting(
          AssistantLink(
            title: title,
            crumb: 'Settings › $page',
            route: '/settings/company_details/$page',
          ),
          value,
        );

    Future<void> pump(
      WidgetTester tester,
      List<AssistantSetting> settings, {
      void Function(AssistantLink)? onOpen,
      double width = 320,
      double scale = 1,
      InTheme? theme,
      TextDirection direction = TextDirection.ltr,
    }) => tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(theme ?? InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        home: Directionality(
          textDirection: direction,
          child: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: MediaQuery.withClampedTextScaling(
                  minScaleFactor: scale,
                  maxScaleFactor: scale,
                  child: SingleChildScrollView(
                    child: AssistantSettingsView(
                      settings: settings,
                      onOpen: onOpen,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    testWidgets('a page is named once over its settings, and a row opens it', (
      tester,
    ) async {
      final opened = <AssistantLink>[];
      await pump(tester, [
        setting('One', '1'),
        setting('Two', '2'),
        setting('Three', '3', 'b'),
      ], onOpen: opened.add);
      expect(find.text('Settings › a'), findsOneWidget);
      expect(find.text('Settings › b'), findsOneWidget);
      await tester.tap(find.text('3'));
      expect(opened.single.title, 'Three');
      final row = tester.getSemantics(find.text('One'));
      expect(row.label, allOf(contains('One'), contains('1')));
      expect(row.flagsCollection.isButton, isTrue);
    });

    testWidgets('a long list starts short', (tester) async {
      await pump(tester, [
        for (var i = 0; i < 9; i++) setting('Setting $i', 'v$i'),
      ]);
      expect(find.text('v5'), findsOneWidget);
      expect(find.text('v6'), findsNothing);
      await tester.tap(find.text('Show all 9'));
      await tester.pump();
      expect(find.text('v8'), findsOneWidget);
      expect(find.textContaining('Show all'), findsNothing);
    });

    testWidgets('a phone, 200 % text, dark, right to left', (tester) async {
      await pump(
        tester,
        [
          setting('Eine ziemlich lange Einstellung', 'Net 30'),
          setting('Invoice Terms', 'Pay within thirty days. ' * 30),
        ],
        width: 328,
        scale: 2,
        theme: InTheme.dark,
        direction: TextDirection.rtl,
      );
      expect(tester.takeException(), isNull);
      // Right to left, the label starts at the right.
      expect(
        tester.getTopRight(find.text('Net 30')).dx,
        greaterThan(tester.getCenter(find.byType(AssistantSettingsView)).dx),
      );
    });

    testWidgets('touch rows are a finger tall', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await pump(tester, [setting('One', '1')], onOpen: (_) {});
      final height = tester.getSize(find.byType(InkWell)).height;
      debugDefaultTargetPlatformOverride = null;
      expect(height, greaterThanOrEqualTo(48));
    });

    test('copied a line each, read aloud in a sentence', () {
      final answer = AssistantSettingsAnswer([
        setting('One', '1'),
        setting('Terms', 'a\nb'),
      ]);
      expect(
        kAssistantSettingsSpec.copyText(l10n, answer, null),
        'One: 1\nTerms: a\nb',
      );
      expect(
        kAssistantSettingsSpec.announce(l10n, answer, null),
        'Your settings: One: 1, Terms: a',
      );
    });
  });
}
