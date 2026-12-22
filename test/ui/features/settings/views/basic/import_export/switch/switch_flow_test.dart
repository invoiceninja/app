import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/domain/import_preview.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/import_api.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/domain/switch_import/switch_import.dart';
import 'package:admin/domain/upgrade/client_usage.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/domain/upgrade/store_build.dart';
import 'package:admin/ui/core/unsaved_changes/unsaved_changes_guard.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/import_column_map_fields.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/switch/switch_entry_card.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/switch/switch_import_view_model.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/switch/switch_routes.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/switch/switch_source_screen.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/switch/switch_upload_screen.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/switch/switch_widgets.dart';
import 'package:admin/ui/features/settings/views/basic/import_export_screen.dart';
import 'package:admin/utils/formatting.dart';

import '../../../../../../../_localization_helper.dart';
import '../../../../../../../domain/switch_import/_switch_fixtures.dart';

AuthSession session({
  bool admin = true,
  bool owner = true,
  bool hosted = false,
  String plan = '',
}) => AuthSession(
  baseUrl: hosted ? 'https://invoicing.co' : 'https://in.example.com',
  isHosted: hosted,
  accountId: 'acct',
  currentCompanyId: 'co',
  userId: 'u',
  plan: plan,
  planExpires: plan.isEmpty ? '' : '2099-01-01',
  hostedClientCount: 5,
  hostedCompanyCount: 10,
  companies: [
    AuthCompany(
      id: 'co',
      name: 'Acme Studio',
      displayName: 'Acme Studio',
      permissions: '',
      isAdmin: admin,
      isOwner: owner,
    ),
  ],
);

AuthSession _inCompany(AuthSession s, String id) => AuthSession(
  baseUrl: s.baseUrl,
  isHosted: s.isHosted,
  accountId: s.accountId,
  currentCompanyId: id,
  userId: s.userId,
  plan: s.plan,
  planExpires: s.planExpires,
  hostedClientCount: s.hostedClientCount,
  hostedCompanyCount: s.hostedCompanyCount,
  companies: [
    ...s.companies,
    AuthCompany(
      id: id,
      name: 'New',
      displayName: 'New',
      permissions: '',
      isAdmin: true,
      isOwner: true,
    ),
  ],
);

class _FakeAuth implements AuthRepository {
  _FakeAuth(AuthSession s) : session = ValueNotifier<AuthSession?>(s);
  @override
  final ValueNotifier<AuthSession?> session;
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeServices implements Services {
  _FakeServices(AuthSession s) : auth = _FakeAuth(s);
  @override
  final AuthRepository auth;
  @override
  final UnsavedChangesGuard unsavedChangesGuard = UnsavedChangesGuard();
  @override
  Formatter? formatterIfReady(String companyId) => null;
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

UploadSource file(String name, String text) =>
    BytesUploadSource(Uint8List.fromList(utf8.encode(text)), name);

Future<void> pump(
  WidgetTester tester,
  Widget child, {
  required AuthSession session,
  ClientUsage? usage,
  Size size = const Size(1200, 1600),
  double textScale = 1,
  TextDirection direction = TextDirection.ltr,
  Map<String, String> overrides = const {},
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final level = SettingsLevelController();
  addTearDown(level.dispose);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<Services>.value(value: _FakeServices(session)),
        ChangeNotifierProvider<SettingsLevelController>.value(value: level),
        if (usage != null)
          ChangeNotifierProvider<ClientUsage>.value(value: usage),
      ],
      child: MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: overrides.isEmpty
            ? kTestLocalizationsDelegates
            : [_OverrideDelegate(overrides)],
        home: Directionality(textDirection: direction, child: child),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// A view model that imports into nothing and counts [arrived] back.
SwitchImportViewModel fakeVm(
  SwitchSource source, {
  List<({String importType, List<String> keys, bool? skipReminders})>? sent,
  Map<SwitchCountEntity, int>? after,
  bool tracks = false,
  List<ImportStatus>? statuses,
  List<String>? csvSent,
  Map<String, List<String>> fields = kCsvFields,
  Object? failCsv,
  Future<void>? holdCsv,
}) {
  var imported = false;
  return SwitchImportViewModel(
    source: source,
    preImport: (files) async => {
      for (final f in files)
        f.entity: ImportPreview(
          hash: 'h',
          entity: f.entity,
          columns: utf8.decode(f.bytes).split('\n').first.split(','),
          sample: const [],
          available: fields[f.entity]!,
          hints: const [],
        ),
    },
    runCsvImport:
        ({
          required hash,
          required skipHeader,
          required columnMaps,
          skipReminders,
        }) async {
          csvSent?.add(columnMaps.keys.join(','));
          await holdCsv;
          if (failCsv != null) throw failCsv;
          imported = true;
          return 'Import started';
        },
    runImport: ({required importType, required files, skipReminders}) async {
      sent?.add((
        importType: importType,
        keys: [for (final f in files) f.key],
        skipReminders: skipReminders,
      ));
      imported = true;
      return (message: 'Import started', hash: tracks ? 'h1' : null);
    },
    count: (e) async => imported ? (after?[e] ?? 0) : 0,
    isOnline: () async => true,
    tracksImports: tracks,
    readStatus: (_) async =>
        statuses!.length > 1 ? statuses.removeAt(0) : statuses.first,
    pollEvery: const Duration(milliseconds: 50),
    maxPolls: 10,
    stableReads: 2,
    statusEvery: const Duration(milliseconds: 50),
  );
}

/// The fields preimport offers in these tests, per entity.
const kCsvFields = {
  'client': ['client.name', 'contact.email', 'contact.first_name'],
  'invoice': [
    'invoice.number',
    'client.name',
    'invoice.date',
    'item.cost',
    'payment.amount',
  ],
  'product': ['product.product_key', 'product.notes', 'product.price'],
  'expense': ['expense.amount', 'expense.date'],
};

/// English with [overrides] laid over the app-local strings.
class _OverrideDelegate extends LocalizationsDelegate<Localization> {
  const _OverrideDelegate(this.overrides);
  final Map<String, String> overrides;
  @override
  bool isSupported(Locale locale) => true;
  @override
  Future<Localization> load(Locale locale) => SynchronousFuture(
    Localization.forTesting(
      strings: enStrings(),
      pending: {...pendingStrings(), ...overrides},
    ),
  );
  @override
  bool shouldReload(_OverrideDelegate old) => false;
}

void main() {
  group('the entry: owners and admins only', () {
    for (final (admin, owner, shows) in [
      (true, false, true),
      (false, true, true),
      (false, false, false),
    ]) {
      testWidgets(
        'admin $admin, owner $owner: card ${shows ? 'shown' : 'hidden'}',
        (tester) async {
          await pump(
            tester,
            const ImportExportScreen(),
            session: session(admin: admin, owner: owner),
          );
          expect(
            find.byType(SwitchEntryCard),
            shows ? findsOneWidget : findsNothing,
          );
          // The old "Import from another platform" card has moved into the
          // flow (Another app).
          expect(find.text('Import from another platform'), findsNothing);
        },
      );
    }

    testWidgets('the source screen says why, to anyone else', (tester) async {
      await pump(
        tester,
        const SwitchSourceScreen(),
        session: session(admin: false, owner: false),
      );
      expect(find.byKey(const ValueKey('switch_admins_only')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('switch_tile_freshbooks')),
        findsNothing,
      );
    });

    test('the gate is admin or owner', () {
      expect(maySwitchImport(isAdmin: true, isOwner: false), isTrue);
      expect(maySwitchImport(isAdmin: false, isOwner: true), isTrue);
      expect(maySwitchImport(isAdmin: false, isOwner: false), isFalse);
    });
  });

  group('picking a source', () {
    testWidgets('the entry card names QuickBooks only to those who get its '
        'tile, and follows a change of plan', (tester) async {
      await pump(tester, const SwitchEntryCard(), session: session());
      final auth =
          tester.element(find.byType(SwitchEntryCard)).read<Services>().auth
              as _FakeAuth;
      for (final (s, named) in [
        (session(), true),
        (session(hosted: true), false),
        (session(hosted: true, plan: 'pro'), true),
      ]) {
        auth.session.value = s;
        await tester.pumpAndSettle();
        expect(
          find.textContaining('QuickBooks'),
          named ? findsOneWidget : findsNothing,
        );
        expect(find.byType(SwitchBrandMark), findsNWidgets(named ? 3 : 2));
      }
    });

    testWidgets('Xero is hidden until it has run end to end: no tile, its '
        'route opens the picker, its files go to Another app', (tester) async {
      expect(kSwitchXeroReady, isFalse);
      await pump(
        tester,
        const SwitchSourceScreen(),
        session: session(hosted: true),
      );
      expect(find.byKey(const ValueKey('switch_tile_xero')), findsNothing);
      expect(find.text('Xero'), findsNothing);
      await pump(tester, const SwitchEntryCard(), session: session());
      expect(find.textContaining('Xero'), findsNothing);
      expect(find.byType(SwitchBrandMark), findsNWidgets(3));
      expect(switchScreenFor('xero'), isA<SwitchSourceScreen>());
      expect(switchScreenFor('freshbooks'), isA<SwitchUploadScreen>());

      late SwitchImportViewModel vm;
      await pump(
        tester,
        SwitchUploadScreen(
          source: SwitchSource.freshbooks,
          createViewModel: (_, source) => vm = fakeVm(source),
        ),
        session: session(hosted: true),
      );
      await tester.runAsync(
        () => vm.addSources([file('Contacts.csv', xeroContacts)]),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('switch_to_xero')), findsNothing);
      expect(
        find.text(
          'This looks like a Xero contacts export. Import it under Another '
          'app.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('limits in words, Xero once it is ready, QuickBooks behind '
        'its own gate', (tester) async {
      await pump(
        tester,
        const SwitchSourceScreen(xeroReady: true),
        session: session(hosted: true),
      );
      expect(find.textContaining('No quotes: FreshBooks'), findsWidgets);
      expect(
        find.textContaining('Wave emails you a download link'),
        findsWidgets,
      );
      expect(
        find.text('Importing needs an internet connection.'),
        findsOneWidget,
      );
      // A free hosted account may not use QuickBooks (React's
      // isPaidOrSelfHost): no tile, and nothing reads coming soon.
      expect(
        find.byKey(const ValueKey('switch_tile_quickbooks')),
        findsNothing,
      );
      expect(find.text('Coming soon'), findsNothing);
      // Xero comes in through the generic CSV, with its limits in words.
      final xero = tester.widget<InkWell>(
        find.byKey(const ValueKey('switch_tile_xero')),
      );
      expect(xero.onTap, isNotNull);
      expect(
        find.textContaining("Xero can't export quotes or repeating invoices"),
        findsOneWidget,
      );
      // FreshBooks' products and expenses come in this flow now.
      expect(find.textContaining('a later step'), findsNothing);
    });

    testWidgets('self-hosted (or paid hosted) shows the QuickBooks tile, '
        'live', (tester) async {
      await pump(tester, const SwitchSourceScreen(), session: session());
      final qb = tester.widget<InkWell>(
        find.byKey(const ValueKey('switch_tile_quickbooks')),
      );
      expect(qb.onTap, isNotNull);
    });

    testWidgets('Import into a new company creates it, then opens the '
        'upload in it', (tester) async {
      final landed = <String>[];
      await pump(
        tester,
        SwitchSourceScreen(
          addCompany: (context, landOn) async => landed.add(landOn),
        ),
        session: session(),
      );
      final toggle = find.byKey(const ValueKey('switch_new_company'));
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      final tile = find.byKey(const ValueKey('switch_tile_wave'));
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(landed, ['/settings/import_export/switch/wave']);
    });

    testWidgets('only an owner who may add a company is offered it', (
      tester,
    ) async {
      await pump(
        tester,
        const SwitchSourceScreen(),
        session: session(owner: false),
      );
      expect(find.byKey(const ValueKey('switch_new_company')), findsNothing);
    });

    testWidgets('Import into a new company turns off once one was created, and '
        'stays on when the user backed out', (tester) async {
      for (final created in [true, false]) {
        await pump(
          tester,
          SwitchSourceScreen(
            addCompany: (context, landOn) async {
              if (!created) return;
              final auth = context.read<Services>().auth as _FakeAuth;
              auth.session.value = _inCompany(auth.session.value!, 'co2');
            },
          ),
          session: session(),
        );
        final choice = find.byKey(const ValueKey('switch_new_company'));
        await tester.ensureVisible(choice);
        await tester.tap(choice);
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(choice).value, isTrue);
        final tile = find.byKey(const ValueKey('switch_tile_freshbooks'));
        await tester.ensureVisible(tile);
        await tester.tap(tile);
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(choice).value, !created);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });
  });

  group('upload, Check and Result', () {
    Future<SwitchImportViewModel> toCheck(
      WidgetTester tester, {
      required AuthSession s,
      ClientUsage? usage,
      Size size = const Size(1200, 1600),
      double textScale = 1,
      TextDirection direction = TextDirection.ltr,
      List<({String importType, List<String> keys, bool? skipReminders})>? sent,
      bool tracks = false,
      List<ImportStatus>? statuses,
    }) async {
      late SwitchImportViewModel vm;
      await pump(
        tester,
        SwitchUploadScreen(
          source: SwitchSource.freshbooks,
          createViewModel: (_, source) => vm = fakeVm(
            source,
            sent: sent,
            tracks: tracks,
            statuses: statuses,
            after: const {
              SwitchCountEntity.clients: 3,
              SwitchCountEntity.invoices: 2,
              SwitchCountEntity.payments: 1,
            },
          ),
        ),
        session: s,
        usage: usage,
        size: size,
        textScale: textScale,
        direction: direction,
      );
      await tester.runAsync(
        () => vm.addSources([
          file('clients.csv', freshbooksClients),
          file('Statement.pdf', 'x'),
          file('invoices.csv', freshbooksInvoices),
        ]),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('FreshBooks clients export · 3 clients'),
        findsOneWidget,
      );
      expect(
        find.text('FreshBooks invoices export · 2 invoices, 3 lines, 1 paid'),
        findsOneWidget,
      );
      expect(find.text("Not a CSV file, so we can't read it."), findsOneWidget);
      final next = find.byKey(const ValueKey('switch_continue'));
      await tester.ensureVisible(next);
      await tester.pumpAndSettle();
      await tester.tap(next);
      await tester.pumpAndSettle();
      return vm;
    }

    testWidgets('a kind translated in lower case starts its line with a '
        'capital', (tester) async {
      late SwitchImportViewModel vm;
      await pump(
        tester,
        SwitchUploadScreen(
          source: SwitchSource.freshbooks,
          createViewModel: (_, source) => vm = fakeVm(source),
        ),
        session: session(),
        overrides: const {
          'switch_kind_freshbooks_clients': 'export des clients FreshBooks',
        },
      );
      await tester.runAsync(
        () => vm.addSources([file('clients.csv', freshbooksClients)]),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Export des clients FreshBooks · 3 clients'),
        findsOneWidget,
      );
    });

    test('capitalizeFirstLetter leaves a capital and an uncased script', () {
      expect(capitalizeFirstLetter('export · 3'), 'Export · 3');
      expect(capitalizeFirstLetter('Export'), 'Export');
      expect(capitalizeFirstLetter('تصدير العملاء'), 'تصدير العملاء');
      expect(capitalizeFirstLetter('客户导出'), '客户导出');
      expect(capitalizeFirstLetter('3 clients'), '3 clients');
      expect(capitalizeFirstLetter('élan'), 'Élan');
      expect(capitalizeFirstLetter(''), '');
    });

    testWidgets('a wrong file is named with its fix', (tester) async {
      late SwitchImportViewModel vm;
      await pump(
        tester,
        SwitchUploadScreen(
          source: SwitchSource.wave,
          createViewModel: (_, source) => vm = fakeVm(source),
        ),
        session: session(),
      );
      await tester.runAsync(
        () => vm.addSources([file('clients.csv', freshbooksClients)]),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(
          'This looks like a FreshBooks clients export. Switch to FreshBooks?',
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('switch_to_freshbooks')),
        findsOneWidget,
      );
      final next = tester.widget<FilledButton>(
        find.byKey(const ValueKey('switch_continue')),
      );
      expect(next.onPressed, isNull);
    });

    testWidgets('Check: the files, the reminders note and what is not '
        'included; Import sends React\'s keys; Result', (tester) async {
      final sent =
          <({String importType, List<String> keys, bool? skipReminders})>[];
      await toCheck(tester, s: session(), sent: sent);
      expect(find.text('Ready to import'), findsOneWidget);
      expect(find.text('Importing into Acme Studio'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('switch_reminders_check')),
        findsOneWidget,
      );
      expect(find.textContaining('Not in this import'), findsOneWidget);
      // Self-hosted: no client cap.
      expect(find.byKey(const ValueKey('switch_client_cap')), findsNothing);

      final import = find.byKey(const ValueKey('switch_import'));
      await tester.ensureVisible(import);
      await tester.pumpAndSettle();
      await tester.tap(import);
      await tester.pumpAndSettle();
      expect(sent.single.importType, 'freshbooks');
      expect(sent.single.keys, ['client', 'invoice']);
      // An older server is never sent the option.
      expect(sent.single.skipReminders, isNull);
      expect(find.byKey(const ValueKey('switch_skip_reminders')), findsNothing);

      expect(find.text('Import started'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('switch_reminders_result')),
        findsOneWidget,
      );
      expect(find.text('Review your reminders'), findsOneWidget);
      expect(find.textContaining('before you import'), findsNothing);
      expect(find.textContaining('Undo'), findsNothing);
      expect(find.text('Stop'), findsNothing);

      // What arrived, read back once it holds still (the poll's timer runs
      // on the test's clock).
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
      await tester.pumpAndSettle();
      expect(find.text('What arrived'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('switch_arrived_clients')),
        findsOneWidget,
      );
    });

    testWidgets('on a narrow phone at twice the text size Continue goes under '
        'Cancel, not into half the row', (tester) async {
      await pump(
        tester,
        SwitchUploadScreen(
          source: SwitchSource.freshbooks,
          createViewModel: (_, source) => fakeVm(source),
        ),
        session: session(),
        size: const Size(320, 5200),
        textScale: 2,
      );
      final next = find.byKey(const ValueKey('switch_continue'));
      await tester.ensureVisible(next);
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(next).dy,
        greaterThanOrEqualTo(
          tester
              .getBottomLeft(find.widgetWithText(OutlinedButton, 'Cancel'))
              .dy,
        ),
      );
    });

    testWidgets("an admin who isn't the owner is told who gets the email", (
      tester,
    ) async {
      const note =
          "The company's owner gets an email with the summary when the import "
          'is done.';
      for (final owner in [false, true]) {
        await toCheck(tester, s: session(owner: owner));
        final import = find.byKey(const ValueKey('switch_import'));
        await tester.ensureVisible(import);
        await tester.pumpAndSettle();
        await tester.tap(import);
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 60));
        }
        await tester.pumpAndSettle();
        expect(find.text('Import started'), findsOneWidget);
        expect(
          find.ancestor(
            of: find.text('Import started'),
            matching: find.byWidgetPredicate(
              (w) => w is Semantics && w.properties.liveRegion == true,
            ),
          ),
          findsOneWidget,
          reason: 'a screen reader is told',
        );
        expect(find.text(note), owner ? findsNothing : findsOneWidget);
        expect(
          find.textContaining("We'll email you"),
          owner ? findsOneWidget : findsNothing,
        );
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });

    testWidgets('a server that reports imports: Check offers to skip '
        'reminders (on), and Result follows the import to its counts and '
        'errors', (tester) async {
      final sent =
          <({String importType, List<String> keys, bool? skipReminders})>[];
      await toCheck(
        tester,
        s: session(),
        sent: sent,
        tracks: true,
        statuses: [
          const ImportStatus(state: ImportState.running),
          const ImportStatus(
            state: ImportState.completed,
            created: {'clients': 2, 'invoices': 2, 'expense': 0},
            errorCounts: {'client': 1},
            errors: {
              'client': ['Client already exists'],
            },
          ),
        ],
      );
      final choice = find.byKey(const ValueKey('switch_skip_reminders'));
      expect(choice, findsOneWidget);
      expect(tester.widget<SwitchListTile>(choice).value, isTrue);
      expect(
        find.byKey(const ValueKey('switch_reminders_check')),
        findsNothing,
      );

      final import = find.byKey(const ValueKey('switch_import'));
      await tester.ensureVisible(import);
      await tester.pumpAndSettle();
      await tester.tap(import);
      await tester.pump();
      expect(sent.single.skipReminders, isTrue);
      await tester.pump();
      expect(
        find.byKey(const ValueKey('switch_banner_running')),
        findsOneWidget,
      );

      await tester.pump(const Duration(milliseconds: 60));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('switch_banner_finished')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('switch_created_clients')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('switch_created_expenses')),
        findsOneWidget,
      );
      expect(find.text('Client already exists'), findsOneWidget);
      expect(
        find.textContaining('No reminders were scheduled'),
        findsOneWidget,
      );
      // The read-back is not used when the server reports the import.
      expect(find.text('Arrived so far'), findsNothing);
    });

    testWidgets('the Free plan cap is said before Import', (tester) async {
      final s = session(hosted: true);
      final usage = ClientUsage(
        session: ValueNotifier<AuthSession?>(s),
        fetchCount: (_) => Future.value(4),
        watchQueued: (_) => Stream.value((creates: 0, removals: 0)),
      );
      addTearDown(usage.dispose);
      // Off a store build (or one that sells to the account), with Upgrade.
      debugStoreBillingOverride = false;
      addTearDown(() => debugStoreBillingOverride = null);
      await toCheck(tester, s: s, usage: usage);
      expect(
        find.text(
          'This import has 3 clients. The Free plan allows 5 and this '
          'company has 4, so the import would be refused.',
        ),
        findsOneWidget,
      );
      expect(find.text('Upgrade'), findsOneWidget);
    });

    testWidgets('a store build that sells nothing says the cap, without '
        'Upgrade', (tester) async {
      final s = session(hosted: true);
      final usage = ClientUsage(
        session: ValueNotifier<AuthSession?>(s),
        fetchCount: (_) => Future.value(4),
        watchQueued: (_) => Stream.value((creates: 0, removals: 0)),
      );
      addTearDown(usage.dispose);
      debugStoreBillingOverride = true;
      addTearDown(() => debugStoreBillingOverride = null);
      await toCheck(tester, s: s, usage: usage);
      expect(find.byKey(const ValueKey('switch_client_cap')), findsOneWidget);
      expect(find.text('Upgrade'), findsNothing);
    });

    testWidgets('under the cap it is said plainly', (tester) async {
      final s = session(hosted: true);
      final usage = ClientUsage(
        session: ValueNotifier<AuthSession?>(s),
        fetchCount: (_) => Future.value(1),
        watchQueued: (_) => Stream.value((creates: 0, removals: 0)),
      );
      addTearDown(usage.dispose);
      await toCheck(tester, s: s, usage: usage);
      expect(
        find.text(
          'The Free plan allows 5 clients. This company has 1, and this '
          'import adds up to 3.',
        ),
        findsOneWidget,
      );
    });

    for (final (name, size, scale, dir) in [
      ('desktop', const Size(1400, 1000), 1.0, TextDirection.ltr),
      ('phone at 2x text', const Size(390, 844), 2.0, TextDirection.ltr),
      ('phone, right to left', const Size(390, 844), 1.0, TextDirection.rtl),
    ]) {
      testWidgets('lays out on $name', (tester) async {
        await pump(
          tester,
          const SwitchSourceScreen(),
          session: session(),
          size: size,
          textScale: scale,
          direction: dir,
        );
        expect(tester.takeException(), isNull);
        await toCheck(
          tester,
          s: session(hosted: true),
          size: size,
          textScale: scale,
          direction: dir,
        );
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('switch_client_cap')), findsOneWidget);
      });
    }
  });

  group('Xero, and FreshBooks products and expenses, through the generic '
      'CSV', () {
    Future<SwitchImportViewModel> xeroToCheck(
      WidgetTester tester, {
      Size size = const Size(1400, 1600),
      double textScale = 1,
      TextDirection direction = TextDirection.ltr,
      List<String>? csvSent,
      Map<String, List<String>> fields = kCsvFields,
      Object? failCsv,
      Future<void>? holdCsv,
    }) async {
      late SwitchImportViewModel vm;
      await pump(
        tester,
        SwitchUploadScreen(
          source: SwitchSource.xero,
          createViewModel: (_, source) => vm = fakeVm(
            source,
            csvSent: csvSent,
            fields: fields,
            failCsv: failCsv,
            holdCsv: holdCsv,
          ),
        ),
        session: session(hosted: true),
        size: size,
        textScale: textScale,
        direction: direction,
      );
      expect(tester.takeException(), isNull);
      // The export steps name the columns; contacts are said to bring
      // suppliers as clients.
      expect(
        find.textContaining('It needs the ContactName column'),
        findsOneWidget,
      );
      await tester.runAsync(
        () => vm.addSources([
          file('SalesInvoices.csv', xeroInvoices),
          file('Contacts.csv', xeroContacts),
        ]),
      );
      await tester.pumpAndSettle();
      expect(find.text('Xero contacts export · 3 clients'), findsOneWidget);
      expect(
        find.text(
          'Xero invoices export · 4 invoices, 5 lines, 1 paid, '
          '1 credit note',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Optional: Xero products and services export'),
        findsOneWidget,
      );
      final next = find.byKey(const ValueKey('switch_continue'));
      await tester.ensureVisible(next);
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(next);
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      await tester.pumpAndSettle();
      expect(find.text('Ready to import'), findsOneWidget);
      return vm;
    }

    testWidgets('Check: each file\'s matched columns, the credit notes, '
        'voided and taxed invoices; one request; what is not included; '
        'Import sends clients, then invoices', (tester) async {
      final csvSent = <String>[];
      await xeroToCheck(tester, csvSent: csvSent);
      expect(
        find.byKey(const ValueKey('switch_matched_xeroContacts')),
        findsOneWidget,
      );
      // Of the contacts export's 73 columns, three go to the fields offered.
      expect(find.text('Matched 3 of 73 columns'), findsOneWidget);
      expect(find.text('Matched 5 of 44 columns'), findsOneWidget);
      expect(find.byKey(const ValueKey('switch_credit_notes')), findsOneWidget);
      expect(
        find.text(
          'Voided invoices in the invoices file: 1. They would come over as '
          'unpaid invoices and get reminders, so delete their rows from the '
          'file first.',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('Invoices with tax in the file: 1.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('suppliers come over as clients'),
        findsWidgets,
      );
      // One request: nothing waits on another.
      expect(find.byKey(const ValueKey('switch_parts_order')), findsNothing);
      // The client cap counts the contacts file.
      expect(find.byKey(const ValueKey('switch_client_cap')), findsOneWidget);

      // The mapping review opens on request, with React's field labels.
      final review = find.byKey(const ValueKey('switch_review_xeroContacts'));
      await tester.ensureVisible(review);
      await tester.pumpAndSettle();
      await tester.tap(review);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('switch_map_xeroContacts')),
        findsOneWidget,
      );
      expect(find.text('Client - Name'), findsOneWidget);

      final import = find.byKey(const ValueKey('switch_import'));
      await tester.ensureVisible(import);
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(import);
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      await tester.pumpAndSettle();
      expect(csvSent, ['client,invoice']);
      expect(find.text('Import started'), findsOneWidget);
      // One part: no list of parts.
      expect(find.byKey(const ValueKey('switch_parts')), findsNothing);
    });

    testWidgets('leaving is blocked while the files are being sent', (
      tester,
    ) async {
      final hold = Completer<void>();
      await xeroToCheck(tester, holdCsv: hold.future);
      bool canPop() => tester
          .widget<PopScope<Object?>>(
            find.byKey(const ValueKey('switch_pop_scope')),
          )
          .canPop;
      final screen = tester.element(find.byType(SwitchUploadScreen));
      final guard = screen.read<Services>().unsavedChangesGuard;
      expect(canPop(), isTrue);
      expect(guard.isBlocked, isFalse);
      final review = find.byKey(const ValueKey('switch_review_xeroContacts'));
      await tester.ensureVisible(review);
      await tester.tap(review);
      await tester.pumpAndSettle();
      final import = find.byKey(const ValueKey('switch_import'));
      await tester.ensureVisible(import);
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(import);
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      await tester.pump();
      expect(canPop(), isFalse);
      // The column pickers read as disabled and take no input.
      final fields = tester.widget<ImportColumnMapFields>(
        find.byType(ImportColumnMapFields),
      );
      expect(fields.enabled, isFalse);
      final dimmed = find.descendant(
        of: find.byType(ImportColumnMapFields),
        matching: find.byWidgetPredicate(
          (w) => w is Opacity && w.opacity == 0.5,
        ),
      );
      expect(dimmed, findsNWidgets(fields.columns.length));
      // The side menu, the palette and a company switch ask the guard, which
      // refuses with the reason and offers no Discard.
      expect(guard.isBlocked, isTrue);
      final leave = guard.confirmIfDirty(screen);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('Your files are being sent.'), findsOneWidget);
      expect(find.text('Discard'), findsNothing);
      await tester.tap(find.byType(PrimaryDialogAction));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(await leave, isFalse);
      // Back says so too, and stays.
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('Your files are being sent.'), findsOneWidget);
      await tester.tap(find.byType(PrimaryDialogAction));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      hold.complete();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Import started'), findsOneWidget);
      expect(canPop(), isTrue);
      expect(guard.isBlocked, isFalse);
    });

    testWidgets('an unmatched required field opens the review and keeps '
        'Import off', (tester) async {
      await xeroToCheck(
        tester,
        fields: {
          ...kCsvFields,
          'client': const ['contact.email'],
        },
      );
      expect(
        find.text(
          'Nothing is matched to Client - Name. Choose the column that holds '
          'it under Review columns.',
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('switch_map_xeroContacts')),
        findsOneWidget,
      );
      final import = tester.widget<FilledButton>(
        find.byKey(const ValueKey('switch_import')),
      );
      expect(import.onPressed, isNull);
    });

    testWidgets('FreshBooks: the generic files go after its importer, and a '
        'failure there is shown on Result', (tester) async {
      final csvSent = <String>[];
      late SwitchImportViewModel vm;
      await pump(
        tester,
        SwitchUploadScreen(
          source: SwitchSource.freshbooks,
          createViewModel: (_, source) => vm = fakeVm(
            source,
            csvSent: csvSent,
            failCsv: const ServerException(504, 'Gateway Timeout'),
          ),
        ),
        session: session(),
      );
      await tester.runAsync(
        () => vm.addSources([
          file('clients.csv', freshbooksClients),
          file('invoices.csv', freshbooksInvoices),
          file('items.csv', freshbooksItemsLike),
        ]),
      );
      await tester.pumpAndSettle();
      vm.assign(vm.files.last, SwitchFileKind.freshbooksItems);
      await tester.runAsync(vm.toCheck);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('switch_parts_order')), findsOneWidget);
      final import = find.byKey(const ValueKey('switch_import'));
      await tester.ensureVisible(import);
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(import);
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      await tester.pumpAndSettle();
      expect(csvSent, ['product']);
      expect(find.byKey(const ValueKey('switch_parts')), findsOneWidget);
      expect(find.text('Import started.'), findsOneWidget);
      expect(
        find.text(
          'It may have started. Wait for the email before importing this '
          'file again.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('FreshBooks: Check says expenses come without their client, '
        'until a column is matched to it', (tester) async {
      late SwitchImportViewModel vm;
      await pump(
        tester,
        SwitchUploadScreen(
          source: SwitchSource.freshbooks,
          createViewModel: (_, source) => vm = fakeVm(
            source,
            fields: {
              ...kCsvFields,
              'expense': const ['expense.amount', 'expense.client'],
            },
          ),
        ),
        session: session(),
      );
      await tester.runAsync(
        () => vm.addSources([
          file('clients.csv', freshbooksClients),
          file('invoices.csv', freshbooksInvoices),
          file('expenses.csv', freshbooksExpensesLike),
        ]),
      );
      vm.assign(vm.files.last, SwitchFileKind.freshbooksExpenses);
      await tester.runAsync(vm.toCheck);
      await tester.pumpAndSettle();
      expect(
        find.textContaining(
          'without their client unless you match a column to Expense - Client',
        ),
        findsOneWidget,
      );
      vm.setColumn(vm.csvFiles.single, 0, 'expense.client');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('switch_expenses_no_client')),
        findsNothing,
      );
    });

    testWidgets('FreshBooks: a CSV it can\'t recognise may be imported as '
        'products or expenses', (tester) async {
      late SwitchImportViewModel vm;
      await pump(
        tester,
        SwitchUploadScreen(
          source: SwitchSource.freshbooks,
          createViewModel: (_, source) => vm = fakeVm(source),
        ),
        session: session(),
      );
      expect(find.textContaining('a later step'), findsNothing);
      await tester.runAsync(
        () => vm.addSources([
          file('clients.csv', freshbooksClients),
          file('invoices.csv', freshbooksInvoices),
          file('items.csv', freshbooksItemsLike),
        ]),
      );
      await tester.pumpAndSettle();
      expect(find.text('Optional: FreshBooks items export'), findsOneWidget);
      final asProducts = find.byKey(
        const ValueKey('switch_assign_freshbooksItems'),
      );
      expect(asProducts, findsOneWidget);
      await tester.ensureVisible(asProducts);
      await tester.pumpAndSettle();
      await tester.tap(asProducts);
      await tester.pumpAndSettle();
      expect(find.text('FreshBooks items export · 2 products'), findsOneWidget);
      expect(find.text('Optional: FreshBooks items export'), findsNothing);
      expect(find.text('Optional: FreshBooks expenses export'), findsOneWidget);
    });

    for (final (name, size, scale, dir) in [
      ('desktop', const Size(1400, 1000), 1.0, TextDirection.ltr),
      ('phone at 2x text', const Size(390, 844), 2.0, TextDirection.ltr),
      ('phone, right to left', const Size(390, 844), 1.0, TextDirection.rtl),
    ]) {
      testWidgets('Xero lays out on $name, the review open', (tester) async {
        await xeroToCheck(tester, size: size, textScale: scale, direction: dir);
        expect(tester.takeException(), isNull);
        final review = find.byKey(const ValueKey('switch_review_xeroInvoices'));
        await tester.ensureVisible(review);
        await tester.pumpAndSettle();
        await tester.tap(review);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey('switch_map_xeroInvoices')),
          findsOneWidget,
        );
      });
    }
  });

  testWidgets('a sample value reads left to right in a right-to-left '
      'language', (tester) async {
    await pump(
      tester,
      Material(
        child: ImportColumnMapFields(
          columns: const ['Total'],
          sample: const ['-1,234.50 USD'],
          available: const ['invoice.amount'],
          map: const {},
          onChanged: (_, _) {},
        ),
      ),
      session: session(),
      direction: TextDirection.rtl,
    );
    expect(
      find.byWidgetPredicate((w) => w is LtrText && w.data == '-1,234.50 USD'),
      findsOneWidget,
    );
  });
}
