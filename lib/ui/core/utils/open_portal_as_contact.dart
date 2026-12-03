import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/vendor_contact.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/portal_access_api.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/utils/external_url.dart';
import 'package:admin/ui/core/utils/pending_browser_tab.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';
import 'package:admin/utils/url_safety.dart';

/// What "View Portal" opens, as the contact it belongs to.
sealed class PortalTarget {
  const PortalTarget();

  /// A document's page. [entity] is the wire name (`BillingDocType.wireName`:
  /// `invoice`, `quote`, `credit`, `recurring_invoice`, `purchase_order`) and
  /// [invitationKey] the invitation's `key`.
  const factory PortalTarget.document({
    required String entity,
    required String invitationKey,
  }) = PortalDocumentTarget;

  /// A contact's portal dashboard — a vendor contact's is its purchase-order
  /// list. [contactKey] is the contact's opaque `contact_key`.
  const factory PortalTarget.dashboard({required String contactKey}) =
      PortalDashboardTarget;

  /// False when there is nothing to ask the server for (an unsynced record,
  /// a vendor link the key cannot be read from): the fallback link is used.
  bool get hasKey;
}

final class PortalDocumentTarget extends PortalTarget {
  const PortalDocumentTarget({
    required this.entity,
    required this.invitationKey,
  });
  final String entity;
  final String invitationKey;

  @override
  bool get hasKey => entity.isNotEmpty && invitationKey.isNotEmpty;
}

final class PortalDashboardTarget extends PortalTarget {
  const PortalDashboardTarget({required this.contactKey});
  final String contactKey;

  @override
  bool get hasKey => contactKey.isNotEmpty;
}

/// How long the "The portal is ready." toast offers its Open button. The URL
/// behind it expires five minutes after it was minted.
const Duration kPortalReadyToastLifetime = Duration(seconds: 270);

bool _opening = false;

/// Opens a contact's portal as that contact — the admin's "View Portal",
/// "Client Portal" and "Vendor Portal" (docs/viewing-the-portal-as-a-contact.md).
///
/// Asks the server for a signed login link that lasts five minutes
/// ([PortalAccessApi]) and opens it. A server that predates the route
/// answers 404 / 405, and only then is [fallbackLink] — the contact's or
/// invitation's own link — opened, through [legacySilentLink]. Never with
/// `client_hash`: a new server ignores it, and an old one ignores it on a
/// contact link too (`key_login` is matched first).
///
/// The signed link is never logged or stored. On web the tab is opened from
/// the tap, before the request, and pointed at the page once it arrives
/// ([openPendingBrowserTab]); a browser that blocks even that gets a toast
/// whose Open button is a fresh tap. A second tap while one is in flight does
/// nothing.
Future<void> openPortalAsContact(
  BuildContext context, {
  required PortalTarget target,
  required String fallbackLink,
  @visibleForTesting PendingBrowserTabOpener? openTab,
  @visibleForTesting Future<bool> Function(Uri uri)? launch,
  @visibleForTesting bool? isWeb,
}) async {
  final fallback = legacySilentLink(fallbackLink);
  if (_opening || (!target.hasKey && fallback.isEmpty)) return;
  _opening = true;
  final web = isWeb ?? kIsWeb;
  final launcher = launch ?? launchExternalUri;
  PendingBrowserTab? tab;
  var tabInUse = false;
  try {
    // From the tap, before the request could outlast the browser's allowance
    // for opening a tab (`pending_browser_tab.dart`).
    if (web) tab = (openTab ?? openPendingBrowserTab)();

    // Everything context-derived is resolved before the round-trip.
    final services = context.read<Services>();
    final toasts = Notify.capture(context);
    final openFailed = context.tr('portal_open_failed');
    final unreachable = context.tr('portal_unreachable');
    final failedToOpen = context.tr('failed_to_open_url');
    final ready = context.tr('portal_ready');
    final openLabel = context.tr('open');
    final companyId = services.auth.session.value?.currentCompanyId;

    String url;
    if (!target.hasKey) {
      url = fallback;
    } else {
      try {
        url = await switch (target) {
          PortalDocumentTarget(:final entity, :final invitationKey) =>
            services.portalAccess.documentUrl(
              entity: entity,
              invitationKey: invitationKey,
            ),
          PortalDashboardTarget(:final contactKey) =>
            services.portalAccess.contactUrl(contactKey: contactKey),
        };
      } catch (e) {
        if (PortalAccessApi.isUnsupported(e) && fallback.isNotEmpty) {
          url = fallback;
        } else {
          if (e is NetworkException) {
            toasts?.error(unreachable);
          } else {
            toasts?.error(openFailed, detail: portalErrorDetail(e));
          }
          return;
        }
      }
    }

    // Switched to another company while the link was on its way: it signs
    // in to a portal of the company the user just left.
    if (services.auth.session.value?.currentCompanyId != companyId) return;
    if (!isSafeWebUrl(url)) {
      toasts?.error(failedToOpen);
      return;
    }

    if (!web) {
      if (!await launcher(Uri.parse(url))) toasts?.error(failedToOpen);
      return;
    }

    final pending = tab;
    if (pending != null) {
      // Closed by the user while the link was on its way: nothing to open.
      if (pending.isClosed) return;
      pending.navigate(url);
      tabInUse = true;
      return;
    }

    // The browser refused even a tab opened from the tap. Offer the page on
    // a button, whose tap is a fresh activation, for as long as it lasts.
    final controller = toasts ?? services.toasts;
    final id = controller.show(
      variant: NotifyVariant.info,
      message: ready,
      untilDismissed: true,
      action: NotifyAction(openLabel, () async {
        if (!await launcher(Uri.parse(url))) controller.error(failedToOpen);
      }),
    );
    if (id != null) {
      Timer(kPortalReadyToastLifetime, () => controller.dismiss(id));
    }
  } finally {
    _opening = false;
    // Every exit that did not hand the tab its page closes it, so a failed
    // or abandoned open never leaves a blank tab behind.
    if (!tabInUse) tab?.close();
  }
}

/// The server's own words for a refused request, when it gave any: a 422's
/// reason is in its per-field messages ("You are not authorized to view this
/// contact"), never in its generic `message`. Null otherwise — a 5xx's
/// message is raw response bytes, not for a toast.
@visibleForTesting
String? portalErrorDetail(Object error) {
  if (error is ValidationException) {
    final lines = error.fieldErrors.values
        .expand((v) => v)
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty);
    if (lines.isNotEmpty) return lines.join(' · ');
  }
  return null;
}

/// The pre-`temporary_url` way in: the contact's or invitation's own [link]
/// with `silent=true`, which keeps the visit from stamping the document
/// Viewed. The only place that query is built; reached only when the server
/// has no `temporary_url` (or there is no key to ask with). `''` for an empty
/// link.
String legacySilentLink(String link) {
  if (link.isEmpty) return '';
  return '$link${link.contains('?') ? '&' : '?'}silent=true';
}

final _vendorKeyLogin = RegExp(r'/vendor/key_login/([^/?#]+)/?$');

/// A vendor contact's `contact_key`, read verbatim from its portal [link].
///
/// The server sends no `contact_key` for vendor contacts, by design (a
/// vendor's portal is its purchase orders), but writes the raw key into the
/// link: `<domain>/vendor/key_login/<contact_key>`. Matched at the end of the
/// path, since the domain may carry a sub-path or a trailing slash. `''` when
/// the link has no such path.
String vendorContactKeyOf(VendorContact contact) =>
    vendorContactKeyFromLink(contact.link);

@visibleForTesting
String vendorContactKeyFromLink(String link) {
  final path = Uri.tryParse(link.trim())?.path ?? '';
  return _vendorKeyLogin.firstMatch(path)?.group(1) ?? '';
}

/// Clears the in-flight guard between tests.
@visibleForTesting
void resetOpenPortalForTest() => _opening = false;
