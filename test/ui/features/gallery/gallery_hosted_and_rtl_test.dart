import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/gallery/gallery_models.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/repositories/gallery_repository.dart';
import 'package:admin/data/services/gallery/gallery_client.dart';
import 'package:admin/ui/features/gallery/views/gallery_screen.dart';
import 'package:admin/ui/features/gallery/widgets/gallery_add_by_hand_dialog.dart';

import '../../../_localization_helper.dart';

class _FakeAuth implements AuthRepository {
  _FakeAuth(this._session);
  final ValueNotifier<AuthSession?> _session;
  @override
  ValueListenable<AuthSession?> get session => _session;
  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeServices implements Services {
  _FakeServices(this.auth);
  @override
  final AuthRepository auth;
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

AuthSession _session({
  required bool hosted,
  List<AuthCompany> companies = const [],
}) => AuthSession(
  baseUrl: hosted ? 'https://invoicing.co' : 'https://billing.example.test',
  isHosted: hosted,
  accountId: 'acct',
  companies: companies,
  currentCompanyId: 'co',
);

const _portal = GalleryItem(
  id: 'airy',
  version: 1,
  kind: GalleryKind.portalStyle,
  name: 'Airy',
  url: 'https://x/templates/airy/airy',
  creator: GalleryCreator(name: 'Invoice Ninja', official: true),
  worksFor: ['portal'],
  content: {'portal_custom_css': ':root{}'},
);

AuthCompany _company({required bool admin}) => AuthCompany(
  id: 'co',
  name: 'Acme',
  displayName: 'Acme',
  permissions: '',
  isAdmin: admin,
  isOwner: false,
);

const _design = GalleryItem(
  id: 'ledger',
  version: 1,
  kind: GalleryKind.design,
  name: 'Ledger',
  url: 'https://x/templates/ledger/ledger',
  creator: GalleryCreator(name: 'Invoice Ninja', official: true),
  worksFor: ['invoice'],
  content: {
    'design': {'body': 'x'},
  },
);

Future<void> _openByHand(
  WidgetTester tester, {
  required bool hosted,
  GalleryItem item = _portal,
  List<AuthCompany> companies = const [],
}) async {
  await tester.pumpWidget(
    Provider<Services>.value(
      value: _FakeServices(
        _FakeAuth(
          ValueNotifier(_session(hosted: hosted, companies: companies)),
        ),
      ),
      child: MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showGalleryAddByHandDialog(context, item: item),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a hosted account gets no steps ending at a Custom CSS box it '
      'lacks', (tester) async {
    await _openByHand(tester, hosted: true);
    expect(
      find.textContaining("can't be added on invoicing.co yet"),
      findsOneWidget,
    );
    expect(find.text('Copy portal style'), findsNothing);
  });

  testWidgets('a non-admin is sent to one, not to settings they lack', (
    tester,
  ) async {
    await _openByHand(
      tester,
      hosted: false,
      item: _design,
      companies: [_company(admin: false)],
    );
    expect(find.textContaining('Ask an admin of Acme'), findsOneWidget);
    expect(find.text('Copy design code'), findsNothing);
  });

  testWidgets('a hosted plan without custom designs is told so', (
    tester,
  ) async {
    await _openByHand(
      tester,
      hosted: true,
      item: _design,
      companies: [_company(admin: true)],
    );
    expect(find.textContaining('need the Pro plan'), findsOneWidget);
    expect(find.text('Copy design code'), findsNothing);
  });

  testWidgets('an admin who can add designs gets the steps', (tester) async {
    await _openByHand(
      tester,
      hosted: false,
      item: _design,
      companies: [_company(admin: true)],
    );
    expect(find.text('Copy design code'), findsOneWidget);
  });

  testWidgets('a self-hosted server gets the portal steps', (tester) async {
    await _openByHand(tester, hosted: false);
    expect(find.text('Copy portal style'), findsOneWidget);
    expect(find.textContaining('Custom CSS'), findsWidgets);
  });

  testWidgets('the card grid mirrors in a right-to-left language', (
    tester,
  ) async {
    final repo = GalleryRepository(
      GalleryClient(
        httpClient: MockClient((r) async {
          final body = r.url.path.endsWith('/categories')
              ? {
                  'categories': [
                    {'slug': 'invoices', 'label': 'Invoices', 'count': 2},
                  ],
                }
              : {
                  'items': [
                    for (final id in ['aa1', 'bb2'])
                      {
                        'id': id,
                        'kind': 'design',
                        'name': 'Card $id',
                        'creator': {'name': 'X'},
                        'works_for': ['invoice'],
                      },
                  ],
                };
          return http.Response(jsonEncode(body), 200);
        }),
      ),
    );
    final router = GoRouter(
      initialLocation: '/gallery',
      routes: [
        GoRoute(path: '/gallery', builder: (_, _) => const GalleryScreen()),
      ],
    );
    addTearDown(router.dispose);
    await tester.binding.setSurfaceSize(const Size(1000, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      Provider<GalleryRepository>.value(
        value: repo,
        child: MaterialApp.router(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          routerConfig: router,
          builder: (context, child) =>
              Directionality(textDirection: TextDirection.rtl, child: child!),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final first = tester.getCenter(find.text('Card aa1'));
    final second = tester.getCenter(find.text('Card bb2'));
    // The first card starts at the right in a right-to-left layout.
    expect(first.dx, greaterThan(second.dx));
  });
}
