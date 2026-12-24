// The caret of a new record's form opened in the slide-over pane, beside the
// list whose New button the user clicked (invoiceninja/app#276).
//
// `create_form_autofocus_test.dart` mounts each form alone, where nothing else
// holds the focus. In the app the list's resting node does, and a picker —
// which focuses itself late — took that for a field the user was in.

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/router.dart';
import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/ui/core/edit/create_autofocus.dart';
import 'package:admin/ui/core/widgets/field_label.dart';
import 'package:admin/ui/core/widgets/focus_owner_keeper.dart';
import 'package:admin/ui/features/payments/views/payment_edit_screen.dart';
import 'package:admin/ui/features/payments/views/payment_list_screen.dart';
import 'package:admin/ui/features/tasks/views/task_edit_screen.dart';

import '../../../_support/record_screen_harness.dart';

const _acme = 'Acme Corporation';
const _formKey = ValueKey('form');

/// The label of the text field holding the caret; null when none does.
String? _focusedField() {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return null;
  var inText = context.widget is EditableText;
  String? label;
  context.visitAncestorElements((e) {
    final w = e.widget;
    if (w is EditableText) inText = true;
    if (inText && w is LabeledField) {
      label = w.label;
      return false;
    }
    return true;
  });
  return inText ? label : null;
}

/// The payment list in its real route block, New opening [form] beside it.
void _paneTest(
  String description, {
  required Widget Function() form,
  required Future<void> Function(WidgetTester tester, RecordScreen screen) body,
  TargetPlatform platform = TargetPlatform.linux,
}) {
  // Late: a router needs the test's binding.
  late final router = GoRouter(
    initialLocation: '/payments',
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (_, _, shell) => Material(child: shell),
        branches: [
          StatefulShellBranch(
            routes: [
              buildEntityRouteBlock(
                basePath: '/payments',
                entityType: EntityType.payment,
                list: (_, _) => const PaymentListScreen(),
                create: (_, _) => KeyedSubtree(key: _formKey, child: form()),
                detail: (_, _) => const SizedBox(),
                edit: (_, _) => const SizedBox(),
              ),
            ],
          ),
        ],
      ),
    ],
  );
  recordScreenTest(
    description,
    seed: (services) => services.clients.applyUpdateResponse(
      companyId: 'co1',
      serverResponse: const ClientApi(
        id: 'c1',
        name: _acme,
        displayName: _acme,
        updatedAt: 1710000000,
        createdAt: 1700000000,
      ),
    ),
    screen: () => Router.withConfig(config: router),
    ready: () => find.text('Enter Payment'),
    variant: TargetPlatformVariant.only(platform),
    size: const Size(1680, 1000),
    body: (tester, screen) async {
      await screen.quiet();
      // What the bug needs: the list's own resting node has the focus.
      final resting = FocusManager.instance.primaryFocus!;
      expect(resting.debugLabel, 'entity-list');
      expect(FocusOwnerKeeper.isRestingOwner(resting), isTrue);
      await tester.tap(find.text('Enter Payment').first);
      await screen.untilFound(find.byKey(_formKey), 'the form');
      await screen.quiet();
      // Beside the list, not over it.
      expect(find.byType(PaymentListScreen), findsOneWidget);
      await body(tester, screen);
      router.dispose();
    },
  );
}

Future<void> _pick(WidgetTester tester, RecordScreen screen) async {
  tester.testTextInput.enterText('Ac');
  await screen.untilFound(
    find.descendant(of: find.byType(ListView), matching: find.text(_acme)),
    'the client search',
  );
}

void main() {
  _paneTest(
    'a new payment beside its list has the caret in Client, and a client '
    'picked with Enter moves it to Amount',
    form: () => const PaymentEditScreen(),
    body: (tester, screen) async {
      expect(_focusedField(), 'Client');
      expect(find.text(_acme), findsNothing, reason: 'its list stays closed');
      await _pick(tester, screen);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await screen.quiet();
      expect(find.text(_acme), findsOneWidget);
      expect(_focusedField(), 'Amount');
      // The caret is live, not only drawn.
      tester.testTextInput.enterText('25');
      await screen.quiet();
      expect(find.widgetWithText(TextFormField, '25'), findsOneWidget);
      expect(_focusedField(), 'Amount');
    },
  );

  _paneTest(
    'a client picked with a click leaves the caret where it is',
    form: () => const PaymentEditScreen(),
    body: (tester, screen) async {
      await _pick(tester, screen);
      await tester.tap(
        find.descendant(of: find.byType(ListView), matching: find.text(_acme)),
      );
      await screen.quiet();
      expect(find.text(_acme), findsOneWidget);
      expect(_focusedField(), isNot('Amount'));
    },
  );

  _paneTest(
    'an amount typed first is left alone by a client picked with Enter',
    form: () => const PaymentEditScreen(),
    body: (tester, screen) async {
      Finder field(String label) => find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is LabeledField && w.label == label,
        ),
        matching: find.byType(EditableText),
      );
      await tester.tap(field('Amount'));
      await screen.quiet();
      tester.testTextInput.enterText('40');
      await screen.quiet();
      await tester.tap(field('Client'));
      await screen.quiet();
      await _pick(tester, screen);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await screen.quiet();
      expect(find.widgetWithText(TextFormField, '40'), findsOneWidget);
      expect(_focusedField(), isNot('Amount'));
    },
  );

  _paneTest(
    'a new task beside a list has the caret in Client',
    form: () => const TaskEditScreen(),
    body: (tester, screen) async => expect(_focusedField(), 'Client'),
  );

  group('focusIsAtRestAbove', () {
    Future<(FocusNode, FocusNode)> pump(
      WidgetTester tester, {
      required bool keeper,
      bool onStage = true,
    }) async {
      final beside = FocusNode();
      final field = FocusNode();
      addTearDown(beside.dispose);
      addTearDown(field.dispose);
      final surface = Focus(focusNode: beside, child: const SizedBox());
      await tester.pumpWidget(
        Column(
          children: [
            keeper ? FocusOwnerKeeper(node: beside, child: surface) : surface,
            TickerMode(
              enabled: onStage,
              child: Focus(focusNode: field, child: const SizedBox()),
            ),
          ],
        ),
      );
      beside.requestFocus();
      await tester.pump();
      expect(beside.hasPrimaryFocus, isTrue);
      return (beside, field);
    }

    testWidgets('focus resting on the surface beside is at rest', (t) async {
      final (_, field) = await pump(t, keeper: true);
      expect(focusIsAtRestAbove(field), isTrue);
    });

    testWidgets('focus somebody chose beside is not', (t) async {
      final (_, field) = await pump(t, keeper: false);
      expect(focusIsAtRestAbove(field), isFalse);
    });

    testWidgets('a field off stage takes nothing', (t) async {
      final (_, field) = await pump(t, keeper: true, onStage: false);
      expect(focusIsAtRestAbove(field), isFalse);
    });

    testWidgets('a surface taken down is no resting owner', (t) async {
      final (beside, _) = await pump(t, keeper: true);
      await t.pumpWidget(const SizedBox());
      expect(FocusOwnerKeeper.isRestingOwner(beside), isFalse);
    });
  });
}
