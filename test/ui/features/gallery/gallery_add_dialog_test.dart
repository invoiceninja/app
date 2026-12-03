import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/gallery/gallery_models.dart';
import 'package:admin/data/repositories/gallery_import_repository.dart';
import 'package:admin/domain/gallery/gallery_add.dart';
import 'package:admin/ui/features/gallery/view_models/gallery_add_view_model.dart';
import 'package:admin/ui/features/gallery/widgets/gallery_add_dialog.dart';

import '../../../_localization_helper.dart';

const _statement = GalleryItem(
  id: 'ts2',
  version: 3,
  kind: GalleryKind.template,
  name: 'Color statement',
  url: 'https://x/templates/ts2/x',
  creator: GalleryCreator(name: 'Invoice Ninja', official: true),
  worksFor: ['statement'],
  minVersion: '5.14.0',
  fields: GalleryFields.fixed,
);

Future<GalleryAddViewModel> _pump(
  WidgetTester tester, {
  FakeGalleryImportRepository? repo,
  bool canAdd = true,
}) async {
  final fake =
      repo ??
      FakeGalleryImportRepository(
        latency: Duration.zero,
        currentValuesOf: (_) async => {GalleryUseTarget.statement: 'Plain'},
      );
  fake.knowItem(_statement);
  final vm = GalleryAddViewModel(
    items: const [_statement],
    repository: fake,
    canAdd: canAdd,
    serverVersion: '5.15.0',
  );
  addTearDown(vm.dispose);
  await tester.binding.setSurfaceSize(const Size(1200, 1000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: buildInTheme(InTheme.light),
      localizationsDelegates: kTestLocalizationsDelegates,
      supportedLocales: kTestSupportedLocales,
      home: Scaffold(
        body: GalleryAddDialog(
          vm: vm,
          companyName: 'Brightline Studio',
          companyId: 'co',
          attachPdfOff: true,
          companyIsEnglish: true,
          purchasesWithheld: false,
          isHosted: true,
        ),
      ),
    ),
  );
  // The fake's delays are timers: they run as the test pumps.
  unawaited(vm.load());
  await tester.pumpAndSettle();
  return vm;
}

void main() {
  testWidgets('shows where it goes, what it is used for and what happens; '
      'Add, then Undo', (tester) async {
    await _pump(tester);
    expect(find.text('Color statement'), findsOneWidget);
    expect(find.text('All clients'), findsOneWidget);
    expect(find.text('Statement Design'), findsOneWidget);
    expect(find.text('now: Plain'), findsOneWidget);
    expect(
      find.text(
        'A copy is added to Custom Designs as “Color statement (Invoice Ninja)”.',
      ),
      findsOneWidget,
    );
    // Fixed fields are said right above Add.
    expect(find.textContaining('set by the designer'), findsOneWidget);

    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(
      find.text('Color statement added and used for Statement Design.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Undone.'), findsOneWidget);
  });

  testWidgets('a hosted Free plan: the Pro note and Upgrade replace Add', (
    tester,
  ) async {
    await _pump(
      tester,
      repo: FakeGalleryImportRepository(
        latency: Duration.zero,
        planAllows: false,
      ),
    );
    expect(find.textContaining('need the Pro plan'), findsOneWidget);
    expect(find.text('Upgrade'), findsOneWidget);
    expect(find.text('Add'), findsNothing);
  });

  testWidgets('a non-admin is told who can add it', (tester) async {
    await _pump(tester, canAdd: false);
    expect(
      find.text(
        'Only admins can add templates. Ask an admin of Brightline Studio.',
      ),
      findsOneWidget,
    );
  });
}
