// The upgrade sheet's side of an in-app purchase: the products, the fail-closed
// config, and starting a purchase tied to the account. Delivery is
// `PurchaseDelivery`'s (purchase_delivery_test.dart); this checks that the
// sheet follows it.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:store_services/store_services.dart';

import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/domain/upgrade/purchase_delivery.dart';
import 'package:admin/domain/upgrade/purchase_service.dart';

import '_purchase_fakes.dart';

void main() {
  late FakeBilling billing;
  late FakeApi api;
  late FakeAuth auth;
  late PurchaseDelivery delivery;
  late PurchaseService svc;

  setUp(() {
    billing = FakeBilling();
    api = FakeApi();
    auth = FakeAuth();
    // Not started here: a started delivery asks the config at once (for
    // `PurchaseOffer`), before a test below has said what it answers.
    delivery = PurchaseDelivery(
      apiClient: api,
      auth: auth,
      billing: billing,
      platform: TargetPlatform.iOS,
    );
    svc = PurchaseService(auth: auth, delivery: delivery);
  });

  tearDown(() async {
    await svc.dispose();
    await delivery.dispose();
  });

  Future<void> emit(StorePurchase p) async {
    billing.purchases.add([p]);
    await pumpEventQueue();
  }

  PurchasePhase? phase() => svc.progress.value?.phase;

  group('buying', () {
    setUp(() async {
      delivery.start();
      await svc.load();
    });

    StoreProduct pro() => svc.products.value.first;
    StoreProduct enterprise() => svc.products.value.last;
    StorePurchase update(
      StorePurchaseStatus status, {
      String id = 'pro_plan',
    }) => StorePurchase(productId: id, status: status);

    test('lists the store products', () {
      expect(svc.plans.value, PlansState.ready);
      expect(svc.products.value.map((p) => p.id), [
        'pro_plan',
        'enterprise_plan_annual_5',
      ]);
    });

    test(
      'ties the purchase to the account with its app account token',
      () async {
        await svc.buy(pro());

        final (product, token) = billing.bought.single;
        expect(product.id, 'pro_plan');
        // Apple's appAccountToken / Play's obfuscatedAccountId. Never the
        // account key.
        expect(token, kTestAccountToken);
        expect(phase(), PurchasePhase.opening);
      },
    );

    test('while a company of another account is active, a purchase never '
        'starts: it would land on the user\'s own account', () async {
      auth.session.value = testSession(accountKey: 'company-acct');

      expect(svc.saleRefusal, SaleRefusal.otherAccount);
      expect(svc.sellsToActiveAccount, isFalse);
      await svc.buy(pro());

      expect(billing.bought, isEmpty);
      expect(phase(), isNull);
    });

    test('a cancelled store sheet, or one that failed, may be tried again, '
        'on Play with no product named', () async {
      for (final id in ['pro_plan', '']) {
        for (final (status, expected) in [
          (StorePurchaseStatus.canceled, PurchasePhase.canceled),
          (StorePurchaseStatus.error, PurchasePhase.failed),
        ]) {
          billing.bought.clear();
          await svc.buy(pro());
          expect(billing.bought, hasLength(1));
          await emit(update(status, id: id));
          expect(phase(), expected, reason: '"$id" $status');
        }
      }
      expect(api.posts, isEmpty);
    });

    test('a store that will not start it has failed', () async {
      billing.buyStarts = false;
      await svc.buy(pro());
      expect(phase(), PurchasePhase.failed);

      billing
        ..buyStarts = true
        ..buyError = PlatformException(code: 'storekit_network');
      await svc.buy(pro());
      expect(phase(), PurchasePhase.failed);
    });

    test('paid is said before the server is asked anything, and active once '
        'it answers', () async {
      await svc.buy(pro());
      final gate = api.postGate = Completer<void>();
      await emit(applePurchase());
      expect(phase(), PurchasePhase.activating);

      gate.complete();
      await pumpEventQueue();
      expect(phase(), PurchasePhase.active);
    });

    test(
      'nothing more is sold once paid for, or while it may yet be',
      () async {
        Future<void> expectNoSale(PurchasePhase expected) async {
          expect(phase(), expected);
          final before = billing.bought.length;
          await svc.buy(enterprise());
          expect(billing.bought, hasLength(before), reason: '$expected');
          expect(phase(), expected);
        }

        await svc.buy(pro());
        await expectNoSale(PurchasePhase.opening);
        await emit(update(StorePurchaseStatus.pending));
        await expectNoSale(PurchasePhase.pending);
        // The server is down: paid, and not on the account.
        api.postError = const ServerException(500, 'Server Error');
        await emit(applePurchase());
        await expectNoSale(PurchasePhase.delayed);
        api.postError = const ConflictException('Linked elsewhere.', {
          'reason': 'linked',
        });
        // The store can't be asked, and so holds nothing.
        await svc.retryPurchase();
        await expectNoSale(PurchasePhase.delayed);
        billing.unfinished = [applePurchase()];
        await svc.retryPurchase();
        await expectNoSale(PurchasePhase.refused);
        expect(svc.progress.value!.message, 'Linked elsewhere.');
      },
    );

    test('a purchase that is delayed becomes active once the server takes '
        'it', () async {
      await svc.buy(pro());
      api.postError = const ServerException(500, 'Server Error');
      await emit(applePurchase());
      expect(phase(), PurchasePhase.delayed);

      billing.unfinished = [applePurchase()];
      await svc.retryPurchase();
      expect(phase(), PurchasePhase.delayed, reason: 'still down');

      api.postError = null;
      await svc.retryPurchase();
      expect(phase(), PurchasePhase.active);
    });

    test('a product already paid for is delivered, never called a '
        'failure', () async {
      // StoreKit refuses to sell a product whose last transaction the app
      // hasn't finished: it has been paid for.
      billing
        ..unfinished = [applePurchase()]
        ..buyError = PlatformException(
          code: 'storekit_duplicate_product_object',
          message: 'There is a pending transaction for the same product.',
        );
      await svc.buy(pro());
      await pumpEventQueue();

      expect(api.posts, hasLength(1));
      expect(phase(), PurchasePhase.active);
    });

    test("another product's news is not this purchase's", () async {
      await svc.buy(enterprise());
      await emit(applePurchase());
      expect(api.posts, hasLength(1), reason: 'a renewal, delivered');
      expect(phase(), PurchasePhase.opening);
    });

    test('a renewal with nothing bought here shows nothing', () async {
      await emit(applePurchase());
      expect(api.posts, hasLength(1));
      expect(phase(), isNull);
    });

    test('closing the sheet forgets one that is over, and keeps one that '
        "isn't", () async {
      svc.holdSheet();
      await svc.buy(pro());
      await emit(update(StorePurchaseStatus.pending));
      await svc.dispose();
      expect(delivery.progress.value?.phase, PurchasePhase.pending);

      svc = PurchaseService(auth: auth, delivery: delivery)..holdSheet();
      await emit(applePurchase());
      expect(phase(), PurchasePhase.active);
      await svc.dispose();
      expect(delivery.progress.value, isNull);
      // A fresh one for tearDown to dispose.
      svc = PurchaseService(auth: auth, delivery: delivery);
    });

    test("StoreKit's own sheet outlives ours", () async {
      svc.holdSheet();
      billing.buyGate = Completer<void>();
      unawaited(svc.buy(pro()));
      await pumpEventQueue();
      await svc.dispose();
      expect(delivery.progress.value?.phase, PurchasePhase.opening);
      billing.buyGate!.complete();
      svc = PurchaseService(auth: auth, delivery: delivery);
    });

    test('an approval that may never come can be given up on', () async {
      await svc.buy(pro());
      await emit(update(StorePurchaseStatus.pending));
      await svc.chooseAgain();
      expect(phase(), isNull);
      expect(svc.plans.value, PlansState.ready);
    });

    test('signing out forgets it', () async {
      await svc.buy(pro());
      await emit(update(StorePurchaseStatus.pending));
      auth.session.value = null;
      expect(phase(), isNull);
    });

    test(
      'the open sheet is known to the delivery until it is disposed',
      () async {
        svc.holdSheet();
        expect(delivery.sheetOpen, isTrue);
        await svc.dispose();
        expect(delivery.sheetOpen, isFalse);
        // A fresh one for tearDown to dispose.
        svc = PurchaseService(auth: auth, delivery: delivery);
      },
    );
  });

  test('a store that says nothing once its sheet is done with is not waited '
      'on for ever', () async {
    final timers = FakeTimers();
    final d = PurchaseDelivery(
      apiClient: api,
      auth: auth,
      billing: billing,
      platform: TargetPlatform.iOS,
      timer: timers.call,
    )..start();
    addTearDown(d.dispose);
    await d.buy(billing.products.first, token: kTestAccountToken);
    expect(d.progress.value?.phase, PurchasePhase.opening);
    expect(timers.delays, [kStoreAnswerGrace]);
    timers.fireLast();
    expect(d.progress.value, isNull);
  });

  test("a cancelled purchase's wait never ends the next one", () async {
    final timers = FakeTimers();
    final d = PurchaseDelivery(
      apiClient: api,
      auth: auth,
      billing: billing,
      platform: TargetPlatform.iOS,
      timer: timers.call,
    )..start();
    addTearDown(d.dispose);
    final pro = billing.products.first;
    await d.buy(pro, token: kTestAccountToken);
    billing.purchases.add([
      const StorePurchase(
        productId: 'pro_plan',
        status: StorePurchaseStatus.canceled,
      ),
    ]);
    await pumpEventQueue();
    // Tapped again, with the store's sheet up.
    billing.buyGate = Completer<void>();
    unawaited(d.buy(pro, token: kTestAccountToken));
    await pumpEventQueue();
    timers.scheduled.first.$2();
    expect(d.progress.value?.phase, PurchasePhase.opening);
    billing.buyGate!.complete();
  });

  test(
    'a sweep that meets a purchase as it lands never calls it refused',
    () async {
      final timers = FakeTimers();
      final d = PurchaseDelivery(
        apiClient: api,
        auth: auth,
        billing: billing,
        platform: TargetPlatform.iOS,
        timer: timers.call,
      )..start();
      addTearDown(d.dispose);
      final phases = <PurchasePhase?>[];
      d.progress.addListener(() => phases.add(d.progress.value?.phase));
      await d.buy(billing.products.first, token: kTestAccountToken);
      final refresh = auth.refreshGate = Completer<void>();
      billing.purchases.add([applePurchase()]);
      await pumpEventQueue();
      // Applied, and the session is being refreshed: the app comes back to the
      // foreground and is handed the same transaction.
      billing.purchases.add([applePurchase()]);
      await pumpEventQueue();
      refresh.complete();
      await pumpEventQueue();
      expect(phases, isNot(contains(PurchasePhase.refused)));
      expect(d.progress.value?.phase, PurchasePhase.active);
      expect(api.posts, hasLength(1));
    },
  );

  test("another account's unfinished purchase on this Apple ID is not this "
      "user's payment", () async {
    delivery.start();
    await svc.load();
    billing
      ..unfinished = [
        applePurchase(appAccountToken: '00000000-0000-5000-8000-000000000000'),
      ]
      ..buyError = PlatformException(code: 'storekit_duplicate_product_object');
    await svc.buy(svc.products.value.first);
    await pumpEventQueue();
    expect(svc.progress.value?.phase, PurchasePhase.failed);
    expect(api.posts, isEmpty);
  });

  test('a tap on plans that are no longer for sale says so', () async {
    delivery.start();
    await svc.load();
    auth.session.value = testSession().copyWith(
      plan: 'pro',
      planExpires: '2099-01-01',
      hasIapPlan: true,
    );
    await svc.buy(svc.products.value.first);
    expect(billing.bought, isEmpty);
    expect(svc.plans.value, PlansState.activeStorePlan);
  });

  group('load', () {
    test('says why there is nothing to sell', () async {
      billing.available = false;
      await svc.load();
      expect(svc.plans.value, PlansState.unreachable);

      billing
        ..available = true
        ..entitlements = {'v2_pro_plan'};
      await svc.load();
      expect(svc.plans.value, PlansState.alreadySubscribed);

      billing
        ..entitlements = const {}
        ..products = const [];
      await svc.load();
      expect(svc.plans.value, PlansState.unreachable);

      auth.session.value = testSession(accountKey: 'company-acct');
      await svc.load();
      expect(svc.plans.value, PlansState.otherAccount);
    });

    test('a hosted service that is not selling is unavailable', () async {
      api.iapConfig = const {'purchases_enabled': false};
      await svc.load();
      expect(svc.plans.value, PlansState.unavailable);
    });
  });

  group('restore', () {
    late PurchaseDelivery d;

    setUp(() {
      d = PurchaseDelivery(
        apiClient: api,
        auth: auth,
        billing: billing,
        platform: TargetPlatform.iOS,
        timer: FakeTimers().call,
        restoreGrace: Duration.zero,
      )..start();
    });
    tearDown(() => d.dispose());

    Future<RestoreOutcome> outcome() async => (await d.restore()).outcome;

    test('always answers', () async {
      expect(await outcome(), RestoreOutcome.nothing);

      billing.toRestore = [applePurchase(status: StorePurchaseStatus.restored)];
      api.postError = const ServerException(500, 'Server Error');
      expect(await outcome(), RestoreOutcome.later);

      api.postError = null;
      expect(await outcome(), RestoreOutcome.restored);
      expect(await outcome(), RestoreOutcome.alreadyHere);

      billing.restoreError = PlatformException(code: 'offline');
      expect(await outcome(), RestoreOutcome.failed);
    });

    test('a refusal comes with its reason, and one bought for another account '
        'says so', () async {
      billing.toRestore = [applePurchase(status: StorePurchaseStatus.restored)];
      api.postError = const ConflictException('Linked elsewhere.', {
        'reason': 'linked',
      });
      final result = await d.restore();
      expect(result.outcome, RestoreOutcome.refused);
      expect(result.message, 'Linked elsewhere.');

      billing.toRestore = [
        applePurchase(
          status: StorePurchaseStatus.restored,
          transactionId: '2',
          appAccountToken: '00000000-0000-5000-8000-000000000000',
        ),
      ];
      expect(await outcome(), RestoreOutcome.otherAccount);
    });

    test('the best of several is the answer', () async {
      billing.toRestore = [
        applePurchase(
          status: StorePurchaseStatus.restored,
          transactionId: '2',
          appAccountToken: '00000000-0000-5000-8000-000000000000',
        ),
        applePurchase(status: StorePurchaseStatus.restored),
      ];
      expect(await outcome(), RestoreOutcome.restored);
    });

    test("Play: another account's subscription is not on this one", () async {
      final play = PurchaseDelivery(
        apiClient: api,
        auth: auth,
        billing: billing,
        platform: TargetPlatform.android,
        timer: FakeTimers().call,
        restoreGrace: Duration.zero,
      )..start();
      addTearDown(play.dispose);
      StorePurchase owned(String? token) => googlePurchase(
        status: StorePurchaseStatus.restored,
        acknowledged: true,
        obfuscatedAccountId: token,
      );
      billing.toRestore = [owned('00000000-0000-5000-8000-000000000000')];
      expect((await play.restore()).outcome, RestoreOutcome.otherAccount);
      billing.toRestore = [owned(kTestAccountToken)];
      expect((await play.restore()).outcome, RestoreOutcome.alreadyHere);
    });

    test('one at a time, and the caller says it, not the notices', () async {
      final first = d.restore();
      expect(d.sheetOpen, isTrue);
      expect(identical(d.restore(), first), isTrue);
      await first;
      expect(d.sheetOpen, isFalse);
      expect(billing.restores, 1);
    });
  });

  test('with no app account token, a purchase never starts', () async {
    api.iapConfig = const {
      'purchases_enabled': true,
      'account_key': 'acct-key',
    };
    expect(await svc.loadConfig(), isFalse);

    await svc.buy(billing.products.first);

    expect(billing.bought, isEmpty);
    expect(phase(), isNull);
  });

  // Purchases fail closed: the store sheet opens only when the hosted
  // service says it takes in-app purchases and has given this account a
  // token. Until it can verify them, a sheet would take money for a plan
  // that can't be applied.
  // A live store plan is sold over only when the hosted config says the
  // purchase replaces a Legacy-app Play subscription (`replaces_v1_play`); anything else would bill twice.
  group('a live store plan', () {
    AuthSession storePlan() => testSession().copyWith(
      plan: 'pro',
      planExpires: '2099-01-01',
      hasIapPlan: true,
    );

    Future<PurchaseService> serviceOn(
      TargetPlatform platform, {
      bool replaces = true,
    }) async {
      final a = FakeAuth(storePlan());
      final d = PurchaseDelivery(
        apiClient: FakeApi()
          ..iapConfig = {
            'purchases_enabled': true,
            'app_account_token': kTestAccountToken,
            'account_key': 'acct-key',
            'replaces_v1_play': replaces,
          },
        auth: a,
        billing: FakeBilling(),
        platform: platform,
      );
      final s = PurchaseService(auth: a, delivery: d);
      addTearDown(() async {
        await s.dispose();
        await d.dispose();
      });
      await s.loadConfig();
      return s;
    }

    test('is refused when the config replaces nothing (a new-app '
        'subscriber), and a purchase never starts', () async {
      auth.session.value = storePlan();
      await svc.load();

      expect(svc.plans.value, PlansState.activeStorePlan);
      expect(svc.saleRefusal, SaleRefusal.activeStorePlan);
      expect(svc.replacesLegacyPlay, isFalse);
      await svc.buy(billing.products.first);
      expect(billing.bought, isEmpty);
    });

    test('is sold over on Play when the config replaces a Legacy '
        'subscription', () async {
      final s = await serviceOn(TargetPlatform.android);
      expect(s.saleRefusal, isNull);
      expect(s.replacesLegacyPlay, isTrue);
    });

    test('never on Apple, whatever the config says', () async {
      for (final platform in [TargetPlatform.iOS, TargetPlatform.macOS]) {
        final s = await serviceOn(platform);
        expect(s.saleRefusal, SaleRefusal.activeStorePlan, reason: '$platform');
        expect(s.replacesLegacyPlay, isFalse, reason: '$platform');
      }
    });

    test('a Play config that replaces nothing is refused too', () async {
      final s = await serviceOn(TargetPlatform.android, replaces: false);
      expect(s.saleRefusal, SaleRefusal.activeStorePlan);
    });

    test(
      'an account with no store plan is never told it replaces one',
      () async {
        await svc.loadConfig();
        expect(svc.saleRefusal, isNull);
        expect(svc.replacesLegacyPlay, isFalse);
      },
    );
  });

  group('loadConfig', () {
    test('asks the hosted config and opens when it says so', () async {
      expect(await svc.loadConfig(), isTrue);
      expect(api.gets, ['/api/admin/iap/config']);
      expect(svc.sellsToActiveAccount, isTrue);
    });

    test('a session that does not know its account key yet (a cache from '
        'before 5.1.14) is "not available yet", never "another account", and '
        'is not sold to', () async {
      auth.session.value = testSession(accountKey: '');
      expect(await svc.loadConfig(), isTrue);
      expect(svc.saleRefusal, SaleRefusal.unavailable);
      expect(svc.sellsToActiveAccount, isFalse);

      await svc.buy(billing.products.first);
      expect(billing.bought, isEmpty);
    });

    test('nothing to refuse once the config sells to this account', () async {
      expect(svc.saleRefusal, SaleRefusal.unavailable);
      await svc.loadConfig();
      expect(svc.saleRefusal, isNull);
    });

    test('reuses the delivery\'s answer: one request', () async {
      await delivery.config();
      expect(await svc.loadConfig(), isTrue);
      expect(api.gets, hasLength(1));
    });

    test('stays closed when the config names no account', () async {
      api.iapConfig = const {
        'purchases_enabled': true,
        'app_account_token': kTestAccountToken,
      };
      expect(await svc.loadConfig(), isFalse);
    });

    test('stays closed when the config says no', () async {
      api.iapConfig = const {
        'purchases_enabled': false,
        'app_account_token': kTestAccountToken,
        'account_key': 'acct-key',
      };
      expect(await svc.loadConfig(), isFalse);
    });

    test('stays closed on a server with no such route', () async {
      api.iapConfig = const ServerException(404, 'Route does not exist');
      expect(await svc.loadConfig(), isFalse);
    });

    test('stays closed on an answer of the wrong shape', () async {
      api.iapConfig = const {
        'purchases_enabled': 'true',
        'app_account_token': kTestAccountToken,
      };
      expect(await svc.loadConfig(), isFalse);
      api.iapConfig = null;
      expect(await svc.loadConfig(), isFalse);
    });

    test(
      'stays closed without a UUID token — StoreKit would drop it',
      () async {
        api.iapConfig = const {
          'purchases_enabled': true,
          'app_account_token': 'acct-key',
          'account_key': 'acct-key',
        };
        expect(await svc.loadConfig(), isFalse);
        expect(
          IapConfig.fromJson(const {
            'purchases_enabled': true,
            'app_account_token': 7,
            'account_key': 'acct-key',
          }).canPurchase,
          isFalse,
        );
      },
    );
  });

  group('hasActiveStoreSubscription', () {
    test('true when the Apple Account holds one of our plans', () async {
      billing.entitlements = {'enterprise_plan_annual_10'};
      expect(await svc.hasActiveStoreSubscription(), isTrue);
      billing.entitlements = {'v2_pro_plan'};
      expect(await svc.hasActiveStoreSubscription(), isTrue);
    });

    test('false with none, or only something else', () async {
      expect(await svc.hasActiveStoreSubscription(), isFalse);
      billing.entitlements = {'some_other_product'};
      expect(await svc.hasActiveStoreSubscription(), isFalse);
    });
  });

  test('the App Store builds ask for the v2_ ids, Play for the plain ones', () {
    expect(productIdsFor(PurchaseStore.googlePlay), kProductPlans);
    final apple = productIdsFor(PurchaseStore.appStore);
    expect(apple, hasLength(kProductPlans.length));
    expect(apple, everyElement(startsWith('v2_')));
    expect(apple.map(planSlugOf).toSet(), kProductPlans);
    expect(apple, contains('v2_enterprise_plan_annual_20'));
  });

  test('the sheet queries the store with its own ids', () async {
    for (final (platform, ids) in [
      (TargetPlatform.iOS, productIdsFor(PurchaseStore.appStore)),
      (TargetPlatform.macOS, productIdsFor(PurchaseStore.appStore)),
      (TargetPlatform.android, kProductPlans),
    ]) {
      final b = FakeBilling();
      final a = FakeAuth(testSession());
      final d = PurchaseDelivery(
        apiClient: FakeApi(),
        auth: a,
        billing: b,
        platform: platform,
      );
      final s = PurchaseService(auth: a, delivery: d);
      await s.load();
      expect(b.queried.single, ids, reason: '$platform');
      await s.dispose();
      await d.dispose();
    }
  });

  test('the plans are listed Pro first, then Enterprise by users, monthly '
      'before yearly, whatever order the store answers in', () {
    expect(kProductPlanOrder.toSet(), kProductPlans);
    StoreProduct p(String id) =>
        StoreProduct(id: id, title: id, description: '', price: '');
    final shuffled = [
      for (final id in [...productIdsFor(PurchaseStore.appStore)].reversed)
        p(id),
      p('something_else'),
    ];
    expect(inPlanOrder(shuffled).map((e) => e.id), [
      for (final id in kProductPlanOrder) 'v2_$id',
      'something_else',
    ]);
  });

  test('billingPeriodOf reads the period from the product id', () {
    for (final id in kProductPlans) {
      expect(
        billingPeriodOf(id),
        id.contains('annual')
            ? PlanBillingPeriod.yearly
            : PlanBillingPeriod.monthly,
        reason: id,
      );
    }
    expect(billingPeriodOf('v2_pro_plan_annual'), PlanBillingPeriod.yearly);
    expect(billingPeriodOf('v2_enterprise_plan_20'), PlanBillingPeriod.monthly);
  });
}
