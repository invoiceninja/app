/// Every link the app makes into the user guide, in one place.
///
/// **Two guides, one switch.** Today's links name pages on the old site,
/// [kDocsSiteUrl], built by [docsPageUrl]; `test/app/docs_links_test.dart`
/// pins them byte for byte. The new guide (`invoiceninja.com/docs/` at launch)
/// is addressed by *topic* instead:
///
/// ```text
/// <base>/docs/go/<topic>?app=desktop|mobile&palette=<scheme>&accent=<RRGGBB>&host=hosted|self&src=app
/// ```
///
/// Its resolver redirects a topic to the page that answers it, falling back
/// to the nearest broader topic, so the app sends its most specific topic
/// (`lib/domain/help/help_topics.dart`) from day one.
///
/// The switch is [kGuideBaseUrl]: empty (the default) keeps every link on
/// today's pages and hides the help panel; a base URL
/// (`--dart-define=IN_GUIDE_URL=http://user-portal-docs-wt.test`) turns the
/// topic links and the panel on. **Hillel says when to switch**, and only
/// then does a release build pass `https://invoiceninja.com`.
///
/// **Nothing about the user goes to the guide** — no user, company or
/// self-hosted server URL: a topic id, the app ([GuideApp]), the look
/// ([GuideLook]: palette, accent, hosted or self-hosted) and `src=app`, and
/// from the panel a Yes/No. `guide_request_privacy_test` holds every request
/// to exactly those.
///
/// [DocsLinks.apiReference] is not part of the user guide.
library;

/// The site every user-guide link is on. Its root is also a page: React's
/// login links here too. Not `…/docs` on its own: that 404s.
const String kDocsSiteUrl = 'https://invoiceninja.github.io';

/// The guide page at [path], a path under [kDocsSiteUrl] with no leading
/// slash that may carry a `#fragment`. An empty [path] is the site root.
String docsPageUrl(String path) =>
    path.isEmpty ? kDocsSiteUrl : '$kDocsSiteUrl/$path';

/// Pure-function URL mapping: matched route → docs sub-path. Extracted so the
/// table can be unit-tested without pumping a widget tree; the command
/// palette's User Guide hit, the Mac's Help menu and F1 use it too while the
/// new guide is off.
String userGuideUrl(String location) {
  if (location.startsWith('/clients')) return docsPageUrl('en/clients');
  if (location.startsWith('/dashboard')) return docsPageUrl('en/user-guide');
  if (location.startsWith('/settings/company_details')) {
    return docsPageUrl('en/basic-settings');
  }
  if (location.startsWith('/settings')) {
    return docsPageUrl('en/advanced-settings');
  }
  // The docs site has no page at the bare `en/` base — it 404s. Every route
  // without a specific mapping (Invoices, Products, Tasks, Reports, …) reaches
  // this line, so returning the base sent most of the app to a "page not
  // found". `/user-guide` is the docs landing page and is what Dashboard
  // already uses. Found while fixing issue #12: once the Android launch bug was
  // fixed, this was the next thing standing between the button and a useful page.
  return docsPageUrl('en/user-guide');
}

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

  /// The API reference, from Account Management → Integrations. It is not
  /// part of the user guide and is not behind the switch: the old github.io
  /// page 404s, and the guide's own redirect for that path points here.
  static const String apiReference = 'https://api-docs.invoicing.co/';
}

/// The topic each fixed link above names in the new guide. A link picked by
/// where the user is (the sidebar's User Guide, the command palette's, a
/// settings page's Learn more) names that screen's own topic instead.
abstract final class GuideTopics {
  /// The login screen's Documentation.
  static const String login = 'login';

  /// Client Portal → View Docs, on a hosted custom domain.
  static const String portalDomain = 'settings.client_portal.portal_domain';

  /// E-Invoice settings' help link.
  static const String eInvoice = 'settings.e_invoice';

  /// The VERI*FACTU card's setup guide (the guide's e-invoicing/spain).
  static const String verifactu = 'settings.e_invoice.verifactu';

  /// The custom design editor's template help.
  static const String designTemplates =
      'settings.invoice_design.custom_designs.edit';

  /// Templates & Reminders → View Docs.
  static const String templatesAndReminders =
      'settings.templates_and_reminders';

  /// A Health Check row, by its title key (`about.@health_check.<key>`).
  static String healthCheck(String titleKey) => 'about.@health_check.$titleKey';
}

// ── The new guide ──────────────────────────────────────────────────────────

/// The new guide's site, without a trailing slash, or empty while the switch
/// is off (see the library comment). Never `https://invoiceninja.com` until
/// Hillel says the guide is live.
const String kGuideBaseUrl = String.fromEnvironment('IN_GUIDE_URL');

String? _debugGuideBaseUrl;

/// Points the new guide at [url] in a test (null restores [kGuideBaseUrl]).
void debugSetGuideBaseUrl(String? url) => _debugGuideBaseUrl = url;

/// The new guide's base URL, or null while the switch is off.
String? get guideBaseUrl {
  final raw = _debugGuideBaseUrl ?? kGuideBaseUrl;
  if (raw.isEmpty) return null;
  return raw.endsWith('/') ? raw.substring(0, raw.length - 1) : raw;
}

/// Whether the app uses the new guide: topic links and the help panel.
bool get isNewGuideOn => guideBaseUrl != null;

/// Which of the guide's apps the reader is in: `desktop` on Mac, Windows,
/// Linux and the web build, `mobile` on phones and tablets.
enum GuideApp { desktop, mobile }

/// What the guide may know about the reader, so it opens in the right steps
/// and colours: the app, the palette, a non-default accent, and whether the
/// account is on invoicing.co. Nothing else, ever.
class GuideLook {
  const GuideLook({
    required this.app,
    required this.palette,
    this.accent,
    this.hosted = true,
  });

  final GuideApp app;

  /// The colour scheme's name — `paper`, `sand`, `mist`, `espresso`,
  /// `midnight` or `carbon` (`LightVariant` / `DarkVariant`); a custom
  /// scheme sends its base.
  final String palette;

  /// The accent as `RRGGBB`, without `#`; null when it is the default.
  final String? accent;

  /// True on invoicing.co, false on a self-hosted server.
  final bool hosted;

  /// The query every link into the guide carries.
  Map<String, String> get query => {
    'app': app.name,
    'palette': palette,
    if (accent case final a? when RegExp(r'^[0-9A-Fa-f]{6}$').hasMatch(a))
      'accent': a.toUpperCase(),
    'host': hosted ? 'hosted' : 'self',
    'src': 'app',
  };
}

/// `<base>/docs/go/<topic>` with the reader's [look], or null while the
/// switch is off. [topic] must be a valid id (`isValidHelpTopic`).
String? guideUrl(String topic, GuideLook look) {
  final base = guideBaseUrl;
  if (base == null) return null;
  return Uri.parse(
    '$base/docs/go/${Uri.encodeComponent(topic)}',
  ).replace(queryParameters: look.query).toString();
}

/// [url] with the reader's [look] added, when it is a page of the new guide
/// (a related link, a search hit, "Open the full guide"); any other URL is
/// left as it is, so nothing about the reader goes anywhere else.
String withGuideLook(String url, GuideLook look) {
  final base = guideBaseUrl;
  if (base == null || !url.startsWith('$base/')) return url;
  final uri = Uri.parse(url);
  return uri
      .replace(queryParameters: {...uri.queryParameters, ...look.query})
      .toString();
}

/// The guide's home page (`<base>/docs/`), for store metadata and the like,
/// or null while the switch is off.
String? guideHomeUrl() {
  final base = guideBaseUrl;
  return base == null ? null : '$base/docs/';
}
