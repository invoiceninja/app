import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/repositories/design_repository.dart';
import 'package:admin/data/services/designs_api.dart';
import 'package:admin/ui/features/settings/views/advanced/invoice_design/wysiwyg/property_panel/property_panel.dart';
import 'package:admin/ui/features/settings/views/advanced/invoice_design/wysiwyg/wysiwyg_design_view_model.dart';

import '../../../../../../_localization_helper.dart';

class _FakeDesignsApi implements DesignsApi {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// The server never reads Embed Documents from a design: the JSON design's
/// `documentSettings` overrides only what `DocumentSettingsResolver::FIELD_MAP`
/// lists, and `CreateRawPdf` takes `embed_documents` from the client or the
/// company. A switch for it in the designer changed nothing.
void main() {
  late AppDatabase db;
  late WysiwygDesignViewModel vm;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    vm = WysiwygDesignViewModel(
      repo: DesignRepository(db: db, api: _FakeDesignsApi()),
      companyId: 'co1',
      brandColors: const ['#2F7DC3'],
    );
  });

  tearDown(() async {
    vm.dispose();
    await db.close();
  });

  testWidgets('the page settings offer no Embed Documents switch', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(kDesignerPanelWidth, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        locale: const Locale('en'),
        theme: buildInTheme(InTheme.light),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: vm,
            builder: (_, _) => PropertyPanel(vm: vm),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    // The page tab is there, its neighbours included.
    expect(find.text('Hide empty columns'), findsOneWidget);
    expect(find.text('Embed Images/Documents'), findsNothing);
  });
}
