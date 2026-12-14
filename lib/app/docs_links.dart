/// Every link the app makes into the user guide, in one place.
///
/// Each one is built from [kDocsSiteUrl] by [docsPageUrl], so a guide move is
/// an edit here and nowhere else. `test/app/docs_links_test.dart` pins every
/// current URL byte for byte.
///
/// **The coming switch (not yet: Hillel says when).** The new guide lives at
/// `https://invoiceninja.com/docs/`. At launch the help links stop naming
/// pages and name *topics* instead:
///
/// ```text
/// https://invoiceninja.com/docs/go/<topic>?app=desktop|mobile&palette=<scheme>&host=hosted|self
/// ```
///
/// The guide's resolver redirects a topic to the page that answers it,
/// falling back to the nearest broader topic, so the app can send its most
/// specific topic from day one. The topic ids, and the rule that derives them
/// from a route plus a setting key, are in the guide plan,
/// `~/.claude/plans/user-guide/structure.md` § 2; read them there rather than
/// copying a list in here. At the switch [docsPageUrl] gives way to a topic
/// builder that reads the app (desktop or mobile), the palette and the host
/// (hosted or self-hosted), and each getter on [DocsLinks] names its topic.
///
/// [DocsLinks.apiReference] is not part of the user guide and does not move.
library;

/// The site every user-guide link is on. Its root is also a page: React's
/// login links here too. Not `…/docs` on its own: that 404s.
const String kDocsSiteUrl = 'https://invoiceninja.github.io';

/// The guide page at [path], a path under [kDocsSiteUrl] with no leading
/// slash that may carry a `#fragment`. An empty [path] is the site root.
String docsPageUrl(String path) =>
    path.isEmpty ? kDocsSiteUrl : '$kDocsSiteUrl/$path';

/// The fixed guide pages the app links to. A page picked by where the user is
/// is built by its owner from [docsPageUrl]: the settings sections
/// (`SettingsSectionDef.docsUrl`) and the sidebar's User Guide
/// (`userGuideUrl`).
abstract final class DocsLinks {
  /// The guide's front page, from the login screen.
  static String get home => docsPageUrl('');

  /// Client Portal settings → View Docs, on a hosted custom domain. Mirrors
  /// admin-portal's `kDocsCustomDomainUrl`.
  static String get hostedCustomDomain =>
      docsPageUrl('docs/hosted/hosted-custom-domain');

  /// E-Invoice settings' help link.
  static String get eInvoicing => docsPageUrl('docs/user-guide/einvoicing');

  /// The custom design editor's template help.
  static String get designTemplates =>
      docsPageUrl('docs/advanced-topics/templates');

  /// Templates & Reminders → View Docs.
  static String get templatesAndReminders =>
      docsPageUrl('en/advanced-settings/#templates_and_reminders');

  /// Health Check: file permissions and a read-only `.env`.
  static String get selfHostFilePermissions =>
      docsPageUrl('docs/self-host-installation/#file-permissions');

  /// Health Check: the queue runs synchronously.
  static String get selfHostFinalSetupSteps =>
      docsPageUrl('docs/self-host-installation/#final-setup-steps');

  /// Health Check: SnapPDF isn't the PDF engine.
  static String get selfHostPdfConversion =>
      docsPageUrl('docs/self-host-troubleshooting/#pdf-conversion-issues');

  /// Health Check: no exchange-rate API configured.
  static String get selfHostCurrencyConversion =>
      docsPageUrl('docs/self-host-installation/#currency-conversion');

  /// The API reference, from Account Management → Integrations. Matches
  /// admin-portal's `kApiDocsUrl`. It is generated apart from the user guide
  /// and stays where it is when the guide moves, so it is a whole URL rather
  /// than a [docsPageUrl] path.
  static const String apiReference =
      'https://invoiceninja.github.io/docs/api-reference/invoice-ninja-api-reference/';
}
