import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/campaign_links.dart';
import 'package:admin/domain/mobile_app_promo.dart';

/// The campaign tags on the app's links to invoiceninja.com's download
/// pages (docs/signup-attribution.md).
void main() {
  test('tags an invoiceninja.com download page', () {
    final url = Uri.parse(
      withCampaign(kMobileAppIosUrl, medium: CampaignMedium.qr, isWeb: false),
    );
    expect(url.host, 'invoiceninja.com');
    expect(url.path, '/apps/iphone-ipad/');
    expect(url.queryParameters, {'utm_source': 'app', 'utm_medium': 'qr'});
  });

  test('keeps a query the link already has', () {
    final url = Uri.parse(
      withCampaign(
        'https://www.invoiceninja.com/apps/?x=1',
        medium: CampaignMedium.button,
        isWeb: false,
      ),
    );
    expect(url.queryParameters, {
      'x': '1',
      'utm_source': 'app',
      'utm_medium': 'button',
    });
  });

  test('leaves every other host alone (Flathub, the stores)', () {
    for (final url in [
      'https://flathub.org/apps/com.invoiceninja.InvoiceNinja',
      'https://apps.microsoft.com/detail/9NG93WNXN797',
      'https://play.google.com/store/apps/details?id=com.invoiceninja.admin',
    ]) {
      expect(
        withCampaign(url, medium: CampaignMedium.desktopPromo, isWeb: false),
        url,
      );
    }
  });

  test('never tags on the web: it would take the credit from the ad', () {
    expect(
      withCampaign(kMobileAppIosUrl, medium: CampaignMedium.qr, isWeb: true),
      kMobileAppIosUrl,
    );
  });

  test('the tags are short: the QR code stays small enough to scan', () {
    final tagged = withCampaign(
      kMobileAppIosUrl,
      medium: CampaignMedium.qr,
      isWeb: false,
    );
    // Version 4 at error correction L holds 78 bytes.
    expect(tagged.length, lessThanOrEqualTo(78));
  });
}
