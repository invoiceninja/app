import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/ui/features/billing_shared/line_item_picker/line_item_picker_body.dart';

import '../shell/_shell_test_helpers.dart';

/// The Add items sheet's Task lines strip: shown while tasks are picked, with
/// how many lines the pick becomes, and the choice remembered on the device.
void main() {
  Future<ShellFixture> pumpPicker(WidgetTester tester) async {
    final fixture = await buildFixture(
      companies: [
        FakeCompany(id: 'co1', name: 'Co', isAdmin: true, isOwner: true),
      ],
      online: true,
      // The picker's fetch answers with nothing new, so the tab lists what
      // the device holds.
      httpClient: MockClient((request) async {
        if (request.method == 'GET' &&
            request.url.queryParameters.containsKey('client_status')) {
          return http.Response(
            jsonEncode({
              'data': <Object>[],
              'meta': {
                'pagination': {
                  'total': 0,
                  'count': 0,
                  'per_page': 50,
                  'current_page': 1,
                  'total_pages': 1,
                },
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        throw http.ClientException('offline (test fixture)');
      }),
    );
    addTearDown(fixture.dispose);
    // Two days of work: noon UTC on two days, the same day everywhere
    // from UTC-11 to UTC+10.
    final d1 = DateTime.utc(2026, 3, 2, 12).millisecondsSinceEpoch ~/ 1000;
    final d2 = DateTime.utc(2026, 3, 3, 12).millisecondsSinceEpoch ~/ 1000;
    await fixture.db.taskDao.upsertAll([
      TasksCompanion.insert(
        id: 't1',
        companyId: 'co1',
        updatedAt: 1,
        description: const Value('Homepage redesign'),
        invoiceId: const Value(''),
        clientId: const Value(''),
        payload: jsonEncode({
          'id': 't1',
          'description': 'Homepage redesign',
          'updated_at': 1,
          'time_log': jsonEncode([
            [d1, d1 + 3600, '', true],
            [d2, d2 + 3600, '', true],
          ]),
        }),
      ),
    ]);
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        Scaffold(
          body: LineItemPickerBody(
            companyId: 'co1',
            clientId: '',
            showTasksAndExpenses: true,
            invoiceInclusive: false,
            excludedTaskIds: const {},
            excludedExpenseIds: const {},
            formatter: null,
          ),
        ),
      ),
    );
    await _settle(tester);
    await tester.tap(find.textContaining('Tasks').first);
    await _settle(tester);
    return fixture;
  }

  testWidgets('the strip shows only while tasks are picked, and a choice is '
      'remembered', (tester) async {
    final fixture = await pumpPicker(tester);
    expect(find.byKey(const Key('task_lines_button')), findsNothing);

    await tester.tap(find.text('Homepage redesign'));
    await _settle(tester);
    expect(find.byKey(const Key('task_lines_button')), findsOneWidget);
    expect(find.text('1 task → 1 line'), findsOneWidget);

    await tester.tap(find.byKey(const Key('task_lines_button')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('task_lines_per_day')));
    await _settle(tester);

    expect(find.text('1 task → 2 lines'), findsOneWidget);
    expect(
      fixture.services.devicePrefs.read(DevicePrefKeys.invoiceTaskLines),
      'per_day',
    );
    await _disposeTree(tester);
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

Future<void> _disposeTree(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 1));
}
