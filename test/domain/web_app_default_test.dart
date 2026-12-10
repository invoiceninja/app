// Pins who is offered the Web App card (Account Management → Overview), which
// makes a self-hosted server open Invoice Ninja Web instead of this app
// (`set_react_as_default_ap`). The settings search gates the card's key on the
// same call, so this is also who can find it.

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/domain/web_app_default.dart';

AuthSession _session({
  bool isHosted = false,
  String baseUrl = 'https://selfhost.example.test',
  bool isAdmin = false,
  bool isOwner = true,
  String plan = '',
  bool withCompany = true,
}) => AuthSession(
  baseUrl: baseUrl,
  isHosted: isHosted,
  accountId: 'acct',
  plan: plan,
  companies: [
    if (withCompany)
      AuthCompany(
        id: 'co-A',
        name: 'Co A',
        displayName: 'Co A',
        permissions: '',
        isAdmin: isAdmin,
        isOwner: isOwner,
      ),
  ],
  currentCompanyId: withCompany ? 'co-A' : '',
);

void main() {
  group('webAppDefaultSectionShown', () {
    test('a self-hosted owner sees it', () {
      expect(webAppDefaultSectionShown(_session()), isTrue);
    });

    test('a self-hosted admin who is not the owner sees it', () {
      // `UpdateAccountRequest` lets an admin OR an owner through.
      expect(
        webAppDefaultSectionShown(_session(isOwner: false, isAdmin: true)),
        isTrue,
      );
    });

    test('a self-hosted user who is neither does not', () {
      // The server would refuse them (403), so the card never offers it.
      expect(
        webAppDefaultSectionShown(_session(isOwner: false, isAdmin: false)),
        isFalse,
      );
    });

    test('hosted never sees it, owner or not', () {
      // The server reads the flag only when self-hosted.
      expect(webAppDefaultSectionShown(_session(isHosted: true)), isFalse);
    });

    test('a white-labeled self-hosted install does not see it', () {
      // White label shows nothing of Invoice Ninja's own — the web build's
      // banner offers no Invoice Ninja Web there either.
      expect(webAppDefaultSectionShown(_session(plan: 'white_label')), isFalse);
    });

    test('a paid self-hosted plan that is not white label still sees it', () {
      expect(webAppDefaultSectionShown(_session(plan: 'pro')), isTrue);
    });

    test('the demo server does not', () {
      expect(
        webAppDefaultSectionShown(_session(baseUrl: kDemoBaseUrl)),
        isFalse,
      );
    });

    test('no session, or no current company, does not', () {
      expect(webAppDefaultSectionShown(null), isFalse);
      expect(webAppDefaultSectionShown(_session(withCompany: false)), isFalse);
    });
  });
}
