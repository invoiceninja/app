import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/assistant_controller.dart';
import 'package:admin/app/shortcuts/key_binding.dart';
import 'package:admin/app/shortcuts/shortcut_catalog.dart';
import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/models/api/quote_api_model.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/domain/quote.dart';
import 'package:admin/domain/assistant/assistant_availability.dart';
import 'package:admin/domain/assistant/assistant_device_records.dart';
import 'package:admin/ui/core/detail/entity_detail_actions_row.dart';
import 'package:admin/ui/core/edit/edit_action_filter.dart';
import 'package:admin/ui/core/widgets/shortcut_tooltip.dart';
import 'package:admin/ui/features/assistant/ask_assistant.dart';
import 'package:admin/ui/features/assistant/assistant_host.dart';
import 'package:admin/ui/features/assistant/assistant_view_model.dart';
import 'package:admin/ui/features/clients/widgets/client_actions.dart';
import 'package:admin/ui/features/invoices/widgets/invoice_actions.dart';
import 'package:admin/ui/features/quotes/widgets/quote_actions.dart';

import '../shell/_shell_test_helpers.dart';

class _Conversation implements AssistantViewModel {
  final attachedTo = <(AssistantRecordRef, AssistantRecordRef?)>[];
  @override
  void attach(AssistantRecordRef record, {AssistantRecordRef? over}) =>
      attachedTo.add((record, over));
  @override
  VoidCallback? get focusComposer => null;
  @override
  void Function(String text)? fillComposer;
  @override
  String draft = '';
  @override
  bool isWorking = false;
  @override
  bool hasWaitingChange = false;
  final sent = <String>[];
  @override
  Future<void> send(
    String text, {
    String? screen,
    bool interrupts = false,
  }) async => sent.add(text);
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}

class _Assistant extends ChangeNotifier implements AssistantController {
  _Assistant(this.entry, {this.tools = const {'get_quote'}});
  @override
  final AssistantEntry entry;
  final Set<String> tools;
  @override
  bool offers(String tool) => tools.contains(tool);
  @override
  final _Conversation conversation = _Conversation();
  @override
  bool get isOpen => false;
  @override
  bool get isNew => false;
  @override
  AssistantActivity get activity => AssistantActivity.idle;
  var opened = 0;
  @override
  void open() => opened++;
  @override
  bool get isOnPage => true;
  @override
  bool isOnline = true;
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}

void main() {
  /// Every item of an invoice's, a quote's and a client's menus, by kind.
  Future<Map<String, List<EntityActionItem<Object>>>> menus(
    WidgetTester tester, {
    AssistantController? assistant,
    String id = 'A1',
  }) async {
    final fixture = await buildFixture(
      companies: [const FakeCompany(id: 'co1', name: 'Co')],
    );
    addTearDown(fixture.dispose);
    late Map<String, List<EntityActionItem<Object>>> all;
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        ChangeNotifierProvider<AssistantController?>.value(
          value: assistant,
          child: Builder(
            builder: (context) {
              all = {
                'invoice': InvoiceActions.itemsFor(
                  context,
                  Invoice.fromApi(InvoiceApi(id: id)),
                  (_) {},
                ).cast(),
                'quote': QuoteActions.itemsFor(
                  context,
                  Quote.fromApi(QuoteApi(id: id)),
                  (_) {},
                ).cast(),
                'client': ClientActions.itemsFor(
                  context,
                  Client.fromApi(ClientApi(id: id)),
                  (_) {},
                ).cast(),
              };
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    return all;
  }

  EntityActionItem<Object>? ask(List<EntityActionItem<Object>> items) =>
      flattenActionItems(items)
          .where(
            (i) => const {
              InvoiceAction.askAssistant,
              QuoteAction.askAssistant,
              ClientAction.askAssistant,
            }.contains(i.kind),
          )
          .firstOrNull;

  for (final entry in AssistantEntry.values) {
    final there =
        entry == AssistantEntry.chat || entry == AssistantEntry.consent;
    testWidgets('${there ? 'in' : 'in no'} menu where the assistant is '
        '${entry.name}', (tester) async {
      final all = await menus(tester, assistant: _Assistant(entry));
      for (final e in all.entries) {
        final item = ask(e.value);
        expect(item != null, there, reason: e.key);
        if (item == null) {
          // Not so much as its words.
          expect([
            for (final i in flattenActionItems(e.value)) i.label,
          ], isNot(contains('Ask about this')));
          continue;
        }
        expect(item.label, 'Ask about this');
        expect(item.enabled, isTrue);
        // Never a button of its own on a record's bar.
        expect(item.menuOnly, isTrue);
        // Nor in the editor, where a tap would save the form first.
        expect(
          ask(
            filterForEditScreen<Object>(
              e.value,
              isCreate: false,
              isLifecycle: (_) => false,
            ),
          ),
          isNull,
        );
      }
    });
  }

  testWidgets('nowhere in an app without the assistant', (tester) async {
    for (final items in (await menus(tester)).values) {
      expect(ask(items), isNull);
    }
  });

  testWidgets('not for a record the server doesn\'t have', (tester) async {
    final all = await menus(
      tester,
      assistant: _Assistant(AssistantEntry.chat),
      id: 'tmp_1',
    );
    for (final items in all.values) {
      expect(ask(items), isNull);
    }
  });

  testWidgets('a quote\'s only where the server lets it read one', (
    tester,
  ) async {
    final all = await menus(
      tester,
      assistant: _Assistant(AssistantEntry.chat, tools: const {}),
    );
    expect(ask(all['quote']!), isNull);
    expect(ask(all['invoice']!), isNotNull);
  });

  testWidgets('it opens the assistant with the record, and what it was asked '
      'over', (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final assistant = _Assistant(AssistantEntry.chat);
    final router = GoRouter(
      initialLocation: '/clients/C1',
      routes: [
        GoRoute(
          path: '/clients/:id',
          builder: (context, _) => TextButton(
            onPressed: () =>
                askAssistantAbout(context, (type: 'invoice', id: 'A1')),
            child: const Text('go'),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<AssistantController>.value(
        value: assistant,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pump();
    expect(assistant.opened, 1);
    expect(assistant.conversation.attachedTo, [
      ((type: 'invoice', id: 'A1'), (type: 'client', id: 'C1')),
    ]);
  });

  group('the sidebar row names its shortcut', () {
    Future<List<String>?> keysOf(
      WidgetTester tester,
      AssistantEntry entry, {
      bool compact = false,
      KeyBinding? rebound,
    }) async {
      final fixture = await buildFixture(
        companies: [const FakeCompany(id: 'co1', name: 'Co')],
      );
      addTearDown(fixture.dispose);
      if (rebound != null) {
        fixture.services.keyboardShortcuts.setBinding(
          ShortcutActionIds.openAssistant,
          rebound,
        );
      }
      await tester.pumpWidget(
        wrapWithShell(
          fixture.services,
          ChangeNotifierProvider<AssistantController?>.value(
            value: _Assistant(entry),
            child: AssistantSidebarRow(compact: compact, touch: false),
          ),
        ),
      );
      final tooltip = find.byType(ShortcutTooltip);
      if (tooltip.evaluate().isEmpty) return null;
      // Its own tooltip is the only one.
      expect(find.byType(Tooltip), findsOneWidget);
      return tester.widget<ShortcutTooltip>(tooltip).keys;
    }

    const mac = TargetPlatformVariant({TargetPlatform.macOS});

    testWidgets('on a keyboard', variant: mac, (tester) async {
      expect(await keysOf(tester, AssistantEntry.chat), ['⌘', 'J']);
    });

    testWidgets('on the collapsed rail', variant: mac, (tester) async {
      expect(await keysOf(tester, AssistantEntry.chat, compact: true), [
        '⌘',
        'J',
      ]);
    });

    testWidgets('as the user set it', variant: mac, (tester) async {
      expect(
        await keysOf(
          tester,
          AssistantEntry.chat,
          rebound: const KeyBinding.logical(0x79, usesPrimary: true),
        ),
        ['⌘', 'Y'],
      );
    });

    testWidgets('not where there is none', variant: mac, (tester) async {
      expect(await keysOf(tester, AssistantEntry.upsell), isNull);
    });

    testWidgets('nor on a touch screen', (tester) async {
      expect(await keysOf(tester, AssistantEntry.chat), isNull);
    }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));
  });

  group('a question typed in search', () {
    const question = 'who is late?';

    Future<_Assistant> ask(
      WidgetTester tester, {
      AssistantEntry entry = AssistantEntry.chat,
      void Function(_Assistant assistant)? setUp,
    }) async {
      final assistant = _Assistant(entry);
      setUp?.call(assistant);
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: Size(1200, 800)),
          child: ChangeNotifierProvider<AssistantController>.value(
            value: assistant,
            child: const SizedBox(),
          ),
        ),
      );
      askAssistant(tester.element(find.byType(SizedBox)), question);
      await tester.pump();
      return assistant;
    }

    testWidgets('is asked', (tester) async {
      final assistant = await ask(tester);
      expect(assistant.opened, 1);
      expect(assistant.conversation.sent, [question]);
      expect(assistant.conversation.draft, isEmpty);
    });

    testWidgets('waits in the composer until the user agrees to it', (
      tester,
    ) async {
      final assistant = await ask(tester, entry: AssistantEntry.consent);
      expect(assistant.opened, 1);
      expect(assistant.conversation.sent, isEmpty);
      expect(assistant.conversation.draft, question);
    });

    for (final (name, setUp) in <(String, void Function(_Assistant))>[
      (
        'a change that waits, which it would decline',
        (a) {
          a.conversation.hasWaitingChange = true;
        },
      ),
      ('a reply being written', (a) => a.conversation.isWorking = true),
      ('a connection', (a) => a.isOnline = false),
    ]) {
      testWidgets('waits in the composer for $name', (tester) async {
        final filled = <String>[];
        final assistant = await ask(
          tester,
          setUp: (a) {
            setUp(a);
            a.conversation
              ..draft = 'half a thought'
              ..fillComposer = filled.add;
          },
        );
        expect(assistant.opened, 1);
        expect(assistant.conversation.sent, isEmpty);
        // After what the user was typing there.
        expect(assistant.conversation.draft, 'half a thought\n$question');
        expect(filled, ['half a thought\n$question']);
      });
    }

    for (final entry in AssistantEntry.values) {
      if (entry.offersShortcut) continue;
      testWidgets('goes nowhere where the assistant is ${entry.name}', (
        tester,
      ) async {
        final assistant = await ask(tester, entry: entry);
        expect(assistant.opened, 0);
        expect(assistant.conversation.sent, isEmpty);
        expect(assistant.conversation.draft, isEmpty);
      });
    }
  });
}
