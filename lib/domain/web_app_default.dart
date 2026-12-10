import 'package:admin/app/env.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';

/// Whether Account Management → Overview shows the Web App card, which makes
/// Invoice Ninja Web (React) what a self-hosted server opens at its web
/// address (`set_react_as_default_ap`, docs/web-deploy.md § A self-hosted
/// owner or admin can make the server open Invoice Ninja Web).
///
/// - **Self-hosted only.** Hosted serves its own landing page and apps, and
///   the server reads the flag only when self-hosted
///   (`BaseController::flutterRoute`).
/// - **An admin or owner only** — the only users `UpdateAccountRequest`
///   allows.
/// - **Not white-labeled**: a white-labeled install shows nothing of Invoice
///   Ninja's own, so the app never offers Invoice Ninja Web there
///   (`webAppBannerLinks` in `web_app_banner.dart` reasons the same way).
/// - **Not the demo**, which has no server of its own.
///
/// The settings search gates the card's key on the same call.
bool webAppDefaultSectionShown(AuthSession? session) {
  if (session == null || session.isHosted) return false;
  if (session.isWhiteLabeledSelfHost) return false;
  if (Env.demoMode || session.isDemo) return false;
  final me = session.currentCompany;
  return me != null && (me.isOwner || me.isAdmin);
}
