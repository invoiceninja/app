import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/domain/company_settings.dart';
import 'package:admin/data/repositories/gallery_repository.dart';
import 'package:admin/data/services/gallery/gallery_client.dart';
import 'package:admin/domain/gallery/gallery_share.dart';
import 'package:admin/ui/features/gallery/widgets/gallery_share_sheet.dart';

import '../../../_localization_helper.dart';

const _company = CompanySettings(
  name: 'Brightline Studio',
  email: 'hello@brightline.example',
);

Future<({List<Map<String, Object?>> posted, List<String> opened})> _pump(
  WidgetTester tester, {
  required GalleryShareDraft draft,
  http.Response Function()? answer,
}) async {
  final posted = <Map<String, Object?>>[];
  final opened = <String>[];
  final repo = GalleryRepository(
    GalleryClient(
      httpClient: MockClient((r) async {
        posted.add((jsonDecode(r.body) as Map).cast<String, Object?>());
        return answer?.call() ??
            http.Response(
              jsonEncode({
                'url': 'https://www.invoiceninja.org/submit/d/tok',
                'expires_at': '2026-12-10T00:00:00Z',
              }),
              201,
            );
      }),
    ),
  );
  await tester.binding.setSurfaceSize(const Size(1000, 1000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: buildInTheme(InTheme.light),
      localizationsDelegates: kTestLocalizationsDelegates,
      supportedLocales: kTestSupportedLocales,
      home: Scaffold(
        body: GalleryShareSheet(
          draft: draft,
          company: _company,
          repository: repo,
          email: 'me@example.com',
          onOpenEditor: () {},
          openUrl: (u) async => opened.add(u),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (posted: posted, opened: opened);
}

void main() {
  testWidgets('a fixed detail is sent as its placeholder, and the website '
      'opens with the email in the fragment only', (tester) async {
    final r = await _pump(
      tester,
      draft: shareDraftFromEmailStyle(r'<p>Brightline Studio</p>$body'),
    );
    expect(find.text('Check for your details'), findsOneWidget);
    await tester.tap(find.text('Check for your details'));
    await tester.pumpAndSettle();
    expect(find.text('Your company name'), findsOneWidget);
    await tester.tap(find.text('Replace'));
    await tester.pumpAndSettle();
    expect(find.text('Your company name replaced'), findsOneWidget);

    await tester.tap(find.text('Continue on invoiceninja.org'));
    await tester.pumpAndSettle();
    final body = r.posted.single;
    expect(body.keys.toSet(), {'kind', 'name', 'content'});
    expect(body['kind'], 'email_style');
    final html = (body['content']! as Map)['email_style_custom'] as String;
    expect(html, r'<p>$company.name</p>$body');
    expect(jsonEncode(body), isNot(contains('hello@brightline.example')));
    expect(
      r.opened.single,
      'https://www.invoiceninja.org/submit/d/tok'
      '#email=me%40example.com',
    );
    expect(find.text('Finish on invoiceninja.org'), findsOneWidget);
  });

  testWidgets('a kept detail is sent as it is', (tester) async {
    final r = await _pump(
      tester,
      draft: shareDraftFromEmailStyle(r'<p>Brightline Studio</p>$body'),
    );
    await tester.tap(find.text('Check for your details'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue on invoiceninja.org'));
    await tester.pumpAndSettle();
    final html =
        (r.posted.single['content']! as Map)['email_style_custom'] as String;
    expect(html, contains('Brightline Studio'));
  });

  testWidgets("the gallery's rules are shown in the app; nothing is opened", (
    tester,
  ) async {
    final r = await _pump(
      tester,
      draft: shareDraftFromPortalCss('body{background:url(https://x.test/a)}'),
      answer: () => http.Response(
        jsonEncode({
          'error': {
            'code': 'fails_rules',
            'message': '1 thing to fix before sharing.',
            'findings': [
              {
                'code': 'remote_url',
                'field': 'portal_custom_css',
                'message':
                    "Portal styles can't load files from other websites.",
              },
            ],
          },
        }),
        422,
      ),
    );
    await tester.tap(find.text('Check for your details'));
    await tester.pumpAndSettle();
    expect(
      find.text('None of your company details were found in it.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Continue on invoiceninja.org'));
    await tester.pumpAndSettle();
    expect(
      find.text("Portal styles can't load files from other websites."),
      findsOneWidget,
    );
    expect(find.text('Open in editor'), findsOneWidget);
    expect(r.opened, isEmpty);
  });

  testWidgets('its long button fits a narrow phone', (tester) async {
    await _pump(tester, draft: shareDraftFromEmailStyle(r'<p>$body</p>'));
    await tester.binding.setSurfaceSize(const Size(360, 780));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Check for your details'));
    await tester.pumpAndSettle();
    expect(find.text('Continue on invoiceninja.org'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
