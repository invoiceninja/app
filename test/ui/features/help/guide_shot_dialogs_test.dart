import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/guide_shot_flags.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/domain/help/help_dialogs.dart';
import 'package:admin/ui/core/detail/entity_detail_actions_row.dart';
import 'package:admin/ui/core/detail/entity_quick_actions.dart';
import 'package:admin/ui/features/help/guide_shot_dialogs.dart';
import 'package:admin/ui/features/help/guide_shot_hooks.dart';

import '../../../_localization_helper.dart';
import 'guide_shot_test_support.dart';

enum _Action {
  edit,
  sendEmail,
  runTemplate,
  convertToInvoice,
  markSent,
  cloneGroup,
  clone,
  cloneToCredit,
  merge,
}

/// `openDialog('@name', {entity, id})` the way the capture tool calls it: a
/// record-bound dialog opens through the record's own action, so the shot
/// shows what a tap shows, and nothing it opens saves anything.
void main() {
  setUp(() => GuideShotFlags.debugEnabled = true);
  tearDown(() => GuideShotFlags.debugEnabled = false);

  test('every name is the guide\'s or one proposed to it, and the proposed '
      'ones stay out of the help topics until claimed', () {
    for (final name in GuideShotDialogs.record.keys) {
      expect(
        HelpDialogs.byName(name) != null ||
            GuideShotDialogs.unclaimed.containsKey(name),
        isTrue,
        reason: name,
      );
    }
    for (final name in GuideShotDialogs.unclaimed.keys) {
      expect(HelpDialogs.byName(name), isNull, reason: name);
    }
    // The first batch the guide asked for.
    expect(
      GuideShotHooks.dialogNames,
      containsAll([
        'enter_payment',
        'apply_payment',
        'apply_credit',
        'refund',
        'merge',
        'merge_into',
        'clone',
        'convert_to_invoice',
        'convert_to_project',
        'convert_to_purchase_order',
        'convert_to_expense',
        'run_template',
        'increase_prices',
        'new_transaction_rule',
        'send_email',
        'company_menu',
      ]),
    );
  });

  testWidgets('a record\'s action opens its dialog, by name and with the '
      'record\'s id', (tester) async {
    final h = await _pump(tester);
    final result = await drive(
      tester,
      GuideShotHooks.run('openDialog', {
        'name': '@run_template',
        'entity': 'invoices',
        'id': 'inv1',
      }),
    );
    await tester.pumpAndSettle();
    expect(result, {'ok': true});
    expect(
      h.router.routerDelegate.currentConfiguration.uri.path,
      '/invoices/inv1',
    );
    expect(find.text('Run template dialog'), findsOneWidget);

    // Closed the way the tool closes it: no answer, so nothing runs.
    expect(await drive(tester, GuideShotHooks.run('dismiss', {})), 1);
    await tester.pumpAndSettle();
    expect(find.text('Run template dialog'), findsNothing);
  });

  testWidgets('a quick-action-only action (Merge) opens too', (tester) async {
    await _pump(tester);
    final result = await drive(
      tester,
      GuideShotHooks.run('openDialog', {'name': 'merge'}),
    );
    await tester.pumpAndSettle();
    expect(result, {'ok': true});
    expect(find.text('Merge dialog'), findsOneWidget);
  });

  testWidgets('a confirmed verb shows only its question: whatever the answer, '
      'the verb never runs', (tester) async {
    final h = await _pump(tester);
    final result = await drive(
      tester,
      GuideShotHooks.run('openDialog', {'name': '@convert_to_invoice'}),
    );
    await tester.pumpAndSettle();
    expect(result, {'ok': true});
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('Convert to invoice'), findsWidgets);
    // Even the confirm button runs nothing.
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(FilledButton),
      ),
    );
    await tester.pumpAndSettle();
    expect(h.ran, isEmpty);
  });

  testWidgets('Clone opens its fly-out from the record\'s menu', (
    tester,
  ) async {
    await _pump(tester);
    final result = await drive(
      tester,
      GuideShotHooks.run('openDialog', {'name': 'clone'}),
    );
    await tester.pumpAndSettle();
    expect(result, {'ok': true});
    expect(find.text('Clone to credit'), findsOneWidget);
  });

  testWidgets('a name the record does not offer, or no name at all, opens '
      'nothing', (tester) async {
    final h = await _pump(tester);
    expect(
      await drive(
        tester,
        GuideShotHooks.run('openDialog', {'name': '@apply_credit'}),
      ),
      {'ok': false, 'why': 'nothing opens apply_credit here'},
    );
    expect(
      (await drive(
            tester,
            GuideShotHooks.run('openDialog', {'name': '@mark_sent'}),
          )
          as Map)['ok'],
      isFalse,
    );
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(h.ran, isEmpty);
  });

  testWidgets('on a phone, Send Email, Run Template and Clone\'s fly-out open '
      'from the ⋮, though the quick actions come first and show Clone as a '
      'tile', (tester) async {
    final h = await _pumpPhone(tester);

    // Clone: the bar's group, never the tile's plain clone (it would open
    // the clone editor rather than the fly-out).
    expect(
      await drive(tester, GuideShotHooks.run('openDialog', {'name': 'clone'})),
      {'ok': true},
    );
    await tester.pumpAndSettle();
    expect(find.text('Clone to credit'), findsOneWidget);
    expect(h.ran, isEmpty);
    await drive(tester, GuideShotHooks.run('dismiss', {}));
    await tester.pumpAndSettle();
    expect(find.text('Clone to credit'), findsNothing);

    // Send Email is the record's own screen, a route of its own, as the
    // app's action goes to it.
    expect(
      await drive(
        tester,
        GuideShotHooks.run('openDialog', {'name': '@send_email'}),
      ),
      {'ok': true},
    );
    await tester.pumpAndSettle();
    expect(find.text('Send email screen'), findsOneWidget);
    expect(
      h.router.routerDelegate.currentConfiguration.uri.toString(),
      '/invoices/inv1/email?view=full',
    );
    await drive(tester, GuideShotHooks.run('go', {'route': '/invoices/inv1'}));
    await tester.pumpAndSettle();

    expect(
      await drive(
        tester,
        GuideShotHooks.run('openDialog', {'name': '@run_template'}),
      ),
      {'ok': true},
    );
    await tester.pumpAndSettle();
    expect(find.text('Run template dialog'), findsOneWidget);
    expect(h.ran, isEmpty);
  });

  testWidgets('New Transaction Rule is its route', (tester) async {
    final h = await _pump(tester);
    await drive(
      tester,
      GuideShotHooks.run('openDialog', {'name': 'new_transaction_rule'}),
    );
    await tester.pumpAndSettle();
    expect(
      h.router.routerDelegate.currentConfiguration.uri.path,
      '/settings/bank_accounts/transaction_rules/new',
    );
  });
}

class _Harness {
  _Harness(this.router);
  final GoRouter router;
  final ran = <_Action>[];
}

Future<_Harness> _pump(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(1400, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  late _Harness h;
  final navigatorKey = GlobalKey<NavigatorState>();

  Widget record(BuildContext context) {
    EntityActionItem<_Action> item(
      _Action kind,
      String label, {
      bool confirm = false,
      VoidCallback? onTap,
      List<EntityActionItem<_Action>>? children,
    }) => EntityActionItem<_Action>(
      kind: kind,
      icon: Icons.circle,
      label: label,
      enabled: true,
      confirm: confirm,
      children: children,
      onTap: children != null ? null : onTap ?? () => h.ran.add(kind),
    );

    Future<void> dialog(String text) => showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(content: Text(text)),
    );

    return Scaffold(
      body: Column(
        children: [
          EntityDetailActionsRow<_Action>(
            items: [
              item(
                _Action.runTemplate,
                'Run template',
                onTap: () => dialog('Run template dialog'),
              ),
              item(
                _Action.convertToInvoice,
                'Convert to invoice',
                confirm: true,
              ),
              item(_Action.markSent, 'Mark sent', confirm: true),
              item(
                _Action.cloneGroup,
                'Clone',
                children: [
                  item(_Action.clone, 'Clone'),
                  item(_Action.cloneToCredit, 'Clone to credit'),
                ],
              ),
            ],
          ),
          EntityQuickActions<_Action>(
            priority: [
              EntityQuickAction(
                item: item(
                  _Action.merge,
                  'Merge',
                  onTap: () => dialog('Merge dialog'),
                ),
                shortLabel: 'Merge',
              ),
            ],
          ),
        ],
      ),
    );
  }

  final router = GoRouter(
    navigatorKey: navigatorKey,
    initialLocation: '/invoices/inv0',
    routes: [
      GoRoute(path: '/invoices/:id', builder: (c, _) => record(c)),
      GoRoute(
        path: '/settings/bank_accounts/transaction_rules/new',
        builder: (_, _) => const Text('new rule'),
      ),
    ],
  );
  addTearDown(router.dispose);
  h = _Harness(router);
  await tester.pumpWidget(
    Provider<Services>.value(
      value: _ConfirmServices(),
      child: MaterialApp.router(
        theme: buildInTheme(InTheme.lightSand),
        routerConfig: router,
        localizationsDelegates: kTestLocalizationsDelegates,
      ),
    ),
  );
  await tester.pumpAndSettle();
  GuideShotHooks.bind(
    router: router,
    services: _ConfirmServices(),
    contextOf: () => navigatorKey.currentContext,
  );
  return h;
}

/// A record on a phone: the quick actions above the compact bar (Edit and
/// its ⋮), and a Clone tile that is the Clone group's plain `clone`.
Future<_Harness> _pumpPhone(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(400, 800));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  late _Harness h;
  final navigatorKey = GlobalKey<NavigatorState>();

  Widget record(BuildContext context) {
    EntityActionItem<_Action> item(
      _Action kind,
      String label, {
      VoidCallback? onTap,
      List<EntityActionItem<_Action>>? children,
      bool edit = false,
    }) => EntityActionItem<_Action>(
      kind: kind,
      icon: Icons.circle,
      label: label,
      enabled: true,
      isPrimary: edit,
      isEdit: edit,
      children: children,
      onTap: children != null ? null : onTap ?? () => h.ran.add(kind),
    );

    Future<void> dialog(String text) => showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(content: Text(text)),
    );

    return Scaffold(
      body: Column(
        children: [
          EntityQuickActions<_Action>(
            priority: [
              EntityQuickAction(
                item: item(_Action.clone, 'Clone'),
                shortLabel: 'Clone',
              ),
            ],
          ),
          SizedBox(
            width: 400,
            child: EntityDetailActionsRow<_Action>(
              items: [
                item(_Action.edit, 'Edit', edit: true),
                item(
                  _Action.sendEmail,
                  'Send email',
                  // The record's Send Email screen, as the app goes to it.
                  onTap: () =>
                      GoRouter.of(context).go('/invoices/inv1/email?view=full'),
                ),
                item(
                  _Action.runTemplate,
                  'Run template',
                  onTap: () => dialog('Run template dialog'),
                ),
                item(
                  _Action.cloneGroup,
                  'Clone',
                  children: [
                    item(_Action.clone, 'Clone'),
                    item(_Action.cloneToCredit, 'Clone to credit'),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  final router = GoRouter(
    navigatorKey: navigatorKey,
    initialLocation: '/invoices/inv1',
    routes: [
      GoRoute(
        path: '/invoices/:id',
        builder: (c, _) => record(c),
        routes: [
          GoRoute(
            path: 'email',
            builder: (_, _) => const Scaffold(body: Text('Send email screen')),
          ),
        ],
      ),
    ],
  );
  addTearDown(router.dispose);
  h = _Harness(router);
  await tester.pumpWidget(
    Provider<Services>.value(
      value: _ConfirmServices(),
      child: MaterialApp.router(
        theme: buildInTheme(InTheme.lightSand),
        routerConfig: router,
        localizationsDelegates: kTestLocalizationsDelegates,
      ),
    ),
  );
  await tester.pumpAndSettle();
  GuideShotHooks.bind(
    router: router,
    services: _ConfirmServices(),
    contextOf: () => navigatorKey.currentContext,
  );
  return h;
}

class _ConfirmServices implements Services {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('touched ${invocation.memberName}');
}
