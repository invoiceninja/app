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

/// The guide's home page (`<base>/docs/`), for store metadata and the like,
/// or null while the switch is off.
String? guideHomeUrl() {
  final base = guideBaseUrl;
  return base == null ? null : '$base/docs/';
}
