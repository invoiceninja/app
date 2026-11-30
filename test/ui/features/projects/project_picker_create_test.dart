import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/models/domain/project.dart';
import 'package:admin/ui/features/clients/view_models/client_edit_view_model.dart';
import 'package:admin/ui/features/projects/widgets/project_picker_field.dart';

import '../shell/_shell_test_helpers.dart';

/// Creating a project from a form's Project picker — the old app's "+" on
/// the task form (docs/pickers.md § Inline create goes through
/// `onCreateRequested`). Real services over an in-memory database, offline:
/// the new project is saved locally and queued, and comes back with a `tmp_`
/// id that the picker selects at once.
void main() {
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<(ShellFixture, List<Project?>)> pumpPicker(
    WidgetTester tester, {
    List<FakeCompany> companies = const [
      FakeCompany(id: 'c1', name: 'Acme Co'),
    ],
    bool withClient = true,
    bool phone = false,
  }) async {
    if (phone) {
      // `setSurfaceSize` leaves MediaQuery at 800x600; the view moves it.
      tester.view.physicalSize = const Size(390 * 3, 844 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
    } else {
      await tester.binding.setSurfaceSize(const Size(1200, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
    }
    final fixture = await buildFixture(
      companies: companies,
      currentCompanyId: 'c1',
      closeStreamsSynchronously: true,
    );
    addTearDown(fixture.dispose);
    var clientId = '';
    if (withClient) {
      final created = await tester.runAsync(
        () => fixture.services.clients.create(
          companyId: 'c1',
          draft: emptyClient().copyWith(name: 'Bayer', displayName: 'Bayer'),
        ),
      );
      clientId = created!.entity.id;
    }
    final picked = <Project?>[];
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        Padding(
          padding: const EdgeInsets.all(24),
          child: StatefulBuilder(
            builder: (context, setState) => ProjectPickerField(
              companyId: 'c1',
              clientId: clientId,
              selectedId: picked.isEmpty ? '' : (picked.last?.id ?? ''),
              onChanged: (p) => setState(() => picked.add(p)),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    return (fixture, picked);
  }

  Future<void> typeInPicker(WidgetTester tester, String text) async {
    await tester.tap(find.byType(TextField).first);
    await tester.pump();
    await tester.enterText(find.byType(TextField).first, text);
    await settle(tester);
  }

  testWidgets('typing offers "Create «x»", which opens New Project with the '
      'name typed and the form\'s client', (tester) async {
    await pumpPicker(tester);
    await typeInPicker(tester, 'Website');

    final create = find.text('Create "Website"');
    expect(create, findsOneWidget);
    await tester.tap(create);
    await settle(tester);

    final dialog = find.byType(AlertDialog);
    expect(dialog, findsOneWidget);
    expect(
      find.descendant(of: dialog, matching: find.text('New Project')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: dialog,
        matching: find.widgetWithText(TextField, 'Website'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.text('Bayer')),
      findsWidgets,
    );
    expect(
      find.descendant(of: dialog, matching: find.text('Task Rate')),
      findsWidgets,
    );
  });

  testWidgets('saving selects the new project at once', (tester) async {
    final (fixture, picked) = await pumpPicker(tester);
    await typeInPicker(tester, 'Website');
    await tester.tap(find.text('Create "Website"'));
    await settle(tester);

    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    // The save writes to Drift and the outbox, then re-reads the project:
    // real async, interleaved with frames.
    for (
      var i = 0;
      i < 20 && find.byType(AlertDialog).evaluate().isNotEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await settle(tester);

    expect(find.byType(AlertDialog), findsNothing);
    expect(picked, isNotEmpty);
    final project = picked.last!;
    expect(project.name, 'Website');
    expect(project.clientId, isNotEmpty);
    expect(project.id, startsWith('tmp_'));
    expect(find.widgetWithText(TextField, 'Website'), findsOneWidget);
    final saved = await tester.runAsync(
      () => fixture.services.projects
          .watch(companyId: 'c1', id: project.id)
          .first,
    );
    expect(saved?.name, 'Website');
  });

  testWidgets('a project needs a client: Save says so and stays open', (
    tester,
  ) async {
    await pumpPicker(tester, withClient: false);
    await typeInPicker(tester, 'Website');
    await tester.tap(find.text('Create "Website"'));
    await settle(tester);

    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await settle(tester);

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('Please select a client'), findsOneWidget);
  });

  testWidgets('Cancel with nothing changed closes and picks nothing', (
    tester,
  ) async {
    final (_, picked) = await pumpPicker(tester);
    await typeInPicker(tester, 'Website');
    await tester.tap(find.text('Create "Website"'));
    await settle(tester);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
    await settle(tester);

    expect(find.byType(AlertDialog), findsNothing);
    expect(picked.whereType<Project>(), isEmpty);
  });

  testWidgets('no create row for a user who may not create projects', (
    tester,
  ) async {
    await pumpPicker(
      tester,
      companies: const [
        FakeCompany(
          id: 'c1',
          name: 'Acme Co',
          isOwner: false,
          isAdmin: false,
          permissions: 'view_project',
        ),
      ],
    );
    await typeInPicker(tester, 'Website');
    expect(find.text('Create "Website"'), findsNothing);
  });

  testWidgets('on a phone the form is full screen, not a cramped dialog', (
    tester,
  ) async {
    await pumpPicker(tester, phone: true);
    await typeInPicker(tester, 'Website');
    await tester.tap(find.text('Create "Website"'));
    await settle(tester);

    expect(find.byType(AlertDialog), findsNothing);
    final page = find.byType(Dialog);
    expect(page, findsOneWidget);
    expect(
      find.descendant(of: page, matching: find.text('New Project')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: page, matching: find.byTooltip('Cancel')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a typed task rate is an edit: Cancel asks before discarding '
      'it', (tester) async {
    await pumpPicker(tester);
    await tester.tap(find.byType(TextField).first);
    await tester.pump();
    // An empty query: the pinned "New Project" row.
    await settle(tester);
    await tester.tap(find.text('New Project').last);
    await settle(tester);

    final dialog = find.byType(AlertDialog);
    final rate = find.descendant(
      of: dialog,
      matching: find.widgetWithText(TextField, 'Task Rate'),
    );
    await tester.enterText(rate, '95');
    await tester.pump();
    await tester.tap(
      find.descendant(
        of: dialog,
        matching: find.widgetWithText(OutlinedButton, 'Cancel'),
      ),
    );
    await settle(tester);

    // The project dialog, and the discard prompt over it.
    expect(find.byType(AlertDialog), findsNWidgets(2));
  });
  // docs/foldables.md: what moves between breakpoint branches keeps one key.
  testWidgets('a fold or resize across the breakpoint keeps the field being '
      'typed in, its text and its focus', (tester) async {
    await pumpPicker(tester);
    await typeInPicker(tester, 'Website');
    await tester.tap(find.text('Create "Website"'));
    await settle(tester);

    final name = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.widgetWithText(TextField, 'Website'),
    );
    final editable = tester.state<EditableTextState>(
      find.descendant(of: name, matching: find.byType(EditableText)),
    );
    await tester.enterText(name, 'Website redesign');
    await tester.pump();
    expect(editable.widget.focusNode.hasFocus, isTrue);

    // Narrower than `Breakpoints.wide`: the windowed dialog goes full screen.
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await settle(tester);

    expect(find.byType(AlertDialog), findsNothing);
    final after = tester.state<EditableTextState>(
      find.descendant(
        of: find.widgetWithText(TextField, 'Website redesign'),
        matching: find.byType(EditableText),
      ),
    );
    expect(after, same(editable), reason: 'the field moved, not remounted');
    expect(after.widget.focusNode.hasFocus, isTrue);
  });
}
