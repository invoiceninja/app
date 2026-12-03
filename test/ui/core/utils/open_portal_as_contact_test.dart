// "View Portal" as the contact: a signed link from the server, the old link
// only where the server predates it (docs/viewing-the-portal-as-a-contact.md).

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/portal_access_api.dart';
import 'package:admin/ui/core/utils/open_portal_as_contact.dart';
import 'package:admin/ui/core/utils/pending_browser_tab.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';

import '../../../_localization_helper.dart';
import '../../../_support/fake_portal_access_api.dart';

class _FakeAuth implements AuthRepository {
  _FakeAuth(this._session);
  final ValueNotifier<AuthSession?> _session;
  @override
  ValueListenable<AuthSession?> get session => _session;
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeServices implements Services {
  _FakeServices(this.auth, this.portalAccess);
  @override
  final AuthRepository auth;
  @override
  final PortalAccessApi portalAccess;
  @override
  final ToastController toasts = ToastController();
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeTab implements PendingBrowserTab {
  bool closedByUser = false;
  bool closed = false;
  final List<String> navigated = [];

  @override
  bool get isClosed => closedByUser || closed;

  @override
  void navigate(String url) => navigated.add(url);

  @override
  void close() => closed = true;
}

AuthSession _session(String companyId) => AuthSession(
  baseUrl: 'https://test',
  isHosted: false,
  accountId: 'a',
  currentCompanyId: companyId,
  companies: [
    AuthCompany(
      id: companyId,
      name: 'Co',
      displayName: 'Co',
      permissions: '',
      isAdmin: true,
      isOwner: false,
    ),
  ],
);

const _signed = 'https://portal.test/client/invitation_login/h?signature=s';
const _contactLink = 'https://portal.test/client/key_login/ck';

void main() {
  late FakePortalAccessApi api;
  late ValueNotifier<AuthSession?> session;
  late _FakeServices services;
  late List<Uri> launched;
  late BuildContext ctx;

  setUp(() {
    resetOpenPortalForTest();
    api = FakePortalAccessApi(url: _signed);
    session = ValueNotifier(_session('co1'));
    services = _FakeServices(_FakeAuth(session), api);
    launched = [];
  });

  Future<void> pump(WidgetTester tester) async {
    // A toast's own dismiss timer would outlive the test.
    final toasts = services.toasts;
    addTearDown(toasts.clearAll);
    await tester.pumpWidget(
      Provider<Services>.value(
        value: services,
        child: MaterialApp(
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: Builder(
            builder: (context) {
              ctx = context;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
  }

  Future<bool> fakeLaunch(Uri uri) async {
    launched.add(uri);
    return true;
  }

  List<String> toasts() =>
      services.toasts.toasts.map((t) => t.message).toList();

  testWidgets('a dashboard target opens the signed link the server minted', (
    tester,
  ) async {
    await pump(tester);
    await openPortalAsContact(
      ctx,
      target: const PortalTarget.dashboard(contactKey: 'ck'),
      fallbackLink: _contactLink,
      launch: fakeLaunch,
      isWeb: false,
    );
    expect(api.requests.single, {'contact_key': 'ck'});
    expect(launched.single.toString(), _signed);
  });

  testWidgets('a document target sends the entity and invitation key', (
    tester,
  ) async {
    await pump(tester);
    await openPortalAsContact(
      ctx,
      target: const PortalTarget.document(
        entity: 'purchase_order',
        invitationKey: 'ik',
      ),
      fallbackLink: 'https://portal.test/vendor/purchase_order/ik',
      launch: fakeLaunch,
      isWeb: false,
    );
    expect(api.requests.single, {'entity': 'purchase_order', 'key': 'ik'});
    expect(launched.single.toString(), _signed);
  });

  for (final status in [404, 405]) {
    testWidgets('an older server ($status) opens the contact link with '
        'silent=true and no client_hash', (tester) async {
      api.error = ServerException(status, 'Method not supported');
      await pump(tester);
      await openPortalAsContact(
        ctx,
        target: const PortalTarget.dashboard(contactKey: 'ck'),
        fallbackLink: _contactLink,
        launch: fakeLaunch,
        isWeb: false,
      );
      expect(launched.single.toString(), '$_contactLink?silent=true');
      expect(launched.single.toString(), isNot(contains('client_hash')));
      expect(toasts(), isEmpty);
    });
  }

  testWidgets('no key to ask with opens the fallback without a request', (
    tester,
  ) async {
    await pump(tester);
    await openPortalAsContact(
      ctx,
      target: const PortalTarget.dashboard(contactKey: ''),
      fallbackLink: 'https://portal.test/vendor/key_login/k?x=1',
      launch: fakeLaunch,
      isWeb: false,
    );
    expect(api.requests, isEmpty);
    expect(
      launched.single.toString(),
      'https://portal.test/vendor/key_login/k?x=1&silent=true',
    );
  });

  testWidgets('a 422 toasts the server reason and opens nothing', (
    tester,
  ) async {
    api.error = const ValidationException('The given data was invalid.', {
      'contact_key': ['You are not authorized to view this contact'],
    });
    await pump(tester);
    await openPortalAsContact(
      ctx,
      target: const PortalTarget.dashboard(contactKey: 'ck'),
      fallbackLink: _contactLink,
      launch: fakeLaunch,
      isWeb: false,
    );
    expect(launched, isEmpty);
    expect(toasts(), ["Couldn't open the portal"]);
    expect(
      services.toasts.toasts.single.detail,
      'You are not authorized to view this contact',
    );
  });

  testWidgets('a network error toasts and opens nothing', (tester) async {
    api.error = const NetworkException('Request timed out');
    await pump(tester);
    await openPortalAsContact(
      ctx,
      target: const PortalTarget.dashboard(contactKey: 'ck'),
      fallbackLink: _contactLink,
      launch: fakeLaunch,
      isWeb: false,
    );
    expect(launched, isEmpty);
    expect(toasts(), ["Couldn't reach the server. Try again."]);
  });

  for (final error in <Object>[
    const ServerException(500, 'boom'),
    const ServerException(429, 'slow down'),
    const InvalidPortalUrlException(),
  ]) {
    testWidgets('anything else ($error) gives the generic toast, no '
        'detail, nothing opened', (tester) async {
      api.error = error;
      await pump(tester);
      await openPortalAsContact(
        ctx,
        target: const PortalTarget.dashboard(contactKey: 'ck'),
        fallbackLink: _contactLink,
        launch: fakeLaunch,
        isWeb: false,
      );
      expect(launched, isEmpty);
      expect(toasts(), ["Couldn't open the portal"]);
      expect(services.toasts.toasts.single.detail, isNull);
    });
  }

  testWidgets('a company switched while the link was on its way opens '
      'nothing', (tester) async {
    final gate = Completer<void>();
    final slow = _SlowApi(gate);
    services = _FakeServices(_FakeAuth(session), slow);
    await pump(tester);
    final done = openPortalAsContact(
      ctx,
      target: const PortalTarget.dashboard(contactKey: 'ck'),
      fallbackLink: _contactLink,
      launch: fakeLaunch,
      isWeb: false,
    );
    session.value = _session('co2');
    gate.complete();
    await done;
    expect(launched, isEmpty);
  });

  testWidgets('a second tap while one is in flight does nothing, and the '
      'guard is released afterwards, even after an error', (tester) async {
    final gate = Completer<void>();
    final slow = _SlowApi(gate, error: const ServerException(500, 'x'));
    services = _FakeServices(_FakeAuth(session), slow);
    await pump(tester);
    final first = openPortalAsContact(
      ctx,
      target: const PortalTarget.dashboard(contactKey: 'ck'),
      fallbackLink: _contactLink,
      launch: fakeLaunch,
      isWeb: false,
    );
    await openPortalAsContact(
      ctx,
      target: const PortalTarget.dashboard(contactKey: 'ck'),
      fallbackLink: _contactLink,
      launch: fakeLaunch,
      isWeb: false,
    );
    expect(slow.calls, 1);
    gate.complete();
    await first;

    slow.error = null;
    await openPortalAsContact(
      ctx,
      target: const PortalTarget.dashboard(contactKey: 'ck'),
      fallbackLink: _contactLink,
      launch: fakeLaunch,
      isWeb: false,
    );
    expect(slow.calls, 2);
    expect(launched.single.toString(), _signed);
  });

  group('web', () {
    testWidgets('the tab opened from the tap is pointed at the signed link', (
      tester,
    ) async {
      final tab = _FakeTab();
      await pump(tester);
      await openPortalAsContact(
        ctx,
        target: const PortalTarget.dashboard(contactKey: 'ck'),
        fallbackLink: _contactLink,
        openTab: () => tab,
        launch: fakeLaunch,
        isWeb: true,
      );
      expect(tab.navigated, [_signed]);
      expect(tab.closed, isFalse);
      expect(launched, isEmpty);
    });

    testWidgets('a failure closes the tab', (tester) async {
      final tab = _FakeTab();
      api.error = const ServerException(500, 'x');
      await pump(tester);
      await openPortalAsContact(
        ctx,
        target: const PortalTarget.dashboard(contactKey: 'ck'),
        fallbackLink: _contactLink,
        openTab: () => tab,
        launch: fakeLaunch,
        isWeb: true,
      );
      expect(tab.navigated, isEmpty);
      expect(tab.closed, isTrue);
    });

    testWidgets('a tab the user closed meanwhile is left alone', (
      tester,
    ) async {
      final tab = _FakeTab()..closedByUser = true;
      await pump(tester);
      await openPortalAsContact(
        ctx,
        target: const PortalTarget.dashboard(contactKey: 'ck'),
        fallbackLink: _contactLink,
        openTab: () => tab,
        launch: fakeLaunch,
        isWeb: true,
      );
      expect(tab.navigated, isEmpty);
      expect(toasts(), isEmpty);
    });

    testWidgets('a blocked tab gets a "ready" toast whose Open launches the '
        'link, gone before the link expires', (tester) async {
      await pump(tester);
      await openPortalAsContact(
        ctx,
        target: const PortalTarget.dashboard(contactKey: 'ck'),
        fallbackLink: _contactLink,
        openTab: () => null,
        launch: fakeLaunch,
        isWeb: true,
      );
      final toast = services.toasts.toasts.single;
      expect(toast.message, 'The portal is ready.');
      toast.action!.onPressed();
      await tester.pump();
      expect(launched.single.toString(), _signed);
      await tester.pump(kPortalReadyToastLifetime);
      expect(services.toasts.toasts, isEmpty);
    });
  });

  testWidgets('the signed link reaches no log record', (tester) async {
    final records = <String>[];
    final sub = Logger.root.onRecord.listen((r) => records.add('$r'));
    addTearDown(sub.cancel);
    await pump(tester);
    await openPortalAsContact(
      ctx,
      target: const PortalTarget.dashboard(contactKey: 'ck'),
      fallbackLink: _contactLink,
      launch: fakeLaunch,
      isWeb: false,
    );
    expect(records.where((r) => r.contains('invitation_login')), isEmpty);
  });

  group('legacySilentLink', () {
    test('adds silent=true with the right separator, and nothing else', () {
      expect(legacySilentLink(''), '');
      expect(legacySilentLink('https://a/x'), 'https://a/x?silent=true');
      expect(
        legacySilentLink('https://a/x?y=1'),
        'https://a/x?y=1&silent=true',
      );
    });
  });

  group('vendorContactKeyFromLink', () {
    test('reads the key at the end of a key_login path, on any host', () {
      expect(
        vendorContactKeyFromLink('https://app.test/vendor/key_login/K1'),
        'K1',
      );
      expect(
        vendorContactKeyFromLink('https://portal.acme.com/vendor/key_login/K2'),
        'K2',
      );
      expect(
        vendorContactKeyFromLink('https://acme.com/ninja/vendor/key_login/K3'),
        'K3',
      );
      expect(
        vendorContactKeyFromLink('https://acme.com//vendor/key_login/K4'),
        'K4',
      );
      expect(
        vendorContactKeyFromLink('https://acme.com/vendor/key_login/K5/'),
        'K5',
      );
    });

    test('anything else is no key', () {
      expect(vendorContactKeyFromLink(''), '');
      expect(vendorContactKeyFromLink('not a url'), '');
      expect(vendorContactKeyFromLink('https://a/vendor/purchase_order/x'), '');
      expect(vendorContactKeyFromLink('https://a/vendor/key_login/'), '');
      expect(vendorContactKeyFromLink('https://a/client/key_login/K'), '');
    });
  });
}

/// A [FakePortalAccessApi] whose answer waits on [gate].
class _SlowApi extends FakePortalAccessApi {
  _SlowApi(this.gate, {super.error}) : super(url: _signed);

  final Completer<void> gate;
  int calls = 0;

  @override
  Future<String> contactUrl({required String contactKey}) async {
    calls++;
    await gate.future;
    final e = error;
    if (e != null) throw e;
    return url;
  }
}
