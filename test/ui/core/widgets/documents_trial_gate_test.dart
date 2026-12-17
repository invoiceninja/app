// The server's documents feature wants an Enterprise plan that is not a
// trial (`Account::FEATURE_DOCUMENTS`), and a hosted trial is a Pro trial, so
// a trialing account cannot attach anything. Every Documents surface then
// shows the Enterprise banner, never an empty space: a banner gated on the
// trial-aware Enterprise check would hide itself from exactly this account,
// leaving no upload and no reason.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/domain/upgrade/store_build.dart';
import 'package:admin/ui/core/detail/entity_documents_tab.dart';
import 'package:admin/ui/core/widgets/documents_save_first.dart';

import '../../../_localization_helper.dart';

class _FakeAuth implements AuthRepository {
  _FakeAuth(AuthSession s) : session = ValueNotifier<AuthSession?>(s);
  @override
  final ValueNotifier<AuthSession?> session;
  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeServices implements Services {
  _FakeServices(AuthSession s) : auth = _FakeAuth(s);
  @override
  final AuthRepository auth;
  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

AuthSession _session({String plan = 'pro', int trialDaysLeft = -1}) =>
    AuthSession(
      baseUrl: 'https://invoicing.co',
      isHosted: true,
      accountId: 'acct',
      currentCompanyId: 'co',
      plan: plan,
      planExpires: '2099-01-01',
      trialDaysLeft: trialDaysLeft,
      companies: const [
        AuthCompany(
          id: 'co',
          name: 'Co',
          displayName: 'Co',
          permissions: '',
          isAdmin: true,
          isOwner: true,
        ),
      ],
    );

Future<void> _pump(
  WidgetTester tester,
  Widget child,
  AuthSession session,
) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildInTheme(InTheme.light),
      localizationsDelegates: kTestLocalizationsDelegates,
      supportedLocales: kTestSupportedLocales,
      home: Provider<Services>.value(
        value: _FakeServices(session),
        child: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

const _enterprise = 'Requires an Enterprise Plan';

void main() {
  setUp(() => debugStoreBillingOverride = false);
  tearDown(() => debugStoreBillingOverride = null);

  final surfaces = <String, Widget Function(String id)>{
    'a record screen\'s Documents tab': (id) => EntityDocumentsTab(
      entityId: id,
      documents: const [],
      onUpload: (_) async {},
      onDelete: (_) async {},
      onToggleVisibility: (_) async {},
    ),
    'an unsynced record\'s notice': (_) => const DocumentsSaveFirstNotice(),
  };

  for (final MapEntry(key: name, value: build) in surfaces.entries) {
    testWidgets('$name tells a hosted trial Documents need Enterprise', (
      tester,
    ) async {
      final trial = _session(trialDaysLeft: 5);
      expect(trial.isTrial, isTrue);
      await _pump(tester, build('c1'), trial);

      expect(find.text(_enterprise), findsOneWidget);
      expect(find.text('Manage Plan'), findsOneWidget);
      expect(find.textContaining('trial'), findsNothing);
    });

    testWidgets('$name shows no banner to a paid Enterprise plan', (
      tester,
    ) async {
      await _pump(tester, build('c1'), _session(plan: 'enterprise'));
      expect(find.text(_enterprise), findsNothing);
    });
  }
}
