/// Campaign tags on the links the app hands out to invoiceninja.com's
/// download pages, so the site's analytics can tell visits that came from
/// the app (docs/signup-attribution.md). A leaf: it imports nothing.
///
/// The tags are fixed constants: never a per-user value.
library;

/// `utm_medium` for each place the app shows a download link.
abstract final class CampaignMedium {
  /// The phone-app promo's QR code.
  static const String qr = 'qr';

  /// The phone-app promo's Open / Copy link on a phone.
  static const String button = 'button';

  /// The desktop-app promo's Share / Copy link.
  static const String desktopPromo = 'desktop_promo';
}

/// The only host whose links are tagged. A store or Flathub link is left as
/// it is: those take their own campaign parameters, or none.
const Set<String> _kTaggedHosts = {'invoiceninja.com', 'www.invoiceninja.com'};

/// [url] with `utm_source=app&utm_medium=<medium>` added, or [url] unchanged:
///
/// - on the web ([isWeb]): a tag on a link from admin.invoicing.co to
///   invoiceninja.com would start a new analytics session and take the credit
///   from the ad that brought the visitor, and "app" would be the wrong label;
/// - for any host but invoiceninja.com;
/// - for a URL that cannot be parsed.
String withCampaign(String url, {required String medium, required bool isWeb}) {
  if (isWeb) return url;
  final uri = Uri.tryParse(url);
  if (uri == null || !_kTaggedHosts.contains(uri.host.toLowerCase())) {
    return url;
  }
  return uri
      .replace(
        queryParameters: {
          ...uri.queryParameters,
          'utm_source': 'app',
          'utm_medium': medium,
        },
      )
      .toString();
}
