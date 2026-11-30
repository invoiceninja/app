import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/ui/features/tasks/widgets/quick_log_time_sheet.dart';

import '../shell/_shell_test_helpers.dart';

/// Log time's new task starts with the settings cascade's
/// `default_task_description`, as the full New Task form does: the server
/// stores the setting and applies nothing, so a task created here was left
/// blank where the same task made on the form was not.
void main() {
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('the new task\'s description is the default, and typing '
      'replaces it', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = await buildFixture(
      companies: const [
        FakeCompany(
          id: 'co1',
          name: 'Co',
          settings: {'default_task_description': 'Steps taken:'},
        ),
      ],
    );
    addTearDown(fixture.dispose);
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showQuickLogTimeSheet(
              context,
              companyId: 'co1',
              day: Date.today(),
            ),
            child: const Text('log'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('log'));
    await settle(tester);

    final description = find.widgetWithText(TextField, 'Description');
    expect(description, findsOneWidget);
    expect(
      tester.widget<TextField>(description).controller!.text,
      'Steps taken:',
    );

    await tester.enterText(description, 'Fixed the login page');
    await settle(tester);
    expect(
      tester.widget<TextField>(description).controller!.text,
      'Fixed the login page',
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });
}
