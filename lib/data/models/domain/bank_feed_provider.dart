/// `integration_type` wire values. Empty string = a manual account.
///
/// Kept as `const` strings (not enum getters) because they are `case` labels
/// and test fixtures; [BankFeedProvider] is built from them.
const String kBankIntegrationYodlee = 'YODLEE';
const String kBankIntegrationNordigen = 'NORDIGEN';
const String kBankIntegrationEnableBanking = 'ENABLEBANKING';

/// Every bank-feed provider the server can link an account through, and
/// everything that differs between them — the one table a new provider is
/// added to. docs/bank-feed-providers.md.
///
/// The bank picker, the OAuth handshake and the transaction sync all run on
/// the server's own pages; a client only mints a `one_time_token` for
/// [tokenContext] and opens [connectUrl].
enum BankFeedProvider {
  yodlee(
    integrationType: kBankIntegrationYodlee,
    tokenContext: 'yodlee',
    connectPath: 'yodlee/onboard',
    labelKey: 'provider_name_yodlee',
    regionsKey: 'yodlee_regions',
  ),
  nordigen(
    integrationType: kBankIntegrationNordigen,
    tokenContext: 'nordigen',
    connectPath: 'nordigen/connect',
    labelKey: 'provider_name_nordigen',
    regionsKey: 'nordigen_regions',
  ),
  enableBanking(
    integrationType: kBankIntegrationEnableBanking,
    tokenContext: 'enablebanking',
    connectPath: 'enablebanking/connect',
    labelKey: 'enablebanking',
    regionsKey: 'enablebanking_regions',
  );

  const BankFeedProvider({
    required this.integrationType,
    required this.tokenContext,
    required this.connectPath,
    required this.labelKey,
    required this.regionsKey,
  });

  /// The `bank_integration.integration_type` the server stores.
  final String integrationType;

  /// The `context` of `POST /api/v1/one_time_token`, which the provider's
  /// connect page checks before it does anything.
  final String tokenContext;

  /// The server's hosted connect page, under the instance root.
  final String connectPath;

  /// Translation key of the provider's name.
  final String labelKey;

  /// Translation key of the "Regions: …" line the provider choice shows.
  final String regionsKey;

  /// The provider a wire value names — an `integration_type` (`ENABLEBANKING`)
  /// or the server's fallback `provider_name` (`EnableBanking`). Case and
  /// separators are ignored; blank or unknown is null.
  static BankFeedProvider? fromWire(String wireValue) {
    final key = wireValue.toUpperCase().replaceAll(RegExp('[^A-Z]'), '');
    if (key.isEmpty) return null;
    for (final p in values) {
      if (p.integrationType == key) return p;
    }
    return null;
  }

  /// The hosted connect page for a minted token [hash], on the instance the
  /// app talks to: `cleanApiUrl(credentials.url)` in admin-portal — the
  /// first `/api/v1` and any trailing slash stripped — so a regional,
  /// staging or self-hosted server connects on its own host rather than a
  /// hard-coded `invoicing.co`.
  String connectUrl(String hash, String baseUrl) {
    final base = baseUrl
        .trim()
        .replaceFirst(RegExp(r'/api/v1'), '')
        .replaceFirst(RegExp(r'/+$'), '');
    return '$base/$connectPath/$hash';
  }
}
