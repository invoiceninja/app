import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/ui/features/settings/views/basic/expense_settings_screen.dart';

import '../../../shell/_shell_test_helpers.dart';

/// Expense Settings → Billing expenses → Default markup: the user's own
/// synced setting for the company (`flutter_expense_billing.markup`), saved
/// with the page; empty is none.
void main() {
  Future<ShellFixture> pumpScreen(
    WidgetTester tester, {
    Map<String, Object?> settings = const {},
    bool settingsRow = true,
  }) async {
    final fixture = await buildFixture(
      companies: [
        FakeCompany(id: 'co1', name: 'Co', isAdmin: true, isOwner: true),
      ],
    );
    addTearDown(fixture.dispose);
    if (settingsRow) {
      await fixture.db.userSettingsDao.upsert(
        UserSettingsCompanion(
          companyId: const Value('co1'),
          userId: const Value('u1'),
          updatedAt: const Value(0),
          extraJson: Value(jsonEncode(settings)),
          tableColumnsJson: const Value('{}'),
        ),
      );
    }
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        ChangeNotifierProvider<SettingsLevelController>.value(
          value: fixture.services.settingsLevel,
          child: const ExpenseSettingsScreen(),
        ),
      ),
    );
    await _settle(tester);
    return fixture;
  }

  Finder field() => find.byKey(const Key('expense_markup_field'));

  Future<Map<String, dynamic>> stored(ShellFixture f) async =>
      (await f.services.userSettings.getSettings('co1'))!;

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.text('Save').first);
    await _settle(tester);
  }

  testWidgets('a typed default is saved under the flutter_ key', (
    tester,
  ) async {
    final fixture = await pumpScreen(tester);
    expect(find.text('Billing expenses'), findsOneWidget);
    expect(find.text('Default markup'), findsWidgets);

    await tester.enterText(field(), '12.5');
    await _settle(tester);
    await save(tester);

    expect((await stored(fixture))['flutter_expense_billing'], {
      'markup': '12.5',
    });
    await _dispose(tester);
  });

  testWidgets('emptying the field clears the default', (tester) async {
    final fixture = await pumpScreen(
      tester,
      settings: {
        'flutter_expense_billing': {'markup': '10'},
      },
    );
    expect(tester.widget<TextField>(field()).controller!.text, '10');

    await tester.enterText(field(), '');
    await _settle(tester);
    await save(tester);

    final billing =
        (await stored(fixture))['flutter_expense_billing'] as Map? ?? {};
    expect(billing.containsKey('markup'), isFalse);
    await _dispose(tester);
  });

  testWidgets('with no settings on the device yet, the save fails and says '
      'so', (tester) async {
    final fixture = await pumpScreen(tester, settingsRow: false);
    await tester.enterText(field(), '10');
    await _settle(tester);
    await save(tester);

    expect(
      find.textContaining('Your default markup could not be saved'),
      findsOneWidget,
    );
    expect(find.text('Successfully saved settings'), findsNothing);
    expect(await fixture.services.userSettings.getSettings('co1'), isNull);
    await _dispose(tester);
  });

  testWidgets('an invalid default says why and is not saved', (tester) async {
    final fixture = await pumpScreen(tester);
    await tester.enterText(field(), 'abc');
    await _settle(tester);
    expect(find.text('Enter a percent from 0 to 1000.'), findsOneWidget);

    await save(tester);
    expect((await stored(fixture))['flutter_expense_billing'], isNull);
    await _dispose(tester);
  });
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _dispose(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 1));
}
