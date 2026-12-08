import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/domain/upgrade/purchase_delivery.dart';
import 'package:admin/domain/upgrade/purchase_offer.dart';
import 'package:admin/domain/upgrade/purchase_service.dart';
import 'package:admin/domain/upgrade/store_build.dart';
import 'package:admin/domain/upgrade/upgrade_route.dart';
import 'package:admin/domain/upgrade/upgrade_sheet.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/utils/external_url.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/features/auth/widgets/name_required_dialog.dart';
import 'package:admin/utils/url_safety.dart';

/// The single upgrade entry point. **Every** upgrade surface (the
/// `PlanGateBanner` CTA, the Plan screen's "Upgrade / Change Plan" button, the
/// company picker's plan-limited "New Company" row) routes here, so the store
/// rules are enforced in one place: a store build never sends anyone to an
/// external purchase (App Store 3.1.1(a), Play Payments 4), and never sells a
/// second subscription while one may still bill.
///
/// Where each tap goes is [resolveUpgradeRoute]'s pure decision
/// (upgrade_route.dart); this carries it out. One at a time: a second tap
/// while one is still deciding (asking for the user's name, or the hosted
/// config) or has its sheet open does nothing.
Future<void> launchUpgrade(BuildContext context) async {
  if (upgradeBusy.value) return;
  upgradeBusy.value = true;
  try {
    await _launchUpgrade(context);
  } finally {
    upgradeBusy.value = false;
  }
}

/// True while a [launchUpgrade] runs, which can take seconds before anything
/// shows (the name prompt, the hosted config, the store): the Plan card's
/// button spins and refuses a second tap, rather than looking dead.
final ValueNotifier<bool> upgradeBusy = ValueNotifier<bool>(false);

/// Whether a [launchUpgrade] is still running.
@visibleForTesting
bool get upgradeInProgress => upgradeBusy.value;

/// Stands in for the hosted config's answer in tests, as
/// [debugStoreBillingOverride] stands in for the build: true is a store build
/// whose hosted service sells to the active account. Null in the app, where
/// the answer is the root [PurchaseOffer] (none in most widget tests, which
/// reads as not offered).
@visibleForTesting
bool? debugInAppPurchasesOfferedOverride;

/// Whether the hosted service offers an in-app purchase to the active
/// account ([PurchaseOffer], set by `PurchaseDelivery` from the hosted
/// config): false with none provided. [listen] subscribes [context], for a
/// build method; pass false from a callback.
bool inAppPurchasesOfferedIn(BuildContext context, {bool listen = true}) {
  final override = debugInAppPurchasesOfferedOverride;
  if (override != null) return override;
  final offer = listen
      ? context.watch<PurchaseOffer?>()
      : context.read<PurchaseOffer?>();
  return offer?.offered ?? false;
}

/// Stands in for the hosted config's `purchases_open` in tests. Null: the
/// [debugInAppPurchasesOfferedOverride] when that is set (a store that sells
/// to the account is open), else the root [PurchaseOffer].
@visibleForTesting
bool? debugInAppStoreOpenOverride;

/// Whether the hosted service sells in-app at all ([PurchaseOffer.open],
/// `inAppStoreOpen`), perhaps not to this account: false with no provider.
/// [listen] as for [inAppPurchasesOfferedIn].
bool inAppStoreOpenIn(BuildContext context, {bool listen = true}) {
  final override =
      debugInAppStoreOpenOverride ?? debugInAppPurchasesOfferedOverride;
  if (override != null) return override;
  final offer = listen
      ? context.watch<PurchaseOffer?>()
      : context.read<PurchaseOffer?>();
  return offer?.open ?? false;
}

/// Whether an upgrade prompt under [context] must offer no way to buy:
/// [storePurchasesWithheld] for [session] (the active session when not
/// given) on this build. Every surface that would show Upgrade, Buy, Restore,
/// a trial or "upgrade to …" copy asks this first, and says only which plan
/// the feature or limit belongs to when it answers true (docs/in-app-purchases.md).
///
/// Never true off a store-billing build or for a self-hosted session, and
/// reads nothing there: those keep the billing portal path unchanged.
bool purchasesWithheld(
  BuildContext context, {
  AuthSession? session,
  bool listen = true,
}) {
  if (!isStoreBillingBuild) return false;
  final s = session ?? context.read<Services?>()?.auth.session.value;
  if (s == null || !s.isHosted) return false;
  return storePurchasesWithheld(
    storeBilling: true,
    session: s,
    offered: inAppPurchasesOfferedIn(context, listen: listen),
  );
}

/// How long an Upgrade tap waits for the hosted config before it treats the
/// answer as no: the store plan is then managed in the store (fails closed).
const kUpgradeConfigTimeout = Duration(seconds: 8);

/// The hosted config, for the one case it can change where Upgrade goes: an
/// owner's active store plan on a Play build, which the config may offer to
/// replace (`replaces_v1_play`, [offersLegacyPlayReplacement]). Null for
/// everyone else (no request, and [purchases] is not read), and on no answer
/// within [timeout].
Future<IapConfig?> replacementConfigFor({
  required bool storeBilling,
  required PurchaseStore? store,
  required AuthSession? session,
  required PurchaseDelivery? Function() purchases,
  Duration timeout = kUpgradeConfigTimeout,
}) async {
  if (!storeBilling ||
      store != PurchaseStore.googlePlay ||
      session == null ||
      !session.isHosted ||
      !session.hasActiveIapPlan ||
      !canBuyForActiveAccount(session)) {
    return null;
  }
  final delivery = purchases();
  if (delivery == null) return null;
  try {
    return await delivery.config().timeout(timeout);
  } on TimeoutException {
    return null;
  }
}

Future<void> _launchUpgrade(BuildContext context) async {
  final services = context.read<Services>();
  // Hosted billing needs the user's first and last name (React #3341): ask
  // before checkout — required here, where elsewhere it's only a nudge — and
  // wait for the save to reach the server.
  if (needsUserName(services.auth.session.value)) {
    final saved = await promptForUserName(context, services, required: true);
    if (!saved || !context.mounted) return;
  }
  if (!context.mounted) return;
  final session = services.auth.session.value;
  final storeBilling = isStoreBillingBuild;
  final store = storeOfBuild;
  // An active store plan is sold over only when the hosted config says the
  // purchase replaces a Legacy-app Play subscription; the config is asked
  // (once per user and company, PurchaseDelivery) only where it could.
  final config = await replacementConfigFor(
    storeBilling: storeBilling,
    store: store,
    session: session,
    purchases: () => services.purchases,
  );
  if (!context.mounted) return;
  final route = resolveUpgradeRoute(
    storeBilling: storeBilling,
    session: session,
    now: DateTime.now(),
    purchasesOffered: inAppPurchasesOfferedIn(context, listen: false),
    store: store,
    config: config,
  );
  switch (route) {
    case UpgradeRoute.billingPortal:
      await _openPortalOrPlanScreen(context, session?.ninjaPortalUrl ?? '');
    case UpgradeRoute.planScreen:
      await _openPortalOrPlanScreen(context, '');
    case UpgradeRoute.storeSubscriptions:
      // Said before the app switches away, or the store simply appears.
      Notify.info(context, context.tr('plan_billed_in_app_store'));
      await openManageSubscriptions();
    case UpgradeRoute.storeSubscriptionsEnded:
      Notify.info(context, context.tr('store_subscription_ended_renew'));
      await openManageSubscriptions();
    case UpgradeRoute.purchaseSheet:
    case UpgradeRoute.legacyPlayReplacement:
      // The sheet reads the same config, and says the Legacy subscription is
      // replaced only on its word (PurchaseService.replacesLegacyPlay).
      await showUpgradeSheet(context);
  }
}

Future<void> _openPortalOrPlanScreen(BuildContext context, String url) async {
  // A server-sent URL: only an http(s) page is handed to the launcher. Falls
  // through to the in-app destination when it isn't one, or doesn't open.
  final uri = isSafeWebUrl(url) ? Uri.tryParse(url) : null;
  if (uri != null && await launchExternalUri(uri)) return;
  if (!context.mounted) return;
  // Plan is the Account Management shell's bare-URL default tab; `/plan` is not
  // a matchable route (it would land on the route-error view).
  context.go('/settings/account_management');
}

/// The store's own subscription management, for a plan bought in-app — the
/// one place a store-billed subscription can be changed or cancelled.
Future<void> openManageSubscriptions() => openStoreSubscriptions(
  platform: defaultTargetPlatform,
  launch: launchExternalUri,
);

/// The store's subscriptions page, for an IAP-billed plan. Neither is payment
/// steering.
///
/// Apple's is the web page, never StoreKit's in-app sheet: that sheet lists
/// only *this* app's subscriptions, so a plan bought in the Legacy app would
/// not be there. The page lists every subscription on the Apple ID, and opens
/// the App Store's account page on iOS and macOS alike.
@visibleForTesting
Future<void> openStoreSubscriptions({
  required TargetPlatform platform,
  required Future<bool> Function(Uri) launch,
}) async {
  await launch(
    platform == TargetPlatform.android
        ? Uri.parse('https://play.google.com/store/account/subscriptions')
        : Uri.parse('https://apps.apple.com/account/subscriptions'),
  );
}

/// The purchase sheet ([UpgradeSheet]), open at once: it finds out what there
/// is to buy with the user watching, rather than leaving the tap unanswered.
/// Owns a [PurchaseService] for its lifetime; the purchase itself is delivered
/// by the app-lifetime [PurchaseDelivery] (`Services.purchases`).
Future<void> showUpgradeSheet(BuildContext context) async {
  final services = context.read<Services>();
  final delivery = services.purchases;
  if (delivery == null) {
    // Only store builds open this sheet ([resolveUpgradeRoute]; the F-Droid
    // build takes the portal path), and a store build may not send anyone to
    // an external purchase.
    Notify.error(context, context.tr('store_billing_unreachable'));
    return;
  }
  final service = PurchaseService(auth: services.auth, delivery: delivery);
  final manage = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => UpgradeSheet(service: service),
  );
  await service.dispose();
  if (manage != true) return;
  // A live store plan is managed in the store, never billed twice. Said
  // before the app switches away, or the store simply appears.
  if (context.mounted) {
    Notify.info(context, context.tr('plan_billed_in_app_store'));
  }
  await openManageSubscriptions();
}
