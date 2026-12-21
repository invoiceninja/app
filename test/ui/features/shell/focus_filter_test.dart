import 'dart:async';

import 'package:admin/app/focus_filter_controller.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/services/home_widget_bridge.dart';
import 'package:admin/domain/focus_filter.dart';
import 'package:admin/ui/features/shell/widgets/company_picker.dart';
import 'package:admin/ui/features/shell/widgets/focus_filter_banner.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '_shell_test_helpers.dart';

/// The Focus filter in the shell (docs/focus-filter.md): the switcher's row
/// and list, and the banner's choice between a silent switch and an offer.
class _FakeBridge extends HomeWidgetBridge {
  _FakeBridge() : super(supported: true);

  FocusFilter? next = FocusFilter.none;
  final changes = StreamController<void>.broadcast();

  @override
  Future<FocusFilter?> focusFilter({bool reconcile = true}) async => next;

  @override
  Stream<void> get focusChanged => changes.stream;
}

const _companies = [
  FakeCompany(id: 'c1', name: 'Acme Co', token: 'tok-c1'),
  FakeCompany(id: 'c2', name: 'Stark Industries', token: 'tok-c2'),
  FakeCompany(id: 'c3', name: 'Wayne Enterprises', token: 'tok-c3'),
];

Future<void> _drain(WidgetTester tester, ShellFixture fixture) async {
  fixture.services.refreshScheduler.stop();
  fixture.services.recentlyViewed.dispose();
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpAndSettle();
}

void main() {
  late _FakeBridge bridge;

  setUp(() => bridge = _FakeBridge());
  tearDown(() => bridge.changes.close());

  Future<(ShellFixture, FocusFilterController)> setUpFixture(
    WidgetTester tester, {
    String current = 'c1',
    FocusFilter filter = const FocusFilter(companyId: 'c2', seq: 1),
  }) async {
    final fixture = await buildFixture(
      companies: _companies,
      currentCompanyId: current,
    );
    addTearDown(fixture.dispose);
    // As `main` does at boot: the handled record is read from a loaded store.
    await fixture.services.devicePrefs.load();
    bridge.next = filter;
    final controller = FocusFilterController(
      bridge: bridge,
      prefs: fixture.services.devicePrefs,
      session: fixture.services.auth.session,
      supported: true,
      lifecycle: () => AppLifecycleState.resumed,
    );
    addTearDown(controller.dispose);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    return (fixture, controller);
  }

  Widget host(ShellFixture fixture, FocusFilterController c, Widget child) =>
      wrapWithShell(
        fixture.services,
        ChangeNotifierProvider<FocusFilterController>.value(
          value: c,
          child: child,
        ),
      );

  group('the switcher', () {
    testWidgets('lists only the filter\'s company and the active one, with '
        'Show all', (tester) async {
      final (fixture, c) = await setUpFixture(tester);
      c.start();
      await tester.pumpWidget(
        host(fixture, c, const CompanyPicker(fillWidth: true)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Focus filter on'), findsOneWidget);
      expect(find.text('Showing only Stark Industries'), findsOneWidget);
      expect(find.text('Acme Co'), findsOneWidget, reason: 'the active one');
      expect(find.text('Stark Industries'), findsOneWidget);
      expect(find.text('Set by your Focus'), findsOneWidget);
      expect(find.text('Wayne Enterprises'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('focus_filter_show_all')));
      await tester.pumpAndSettle();
      expect(find.text('Focus filter paused'), findsOneWidget);
      expect(find.text('Wayne Enterprises'), findsOneWidget);
      expect(c.paused, isTrue);

      await tester.tap(find.byKey(const ValueKey('focus_filter_turn_back_on')));
      await tester.pumpAndSettle();
      expect(find.text('Wayne Enterprises'), findsNothing);
      await _drain(tester, fixture);
    });

    testWidgets('no row and every company with no filter on', (tester) async {
      final (fixture, c) = await setUpFixture(tester, filter: FocusFilter.none);
      c.start();
      await tester.pumpWidget(
        host(fixture, c, const CompanyPicker(fillWidth: true)),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('focus_filter_row')), findsNothing);
      expect(find.text('Wayne Enterprises'), findsOneWidget);
      await _drain(tester, fixture);
    });
  });

  group('the banner', () {
    testWidgets('arrived while away with nothing to ask: switches silently, '
        'says so with Undo', (tester) async {
      final (fixture, c) = await setUpFixture(tester);
      await tester.pumpWidget(
        host(fixture, c, const Column(children: [FocusFilterBanner()])),
      );
      await tester.pumpAndSettle();

      expect(fixture.services.auth.session.value?.currentCompanyId, 'c2');
      expect(
        find.text('Switched to Stark Industries for your Focus'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('focus_filter_banner')), findsNothing);
      final handled = FocusFilterHandled.decode(
        fixture.services.devicePrefs.read(DevicePrefKeys.focusFilterHandled),
      );
      expect(handled?.paused, isFalse, reason: 'applied, never again');

      // Undo goes back and pauses the filter for this activation.
      await tester.tap(find.text('UNDO'));
      await tester.pumpAndSettle();
      expect(fixture.services.auth.session.value?.currentCompanyId, 'c1');
      expect(c.paused, isTrue);
      expect(c.wantsSwitch, isFalse);
      await _drain(tester, fixture);
    });

    testWidgets('unsynced changes: the banner, never a switch or a dialog of '
        'its own', (tester) async {
      final (fixture, c) = await setUpFixture(tester);
      await fixture.db.outboxDao.enqueue(
        OutboxCompanion.insert(
          companyId: 'c1',
          entityType: 'client',
          entityId: 'x',
          mutationKind: 'update',
          payload: '{}',
          idempotencyKey: 'k',
          createdAt: 0,
          nextAttemptAt: 0,
          requiresPassword: const Value(false),
        ),
      );
      await tester.pumpWidget(
        host(fixture, c, const Column(children: [FocusFilterBanner()])),
      );
      await tester.pumpAndSettle();

      expect(fixture.services.auth.session.value?.currentCompanyId, 'c1');
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        find.text('Your Focus is set to Stark Industries'),
        findsOneWidget,
      );
      expect(
        find.text("Changes in Acme Co haven't synced yet."),
        findsOneWidget,
      );

      // Switch goes through the guarded switch, which asks its question.
      await tester.tap(find.byKey(const ValueKey('focus_filter_switch')));
      await tester.pumpAndSettle();
      expect(find.text('Unsynced changes'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(fixture.services.auth.session.value?.currentCompanyId, 'c1');
      expect(
        find.byKey(const ValueKey('focus_filter_banner')),
        findsOneWidget,
        reason: 'a cancelled prompt leaves the offer',
      );

      // Not now pauses it until the Focus changes.
      await tester.tap(find.byKey(const ValueKey('focus_filter_not_now')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('focus_filter_banner')), findsNothing);
      expect(c.paused, isTrue);
      await _drain(tester, fixture);
    });

    testWidgets('a change that arrives in front is offered, not switched', (
      tester,
    ) async {
      final (fixture, c) = await setUpFixture(tester, filter: FocusFilter.none);
      await tester.pumpWidget(
        host(fixture, c, const Column(children: [FocusFilterBanner()])),
      );
      await tester.pumpAndSettle();
      bridge.next = const FocusFilter(companyId: 'c2', seq: 2);
      bridge.changes.add(null);
      await tester.pumpAndSettle();

      expect(fixture.services.auth.session.value?.currentCompanyId, 'c1');
      expect(find.text("Switch when you're ready."), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('focus_filter_switch')));
      await tester.pumpAndSettle();
      expect(fixture.services.auth.session.value?.currentCompanyId, 'c2');
      expect(find.byKey(const ValueKey('focus_filter_banner')), findsNothing);
      await _drain(tester, fixture);
    });

    testWidgets('already in the filter\'s company: nothing happens', (
      tester,
    ) async {
      final (fixture, c) = await setUpFixture(tester, current: 'c2');
      await tester.pumpWidget(
        host(fixture, c, const Column(children: [FocusFilterBanner()])),
      );
      await tester.pumpAndSettle();
      expect(fixture.services.auth.session.value?.currentCompanyId, 'c2');
      expect(find.byKey(const ValueKey('focus_filter_banner')), findsNothing);
      expect(find.textContaining('for your Focus'), findsNothing);
      await _drain(tester, fixture);
    });
  });
}
