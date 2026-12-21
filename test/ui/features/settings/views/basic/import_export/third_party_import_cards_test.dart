import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/ui/core/widgets/file_drop_zone.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/third_party_import_section.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';
import 'package:admin/utils/formatting.dart';

import '../../../../../../_localization_helper.dart';

class _FakeAuth implements AuthRepository {
  @override
  final ValueListenable<AuthSession?> session = ValueNotifier<AuthSession?>(
    const AuthSession(
      baseUrl: '',
      isHosted: false,
      accountId: '',
      companies: [],
      currentCompanyId: 'co',
      userId: 'u',
    ),
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeServices implements Services {
  @override
  final AuthRepository auth = _FakeAuth();
  @override
  Formatter? formatterIfReady(String companyId) => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  Future<void> pump(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final level = SettingsLevelController();
    addTearDown(level.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<Services>.value(value: _FakeServices()),
          ChangeNotifierProvider<SettingsLevelController>.value(value: level),
        ],
        child: MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          home: const Scaffold(
            body: SingleChildScrollView(child: ThirdPartyImportSection()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder inThirdParty(Finder f) => find.descendant(
    of: find
        .ancestor(of: find.text('Zoho'), matching: find.byType(FormSection))
        .first,
    matching: f,
  );

  testWidgets(
    'Another app: Zoho, Invoicely and Invoice2go are cards, and the picked '
    'one asks for its files',
    (tester) async {
      await pump(tester);

      for (final name in ['Zoho', 'Invoicely', 'Invoice2go']) {
        expect(find.text(name), findsOneWidget, reason: name);
      }
      // FreshBooks and Wave have their own steps in the switch flow.
      expect(find.text('FreshBooks'), findsNothing);
      expect(find.text('Wave Accounting'), findsNothing);

      // Zoho (the default) needs a contacts and an invoices file.
      expect(inThirdParty(find.text('Contacts')), findsOneWidget);
      expect(inThirdParty(find.text('Invoices')), findsOneWidget);

      // Invoice2go takes one invoices file.
      await tester.tap(find.text('Invoice2go'));
      await tester.pumpAndSettle();
      expect(inThirdParty(find.text('Contacts')), findsNothing);
      expect(inThirdParty(find.byType(FileDropZone)), findsOneWidget);
    },
  );
}
