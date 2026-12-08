import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:store_services/store_services.dart';

import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/domain/upgrade/purchase_delivery.dart';
import 'package:admin/domain/upgrade/upgrade_route.dart';

/// App Store / Play product identifiers for the hosted plans. Mirrors
/// admin-portal's `kProductPlans` (legacy `lib/constants.dart`). The server
/// maps the productID back to a plan slug (`-` → `_`).
const String kProductProPlanMonth = 'pro_plan';
const String kProductProPlanYear = 'pro_plan_annual';
const String kProductEnterprisePlanMonth = 'enterprise_plan';
const String kProductEnterprisePlanMonth5 = 'enterprise_plan_5';
const String kProductEnterprisePlanMonth10 = 'enterprise_plan_10';
const String kProductEnterprisePlanMonth20 = 'enterprise_plan_20';
const String kProductEnterprisePlanYear = 'enterprise_plan_annual';
const String kProductEnterprisePlanYear5 = 'enterprise_plan_annual_5';
const String kProductEnterprisePlanYear10 = 'enterprise_plan_annual_10';
const String kProductEnterprisePlanYear20 = 'enterprise_plan_annual_20';

const Set<String> kProductPlans = {
  kProductProPlanMonth,
  kProductProPlanYear,
  kProductEnterprisePlanMonth,
  kProductEnterprisePlanMonth5,
  kProductEnterprisePlanMonth10,
  kProductEnterprisePlanMonth20,
  kProductEnterprisePlanYear,
  kProductEnterprisePlanYear5,
  kProductEnterprisePlanYear10,
  kProductEnterprisePlanYear20,
};

/// The order the purchase sheet lists the plans in: Pro, then Enterprise by
/// its number of users, each monthly before yearly. The stores answer a
/// product query in no particular order.
const List<String> kProductPlanOrder = [
  kProductProPlanMonth,
  kProductProPlanYear,
  kProductEnterprisePlanMonth,
  kProductEnterprisePlanYear,
  kProductEnterprisePlanMonth5,
  kProductEnterprisePlanYear5,
  kProductEnterprisePlanMonth10,
  kProductEnterprisePlanYear10,
  kProductEnterprisePlanMonth20,
  kProductEnterprisePlanYear20,
];

/// [products] in [kProductPlanOrder]; an id outside it goes last.
List<StoreProduct> inPlanOrder(Iterable<StoreProduct> products) {
  int rank(StoreProduct p) {
    final i = kProductPlanOrder.indexOf(planSlugOf(p.id));
    return i < 0 ? kProductPlanOrder.length : i;
  }

  return [...products]..sort((a, b) => rank(a).compareTo(rank(b)));
}

/// The product ids this app sells in [store]. Apple keeps a product id unique
/// across every app of the developer account, and the Legacy app's record
/// already owns the plain ones, so this app's App Store products are
/// `v2_`-prefixed (`v2_pro_plan`, …). Play's ids are per app and stay plain.
/// Both map back to the same plan: [planSlugOf] here and the hosted service
/// strip the prefix.
Set<String> productIdsFor(PurchaseStore store) =>
    store == PurchaseStore.appStore
    ? {for (final id in kProductPlans) 'v2_$id'}
    : kProductPlans;

/// Why the purchase sheet does not open: [unavailable] — the hosted service
/// does not take purchases right now, or the session does not yet know its
/// active account (a cache from before 5.1.14 has no account key until the
/// next refresh); [otherAccount] — a company of another account is active,
/// and a plan bought here lands on the user's own account; [activeStorePlan]
/// — the account's plan is a live store subscription the purchase would not
/// replace ([offersLegacyPlayReplacement]), so it would bill twice.
enum SaleRefusal { unavailable, otherAccount, activeStorePlan }

/// How often a plan bills, for the purchase sheet's disclosure (App Review
/// 3.1.2, Play's subscriptions policy).
enum PlanBillingPeriod { monthly, yearly }

/// The billing period of a plan product, read from its id: every yearly plan
/// is `…_annual` / `…_annual_N` (with or without the `v2_` prefix), every
/// other plan is monthly. The ids are fixed by [kProductPlans] and the store
/// records match them, so this is exact without asking the store.
PlanBillingPeriod billingPeriodOf(String productId) =>
    planSlugOf(productId).contains('_annual')
    ? PlanBillingPeriod.yearly
    : PlanBillingPeriod.monthly;

/// What the purchase sheet has to offer ([PurchaseService.plans]).
enum PlansState {
  loading,

  /// [PurchaseService.products] can be bought.
  ready,

  /// The store or the hosted service didn't answer. Worth another try.
  unreachable,

  /// [SaleRefusal.unavailable].
  unavailable,

  /// [SaleRefusal.otherAccount].
  otherAccount,

  /// [SaleRefusal.activeStorePlan]: managed in the store instead.
  activeStorePlan,

  /// The store account already subscribes in this app, so another would bill
  /// twice: only Restore.
  alreadySubscribed,
}

/// How long the sheet waits for each thing it needs before it can sell.
const kPlansTimeout = Duration(seconds: 15);

/// The upgrade sheet's side of an in-app purchase: finds out whether a plan
/// may be sold, lists them, and starts a purchase. Created when the sheet
/// opens, disposed when it closes.
///
/// It never delivers anything. Every purchase update — this sheet's purchase,
/// a renewal, an Ask to Buy approved days later — reaches the app-lifetime
/// [PurchaseDelivery], which posts it to `/api/admin/subscription`, and
/// follows the one the user started on [progress].
///
/// The SDK itself sits behind [StoreBilling] (`package:store_services`), so
/// the F-Droid build can drop Play Billing — there it reports unavailable, and
/// the F-Droid build never opens the sheet: `resolveUpgradeRoute` sends it to
/// the billing portal (docs/fdroid.md).
///
/// NOTE: requires App Store Connect / Play Console product configuration
/// (the `kProductPlans` IDs) and sandbox testing — that store-side setup is
/// outside the Flutter codebase and cannot be exercised in CI.
class PurchaseService {
  PurchaseService({
    required AuthRepository auth,
    required PurchaseDelivery delivery,
  }) : _auth = auth,
       _delivery = delivery;

  final AuthRepository _auth;
  final PurchaseDelivery _delivery;
  final _log = Logger('PurchaseService');

  StoreBilling get _iap => _delivery.billing;

  VoidCallback? _releaseSheet;
  bool _disposed = false;
  final ValueNotifier<PlansState> plans = ValueNotifier(PlansState.loading);
  final ValueNotifier<List<StoreProduct>> products = ValueNotifier(const []);

  /// The purchase the user started, here or in a sheet since closed.
  ValueListenable<PurchaseProgress?> get progress => _delivery.progress;

  PurchaseStore get store => _delivery.store;

  /// What [loadConfig] last answered; [IapConfig.closed] until it has.
  IapConfig _config = IapConfig.closed;

  /// True only on store platforms with a reachable billing backend.
  Future<bool> get isAvailable => _iap.isAvailable();

  /// Whether the hosted service is taking in-app purchases right now, gave
  /// this account a token to tie one to, and named the account it applies
  /// them to. It reads [PurchaseDelivery.config] (the one request for the
  /// signed-in user and the active company) and **fails closed**: no answer,
  /// an error, or anything but `purchases_enabled: true` with a UUID
  /// `app_account_token` and an `account_key` means no purchase sheet. That keeps purchases off until
  /// the hosted billing can verify them, and lets support switch them off
  /// again without an app release. Delivering a purchase the user already
  /// paid for is never gated on it ([PurchaseDelivery]).
  Future<bool> loadConfig() async {
    _config = await _delivery.config() ?? IapConfig.closed;
    return _config.canPurchase;
  }

  /// Whether a plan bought now goes to the active company's account: the
  /// config's `account_key` is the active account's key
  /// ([IapConfig.sellsTo]). False until [loadConfig] has answered.
  bool get sellsToActiveAccount => saleRefusal == null;

  /// Why nothing may be sold now, or null when a plan may be. A session with
  /// a blank account key does not know its active account yet: that is
  /// [SaleRefusal.unavailable], never [SaleRefusal.otherAccount], or the
  /// owner was told to switch away from their own account.
  SaleRefusal? get saleRefusal {
    final s = _auth.session.value;
    if (s == null || !_config.canPurchase || s.accountKey.isEmpty) {
      return SaleRefusal.unavailable;
    }
    if (!_config.sellsTo(s)) return SaleRefusal.otherAccount;
    if (s.hasActiveIapPlan && !replacesLegacyPlay) {
      return SaleRefusal.activeStorePlan;
    }
    return null;
  }

  /// Whether a plan bought now replaces the account's Legacy-app Google Play
  /// subscription, which the hosted service then cancels with a prorated
  /// refund ([offersLegacyPlayReplacement]): the sheet says so. False until
  /// [loadConfig] has answered.
  bool get replacesLegacyPlay {
    final s = _auth.session.value;
    return s != null &&
        offersLegacyPlayReplacement(
          store: _delivery.store,
          session: s,
          config: _config,
        );
  }

  /// Whether this store account already holds an active subscription to one
  /// of our plans in this app: StoreKit 2's `Transaction.currentEntitlements`
  /// on Apple, the owned subscriptions Play reports on Android. Selling a
  /// second one would bill twice (Play refuses only the same product again,
  /// not a different plan). False when the store can't be asked.
  Future<bool> hasActiveStoreSubscription() async {
    final ids = await _iap.activeSubscriptionProductIds();
    return ids.any((id) => kProductPlans.contains(planSlugOf(id)));
  }

  /// The sheet is open: it says what happens to a purchase, so the app-wide
  /// notices don't. Until [dispose].
  void holdSheet() {
    if (_releaseSheet != null) return;
    _delivery.settleProgress();
    _releaseSheet = _delivery.holdSheet();
  }

  /// Finds out what there is to offer, on [plans].
  Future<void> load() async {
    if (_disposed) return;
    plans.value = PlansState.loading;
    PlansState state;
    try {
      state = await _load();
    } catch (e) {
      _log.warning('loading the plans: $e');
      state = PlansState.unreachable;
    }
    if (!_disposed) plans.value = state;
  }

  Future<PlansState> _load() async {
    // Store billing unreachable: no Play Services, not signed in to the store.
    if (!await isAvailable.timeout(kPlansTimeout)) {
      return PlansState.unreachable;
    }
    // Purchases stay off until the hosted service says it takes them, and has
    // given this account a token to tie one to (it fails closed), so nobody
    // pays for a plan that can't be applied.
    await loadConfig().timeout(kPlansTimeout);
    // A plan bought while a company of another account is active would never
    // reach that company. A session that does not know its account key yet is
    // not "another account". A live store plan is sold over only when the
    // purchase replaces a Legacy Play subscription.
    switch (saleRefusal) {
      case SaleRefusal.unavailable:
        return PlansState.unavailable;
      case SaleRefusal.otherAccount:
        return PlansState.otherAccount;
      case SaleRefusal.activeStorePlan:
        return PlansState.activeStorePlan;
      case null:
        break;
    }
    if (await hasActiveStoreSubscription().timeout(kPlansTimeout)) {
      return PlansState.alreadySubscribed;
    }
    final resp = await _iap
        .queryProducts(productIdsFor(store))
        .timeout(kPlansTimeout);
    if (resp.error != null) {
      _log.warning('queryProductDetails: ${resp.error}');
    }
    if (_disposed) return PlansState.loading;
    products.value = inPlanOrder(resp.products);
    return products.value.isEmpty ? PlansState.unreachable : PlansState.ready;
  }

  /// Starts a purchase; what comes of it is on [progress].
  Future<void> buy(StoreProduct product) async {
    // Never take money that could not be credited to this account, nor money
    // the store can't tie to it.
    if (!sellsToActiveAccount) {
      _log.warning('the config does not sell to this account, no purchase');
      // Something changed since the plans were listed (one landed on the
      // account, another company became active): show what.
      await load();
      return;
    }
    await _delivery.buy(product, token: _config.appAccountToken!);
  }

  /// Tries again to apply a purchase that has been paid for.
  Future<void> retryPurchase() => _delivery.retryPurchase();

  /// Stops waiting on an approval, and offers the plans again.
  Future<void> chooseAgain() {
    _delivery.forgetPending();
    return load();
  }

  /// Asks the store to hand back this account's purchases; each one reaches
  /// [PurchaseDelivery]. Never gated on [loadConfig].
  Future<RestoreResult> restore() => _delivery.restore();

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _releaseSheet?.call();
    if (!_delivery.sheetOpen) _delivery.settleProgress();
    plans.dispose();
    products.dispose();
  }
}
