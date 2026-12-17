import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/ui/core/widgets/file_drop_zone.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/ui/features/settings/views/basic/import_export_screen.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';
import 'package:admin/utils/formatting.dart';

import '../../../../../../_localization_helper.dart';

// Company Migration (`POST /api/v1/import_json`). With `import_data` true the
// server deletes the company's records before it imports the backup's
// (`CompanyImport::purgeCompanyData`), so the app sends it only when the user
// turned Import Data on and confirmed, as React's `UploadCompanyImport` has
// the switch (off by default). And the server takes only a `.zip`
// (`ImportJsonRequest`: "Import filename must end with .zip").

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
  _FakeServices(this.apiClient);

  @override
  final AuthRepository auth = _FakeAuth();
  @override
  final ApiClient apiClient;
  @override
  Formatter? formatterIfReady(String companyId) => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

String? _multipartField(Uint8List body, String name) {
  final text = utf8.decode(body, allowMalformed: true);
  final start = text.indexOf('name="$name"');
  if (start < 0) return null;
  final bodyStart = text.indexOf('\r\n\r\n', start);
  if (bodyStart < 0) return null;
  final boundary = text.indexOf('\r\n--', bodyStart + 4);
  if (boundary < 0) return null;
  return text.substring(bodyStart + 4, boundary);
}

void main() {
  late List<http.Request> requests;
  late ToastController toasts;

  Future<void> pump(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    requests = [];
    toasts = ToastController();
    addTearDown(toasts.dispose);
    final client = ApiClient(
      credentials: ValueNotifier<ApiCredentials?>(
        const ApiCredentials(baseUrl: 'https://test', token: 't'),
      ),
      passwordCache: PasswordCache(),
      onUnauthorized: () async {},
      httpClient: MockClient((req) async {
        requests.add(req);
        return http.Response('{"success":true}', 200);
      }),
    );
    final level = SettingsLevelController();
    addTearDown(level.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<Services>.value(value: _FakeServices(client)),
          ChangeNotifierProvider<SettingsLevelController>.value(value: level),
          ChangeNotifierProvider<ToastController>.value(value: toasts),
        ],
        child: MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          home: const ImportExportScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder migration(Finder f) => find.descendant(
    of: find
        .ancestor(
          of: find.text('Company migration'),
          matching: find.byType(FormSection),
        )
        .first,
    matching: f,
  );

  Future<void> drop(WidgetTester tester, String fileName) async {
    final zone = tester.widget<FileDropZone>(
      migration(find.byType(FileDropZone)),
    );
    await tester.runAsync(
      () => zone.onFiles([
        BytesUploadSource(Uint8List.fromList(utf8.encode('PK')), fileName),
      ]),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapImport(WidgetTester tester) async {
    await tester.tap(migration(find.widgetWithText(FilledButton, 'Import')));
    await tester.pumpAndSettle();
  }

  bool importEnabled(WidgetTester tester) => tester
      .widget<FilledButton>(
        migration(find.widgetWithText(FilledButton, 'Import')),
      )
      .enabled;

  Future<void> toggle(WidgetTester tester, String label) async {
    await tester.tap(migration(find.widgetWithText(SwitchListTile, label)));
    await tester.pumpAndSettle();
  }

  bool switchOn(WidgetTester tester, String label) => tester
      .widget<SwitchListTile>(
        migration(find.widgetWithText(SwitchListTile, label)),
      )
      .value;

  // React's `UploadCompanyImport` starts both off, so a dropped backup
  // changes nothing until the user says what to take from it.
  testWidgets('both switches start off, and a dropped backup imports '
      'nothing until one is on', (tester) async {
    await pump(tester);
    expect(switchOn(tester, 'Import Settings'), isFalse);
    expect(switchOn(tester, 'Import Data'), isFalse);

    await drop(tester, 'backup.zip');
    expect(find.text('backup.zip'), findsOneWidget);
    expect(importEnabled(tester), isFalse);
  });

  testWidgets('Import Settings alone imports without asking, and sends '
      'import_data=false', (tester) async {
    await pump(tester);
    await drop(tester, 'backup.zip');
    await toggle(tester, 'Import Settings');
    await tester.runAsync(() async {
      await tester.tap(migration(find.widgetWithText(FilledButton, 'Import')));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(requests, hasLength(1));
    final body = requests.single.bodyBytes;
    expect(_multipartField(body, 'import_settings'), 'true');
    expect(_multipartField(body, 'import_data'), 'false');
    expect(requests.single.url.queryParameters['import_settings'], 'true');
    expect(requests.single.url.queryParameters['import_data'], isNull);
  });

  testWidgets('Import Data on asks first, and Cancel sends nothing', (
    tester,
  ) async {
    await pump(tester);
    await drop(tester, 'backup.zip');
    await tester.tap(
      migration(find.widgetWithText(SwitchListTile, 'Import Data')),
    );
    await tester.pumpAndSettle();

    await tapImport(tester);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining("This can't be undone."),
      ),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(requests, isEmpty);
  });

  testWidgets('Import Data on and confirmed sends import_data=true', (
    tester,
  ) async {
    await pump(tester);
    await drop(tester, 'backup.zip');
    await tester.tap(
      migration(find.widgetWithText(SwitchListTile, 'Import Data')),
    );
    await tester.pumpAndSettle();

    await tapImport(tester);
    await tester.runAsync(() async {
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Import'),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();

    expect(requests, hasLength(1));
    expect(_multipartField(requests.single.bodyBytes, 'import_data'), 'true');
    expect(requests.single.url.queryParameters['import_data'], 'true');
  });

  testWidgets('with both switches off there is nothing to import', (
    tester,
  ) async {
    await pump(tester);
    await drop(tester, 'backup.zip');
    expect(importEnabled(tester), isFalse);
    await toggle(tester, 'Import Settings');
    expect(importEnabled(tester), isTrue);
    await toggle(tester, 'Import Settings');
    expect(importEnabled(tester), isFalse);
    await toggle(tester, 'Import Data');
    expect(importEnabled(tester), isTrue);
  });

  testWidgets('a .json is refused here, as the server would refuse it', (
    tester,
  ) async {
    await pump(tester);
    expect(
      tester
          .widget<FileDropZone>(migration(find.byType(FileDropZone)))
          .allowedExtensions,
      ['zip'],
    );
    await drop(tester, 'backup.json');
    expect(find.text('backup.json'), findsNothing);
    expect(importEnabled(tester), isFalse);
    expect(
      toasts.toasts.map((t) => t.message),
      contains('Please upload the .zip file used to create this backup.'),
    );
    expect(find.textContaining('.json'), findsNothing);
  });
}
