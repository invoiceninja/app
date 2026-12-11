// Account Management → Modules: a switched-on module whose main-menu row is
// hidden says so with Show in menu (invoiceninja/app#245); every other row is
// one line. A subtitle that draws nothing still made each switched-on row a
// two-line `ListTile`, 16 px taller than the ones switched off.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/sidebar_menu_controller.dart';
import 'package:admin/data/models/domain/enabled_modules.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/sidebar_menu.dart';
import 'package:admin/ui/features/settings/views/basic/account_management/enabled_modules_screen.dart';

import '../../../../../../_localization_helper.dart';

void main() {
  final module = kEnabledModulesOrder.first;
  final ids = [
    for (final type in EntityType.values)
      if (moduleForEntityType(type) == module) type.name,
  ];

  Future<void> pump(WidgetTester tester, SidebarMenuController menu) =>
      tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: kTestLocalizationsDelegates,
          home: Material(
            child: Column(
              children: [
                EnabledModuleTile(
                  key: const ValueKey('on'),
                  module: module,
                  menu: menu,
                  enabled: true,
                  onChanged: () {},
                ),
                EnabledModuleTile(
                  key: const ValueKey('off'),
                  module: module,
                  menu: menu,
                  enabled: false,
                  onChanged: () {},
                ),
              ],
            ),
          ),
        ),
      );

  testWidgets('switched on and shown in the menu: one line, as tall as a '
      'switched-off row', (tester) async {
    final menu = SidebarMenuController();
    addTearDown(menu.dispose);
    await pump(tester, menu);
    await tester.pumpAndSettle();
    expect(find.text('Show in menu'), findsNothing);
    expect(
      tester.getSize(find.byKey(const ValueKey('on'))).height,
      tester.getSize(find.byKey(const ValueKey('off'))).height,
    );
  });

  testWidgets(
    'switched on but hidden in the menu: says so, with Show in menu',
    (tester) async {
      final menu = SidebarMenuController();
      addTearDown(menu.dispose);
      await menu.setEntries([
        for (final id in ids) SidebarMenuEntryPref(id: id, visible: false),
      ]);
      await pump(tester, menu);
      await tester.pumpAndSettle();
      expect(find.text('Show in menu'), findsOneWidget);
      await tester.tap(find.text('Show in menu'));
      await tester.pumpAndSettle();
      expect(find.text('Show in menu'), findsNothing);
    },
  );
}
