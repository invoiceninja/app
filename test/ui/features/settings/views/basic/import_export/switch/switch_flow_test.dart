import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/services/import_api.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/domain/switch_import/switch_import.dart';
import 'package:admin/domain/upgrade/client_usage.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/domain/upgrade/store_build.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/switch/switch_entry_card.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/switch/switch_import_view_model.dart';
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
}) {
  var imported = false;
  return SwitchImportViewModel(
    source: source,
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
    testWidgets('limits in words, Xero left off, QuickBooks behind its '
        'own gate', (tester) async {
      await pump(
        tester,
        const SwitchSourceScreen(),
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
      // Xero is left off until its import lands (kSwitchXeroReady).
      expect(find.byKey(const ValueKey('switch_tile_xero')), findsNothing);
      expect(find.text('Xero'), findsNothing);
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
}
