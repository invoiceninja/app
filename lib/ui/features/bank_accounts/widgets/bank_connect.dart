import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/bank_account.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/domain/bank_feed_providers.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/utils/external_url.dart';
import 'package:admin/ui/core/utils/pending_browser_tab.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';
import 'package:admin/ui/features/bank_accounts/widgets/bank_connect_return_watch.dart';

/// How long the token request may take while a web tab waits for it: past
/// this the tab is closed rather than left blank for the client's default.
const Duration _kTokenTimeout = Duration(seconds: 20);

/// How long the baseline waits for its server re-read before settling for
/// the store as it is.
const Duration _kBaselineRefreshTimeout = Duration(seconds: 10);

/// True from the tap until the browser has opened (or the flow has failed),
/// so a second tap on a slow server mints no second token and opens no
/// second tab.
bool _connecting = false;

/// The provider's hosted connect page, opened in the browser.
///
/// Single implementation behind three surfaces — the list's overflow
/// "Connect Accounts", the per-row Connect chip (invoiceninja/app#70), and
/// `ReconnectBanner`.
///
/// The provider and the server own the bank picker and the OAuth exchange;
/// the app mints a one-time token, opens the page, and confirms the result
/// when the user comes back ([BankConnectReturnWatch]). Not an outbox
/// mutation — you can't link a bank offline. docs/bank-feed-providers.md.
///
/// [provider] skips the choice (a reconnect knows its provider);
/// [institutionId] is GoCardless's reconnect target; [reconnectBankName]
/// names the bank an Enable Banking reconnect must pick again. [isWeb] and
/// [openTab] exist for tests (`kIsWeb` is a compile-time constant).
///
/// Returns true when the browser opened (or, on a web build whose browser
/// blocked even a tab opened from the tap, when its address was offered on
/// a button instead).
Future<bool> startBankConnect(
  BuildContext context, {
  BankFeedProvider? provider,
  String? institutionId,
  String? reconnectBankName,
  @visibleForTesting bool isWeb = kIsWeb,
  @visibleForTesting PendingBrowserTabOpener? openTab,
}) async {
  if (_connecting) return false;
  final services = context.read<Services>();
  final session = services.auth.session.value;
  final offered = bankFeedProvidersFor(session);
  // A reconnect names its provider; a self-hosted server that has since lost
  // that provider's credentials would only fail on its own page.
  if (provider != null &&
      (session?.isSelfHosted ?? false) &&
      !offered.contains(provider)) {
    await showBankProviderNotConfiguredDialog(context);
    return false;
  }
  // The choice runs outside the in-flight guard: it is modal, so no second
  // tap reaches a button behind it, and a dialog a forced sign-out tears
  // down must not leave the guard held for the rest of the process. Without
  // a dialog nothing is awaited before the guard is taken (a double tap
  // lands in the same frame) or before a web tab opens (it must open from
  // the tap).
  final resolved =
      provider ??
      (offered.length == 1
          ? offered.single
          : await _pickProvider(context, offered));
  if (resolved == null || !context.mounted || _connecting) return false;
  _connecting = true;
  PendingBrowserTab? tab;
  var tabInUse = false;
  try {
    // From the tap, before any await that could outlast the browser's
    // allowance for opening a tab (`pending_browser_tab.dart`). Picking in
    // the dialog still counts: its pop completes synchronously, so this runs
    // inside the option's pointer event.
    if (isWeb) tab = (openTab ?? openPendingBrowserTab)();

    // Everything context-derived is resolved *before* the network call:
    // `context.tr` after a round-trip the user can navigate away from reaches
    // through a deactivated element, which throws in debug.
    final toasts = Notify.capture(context);
    final failedToOpen = context.tr('failed_to_open_url');
    final genericError = context.tr('an_error_occurred');
    final pageReady = context.tr('bank_connect_page_ready');
    final openLabel = context.tr('open');
    final bankName = reconnectBankName?.trim() ?? '';
    final leaveText =
        resolved == BankFeedProvider.enableBanking && bankName.isNotEmpty
        ? context.tr('bank_reconnect_choose_bank', {'bank': bankName})
        : context.tr('bank_connect_finish_in_browser');
    final strings = BankConnectReturnStrings(
      connected: context.tr('bank_accounts_connected'),
      renewed: context.tr('bank_connection_renewed'),
      firstSyncHint: context.tr('bank_first_sync_hour_hint'),
      view: context.tr('view'),
    );
    final router = GoRouter.maybeOf(context);
    final baseUrl = session?.baseUrl ?? '';
    final companyId = session?.currentCompanyId ?? '';
    final userId = session?.userId ?? '';

    try {
      // The baseline is read after the same server re-read the return's
      // check makes, beside the token request, so an account the store
      // simply hadn't fetched yet (a deep-linked record, another device's
      // connect) is not "new" on return. A failed or slow re-read leaves the
      // store as it is.
      final refreshed = services.bankAccounts
          .refreshAll(companyId: companyId)
          .timeout(_kBaselineRefreshTimeout)
          .then<void>((_) {}, onError: (Object _) {});
      final hash = await services.bankAccounts.api.oneTimeToken(
        context: resolved.tokenContext,
        institutionId: institutionId,
        timeout: isWeb ? _kTokenTimeout : null,
      );
      final url = resolved.connectUrl(hash, baseUrl);
      await refreshed;
      // Before the browser opens, so the comparison on return is against
      // what the user had, whatever a resume refresh lands meanwhile.
      final baseline = BankConnectBaseline.of(
        await services.bankAccounts.watchAll(companyId: companyId).first,
      );

      void watch() => BankConnectReturnWatch.start(
        companyId: companyId,
        userId: userId,
        baseline: baseline,
        strings: strings,
        refresh: () => services.bankAccounts.refreshAll(companyId: companyId),
        readAccounts: () =>
            services.bankAccounts.watchAll(companyId: companyId).first,
        session: services.auth.session,
        appLocked: services.auth.appLocked,
        toasts: services.toasts,
        leaveMessage: leaveText,
        onView: router == null
            ? null
            : () => router.go('/settings/bank_accounts'),
      );

      if (!isWeb) {
        // Watching before the launch, so a return that beats the launch
        // call's reply (it can arrive after the app was suspended) is seen.
        watch();
        final opened = await launchExternalUri(Uri.parse(url));
        if (!opened) {
          BankConnectReturnWatch.stop();
          toasts?.error(failedToOpen);
          return false;
        }
        return true;
      }

      final pending = tab;
      if (pending != null) {
        // Closed by the user while the token was on its way: they changed
        // their mind, so nothing to open, confirm or say.
        if (pending.isClosed) return false;
        pending.navigate(url);
        tabInUse = true;
        watch();
        return true;
      }

      // The browser refused even a tab opened from the tap. Offer the page
      // on a button, whose tap is a fresh activation; it stays until used or
      // dismissed, since the token behind it lasts an hour.
      services.toasts.show(
        variant: NotifyVariant.info,
        message: pageReady,
        untilDismissed: true,
        action: NotifyAction(openLabel, () async {
          if (await launchExternalUri(Uri.parse(url))) {
            watch();
          } else {
            toasts?.error(failedToOpen);
          }
        }),
      );
      return true;
    } catch (e) {
      toasts?.error(bankConnectErrorMessage(e, genericError));
      return false;
    }
  } finally {
    _connecting = false;
    // Every exit that did not hand the tab its page closes it, so a failed
    // or abandoned connect never leaves a blank tab behind.
    if (!tabInUse) tab?.close();
  }
}

/// Clears the in-flight guard between tests.
@visibleForTesting
void resetBankConnectForTest() => _connecting = false;

/// Turn a failed connect into something the user can act on.
///
/// "An error occurred: The given data was invalid." told the reporter nothing
/// (invoiceninja/app#69) — the actionable detail was sitting in the 422's
/// per-field messages, unread. Those are flattened out here.
///
/// A 5xx deliberately does **not** get its message surfaced:
/// `ApiClient._raiseFromResponse` splices up to 240 raw bytes of the response
/// body into it, which for an HTML error page is gibberish in a toast.
/// [fallback] is a pre-resolved string, not a `tr` function: the caller
/// invokes this after a network round-trip, by which point a context-bound
/// lookup may be reaching through a deactivated element.
String bankConnectErrorMessage(Object error, String fallback) {
  if (error is ValidationException) {
    final lines = error.fieldErrors.values
        .expand((v) => v)
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty);
    if (lines.isNotEmpty) return lines.join(' · ');
  }
  if (error is ServerException) return fallback;
  if (error is ApiException) {
    final message = error.message.trim();
    if (message.isNotEmpty) return message;
  }
  return fallback;
}

/// Which provider to connect through ([availableBankFeedProviders]): one is
/// used directly; several are offered in a dialog; none — a self-hosted
/// server with no provider's credentials — is explained instead of opening
/// a page that can only fail. Null = cancelled or nothing to open.
Future<BankFeedProvider?> _pickProvider(
  BuildContext context,
  List<BankFeedProvider> providers,
) async {
  if (providers.isEmpty) {
    await showBankProviderNotConfiguredDialog(context);
    return null;
  }
  if (providers.length == 1) return providers.single;
  return showDialog<BankFeedProvider>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    builder: (d) => BankProviderChoiceDialog(providers: providers),
  );
}

/// "No bank account provider is configured", with what the server needs.
/// Self-hosted only (hosted always has providers), and a self-hosted user is
/// usually the admin who can add the credentials. The Enable Banking key is
/// asked for only where the server knows Enable Banking
/// (`enablebanking_enabled` sent at all): on any other server no key can make
/// it work, and a self-hoster went looking for one.
Future<void> showBankProviderNotConfiguredDialog(BuildContext context) {
  final serverHasEnableBanking =
      context.read<Services>().auth.session.value?.enableBankingEnabled != null;
  return showDialog<void>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    builder: (d) => AlertDialog(
      title: Text(d.tr('bank_provider_not_configured')),
      content: Text(
        serverHasEnableBanking
            ? '${d.tr('nordigen_help')}\n\n${d.tr('enablebanking_help')}'
            : d.tr('nordigen_help'),
      ),
      actions: [
        PrimaryDialogAction(
          label: d.tr('ok'),
          onPressed: () => Navigator.of(d).pop(),
        ),
      ],
    ),
  );
}

/// The provider choice: one option per provider in table order, each its
/// name with the regions it covers beneath — what a user actually chooses
/// by — and an open-in-new mark, since the choice leaves for the browser.
/// When both European services are offered, a last line suggests the other
/// one for a bank the first doesn't list.
@visibleForTesting
class BankProviderChoiceDialog extends StatelessWidget {
  const BankProviderChoiceDialog({super.key, required this.providers});

  final List<BankFeedProvider> providers;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final offersBothEuropean =
        providers.contains(BankFeedProvider.nordigen) &&
        providers.contains(BankFeedProvider.enableBanking);
    return SimpleDialog(
      title: Text(context.tr('connect_accounts')),
      children: [
        for (final p in providers)
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop(p),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          context.tr(p.labelKey),
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          context.tr(p.regionsKey),
                          style: TextStyle(color: tokens.ink3, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Icon(Icons.open_in_new, size: 18, color: tokens.ink3),
                ],
              ),
            ),
          ),
        if (offersBothEuropean)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(24, 8, 24, 0),
            child: Text(
              context.tr('bank_provider_try_other'),
              style: TextStyle(color: tokens.ink3, fontSize: 12),
            ),
          ),
      ],
    );
  }
}

/// The name a bank account's provider goes by: the server's `provider_name`
/// when it is a bank's own ("ING NL"), translated when it is only a
/// provider's wire name (`YODLEE`, the fallback `EnableBanking`), else the
/// integration type's label — so a row never shows a raw enum.
String bankProviderLabel(BuildContext context, BankAccount account) {
  final provider = account.provider.trim();
  if (provider.isNotEmpty) {
    return BankFeedProvider.fromWire(provider) == null
        ? provider
        : context.tr(labelKeyForProvider(provider));
  }
  return context.tr(labelKeyForProvider(account.integrationType));
}

/// True when the account is a plain manual ledger — added, but never wired to
/// a bank feed, so it will never produce transactions on its own. Distinct
/// from [BankAccount.needsReconnect], which is a *linked* account whose
/// upstream connection has since gone stale.
bool bankAccountNeedsConnecting(BankAccount account) =>
    account.integrationType.isEmpty;
