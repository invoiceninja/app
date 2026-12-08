import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:store_services/store_services.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/domain/upgrade/purchase_delivery.dart';
import 'package:admin/domain/upgrade/purchase_service.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/utils/haptics.dart';
import 'package:admin/ui/core/widgets/legal_links.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/features/feedback/contact_us_dialog.dart';

/// Says what comes of a Restore ([PurchaseDelivery.restore]): always one
/// answer, "nothing" included. Taken before the wait, so it is said even if
/// the user has left by then.
void Function(RestoreResult) restoreTeller(BuildContext context) {
  final toasts = Notify.capture(context);
  final localization = Localization.of(context);
  return (result) {
    final message = result.message?.trim() ?? '';
    String tr(String key) => localization?.lookup(key) ?? key;
    switch (result.outcome) {
      case RestoreOutcome.restored:
        toasts?.success(tr('store_restored'));
      case RestoreOutcome.refused:
        toasts?.error(
          tr('store_purchase_not_applied'),
          detail: message.isEmpty ? null : message,
        );
      case RestoreOutcome.later:
        toasts?.warning(tr('store_restore_later'));
      case RestoreOutcome.otherAccount:
        toasts?.warning(tr('store_restore_other_account'));
      case RestoreOutcome.otherCompany:
        toasts?.info(tr('store_purchase_own_account_only'));
      case RestoreOutcome.alreadyHere:
        toasts?.info(tr('store_restore_already'));
      case RestoreOutcome.nothing:
        toasts?.info(tr('nothing_to_restore'));
      case RestoreOutcome.failed:
        toasts?.error(tr('store_billing_unreachable'));
    }
  };
}

/// The purchase sheet. Pops true when the account's plan is to be managed in
/// the store instead.
///
/// It lists each plan with what App Review 3.1.2 and Play's subscriptions
/// policy require next to a subscription's buy button: its name, how often it
/// bills, the billed amount as the most prominent figure, the store's
/// auto-renew and cancel terms, and the privacy policy and terms of service.
///
/// Once the user buys, it follows that purchase ([PurchaseService.progress]):
/// a spinner on the plan while the store opens, then, from the moment it is
/// paid for, a panel in place of the plans, so nothing can be bought twice.
class UpgradeSheet extends StatefulWidget {
  const UpgradeSheet({super.key, required this.service});

  final PurchaseService service;

  @override
  State<UpgradeSheet> createState() => _UpgradeSheetState();
}

class _UpgradeSheetState extends State<UpgradeSheet> {
  PurchaseService get _service => widget.service;
  late PurchaseProgress? _progress;
  bool _restoring = false;

  @override
  void initState() {
    super.initState();
    _service.holdSheet();
    _progress = _service.progress.value;
    // Nothing is for sale over a purchase still under way. Before listening:
    // it sets `loading` at once, which this first build draws anyway.
    if (!(_progress?.blocksSale ?? false)) unawaited(_service.load());
    _service.progress.addListener(_onProgress);
    _service.plans.addListener(_onPlans);
  }

  @override
  void dispose() {
    _service.progress.removeListener(_onProgress);
    _service.plans.removeListener(_onPlans);
    super.dispose();
  }

  bool get _isOnTop => ModalRoute.of(context)?.isCurrent ?? false;

  /// False once it is closing: it stays mounted while it slides away, and
  /// what happens then is the app-wide notices' to say (`PurchaseNotices`).
  bool get _isOpen => mounted && (ModalRoute.of(context)?.isActive ?? true);

  void _onProgress() {
    if (!_isOpen) return;
    final before = _progress;
    final now = _service.progress.value;
    setState(() => _progress = now);
    if (now?.phase == PurchasePhase.active &&
        before?.phase != PurchasePhase.active) {
      unawaited(InHaptics.success());
    }
    // Over, with the plans never loaded: this sheet opened on a purchase
    // already under way.
    if (!(now?.blocksSale ?? false) && _service.products.value.isEmpty) {
      unawaited(_service.load());
    }
  }

  void _onPlans() {
    if (!_isOpen) return;
    if (_service.plans.value == PlansState.activeStorePlan && _isOnTop) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {});
  }

  Future<void> _restore() async {
    final tell = restoreTeller(context);
    setState(() => _restoring = true);
    final result = await _service.restore();
    tell(result);
    if (!mounted) return;
    setState(() => _restoring = false);
    // Only a sheet still on screen: one the user closed stays mounted while
    // it animates out, and a pop then would close the page under it.
    if (result.outcome == RestoreOutcome.restored && _isOnTop) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final progress = _progress;
    final pad = InSpacing.lg(context);
    final panel = progress == null ? null : _panel(context, progress);
    final status = panel == null && progress != null
        ? _status(context, progress)
        : null;
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The sheet can fill the screen, leaving no barrier to tap, so it
          // closes from its own header as well as by a swipe down.
          Padding(
            padding: EdgeInsetsDirectional.only(
              start: pad,
              end: InSpacing.sm,
              top: InSpacing.sm,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    headingLevel: 1,
                    child: Text(
                      context.tr('upgrade'),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('upgrade_sheet_close'),
                  tooltip: context.tr('close'),
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          // Over the list, which may be scrolled when it changes.
          if (status != null)
            Padding(
              padding: EdgeInsets.fromLTRB(pad, InSpacing.xs, pad, 0),
              child: status,
            ),
          Flexible(
            child: SingleChildScrollView(
              padding: EdgeInsets.all(pad),
              child: panel ?? _plans(context, progress),
            ),
          ),
        ],
      ),
    );
  }

  // ── The plans ────────────────────────────────────────────────────────

  Widget _plans(BuildContext context, PurchaseProgress? progress) {
    final tokens = context.inTheme;
    final caption = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: tokens.ink2);
    final opening = progress?.phase == PurchasePhase.opening;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ..._offer(context, progress, caption),
        const LegalLinks(alignment: WrapAlignment.center),
        TextButton(
          key: const ValueKey('upgrade_sheet_restore'),
          onPressed: opening || _restoring ? null : _restore,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_restoring) ...[
                const _Spinner(size: 14),
                const SizedBox(width: InSpacing.sm),
              ],
              Flexible(child: Text(context.tr('restore_purchases'))),
            ],
          ),
        ),
        // A Legacy-app subscription can't be restored here, and needn't be:
        // the plan is on the account already.
        Text(
          context.tr('restore_purchases_help'),
          textAlign: TextAlign.center,
          style: caption,
        ),
      ],
    );
  }

  List<Widget> _offer(
    BuildContext context,
    PurchaseProgress? progress,
    TextStyle? caption,
  ) {
    switch (_service.plans.value) {
      case PlansState.loading:
      case PlansState.activeStorePlan:
        return [
          Padding(
            padding: const EdgeInsets.all(InSpacing.xl),
            child: Center(
              child: CircularProgressIndicator(
                semanticsLabel: context.tr('loading'),
              ),
            ),
          ),
        ];
      case PlansState.unreachable:
        return [_notice(context, 'store_billing_unreachable', retry: true)];
      case PlansState.unavailable:
        return [_notice(context, 'in_app_purchases_unavailable', retry: true)];
      case PlansState.otherAccount:
        return [_notice(context, 'store_purchase_own_account_only')];
      case PlansState.alreadySubscribed:
        return [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: InSpacing.sm),
            child: Text(
              key: const ValueKey('store_subscription_already_active'),
              context.tr(switch (_service.store) {
                PurchaseStore.appStore => 'store_subscription_already_active',
                PurchaseStore.googlePlay =>
                  'store_subscription_already_active_google',
              }),
            ),
          ),
        ];
      case PlansState.ready:
        break;
    }
    final opening = progress?.phase == PurchasePhase.opening;
    return [
      // A plan bought here replaces the account's Legacy-app Google Play
      // subscription.
      if (_service.replacesLegacyPlay)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: InSpacing.sm),
          child: Text(
            key: const ValueKey('store_replaces_legacy_play'),
            context.tr('store_legacy_play_replaced_on_subscribe'),
          ),
        ),
      for (final p in _service.products.value)
        _PlanTile(
          product: p,
          buying: opening && progress?.productId == p.id,
          onTap: opening || _restoring ? null : () => _service.buy(p),
        ),
      SizedBox(height: InSpacing.md(context)),
      Text(
        // Never the other store's terms: App Review rejects a build that
        // names Google Play, and the reverse reads as wrong.
        context.tr(switch (_service.store) {
          PurchaseStore.appStore => 'store_auto_renew_terms_apple',
          PurchaseStore.googlePlay => 'store_auto_renew_terms_google',
        }),
        key: const ValueKey('store_auto_renew_terms'),
        style: caption,
      ),
    ];
  }

  Widget _notice(BuildContext context, String key, {bool retry = false}) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: InSpacing.xl),
        child: Column(
          children: [
            Semantics(
              liveRegion: true,
              child: Text(context.tr(key), textAlign: TextAlign.center),
            ),
            if (retry) ...[
              SizedBox(height: InSpacing.md(context)),
              OutlinedButton(
                key: const ValueKey('upgrade_sheet_retry'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(64, 44),
                ),
                onPressed: () => unawaited(_service.load()),
                child: Text(context.tr('retry')),
              ),
            ],
          ],
        ),
      );

  /// The line over the plans: the store is on its way, or said no.
  Widget _status(BuildContext context, PurchaseProgress progress) {
    final apple = _service.store == PurchaseStore.appStore;
    return switch (progress.phase) {
      PurchasePhase.opening => _After(
        key: ValueKey(progress.productId),
        delay: const Duration(seconds: 5),
        // A Mac's purchase window is the system's own, and can open behind.
        builder: (context, late) => _StatusLine(
          context.tr(
            late && apple && defaultTargetPlatform == TargetPlatform.macOS
                ? 'store_finish_in_window'
                : apple
                ? 'store_opening_apple'
                : 'store_opening_google',
          ),
        ),
      ),
      PurchasePhase.canceled => _StatusLine(
        context.tr('store_purchase_canceled'),
      ),
      _ => _StatusLine(context.tr('store_purchase_failed'), error: true),
    };
  }

  // ── The purchase ─────────────────────────────────────────────────────

  /// What stands in place of the plans once the user has paid, or may be
  /// about to; null while they may still choose.
  Widget? _panel(BuildContext context, PurchaseProgress progress) {
    final tokens = context.inTheme;
    final close = OutlinedButton(
      key: const ValueKey('purchase_close'),
      style: OutlinedButton.styleFrom(minimumSize: const Size(64, 44)),
      onPressed: () => Navigator.of(context).pop(),
      child: Text(context.tr('close')),
    );
    Widget primary(String key, VoidCallback onPressed) => FilledButton(
      key: const ValueKey('purchase_primary'),
      style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
      onPressed: onPressed,
      child: Text(context.tr(key)),
    );
    switch (progress.phase) {
      case PurchasePhase.opening:
      case PurchasePhase.canceled:
      case PurchasePhase.failed:
        return null;
      case PurchasePhase.pending:
        return _Panel(
          icon: Icon(Icons.hourglass_top, size: 40, color: tokens.partial),
          title: context.tr('waiting_for_approval'),
          body: context.tr('store_pending_body'),
          actions: [
            // Neither store says when an approval is declined.
            TextButton(
              key: const ValueKey('purchase_choose_again'),
              style: TextButton.styleFrom(minimumSize: const Size(64, 44)),
              onPressed: () => unawaited(_service.chooseAgain()),
              child: Text(context.tr('store_choose_another_plan')),
            ),
            close,
          ],
        );
      case PurchasePhase.activating:
        return _After(
          delay: const Duration(seconds: 10),
          builder: (context, late) => _Panel(
            icon: const _Spinner(size: 36),
            title: context.tr('store_purchase_complete'),
            body: context.tr(
              late ? 'store_plan_activating_long' : 'store_plan_activating',
            ),
            actions: [if (late) close],
          ),
        );
      case PurchasePhase.active:
        return _Panel(
          icon: Icon(Icons.check_circle, size: 40, color: tokens.paid),
          title: context.tr('store_plan_active'),
          body: context.tr('thank_you_for_your_purchase'),
          actions: [primary('done', () => Navigator.of(context).pop())],
        );
      case PurchasePhase.delayed:
        return _Panel(
          icon: Icon(Icons.schedule, size: 40, color: tokens.partial),
          title: context.tr('store_purchase_delayed'),
          body: context.tr('store_purchase_delayed_body'),
          actions: [
            close,
            primary('retry', () => unawaited(_service.retryPurchase())),
          ],
        );
      case PurchasePhase.refused:
        final message = progress.message?.trim() ?? '';
        return _Panel(
          icon: Icon(Icons.error_outline, size: 40, color: tokens.overdue),
          title: context.tr('store_purchase_not_applied'),
          body: message,
          actions: [
            close,
            primary(
              'contact_us',
              () => unawaited(showContactUsDialog(context)),
            ),
          ],
        );
    }
  }
}

/// One plan: its name and billing period, and the price it bills — the
/// largest figure on the row, or a spinner while the store opens to sell it.
class _PlanTile extends StatelessWidget {
  const _PlanTile({
    required this.product,
    required this.buying,
    required this.onTap,
  });

  final StoreProduct product;
  final bool buying;

  /// Null while nothing may be bought: the row dims, rather than only going
  /// dead under the finger.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final textTheme = Theme.of(context).textTheme;
    final description = product.description.trim();
    final enabled = onTap != null;
    return ListTile(
      key: ValueKey('plan_${product.id}'),
      contentPadding: EdgeInsets.zero,
      enabled: enabled || buying,
      title: Text(product.title),
      subtitle: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.tr(switch (billingPeriodOf(product.id)) {
              PlanBillingPeriod.monthly => 'store_billed_monthly',
              PlanBillingPeriod.yearly => 'store_billed_yearly',
            }),
          ),
          if (description.isNotEmpty) Text(description),
        ],
      ),
      // A store-formatted amount: laid out left-to-right in every language,
      // unless the store wrote it in an RTL script.
      trailing: buying
          ? const _Spinner(size: 20)
          : LtrText(
              product.price,
              keepRtlScript: true,
              style: textTheme.titleMedium?.copyWith(
                color: enabled ? tokens.accentInk : tokens.ink4,
                fontWeight: FontWeight.w700,
              ),
            ),
      onTap: onTap,
    );
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine(this.text, {this.error = false});

  final String text;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Semantics(
      key: const ValueKey('purchase_status'),
      liveRegion: true,
      child: Text(
        text,
        style: TextStyle(color: error ? tokens.overdue : tokens.ink2),
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({
    required this.icon,
    required this.title,
    required this.body,
    required this.actions,
  });

  final Widget icon;
  final String title;
  final String body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Padding(
      key: const ValueKey('purchase_panel'),
      padding: const EdgeInsets.symmetric(vertical: InSpacing.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(child: icon),
          SizedBox(height: InSpacing.lg(context)),
          Semantics(
            liveRegion: true,
            child: Column(
              children: [
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: tokens.ink,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (body.isNotEmpty) ...[
                  const SizedBox(height: InSpacing.xs),
                  Text(
                    body,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: tokens.ink2, height: 1.4),
                  ),
                ],
              ],
            ),
          ),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: InSpacing.xl),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: InSpacing.md(context),
              runSpacing: InSpacing.sm,
              children: actions,
            ),
          ],
        ],
      ),
    );
  }
}

class _Spinner extends StatelessWidget {
  const _Spinner({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: const CircularProgressIndicator(strokeWidth: 2),
  );
}

/// Builds with false, and again with true once [delay] has passed: for a wait
/// that has gone on long enough to say more about.
class _After extends StatefulWidget {
  const _After({super.key, required this.delay, required this.builder});

  final Duration delay;
  final Widget Function(BuildContext context, bool late) builder;

  @override
  State<_After> createState() => _AfterState();
}

class _AfterState extends State<_After> {
  bool _late = false;
  late final Timer _timer = Timer(widget.delay, () {
    if (mounted) setState(() => _late = true);
  });

  @override
  void initState() {
    super.initState();
    _timer;
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _late);
}
