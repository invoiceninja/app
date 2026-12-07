import 'dart:async';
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
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/ui/features/settings/views/basic/import_export/e_invoice_import_section.dart';
import 'package:admin/ui/features/settings/views/basic/import_export_screen.dart';
import 'package:admin/utils/formatting.dart';

import '../../../../../../_localization_helper.dart';

AuthSession _session({required String company, bool admin = true}) =>
    AuthSession(
      baseUrl: '',
      isHosted: false,
      accountId: '',
      companies: [
        for (final id in ['a', 'b'])
          AuthCompany(
            id: id,
            name: id,
            displayName: id,
            permissions: '',
            isAdmin: admin,
            isOwner: false,
          ),
      ],
      currentCompanyId: company,
      userId: 'u',
    );

class _FakeAuth implements AuthRepository {
  _FakeAuth(this.session);
  @override
  final ValueNotifier<AuthSession?> session;
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeServices implements Services {
  _FakeServices(this.auth, this.apiClient);
  @override
  final AuthRepository auth;
  @override
  final ApiClient apiClient;
  @override
  Formatter? formatterIfReady(String companyId) => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

UploadSource _xml(String name) =>
    BytesUploadSource(Uint8List.fromList(utf8.encode('<Invoice/>')), name);

void main() {
  late ValueNotifier<AuthSession?> session;
  late List<String> uploads;
  late FutureOr<http.Response> Function(String body) answer;

  setUp(() {
    session = ValueNotifier(_session(company: 'a'));
    uploads = [];
    answer = (_) => http.Response('{"message":"Processing"}', 200);
  });

  Future<void> pump(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 3600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final level = SettingsLevelController();
    addTearDown(level.dispose);
    final client = ApiClient(
      credentials: ValueNotifier<ApiCredentials?>(
        const ApiCredentials(baseUrl: 'https://test', token: 't'),
      ),
      passwordCache: PasswordCache(),
      onUnauthorized: () async {},
      httpClient: MockClient((req) async {
        final body = utf8.decode(req.bodyBytes);
        uploads.add(RegExp('filename="([^"]+)"').firstMatch(body)!.group(1)!);
        return answer(body);
      }),
    );
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<Services>.value(
            value: _FakeServices(_FakeAuth(session), client),
          ),
          ChangeNotifierProvider<SettingsLevelController>.value(value: level),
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

  final section = find.byType(EInvoiceImportSection);
  Finder inSection(Finder f) => find.descendant(of: section, matching: f);

  Future<void> pick(WidgetTester tester, List<UploadSource> files) async {
    await tester
        .widget<FileDropZone>(inSection(find.byType(FileDropZone)))
        .onFiles(files);
    await tester.pump();
  }

  Future<void> import(WidgetTester tester) async {
    await tester.tap(inSection(find.widgetWithText(FilledButton, 'Import')));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
  }

  testWidgets('only an admin is offered it', (tester) async {
    session.value = _session(company: 'a', admin: false);
    await pump(tester);
    expect(section, findsNothing);

    session.value = _session(company: 'a');
    await tester.pump();
    expect(section, findsOneWidget);
  });

  testWidgets('every file is uploaded, and leaves the list', (tester) async {
    await pump(tester);
    await pick(tester, [_xml('one.xml'), _xml('two.xml')]);
    expect(inSection(find.text('one.xml')), findsOneWidget);

    await import(tester);

    expect(uploads, ['one.xml', 'two.xml']);
    expect(inSection(find.text('one.xml')), findsNothing);
    expect(inSection(find.text('two.xml')), findsNothing);
  });

  testWidgets('a removed file is not uploaded', (tester) async {
    await pump(tester);
    await pick(tester, [_xml('one.xml'), _xml('two.xml')]);
    await tester.tap(inSection(find.byIcon(Icons.close)).first);
    await tester.pump();

    await import(tester);
    expect(uploads, ['two.xml']);
  });

  testWidgets('a refused file stops there, and stays with the rest', (
    tester,
  ) async {
    answer = (body) => body.contains('two.xml')
        ? http.Response('{"message":"Too large"}', 400)
        : http.Response('{}', 200);
    await pump(tester);
    await pick(tester, [_xml('one.xml'), _xml('two.xml'), _xml('three.xml')]);

    await import(tester);

    expect(uploads, ['one.xml', 'two.xml']);
    expect(inSection(find.text('one.xml')), findsNothing);
    expect(inSection(find.text('two.xml')), findsOneWidget);
    expect(inSection(find.text('three.xml')), findsOneWidget);
  });

  testWidgets('a company switch midway sends it none of the files left', (
    tester,
  ) async {
    answer = (_) {
      session.value = _session(company: 'b');
      return http.Response('{}', 200);
    };
    await pump(tester);
    await pick(tester, [_xml('one.xml'), _xml('two.xml')]);

    await import(tester);

    expect(uploads, ['one.xml']);
    expect(section, findsOneWidget);
    expect(inSection(find.text('two.xml')), findsNothing);
  });
}
