// Guards the destructive Account Management → Danger Zone flows: the owner-only
// gate, the confirm-word + password submit gate, and the 412 password-incorrect
// surfacing. These are the highest-risk paths in the area (irreversible company
// delete / purge), so the state machine that gates them is pinned here.
//
// wrapWithShell is a plain MaterialApp with no GoRouter, so the one success
// path covered (deleting the account) brings its own.

import 'dart:convert';

import 'package:admin/data/services/password_cache.dart';
import 'package:admin/domain/upgrade/store_build.dart';
import 'package:admin/ui/core/widgets/empty_state.dart';
import 'package:admin/ui/features/settings/views/basic/account_management/danger_zone_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../../../shell/_shell_test_helpers.dart';

void main() {
  testWidgets(
    'non-owner sees the restricted empty state with no destructive actions',
    (tester) async {
      final fixture = await buildFixture(
        companies: const [
          FakeCompany(id: 'c1', name: 'Acme Co', isOwner: false),
        ],
        currentCompanyId: 'c1',
      );
      addTearDown(fixture.dispose);

      await tester.pumpWidget(
        wrapWithShell(
          fixture.services,
          const AccountManagementDangerZoneScreen(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(EmptyState), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Purge Data'), findsNothing);
    },
  );

  // There is no account-delete route: the account goes with its last company.
  // With more than one company the button says Delete Company, so the note
  // says what deleting the last one does.
  for (final many in [true, false]) {
    testWidgets(
      many
          ? 'with several companies, says deleting the last deletes the account'
          : 'with one company (Cancel Account), no last-company note',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1200, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final fixture = await buildFixture(
          companies: [
            const FakeCompany(id: 'c1', name: 'Acme Co'),
            if (many) const FakeCompany(id: 'c2', name: 'Beta Co'),
          ],
          currentCompanyId: 'c1',
        );
        addTearDown(fixture.dispose);

        await tester.pumpWidget(
          wrapWithShell(
            fixture.services,
            const AccountManagementDangerZoneScreen(),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Deleting your last company deletes your account.'),
          many ? findsOneWidget : findsNothing,
        );
      },
    );
  }

  // Deleting here doesn't cancel a plan billed by the App Store or Google
  // Play; Apple's account-deletion guidance asks apps to say so and point at
  // the store's subscription settings.
  for (final iap in [true, false]) {
    testWidgets(
      iap
          ? 'a store-billed plan is warned that billing continues'
          : 'no store-billing warning for a plan not bought in-app',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1200, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final fixture = await buildFixture(
          companies: const [FakeCompany(id: 'c1', name: 'Acme Co')],
          currentCompanyId: 'c1',
          hasIapPlan: iap,
        );
        addTearDown(fixture.dispose);

        await tester.pumpWidget(
          wrapWithShell(
            fixture.services,
            const AccountManagementDangerZoneScreen(),
          ),
        );
        await tester.pumpAndSettle();

        final matcher = iap ? findsOneWidget : findsNothing;
        expect(
          find.byKey(const ValueKey('danger_zone_store_billing_warning')),
          matcher,
        );
        expect(
          find.byKey(const ValueKey('danger_zone_manage_subscription')),
          matcher,
        );
      },
    );
  }

  // The note names only this build's store (App Review 2.3.10 rejects a
  // build that names another platform's), and links to the store's page only
  // where that page is this device's.
  group('the store-billing note', () {
    Future<void> pumpStoreBilled(WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final fixture = await buildFixture(
        companies: const [FakeCompany(id: 'c1', name: 'Acme Co')],
        currentCompanyId: 'c1',
        hasIapPlan: true,
      );
      addTearDown(fixture.dispose);
      await tester.pumpWidget(
        wrapWithShell(
          fixture.services,
          const AccountManagementDangerZoneScreen(),
        ),
      );
      await tester.pumpAndSettle();
    }

    final note = find.byKey(
      const ValueKey('danger_zone_store_billing_warning'),
    );
    final manage = find.byKey(
      const ValueKey('danger_zone_manage_subscription'),
    );
    String noteText(WidgetTester tester) => tester.widget<Text>(note).data!;

    for (final platform in [TargetPlatform.iOS, TargetPlatform.macOS]) {
      testWidgets('${platform.name} store build: the App Store, never Google', (
        tester,
      ) async {
        debugStoreBillingOverride = true;
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() {
          debugStoreBillingOverride = null;
          debugDefaultTargetPlatformOverride = null;
        });
        await pumpStoreBilled(tester);

        expect(noteText(tester), contains('App Store'));
        expect(noteText(tester), isNot(contains('Google')));
        expect(manage, findsOneWidget);
        debugDefaultTargetPlatformOverride = null;
      });
    }

    testWidgets('Android store build: Google Play, never Apple', (
      tester,
    ) async {
      debugStoreBillingOverride = true;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() {
        debugStoreBillingOverride = null;
        debugDefaultTargetPlatformOverride = null;
      });
      await pumpStoreBilled(tester);

      expect(noteText(tester), contains('Google Play'));
      expect(noteText(tester), isNot(contains('App Store')));
      expect(noteText(tester), isNot(contains('Apple')));
      expect(manage, findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('desktop and the web: no store named, and no button', (
      tester,
    ) async {
      debugStoreBillingOverride = false;
      addTearDown(() => debugStoreBillingOverride = null);
      await pumpStoreBilled(tester);

      expect(noteText(tester), contains('the app store you subscribed in'));
      expect(noteText(tester), isNot(contains('Google')));
      expect(noteText(tester), isNot(contains('App Store')));
      expect(manage, findsNothing);
    });
  });

  testWidgets('purge submit is gated on the confirm word AND a password '
      '(confirm match is case-insensitive)', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final fixture = await buildFixture(
      companies: const [FakeCompany(id: 'c1', name: 'Acme Co')],
      currentCompanyId: 'c1',
    );
    addTearDown(fixture.dispose);

    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        const AccountManagementDangerZoneScreen(),
      ),
    );
    await tester.pumpAndSettle();

    // Wide surface → the dialog renders as an AlertDialog.
    final purgeButton = find.widgetWithText(OutlinedButton, 'Purge Data');
    await tester.ensureVisible(purgeButton);
    await tester.pumpAndSettle();
    await tester.tap(purgeButton);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);

    bool submitEnabled() =>
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Purge Data'),
            )
            .onPressed !=
        null;

    final confirmField = find.byKey(const ValueKey('danger_confirm'));
    final passwordField = find.byKey(const ValueKey('danger_password'));

    // Nothing typed → disabled.
    expect(submitEnabled(), isFalse);

    // Wrong confirm word → still disabled.
    await tester.enterText(confirmField, 'nope');
    await tester.pump();
    expect(submitEnabled(), isFalse);

    // Right word but wrong case, and still no password → disabled.
    await tester.enterText(confirmField, 'PURGE');
    await tester.pump();
    expect(submitEnabled(), isFalse);

    // Both conditions met → enabled.
    await tester.enterText(passwordField, 'hunter2');
    await tester.pump();
    expect(submitEnabled(), isTrue);
  });

  testWidgets(
    'a 412 on purge surfaces the password error and keeps the dialog open',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final client = MockClient((req) async {
        if (req.method == 'POST' &&
            req.url.path.contains('/companies/purge_save_settings/')) {
          return http.Response(
            jsonEncode({'message': 'Invalid Password'}),
            412,
            headers: {'content-type': 'application/json'},
          );
        }
        // Mirror the fail-fast offline client for anything else (e.g. a
        // background refresh kicked off by restore()).
        throw http.ClientException('offline (test)');
      });

      final fixture = await buildFixture(
        companies: const [FakeCompany(id: 'c1', name: 'Acme Co')],
        currentCompanyId: 'c1',
        httpClient: client,
      );
      addTearDown(fixture.dispose);

      await tester.pumpWidget(
        wrapWithShell(
          fixture.services,
          const AccountManagementDangerZoneScreen(),
        ),
      );
      await tester.pumpAndSettle();

      final purgeButton = find.widgetWithText(OutlinedButton, 'Purge Data');
      await tester.ensureVisible(purgeButton);
      await tester.pumpAndSettle();
      await tester.tap(purgeButton);
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('danger_confirm')),
        'purge',
      );
      await tester.enterText(
        find.byKey(const ValueKey('danger_password')),
        'hunter2',
      );
      await tester.pump();

      await tester.tap(find.widgetWithText(FilledButton, 'Purge Data'));
      // Drive the async submit by hand — do NOT pumpAndSettle while the busy
      // spinner animates (it would never settle).
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('The current password is incorrect.'), findsOneWidget);
    },
  );

  group('a user with no password to type', () {
    Future<void> openPurge(WidgetTester tester, PasswordSubject subject) async {
      await tester.binding.setSurfaceSize(const Size(1200, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final fixture = await buildFixture(
        companies: const [FakeCompany(id: 'c1', name: 'Acme Co')],
        currentCompanyId: 'c1',
      );
      addTearDown(fixture.dispose);
      fixture.services.passwordCache.subject = () => subject;
      await tester.pumpWidget(
        wrapWithShell(
          fixture.services,
          const AccountManagementDangerZoneScreen(),
        ),
      );
      await tester.pumpAndSettle();
      final purgeButton = find.widgetWithText(OutlinedButton, 'Purge Data');
      await tester.ensureVisible(purgeButton);
      await tester.pumpAndSettle();
      await tester.tap(purgeButton);
      await tester.pumpAndSettle();
    }

    bool submitEnabled(WidgetTester tester) =>
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Purge Data'),
            )
            .onPressed !=
        null;

    testWidgets('an OAuth sign-up the server lets through types only the '
        'confirm word', (tester) async {
      await openPurge(
        tester,
        const PasswordSubject(
          oauthProvider: 'google',
          hasPassword: false,
          oauthPasswordRequired: false,
        ),
      );
      // confirm + cancellation message; no password field.
      expect(find.byType(TextField), findsNWidgets(2));
      await tester.enterText(
        find.byKey(const ValueKey('danger_confirm')),
        'purge',
      );
      await tester.pump();
      expect(submitEnabled(tester), isTrue);
    });

    testWidgets('with nothing the server accepts, it says to set a password '
        'and cannot submit', (tester) async {
      await openPurge(
        tester,
        const PasswordSubject(
          oauthProvider: 'google',
          hasPassword: false,
          oauthPasswordRequired: true,
        ),
      );
      expect(find.text('Please set an account password'), findsOneWidget);
      // Told first, with nothing to fill in before it.
      expect(find.byType(TextField), findsNothing);
      expect(submitEnabled(tester), isFalse);
    });
  });

  // The server deletes the whole account when the company is the ACCOUNT's
  // last, not the user's last (`CompanyController::destroy`), so the wording
  // and the reasons follow the account's count.
  group('Delete Company or Cancel Account', () {
    Future<void> pumpDanger(
      WidgetTester tester,
      List<FakeCompany> companies,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1200, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final fixture = await buildFixture(
        companies: companies,
        currentCompanyId: 'c1',
      );
      addTearDown(fixture.dispose);
      await tester.pumpWidget(
        wrapWithShell(
          fixture.services,
          const AccountManagementDangerZoneScreen(),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a second company in the same account: Delete Company', (
      tester,
    ) async {
      await pumpDanger(tester, const [
        FakeCompany(id: 'c1', name: 'Acme Co'),
        FakeCompany(id: 'c2', name: 'Beta Co'),
      ]);
      expect(find.widgetWithText(OutlinedButton, 'Delete Company'), findsOne);
    });

    testWidgets('a second company in ANOTHER account still deletes this '
        'account: Cancel Account', (tester) async {
      await pumpDanger(tester, const [
        FakeCompany(id: 'c1', name: 'Acme Co'),
        FakeCompany(id: 'c2', name: 'Their Co', accountId: 'acct2'),
      ]);
      expect(find.widgetWithText(OutlinedButton, 'Delete Account'), findsOne);
      expect(
        find.byKey(const ValueKey('danger_zone_last_company_note')),
        findsNothing,
      );
    });

    testWidgets('with no account id known it falls back to the session count', (
      tester,
    ) async {
      await pumpDanger(tester, const [
        FakeCompany(id: 'c1', name: 'Acme Co', accountId: ''),
        FakeCompany(id: 'c2', name: 'Beta Co', accountId: ''),
      ]);
      expect(find.widgetWithText(OutlinedButton, 'Delete Company'), findsOne);
    });
  });

  group('Cancel Account reasons', () {
    Finder reason(String slug) =>
        find.byKey(ValueKey('cancellation_reason_$slug'));
    Finder detail(String slug) =>
        find.byKey(ValueKey('cancellation_detail_$slug'));

    Future<ShellFixture> openDelete(
      WidgetTester tester, {
      List<FakeCompany> companies = const [
        FakeCompany(id: 'c1', name: 'Acme Co'),
      ],
      bool isHosted = true,
      bool phone = false,
      http.Client? httpClient,
    }) async {
      if (phone) {
        tester.view.physicalSize = const Size(390 * 3, 844 * 3);
        tester.view.devicePixelRatio = 3;
        addTearDown(tester.view.reset);
      } else {
        await tester.binding.setSurfaceSize(const Size(1200, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));
      }
      final fixture = await buildFixture(
        companies: companies,
        currentCompanyId: 'c1',
        isHosted: isHosted,
        online: httpClient != null,
        httpClient: httpClient,
      );
      addTearDown(fixture.dispose);
      await tester.pumpWidget(
        wrapWithShell(
          fixture.services,
          const AccountManagementDangerZoneScreen(),
        ),
      );
      await tester.pumpAndSettle();
      final label = companies.length > 1 ? 'Delete Company' : 'Delete Account';
      final button = find.widgetWithText(OutlinedButton, label);
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      return fixture;
    }

    testWidgets('a hosted Cancel Account lists every reason, optional, and '
        'a detail box appears under the reasons that ask for one', (
      tester,
    ) async {
      await openDelete(tester);
      expect(find.textContaining('(Optional)'), findsOneWidget);
      for (final slug in [
        'business_closing',
        'double_entry_accounting',
        'too_expensive',
        'missing_features',
        'too_hard',
        'switching_tools',
        'payment_issues',
        'temporary_need',
        'other',
      ]) {
        expect(reason(slug), findsOneWidget, reason: slug);
      }
      expect(find.text('Too expensive'), findsOneWidget);
      expect(detail('missing_features'), findsNothing);

      await tester.ensureVisible(reason('missing_features'));
      await tester.tap(reason('missing_features'));
      await tester.pump();
      expect(detail('missing_features'), findsOneWidget);
      expect(find.text('Which features were you looking for?'), findsWidgets);
      await tester.enterText(detail('missing_features'), 'Hebrew invoices');

      // Another reason hides the box; coming back keeps what was typed.
      await tester.ensureVisible(reason('too_expensive'));
      await tester.tap(reason('too_expensive'));
      await tester.pump();
      expect(detail('missing_features'), findsNothing);
      await tester.ensureVisible(reason('missing_features'));
      await tester.tap(reason('missing_features'));
      await tester.pump();
      expect(find.text('Hebrew invoices'), findsOneWidget);

      await tester.ensureVisible(reason('switching_tools'));
      await tester.tap(reason('switching_tools'));
      await tester.pump();
      expect(find.text('Which one?'), findsWidgets);
    });

    testWidgets('a reason picked by mistake can be taken back', (tester) async {
      await openDelete(tester);
      for (final picked in [true, false]) {
        await tester.ensureVisible(reason('missing_features'));
        await tester.tap(reason('missing_features'));
        await tester.pump();
        expect(
          detail('missing_features'),
          picked ? findsOneWidget : findsNothing,
        );
      }
    });

    testWidgets('it says what goes, and the company by name', (tester) async {
      await openDelete(tester);
      expect(find.textContaining('your account, Acme Co'), findsOneWidget);
    });

    testWidgets('Export your data first closes it and asks for the export', (
      tester,
    ) async {
      final asked = <String>[];
      await openDelete(
        tester,
        httpClient: MockClient((req) async {
          asked.add('${req.method} ${req.url.path}');
          if (req.url.path.endsWith('/export')) {
            return http.Response(
              jsonEncode({'message': 'Processing'}),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          throw http.ClientException('offline (test)');
        }),
      );
      await tester.tap(find.byKey(const ValueKey('danger_export_first')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(asked, contains('POST /api/v1/export'));
      expect(asked.where((r) => r.startsWith('DELETE')), isEmpty);
      expect(find.textContaining('before you delete anything'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('the reason is announced as a radio choice', (tester) async {
      final handle = tester.ensureSemantics();
      await openDelete(tester);
      await tester.ensureVisible(reason('too_hard'));
      await tester.tap(reason('too_hard'));
      await tester.pump();
      expect(
        tester.getSemantics(reason('too_hard')),
        isSemantics(
          label: 'Too hard to set up or use',
          isInMutuallyExclusiveGroup: true,
          isChecked: true,
          hasTapAction: true,
        ),
      );
      handle.dispose();
    });

    testWidgets('on a phone (the bottom sheet) the list works without a '
        'RadioGroup', (tester) async {
      await openDelete(tester, phone: true);
      expect(find.byType(BottomSheet), findsOneWidget);
      await tester.ensureVisible(reason('missing_features'));
      await tester.tap(reason('missing_features'));
      await tester.pump();
      await tester.enterText(detail('missing_features'), 'Recurring tasks');
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Recurring tasks'), findsOneWidget);
    });

    testWidgets('not asked when the account outlives the delete', (
      tester,
    ) async {
      await openDelete(
        tester,
        companies: const [
          FakeCompany(id: 'c1', name: 'Acme Co'),
          FakeCompany(id: 'c2', name: 'Beta Co'),
        ],
      );
      expect(reason('too_expensive'), findsNothing);
      // Confirm word and password only.
      expect(find.byType(TextField), findsNWidgets(2));
    });

    testWidgets('not asked on a self-hosted server', (tester) async {
      await openDelete(tester, isHosted: false);
      expect(reason('too_expensive'), findsNothing);
    });

    group('the delete request', () {
      Map<String, dynamic>? sent;

      // Answers the DELETE with a 412 so the dialog stays open: a success
      // navigates with `context.go`, which this harness has no router for.
      http.Client client() => MockClient((req) async {
        if (req.method == 'DELETE' && req.url.path.endsWith('/companies/c1')) {
          sent = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({'message': 'Invalid Password'}),
            412,
            headers: {'content-type': 'application/json'},
          );
        }
        throw http.ClientException('offline (test)');
      });

      Future<void> submit(WidgetTester tester) async {
        await tester.enterText(
          find.byKey(const ValueKey('danger_confirm')),
          'delete',
        );
        await tester.enterText(
          find.byKey(const ValueKey('danger_password')),
          'hunter2',
        );
        await tester.pump();
        final go = find.widgetWithText(FilledButton, 'Delete Account');
        await tester.ensureVisible(go);
        await tester.tap(go);
        for (var i = 0; i < 10 && sent == null; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
        await tester.pump(const Duration(milliseconds: 100));
      }

      testWidgets('carries the slug and the English reason with its '
          'detail', (tester) async {
        sent = null;
        await openDelete(tester, httpClient: client());
        await tester.ensureVisible(reason('switching_tools'));
        await tester.tap(reason('switching_tools'));
        await tester.pump();
        await tester.enterText(detail('switching_tools'), ' Acme Billing ');
        await submit(tester);

        expect(sent, isNotNull);
        expect(sent!['cancellation_reason'], 'switching_tools');
        expect(
          sent!['cancellation_message'],
          'Switching to another invoicing tool: Acme Billing',
        );
      });

      // Cancel has to cancel: a delete left in the outbox went out later by
      // itself (offline) or with the next password typed (a wrong one).
      for (final offline in [true, false]) {
        testWidgets(
          'a delete that fails (${offline ? 'offline' : 'wrong '
                    'password'}) leaves nothing queued',
          (tester) async {
            sent = null;
            final fixture = await openDelete(
              tester,
              httpClient: offline
                  ? MockClient((req) async {
                      if (req.method == 'DELETE') sent = {};
                      throw http.ClientException('offline (test)');
                    })
                  : client(),
            );
            await submit(tester);

            expect(sent, isNotNull);
            expect(find.byType(AlertDialog), findsOneWidget);
            expect(
              await tester.runAsync(
                () => fixture.services.db
                    .select(fixture.services.db.outbox)
                    .get(),
              ),
              isEmpty,
            );
          },
        );
      }

      for (final phone in [false, true]) {
        testWidgets('a delete that works lands on the login page '
            '(${phone ? 'sheet' : 'dialog'})', (tester) async {
          if (phone) {
            tester.view.physicalSize = const Size(390 * 3, 844 * 3);
            tester.view.devicePixelRatio = 3;
          } else {
            tester.view.physicalSize = const Size(1200, 800);
            tester.view.devicePixelRatio = 1;
          }
          addTearDown(tester.view.reset);
          final fixture = await buildFixture(
            companies: const [FakeCompany(id: 'c1', name: 'Acme Co')],
            currentCompanyId: 'c1',
            isHosted: true,
            online: true,
            httpClient: MockClient((req) async {
              if (req.method == 'DELETE') {
                return http.Response(
                  jsonEncode({'message': 'success'}),
                  200,
                  headers: {'content-type': 'application/json'},
                );
              }
              throw http.ClientException('offline (test)');
            }),
          );
          addTearDown(fixture.dispose);
          final session = fixture.services.auth.session;
          // As the app's own router does: a session that ends goes to /login.
          final router = GoRouter(
            initialLocation: '/danger',
            refreshListenable: session,
            redirect: (_, state) =>
                session.value == null && state.matchedLocation != '/login'
                ? '/login'
                : null,
            routes: [
              GoRoute(
                path: '/danger',
                builder: (_, _) =>
                    const Scaffold(body: AccountManagementDangerZoneScreen()),
              ),
              GoRoute(
                path: '/login',
                builder: (_, _) => const Scaffold(body: Text('the login page')),
              ),
            ],
          );
          addTearDown(router.dispose);
          await tester.pumpWidget(
            wrapWithShell(
              fixture.services,
              const SizedBox.shrink(),
              router: router,
            ),
          );
          await tester.pumpAndSettle();
          final button = find.widgetWithText(OutlinedButton, 'Delete Account');
          await tester.ensureVisible(button);
          await tester.pumpAndSettle();
          await tester.tap(button);
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const ValueKey('danger_confirm')),
            'delete',
          );
          await tester.enterText(
            find.byKey(const ValueKey('danger_password')),
            'hunter2',
          );
          await tester.pump();
          final go = find.widgetWithText(FilledButton, 'Delete Account');
          await tester.ensureVisible(go);
          await tester.tap(go);
          for (var i = 0; i < 60; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump(const Duration(milliseconds: 20));
          }

          expect(session.value, isNull);
          expect(tester.takeException(), isNull);
          expect(find.text('the login page'), findsOneWidget);
          expect(find.byType(TextField), findsNothing);
        });
      }

      testWidgets('with no reason, an empty message and no slug', (
        tester,
      ) async {
        sent = null;
        await openDelete(tester, httpClient: client());
        await submit(tester);

        expect(sent, isNotNull);
        expect(sent!['cancellation_message'], '');
        expect(sent!.containsKey('cancellation_reason'), isFalse);
      });
    });
  });
}
