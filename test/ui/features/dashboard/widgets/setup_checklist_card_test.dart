import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/welcome_controller.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/domain/setup_checklist.dart';
import 'package:admin/ui/features/dashboard/view_models/setup_checklist_view_model.dart';
import 'package:admin/ui/features/dashboard/widgets/setup_checklist_card.dart';
import 'package:admin/ui/features/settings/state/settings_reveal_controller.dart';

import '../../shell/_shell_test_helpers.dart';

/// The dashboard's "Start getting paid" checklist (docs/first-run-welcome.md).
void main() {
  late WelcomeController welcome;

  setUp(() {
    welcome = WelcomeController(
      prefs: DevicePrefsStore(null),
      currentUserKey: () => null,
      isDemoBuild: false,
      demoMode: false,
    );
  });
  tearDown(() => welcome.dispose());

  Future<ShellFixture> fixture() async {
    final f = await buildFixture(
      companies: const [FakeCompany(id: 'c1', name: 'Acme Studio')],
      currentCompanyId: 'c1',
      closeStreamsSynchronously: true,
    );
    f.services.refreshScheduler.stop();
    return f;
  }

  Future<List<String>> pumpSlot(WidgetTester tester, ShellFixture f) async {
    final opened = <String>[];
    await tester.pumpWidget(
      wrapWithShell(
        f.services,
        ChangeNotifierProvider<WelcomeController?>.value(
          value: welcome,
          child: ListView(
            children: [
              DashboardSetupChecklistSlot(
                companyId: 'c1',
                onNavigate: opened.add,
              ),
              const Text('below'),
            ],
          ),
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    return opened;
  }

  testWidgets('a company whose setup never ran shows nothing', (tester) async {
    final f = await fixture();
    addTearDown(f.dispose);
    await pumpSlot(tester, f);
    expect(find.byKey(const ValueKey('setup_checklist')), findsNothing);
    expect(find.text('below'), findsOneWidget);
  });

  testWidgets('starts one in, with clients next', (tester) async {
    final f = await fixture();
    addTearDown(f.dispose);
    await welcome.noteSetupCompleted(userKey: null, companyId: 'c1');
    final opened = await pumpSlot(tester, f);
    expect(find.text('Start getting paid'), findsOneWidget);
    expect(find.text('1 of 6 complete'), findsOneWidget);
    // Every step is named, in order, and only the next has a button.
    final lefts = [
      for (final id in [
        'business',
        'clients',
        'logo',
        'terms',
        'invoice',
        'payments',
      ])
        tester.getTopLeft(find.byKey(ValueKey('setup_checklist_step_$id'))).dx,
    ];
    expect(lefts, [...lefts]..sort());
    expect(find.text('Get paid online'), findsOneWidget);
    expect(find.byKey(const ValueKey('setup_checklist_logo')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('setup_checklist_clients')));
    await tester.tap(find.byKey(const ValueKey('setup_checklist_import')));
    expect(opened, [kChecklistClientRoute, kChecklistImportRoute]);
  });

  testWidgets('tapping a step shows it, and a done one does nothing', (
    tester,
  ) async {
    final f = await fixture();
    addTearDown(f.dispose);
    await welcome.noteSetupCompleted(userKey: null, companyId: 'c1');
    final opened = await pumpSlot(tester, f);
    await tester.tap(
      find.byKey(const ValueKey('setup_checklist_step_invoice')),
    );
    await tester.pump();
    expect(opened, isEmpty);
    expect(find.byKey(const ValueKey('setup_checklist_clients')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('setup_checklist_invoice')));
    expect(opened, [kChecklistInvoiceRoute]);
    await tester.tap(
      find.byKey(const ValueKey('setup_checklist_step_business')),
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey('setup_checklist_invoice')),
      findsOneWidget,
    );
  });

  testWidgets('a screen reader hears each step, done or not', (tester) async {
    final handle = tester.ensureSemantics();
    final f = await fixture();
    addTearDown(f.dispose);
    await welcome.noteSetupCompleted(userKey: null, companyId: 'c1');
    await pumpSlot(tester, f);
    expect(
      tester.getSemantics(
        find.byKey(const ValueKey('setup_checklist_step_business')),
      ),
      isSemantics(label: 'Set up your business, Done', isChecked: true),
    );
    expect(
      tester.getSemantics(
        find.byKey(const ValueKey('setup_checklist_step_logo')),
      ),
      isSemantics(
        label: 'Add your logo, Step 3',
        isChecked: false,
        isButton: true,
        hasTapAction: true,
      ),
    );
    handle.dispose();
  });

  testWidgets('a logo still uploading counts as done', (tester) async {
    final f = await fixture();
    addTearDown(f.dispose);
    await welcome.noteSetupCompleted(userKey: null, companyId: 'c1');
    await f.services.company.uploadLogo(
      companyId: 'c1',
      source: BytesUploadSource(Uint8List.fromList([1]), 'logo.png'),
    );
    await pumpSlot(tester, f);
    expect(find.text('Uploading…'), findsOneWidget);
    expect(find.text('2 of 6 complete'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('setup_checklist_step_logo')));
    await tester.pump();
    expect(find.byKey(const ValueKey('setup_checklist_logo')), findsNothing);
  });

  testWidgets('Hide puts it away, and Undo brings it back', (tester) async {
    final f = await fixture();
    addTearDown(f.dispose);
    await welcome.noteSetupCompleted(userKey: null, companyId: 'c1');
    await pumpSlot(tester, f);
    await tester.tap(find.byKey(const ValueKey('setup_checklist_hide')));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(welcome.showsChecklist('c1'), isFalse);
    expect(find.text('Checklist hidden'), findsOneWidget);
    await tester.tap(find.text('UNDO'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(welcome.showsChecklist('c1'), isTrue);
    expect(find.text('Start getting paid'), findsOneWidget);
  });

  testWidgets('a narrow phone at 2x text puts the buttons under the text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final f = await fixture();
    addTearDown(f.dispose);
    await welcome.noteSetupCompleted(userKey: null, companyId: 'c1');
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(360, 1400),
          textScaler: TextScaler.linear(2),
        ),
        child: wrapWithShell(
          f.services,
          ChangeNotifierProvider<WelcomeController?>.value(
            value: welcome,
            child: ListView(
              children: [
                DashboardSetupChecklistSlot(
                  companyId: 'c1',
                  onNavigate: (_) {},
                ),
              ],
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(tester.takeException(), isNull);
    final title = tester.getRect(find.text('Add your clients'));
    final button = tester.getRect(
      find.byKey(const ValueKey('setup_checklist_clients')),
    );
    expect(button.top, greaterThan(title.bottom));
  });

  testWidgets('a phone numbers the steps and names only the one in hand', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final f = await fixture();
    addTearDown(f.dispose);
    await welcome.noteSetupCompleted(userKey: null, companyId: 'c1');
    final opened = await pumpSlot(tester, f);
    expect(find.text('1 of 6 complete'), findsOneWidget);
    expect(find.text('Set up your business'), findsNothing);
    expect(find.text('Add your clients'), findsOneWidget);
    expect(find.text('Send your first invoice'), findsNothing);
    final step = find.byKey(const ValueKey('setup_checklist_step_invoice'));
    expect(tester.getSize(step).height, greaterThanOrEqualTo(44));
    await tester.tap(step);
    await tester.pump();
    expect(find.text('Send your first invoice'), findsOneWidget);
    // The words lead where the button does.
    await tester.tap(
      find.byKey(const ValueKey('setup_checklist_text_invoice')),
    );
    expect(opened, [kChecklistInvoiceRoute]);
  });

  // Payment terms and reminders, which new users miss most: a step of its
  // own before the first invoice, opening both pages, and done once the
  // company has terms or a reminder on.
  testWidgets('the terms step opens payment terms and reminders', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final f = await fixture();
    addTearDown(f.dispose);
    await welcome.noteSetupCompleted(userKey: null, companyId: 'c1');
    final reveal = SettingsRevealController();
    addTearDown(reveal.dispose);
    final opened = <String>[];
    await tester.pumpWidget(
      wrapWithShell(
        f.services,
        MultiProvider(
          providers: [
            ChangeNotifierProvider<WelcomeController?>.value(value: welcome),
            ChangeNotifierProvider<SettingsRevealController?>.value(
              value: reveal,
            ),
          ],
          child: ListView(
            children: [
              DashboardSetupChecklistSlot(
                companyId: 'c1',
                onNavigate: opened.add,
              ),
            ],
          ),
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    final step = find.byKey(const ValueKey('setup_checklist_step_terms'));
    expect(
      tester.getTopLeft(step).dx,
      greaterThan(
        tester
            .getTopLeft(find.byKey(const ValueKey('setup_checklist_step_logo')))
            .dx,
      ),
    );
    expect(
      tester.getTopLeft(step).dx,
      lessThan(
        tester
            .getTopLeft(
              find.byKey(const ValueKey('setup_checklist_step_invoice')),
            )
            .dx,
      ),
    );
    await tester.tap(step);
    await tester.pump();
    expect(find.text('Set terms and reminders'), findsNWidgets(2));
    await tester.tap(find.byKey(const ValueKey('setup_checklist_terms')));
    expect(reveal.request?.route, kChecklistTermsRoute);
    expect(reveal.request?.label, 'Invoice Payment Terms');
    await tester.tap(find.byKey(const ValueKey('setup_checklist_reminders')));
    expect(opened, [kChecklistTermsRoute, kChecklistRemindersRoute]);

    // Net 30 set on the company (here or on the web) ticks it.
    final company = (await f.services.company.get('c1'))!;
    await f.services.company.updateCompany(
      draft: company.copyWith(
        settings: company.settings.copyWith(paymentTerms: '30'),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('2 of 6 complete'), findsOneWidget);
    expect(
      tester.getSemantics(step),
      isSemantics(label: 'Set terms and reminders, Done', isChecked: true),
    );
    handle.dispose();
  });

  testWidgets('a non-admin never sees it', (tester) async {
    final f = await buildFixture(
      companies: const [
        FakeCompany(
          id: 'c1',
          name: 'Acme Studio',
          isAdmin: false,
          isOwner: false,
          permissions: 'view_client',
        ),
      ],
      currentCompanyId: 'c1',
      closeStreamsSynchronously: true,
    );
    f.services.refreshScheduler.stop();
    addTearDown(f.dispose);
    await welcome.noteSetupCompleted(userKey: null, companyId: 'c1');
    await pumpSlot(tester, f);
    expect(find.byKey(const ValueKey('setup_checklist')), findsNothing);
  });

  testWidgets('the optional Tap to Pay on iPhone row: only where it is '
      'offered, last, and never counted', (tester) async {
    final f = await fixture();
    addTearDown(f.dispose);
    final changes = ChangeNotifier();
    addTearDown(changes.dispose);
    bool? offered;
    final vm = SetupChecklistViewModel(
      db: f.services.db,
      companyId: 'c1',
      session: f.services.auth.session,
      welcome: welcome,
      tapToPay: () => offered,
      tapToPayChanges: changes,
    );
    addTearDown(vm.dispose);
    var told = 0;
    vm.addListener(() => told++);
    expect(
      vm.rows.map((r) => r.item),
      isNot(contains(SetupChecklistItem.tapToPay)),
      reason: 'not offered: someone who cannot finish it never sees it',
    );
    offered = false;
    changes.notifyListeners();
    expect(told, greaterThan(0));
    expect(vm.rows.last.item, SetupChecklistItem.tapToPay);
    expect(countedTotal(vm.rows), 6);
    expect(nextChecklistItem(vm.rows), isNot(SetupChecklistItem.tapToPay));
    offered = true;
    expect(vm.rows.last.isComplete, isTrue);
    expect(completedCount(vm.rows), lessThan(6));
  });
}
