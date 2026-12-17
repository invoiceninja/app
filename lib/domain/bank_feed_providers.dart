import 'package:admin/data/models/domain/bank_feed_provider.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';

/// The bank-feed providers this server can connect through, in the order the
/// provider choice lists them — the one place that decides
/// (docs/bank-feed-providers.md).
///
/// - **Hosted** offers Yodlee and GoCardless (Nordigen), as it always has;
///   the account flags are ignored there, as React does (invoiceninja/ui#3477
///   leaves hosted unchanged). Enable Banking is a self-hosted provider.
/// - **Self-hosted** offers what the server has credentials for:
///   GoCardless unless `nordigen_enabled` is false — null is a server too old
///   to say (pre-v5.8.10), which offers it as before rather than taking
///   Connect away — and Enable Banking only when `enablebanking_enabled` is
///   true, which no server without invoiceninja/invoiceninja#11988 sends
///   (null: the server has no Enable Banking).
///
/// Plan gating is not decided here but by [canConnectBankFeeds].
List<BankFeedProvider> availableBankFeedProviders({
  required bool isHosted,
  required bool? nordigenEnabled,
  required bool? enableBankingEnabled,
}) {
  if (isHosted) {
    return const [BankFeedProvider.yodlee, BankFeedProvider.nordigen];
  }
  return [
    if (nordigenEnabled != false) BankFeedProvider.nordigen,
    if (enableBankingEnabled == true) BankFeedProvider.enableBanking,
  ];
}

/// Whether [session]'s plan may connect a bank and have it synced: a paid
/// Enterprise plan on hosted ([AuthSession.isEnterprisePlan]), anything
/// self-hosted. **Not trial-aware**: GoCardless's connect page
/// (`NordigenController`) and the nightly `BankTransactionSync` want
/// `isEnterprisePaidClient()`, and a hosted trial is a Pro trial, so a
/// trial's connect was refused and nothing it linked ever synced.
/// React's Bank Accounts screen checks `enterprisePlan()`, as this does.
bool canConnectBankFeeds(AuthSession? session) =>
    session?.isEnterprisePlan ?? false;

/// [availableBankFeedProviders] for [session]; none without a session.
List<BankFeedProvider> bankFeedProvidersFor(AuthSession? session) {
  if (session == null) return const [];
  return availableBankFeedProviders(
    isHosted: session.isHosted,
    nordigenEnabled: session.nordigenEnabled,
    enableBankingEnabled: session.enableBankingEnabled,
  );
}
