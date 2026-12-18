// `AppVersion.kMinServerVersion` was declared and shown on System Logs but
// never checked: an app newer than its self-hosted server gave no warning,
// and a feature the server lacked just failed with the server's own error.
// A server below the floor is now told once per launch, by a warning toast
// naming both versions (docs/server-too-old.md).

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/app/version.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';
import 'package:admin/ui/features/shell/widgets/server_version_notice_host.dart';

import '../../../_localization_helper.dart';

class _FakeAuth implements AuthRepository {
  _FakeAuth(this.notifier);
  final ValueNotifier<AuthSession?> notifier;
  @override
  ValueListenable<AuthSession?> get session => notifier;
  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeServices implements Services {
  _FakeServices(this.auth);
  @override
  final AuthRepository auth;
  @override
  final ValueNotifier<String?> serverVersion = ValueNotifier(null);
  @override
  final ToastController toasts = ToastController();
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

AuthSession _session({
  String current = '4.5.50',
  bool hosted = false,
  String baseUrl = 'https://selfhost.example.test',
}) => AuthSession(
  baseUrl: baseUrl,
  isHosted: hosted,
  accountId: 'acct',
  companies: const [
    AuthCompany(
      id: 'co-A',
      name: 'Co A',
      displayName: 'Co A',
      permissions: '',
      isAdmin: false,
      isOwner: false,
    ),
  ],
  currentCompanyId: 'co-A',
  serverCurrentVersion: current,
);

void main() {
  group('AppVersion.serverNeedsUpgrade', () {
    test('below the floor on a self-hosted server', () {
      expect(AppVersion.serverNeedsUpgrade('4.5.50'), isTrue);
      expect(AppVersion.serverNeedsUpgrade('v4.5.50'), isTrue);
      expect(
        AppVersion.serverNeedsUpgrade(AppVersion.kMinServerVersion),
        isFalse,
      );
      expect(AppVersion.serverNeedsUpgrade('5.14.1'), isFalse);
    });

    test('never on hosted, never on an unknown version', () {
      expect(AppVersion.serverNeedsUpgrade('4.5.50', isHosted: true), isFalse);
      expect(AppVersion.serverNeedsUpgrade(null), isFalse);
      expect(AppVersion.serverNeedsUpgrade('  '), isFalse);
      expect(AppVersion.serverNeedsUpgrade('dev'), isFalse);
    });
  });

  late _FakeServices services;

  Future<void> pump(WidgetTester tester, AuthSession? session) async {
    ServerVersionNoticeHost.resetForTest();
    services = _FakeServices(_FakeAuth(ValueNotifier(session)));
    addTearDown(services.toasts.dispose);
    await tester.pumpWidget(
      Provider<Services>.value(
        value: services,
        child: MaterialApp(
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: const ServerVersionNoticeHost(child: SizedBox()),
        ),
      ),
    );
    await tester.pump();
  }

  List<String> told() => [
    for (final t in services.toasts.toasts)
      if (t.variant == NotifyVariant.warning) t.message,
  ];

  testWidgets('an old server is told once, naming both versions', (
    tester,
  ) async {
    await pump(tester, _session());
    expect(told(), [
      'Your Invoice Ninja server is version 4.5.50, and this app needs '
          '${AppVersion.kMinServerVersion} or newer. Update the server, or '
          'some features may not work.',
    ]);

    // A refresh brings the same session again: nothing more.
    final auth = services.auth as _FakeAuth;
    auth.notifier.value = _session();
    await tester.pump();
    expect(told(), hasLength(1));
  });

  testWidgets('without the session\'s version, the response header decides', (
    tester,
  ) async {
    await pump(tester, _session(current: ''));
    expect(told(), isEmpty);
    services.serverVersion.value = '4.9.0';
    await tester.pump();
    expect(told(), hasLength(1));
    expect(told().single, contains('4.9.0'));
  });

  testWidgets('a current server, hosted or a signed-out app: nothing', (
    tester,
  ) async {
    await pump(tester, _session(current: '5.14.1'));
    expect(told(), isEmpty);
    await pump(tester, _session(hosted: true, baseUrl: 'https://invoicing.co'));
    expect(told(), isEmpty);
    await pump(tester, null);
    expect(told(), isEmpty);
  });
}
