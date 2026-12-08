// The purchase sheet's disclosure — App Review 3.1.2 / Schedule 2 and Play's
// subscriptions policy want each plan's name, its billing period and the
// billed amount, the store's auto-renew and cancel terms, and the privacy
// policy and terms next to the buy buttons — and what it says at every step
// of a purchase.

import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:store_services/store_services.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/domain/upgrade/purchase_delivery.dart';
import 'package:admin/domain/upgrade/purchase_service.dart';
import 'package:admin/domain/upgrade/upgrade_sheet.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';

import '../../_localization_helper.dart';
import '_purchase_fakes.dart';

const _appleTerms =
    'Subscriptions renew automatically at the price shown until cancelled. '
    'Cancel at least 24 hours before renewal in your Apple Account '
    'subscription settings.';
const _googleTerms =
    'Subscriptions renew automatically at the price shown until cancelled. '
    'Cancel at least 24 hours before renewal in your Google Play '
    'subscription settings.';

void main() {
  late FakeBilling billing;
  late FakeApi api;
  late PurchaseDelivery delivery;
  late PurchaseService svc;
  late ToastController toasts;

  Future<void> openSheet(
    WidgetTester tester,
    TargetPlatform platform, {
    bool alreadySubscribed = false,
    bool replacesLegacyPlay = false,
    bool overPlanPage = false,
    void Function()? prepare,
  }) async {
    billing = FakeBilling();
    api = FakeApi();
    if (alreadySubscribed) billing.entitlements = {'v2_pro_plan'};
    final auth = FakeAuth(
      replacesLegacyPlay
          ? testSession().copyWith(
              plan: 'pro',
              planExpires: '2099-01-01',
              hasIapPlan: true,
            )
          : null,
    );
    if (replacesLegacyPlay) {
      api.iapConfig = <String, dynamic>{
        ...api.iapConfig! as Map<String, dynamic>,
        'replaces_v1_play': true,
      };
    }
    prepare?.call();
    delivery = PurchaseDelivery(
      apiClient: api,
      auth: auth,
      billing: billing,
      platform: platform,
      // Retries are fired by hand; a real 30 s timer would outlive the test.
      timer: FakeTimers().call,
      restoreGrace: Duration.zero,
    )..start();
    svc = PurchaseService(auth: auth, delivery: delivery);
    toasts = ToastController();
    addTearDown(() async {
      toasts.clearAll();
      toasts.dispose();
      await svc.dispose();
      await delivery.dispose();
    });

    await tester.binding.setSurfaceSize(const Size(800, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ChangeNotifierProvider<ToastController>.value(
        value: toasts,
        child: MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: Builder(
            builder: (context) {
              Widget opener(BuildContext context) => TextButton(
                onPressed: () => showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => UpgradeSheet(service: svc),
                ).then((_) => svc.dispose()),
                child: const Text('open'),
              );
              if (!overPlanPage) return Scaffold(body: opener(context));
              // The sheet over a page of its own, as Plan opens it.
              return Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (context) => Scaffold(
                        body: Column(
                          children: [const Text('Plan'), opener(context)],
                        ),
                      ),
                    ),
                  ),
                  child: const Text('plan'),
                ),
              );
            },
          ),
        ),
      ),
    );
    if (overPlanPage) {
      await tester.tap(find.text('plan'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  for (final platform in [TargetPlatform.iOS, TargetPlatform.macOS]) {
    testWidgets('${platform.name}: each plan with its period and price, '
        "Apple's renewal terms, and the legal links", (tester) async {
      await openSheet(tester, platform);

      expect(find.byType(UpgradeSheet), findsOneWidget);
      expect(find.text('Pro'), findsOneWidget);
      expect(find.text('Billed monthly'), findsOneWidget);
      expect(find.text(r'$12.00'), findsOneWidget);
      expect(find.text('Enterprise (5 users)'), findsOneWidget);
      expect(find.text('Billed yearly'), findsOneWidget);
      expect(find.text(r'$180.00'), findsOneWidget);

      expect(find.text(_appleTerms), findsOneWidget);
      expect(find.textContaining('Google'), findsNothing);

      expect(
        find.byKey(const ValueKey('legal_privacy_policy')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('legal_terms_of_service')),
        findsOneWidget,
      );
      expect(find.text('Restore Purchases'), findsOneWidget);
      expect(
        find.text('Restore brings back purchases made in this app.'),
        findsOneWidget,
      );
    });
  }

  testWidgets("android: Google's renewal terms, never Apple's", (tester) async {
    await openSheet(tester, TargetPlatform.android);

    expect(find.text(_googleTerms), findsOneWidget);
    expect(find.textContaining('Apple'), findsNothing);
    expect(find.byKey(const ValueKey('legal_privacy_policy')), findsOneWidget);
  });

  // a Legacy-app Play subscriber's purchase replaces that subscription.
  const legacyNotice =
      'If you subscribe here, your Invoice Ninja Legacy subscription is '
      'cancelled for you once the new one is active, and its unused time is '
      "refunded. You don't need to cancel it yourself.";

  testWidgets('a purchase that replaces a Legacy Play subscription says it is '
      'cancelled and refunded, above the plans', (tester) async {
    await openSheet(tester, TargetPlatform.android, replacesLegacyPlay: true);

    expect(find.text(legacyNotice), findsOneWidget);
    expect(find.text('Pro'), findsOneWidget);
    expect(find.text(_googleTerms), findsOneWidget);
    expect(
      tester.getTopLeft(find.text(legacyNotice)).dy,
      lessThan(tester.getTopLeft(find.text('Pro')).dy),
    );
  });

  testWidgets('no Legacy notice on any other sale', (tester) async {
    await openSheet(tester, TargetPlatform.android);
    expect(
      find.byKey(const ValueKey('store_replaces_legacy_play')),
      findsNothing,
    );
  });

  testWidgets('the billed amount is the most prominent figure on a plan', (
    tester,
  ) async {
    await openSheet(tester, TargetPlatform.iOS);

    double sizeOf(String text) => tester
        .renderObject<RenderParagraph>(find.text(text))
        .text
        .style!
        .fontSize!;
    expect(sizeOf(r'$12.00'), greaterThan(sizeOf('Billed monthly')));
    expect(sizeOf(r'$12.00'), greaterThanOrEqualTo(sizeOf('Pro')));
  });

  testWidgets('tapping a plan buys it, tied to the account', (tester) async {
    await openSheet(tester, TargetPlatform.android);

    await tester.tap(find.text('Pro'));
    await tester.pump();

    expect(billing.bought.single.$1.id, 'pro_plan');
    expect(billing.bought.single.$2, kTestAccountToken);
  });

  Future<void> buyPro(WidgetTester tester) async {
    await tester.tap(find.text('Pro'));
    await tester.pump();
  }

  Finder key(String k) => find.byKey(ValueKey(k));

  testWidgets('tapping a plan shows at once that the store is opening', (
    tester,
  ) async {
    await openSheet(tester, TargetPlatform.iOS);
    billing.buyGate = Completer<void>();
    await buyPro(tester);

    expect(find.text('Opening the App Store…'), findsOneWidget);
    expect(
      find.descendant(
        of: key('plan_pro_plan'),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );
    // The others, and Restore, wait.
    expect(
      tester.widget<ListTile>(key('plan_enterprise_plan_annual_5')).enabled,
      isFalse,
    );
    expect(
      tester.widget<TextButton>(key('upgrade_sheet_restore')).onPressed,
      isNull,
    );

    billing.buyGate!.complete();
    billing.purchases.add([
      const StorePurchase(
        productId: 'pro_plan',
        status: StorePurchaseStatus.canceled,
      ),
    ]);
    await tester.pumpAndSettle();
    expect(
      find.text("Purchase cancelled. You weren't charged."),
      findsOneWidget,
    );
    expect(
      tester.widget<ListTile>(key('plan_enterprise_plan_annual_5')).enabled,
      isTrue,
    );
  });

  testWidgets('Android names its own store', (tester) async {
    await openSheet(tester, TargetPlatform.android);
    await buyPro(tester);
    expect(find.text('Opening Google Play…'), findsOneWidget);
    expect(find.textContaining('App Store'), findsNothing);
  });

  testWidgets('on a Mac, a wait says where to look', (tester) async {
    await openSheet(tester, TargetPlatform.macOS);
    billing.buyGate = Completer<void>();
    await buyPro(tester);
    await tester.pump(const Duration(seconds: 6));
    expect(find.textContaining('It may be behind this one'), findsOneWidget);
    billing.buyGate!.complete();
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('paid: the plans give way to what is happening, then done', (
    tester,
  ) async {
    await openSheet(tester, TargetPlatform.iOS);
    await buyPro(tester);
    api.postGate = Completer<void>();
    billing.purchases.add([applePurchase()]);
    await tester.pump();
    await tester.pump();

    expect(find.text('Purchase complete'), findsOneWidget);
    expect(find.text('Activating your plan…'), findsOneWidget);
    expect(find.text('Pro'), findsNothing);
    expect(key('purchase_close'), findsNothing);

    await tester.pump(const Duration(seconds: 11));
    expect(find.textContaining('taking longer than usual'), findsOneWidget);
    expect(key('purchase_close'), findsOneWidget);

    api.postGate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Your plan is active'), findsOneWidget);

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.byType(UpgradeSheet), findsNothing);
    expect(toasts.toasts, isEmpty);
    expect(delivery.progress.value, isNull);
  });

  testWidgets('a renewal while it is open thanks no one', (tester) async {
    await openSheet(tester, TargetPlatform.iOS);
    billing.purchases.add([applePurchase()]);
    await tester.pumpAndSettle();

    expect(api.posts, hasLength(1));
    expect(find.byType(UpgradeSheet), findsOneWidget);
    expect(find.text('Pro'), findsOneWidget);
    expect(toasts.toasts, isEmpty);
  });

  testWidgets('waiting for an approval says not to buy again, with a way out', (
    tester,
  ) async {
    await openSheet(tester, TargetPlatform.iOS);
    await buyPro(tester);
    billing.purchases.add([
      const StorePurchase(
        productId: 'pro_plan',
        status: StorePurchaseStatus.pending,
      ),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('Waiting for approval'), findsOneWidget);
    expect(find.textContaining("Don't buy it again"), findsOneWidget);
    expect(find.text('Pro'), findsNothing);

    await tester.tap(key('purchase_choose_again'));
    await tester.pumpAndSettle();
    expect(find.text('Pro'), findsOneWidget);
  });

  testWidgets('paid but not applied: no plans, and Retry', (tester) async {
    await openSheet(tester, TargetPlatform.iOS);
    await buyPro(tester);
    api.postError = const ServerException(500, 'Server Error');
    billing.purchases.add([applePurchase()]);
    await tester.pumpAndSettle();

    expect(find.text("Your plan isn't active yet"), findsOneWidget);
    expect(find.text('Pro'), findsNothing);
    expect(toasts.toasts, isEmpty);

    api.postError = null;
    billing.unfinished = [applePurchase()];
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Your plan is active'), findsOneWidget);
  });

  testWidgets('a sheet closed half way and opened again shows the same', (
    tester,
  ) async {
    await openSheet(tester, TargetPlatform.iOS);
    await buyPro(tester);
    api.postError = const ServerException(500, 'Server Error');
    billing.purchases.add([applePurchase()]);
    await tester.pumpAndSettle();
    await tester.tap(key('purchase_close'));
    await tester.pumpAndSettle();

    svc = PurchaseService(auth: FakeAuth(), delivery: delivery);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text("Your plan isn't active yet"), findsOneWidget);
    expect(find.text('Pro'), findsNothing);
  });

  testWidgets('a sheet opened on a purchase that is then cancelled lists the '
      'plans', (tester) async {
    await openSheet(tester, TargetPlatform.iOS);
    billing.buyGate = Completer<void>();
    await buyPro(tester);
    // Our sheet closed, with the store's still up.
    await tester.tap(key('upgrade_sheet_close'));
    await tester.pumpAndSettle();
    svc = PurchaseService(auth: FakeAuth(), delivery: delivery);
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Opening the App Store…'), findsOneWidget);

    billing.buyGate!.complete();
    billing.purchases.add([
      const StorePurchase(
        productId: 'pro_plan',
        status: StorePurchaseStatus.canceled,
      ),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('Pro'), findsOneWidget);
    expect(find.textContaining("weren't charged"), findsOneWidget);
  });

  testWidgets('the wait for the plans shows, and a failed one can be '
      'retried', (tester) async {
    await openSheet(
      tester,
      TargetPlatform.iOS,
      prepare: () => billing.available = false,
    );
    expect(find.textContaining("isn't reachable right now"), findsOneWidget);
    billing.available = true;
    await tester.tap(key('upgrade_sheet_retry'));
    await tester.pumpAndSettle();
    expect(find.text('Pro'), findsOneWidget);
  });

  testWidgets('Restore always says what came of it', (tester) async {
    await openSheet(tester, TargetPlatform.iOS);
    await tester.tap(find.text('Restore Purchases'));
    await tester.pumpAndSettle();
    expect(toasts.toasts.single.message, 'Nothing to restore');
    expect(find.byType(UpgradeSheet), findsOneWidget);

    toasts.clearAll();
    billing.toRestore = [applePurchase(status: StorePurchaseStatus.restored)];
    await tester.tap(find.text('Restore Purchases'));
    await tester.pumpAndSettle();
    expect(toasts.toasts.single.message, 'Your purchases are restored');
    expect(find.byType(UpgradeSheet), findsNothing);
  });

  testWidgets('closes from its own header, buying nothing', (tester) async {
    // A sheet that fills the screen leaves no barrier to tap.
    await openSheet(tester, TargetPlatform.iOS);

    await tester.tap(find.byKey(const ValueKey('upgrade_sheet_close')));
    await tester.pumpAndSettle();

    expect(find.byType(UpgradeSheet), findsNothing);
    expect(api.posts, isEmpty);
  });

  // A purchase applied while the closed sheet is still animating out used to
  // pop the page under it.
  testWidgets('a purchase applied as it closes leaves the page under it', (
    tester,
  ) async {
    await openSheet(tester, TargetPlatform.iOS, overPlanPage: true);

    await tester.tap(find.byKey(const ValueKey('upgrade_sheet_close')));
    await tester.pump();
    billing.purchases.add([applePurchase()]);
    await tester.pump();
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.byType(UpgradeSheet), findsNothing);
    expect(find.text('Plan'), findsOneWidget);
  });

  testWidgets('a refusal says why, and offers no plans', (tester) async {
    await openSheet(tester, TargetPlatform.iOS);
    await buyPro(tester);
    api.postError = const ConflictException(
      'Test purchases are not applied to this account.',
      {'reason': 'sandbox'},
    );
    billing.purchases.add([applePurchase()]);
    await tester.pumpAndSettle();

    expect(
      find.text("Your purchase wasn't applied to this account."),
      findsOneWidget,
    );
    expect(
      find.text('Test purchases are not applied to this account.'),
      findsOneWidget,
    );
    expect(find.text('Contact Us'), findsOneWidget);
    expect(find.text('Pro'), findsNothing);
    expect(toasts.toasts, isEmpty);
  });

  testWidgets('a purchase the store refuses to start says so', (tester) async {
    await openSheet(tester, TargetPlatform.iOS);
    billing.buyError = PlatformException(
      code: 'storekit2_purchase_error',
      message: 'IAPError(raw text)',
    );
    await buyPro(tester);
    await tester.pumpAndSettle();

    expect(
      find.text("The store couldn't complete the purchase."),
      findsOneWidget,
    );
    expect(find.textContaining('IAPError'), findsNothing);
    expect(find.textContaining('charged'), findsNothing);
    expect(find.text('Pro'), findsOneWidget);
  });

  testWidgets('an Apple Account that already subscribes is offered Restore, '
      'not plans', (tester) async {
    await openSheet(tester, TargetPlatform.iOS, alreadySubscribed: true);

    expect(
      find.textContaining('already has an Invoice Ninja subscription'),
      findsOneWidget,
    );
    expect(find.text('Pro'), findsNothing);
    expect(find.text('Restore Purchases'), findsOneWidget);

    await tester.tap(find.text('Restore Purchases'));
    await tester.pumpAndSettle();
    expect(billing.restores, 1);
  });

  testWidgets('a Google account that already subscribes is told so in '
      "Google's words, and offered Restore, not plans", (tester) async {
    await openSheet(tester, TargetPlatform.android, alreadySubscribed: true);

    expect(
      find.text(
        'This Google account already has an Invoice Ninja subscription, so '
        "another one can't be bought here. If it was bought for this "
        'account, restore it.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Apple'), findsNothing);
    expect(find.text('Pro'), findsNothing);
    expect(find.text('Restore Purchases'), findsOneWidget);
  });

  testWidgets('the title is announced as a heading', (tester) async {
    await openSheet(tester, TargetPlatform.iOS);

    final semantics = tester.widget<Semantics>(
      find
          .ancestor(of: find.text('Upgrade'), matching: find.byType(Semantics))
          .first,
    );
    expect(semantics.properties.header, isTrue);
    expect(semantics.properties.headingLevel, 1);
  });

  testWidgets('a price reads left-to-right in a right-to-left language', (
    tester,
  ) async {
    await openSheet(tester, TargetPlatform.iOS);
    // A sheet of its own, under an RTL ambient direction.
    final rtl = PurchaseService(auth: FakeAuth(), delivery: delivery);
    addTearDown(rtl.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<ToastController>.value(
        value: toasts,
        child: MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(body: UpgradeSheet(service: rtl)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final price = tester.widget<Text>(
      find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is Directionality && w.textDirection == TextDirection.rtl,
        ),
        matching: find.text(r'$12.00'),
      ),
    );
    expect(price.textDirection, TextDirection.ltr);
  });
}
