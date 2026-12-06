import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/domain/assistant/assistant_device_tools.dart';
import 'package:admin/domain/assistant/assistant_screens.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';

AuthCompany _company({
  String permissions = '',
  bool admin = false,
  int modules = 0xFFFFFF,
}) => AuthCompany(
  id: 'co1',
  name: 'Co',
  displayName: 'Co',
  permissions: permissions,
  isAdmin: admin,
  isOwner: false,
  enabledModules: modules,
);

void main() {
  AssistantDeviceCall map(String tool, Object? input) =>
      mapAssistantDeviceCall(tool, input, phase: AssistantPhase.readOnly);

  Matcher refused(AssistantRefusalCode code) =>
      throwsA(isA<AssistantToolRefusal>().having((r) => r.code, 'code', code));

  test('a setting is found by words', () {
    expect(map('find_setting', {'query': ' invoice footer '}).input, {
      'query': 'invoice footer',
    });
    for (final bad in <Object?>[
      null,
      <String, Object?>{},
      {'query': ''},
      {'query': 7},
      {'query': 'a' * 101},
      {'query': 'two\nlines'},
      {'query': 'x', 'route': '/settings'},
    ]) {
      expect(
        () => map('find_setting', bad),
        refused(AssistantRefusalCode.invalidInput),
        reason: '$bad',
      );
    }
  });

  test('a screen is named, never addressed', () {
    expect(map('open_screen', {'screen': 'recurring_invoices'}).input, {
      'screen': 'recurring_invoices',
    });
    for (final bad in <Object?>[
      <String, Object?>{},
      {'screen': '/invoices'},
      {'screen': 'invoices/Wpmbk5ezJn'},
      {'screen': 'https://example.com'},
    ]) {
      expect(
        () => map('open_screen', bad),
        refused(AssistantRefusalCode.invalidInput),
        reason: '$bad',
      );
    }
  });

  test('only a device tool is run on the device, and it is no MCP call', () {
    expect(
      () => map('find_invoices', <String, Object?>{}),
      refused(AssistantRefusalCode.unknownTool),
    );
    for (final tool in kAssistantTools.where((t) => t.isDevice)) {
      expect(tool.isWrite, isFalse, reason: tool.name);
      for (final call in [
        McpCall(tool: tool.name, operation: 'index'),
        McpCall(tool: 'settings', operation: tool.name),
      ]) {
        expect(checkMcpFloor(call), isNotNull, reason: '$call');
      }
    }
  });

  group('screens', () {
    test('each has a name of its own, and is found by it', () {
      final ids = [for (final s in AssistantScreen.values) s.id];
      expect(ids.toSet(), hasLength(ids.length));
      for (final s in AssistantScreen.values) {
        expect(AssistantScreen.byId(s.id), s);
      }
      expect(AssistantScreen.byId('nowhere'), isNull);
    });

    test('a module that is off says so, before any permission', () {
      final company = _company(modules: 0);
      expect(
        AssistantScreen.quotes.blockFor(company),
        AssistantScreenBlock.moduleOff,
      );
      // Always on.
      expect(AssistantScreen.clients.blockFor(_company(admin: true)), isNull);
      expect(AssistantScreen.quotes.blockFor(_company(admin: true)), isNull);
    });

    test('a user without permission has no way there, as in the sidebar', () {
      final none = _company();
      expect(
        AssistantScreen.invoices.blockFor(none),
        AssistantScreenBlock.noPermission,
      );
      expect(
        AssistantScreen.reports.blockFor(none),
        AssistantScreenBlock.noPermission,
      );
      expect(
        AssistantScreen.invoices.blockFor(_company(permissions: 'view_all')),
        isNull,
      );
      // A list they can only add to is still theirs to open.
      expect(
        AssistantScreen.invoices.blockFor(
          _company(permissions: 'create_invoice'),
        ),
        isNull,
      );
      for (final open in [
        AssistantScreen.dashboard,
        AssistantScreen.activity,
        AssistantScreen.outbox,
        AssistantScreen.settings,
      ]) {
        expect(open.blockFor(none), isNull, reason: open.id);
      }
    });
  });
}
