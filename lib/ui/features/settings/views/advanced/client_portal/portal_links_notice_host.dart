import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/app/welcome_controller.dart';
import 'package:admin/app/whats_new_controller.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/dialogs/automatic_dialogs.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';

/// Where "Review Setting" leads: the Portal Links section, at the top of the
/// Client Portal page's Authorization tab.
const String kPortalLinksSettingsPath = '/settings/client_portal/authorization';

/// Tells an admin, once per company, that contact links now open the sign-in
/// page — the server change that turned `enable_portal_key_login` off for
/// every existing company — and where to turn it back on
/// (docs/viewing-the-portal-as-a-contact.md). The web app shows the same
/// notice after the server update.
///
/// Mounted in the authenticated shell beside `WhatsNewHost`, so it never
/// lands over `/login`, `/lock` or `/setup`. It waits for the shell to
/// settle, then for a quiet moment ([QuietMomentCheck]), and gives up for the
/// launch if none comes. Only for a user who can change the setting (an
/// admin or the owner), on a server that enforces it, while it is off — a
/// company that already turned it on has nothing to be told. It stands down
/// for a launch another automatic dialog already has (the Welcome, What's
/// New, the mobile-app promo, the missing-name or local-data prompts), and,
/// settling before the promo, makes the promo stand down for its own.
class PortalLinksNoticeHost extends StatefulWidget {
  const PortalLinksNoticeHost({required this.child, super.key});

  final Widget child;

  @override
  State<PortalLinksNoticeHost> createState() => _PortalLinksNoticeHostState();
}

class _PortalLinksNoticeHostState extends State<PortalLinksNoticeHost> {
  /// After What's New's 2 s, so the update's own notes go first, and before
  /// the promo's 4 s, so the promo is the one that stands down.
  static const Duration _settle = Duration(seconds: 3);
  static const Duration _retry = Duration(seconds: 3);
  static const Duration _giveUpAfter = Duration(seconds: 60);

  Services? _services;
  ValueListenable<AuthSession?>? _session;
  Timer? _timer;

  /// The company the current attempt is for; a switch re-arms for the next.
  String? _armedFor;
  int _checksLeft = 0;
  QuietMomentCheck? _quiet;
  bool _showing = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_services != null) return;
    final services = context.read<Services>();
    _services = services;
    _session = services.auth.session..addListener(_onSession);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onSession());
  }

  @override
  void dispose() {
    _session?.removeListener(_onSession);
    _timer?.cancel();
    super.dispose();
  }

  /// The company to tell, or null: a live, non-demo session whose user can
  /// change the setting, for a company not told yet.
  String? get _candidate {
    final session = _session?.value;
    if (session == null || session.isDemo) return null;
    final me = session.currentCompany;
    if (me == null || !(me.isAdmin || me.isOwner)) return null;
    final companyId = session.currentCompanyId;
    if (companyId.isEmpty) return null;
    if (_services!.portalLinksNotice.isSeen(companyId)) return null;
    return companyId;
  }

  /// Another automatic dialog has this launch.
  bool get _otherDialogHasLaunch {
    if (AutomaticDialogs.shownThisLaunch) return true;
    try {
      final welcome = context.read<WelcomeController?>();
      if (welcome != null && (welcome.autoOpens || welcome.shownThisLaunch)) {
        return true;
      }
      final whatsNew = context.read<WhatsNewController?>();
      if (whatsNew != null && whatsNew.shownThisLaunch) return true;
    } on ProviderNotFoundException {
      return false;
    }
    return false;
  }

  void _onSession() {
    if (!mounted) return;
    final companyId = _candidate;
    if (companyId == null || companyId == _armedFor) return;
    _armedFor = companyId;
    _timer?.cancel();
    _checksLeft =
        1 + (_giveUpAfter - _settle).inMilliseconds ~/ _retry.inMilliseconds;
    _quiet = QuietMomentCheck();
    // The server is not asked yet: its probe is a POST, so it waits for a
    // launch the notice may show on (`_maybeShow`).
    _timer = Timer(_settle, _tryShow);
  }

  void _tryShow() {
    _timer = null;
    if (!mounted) return;
    if (_showing) {
      // Another company's notice is up (a switch under it): ask again after.
      _timer = Timer(_retry, _tryShow);
      return;
    }
    final companyId = _candidate;
    if (companyId == null || companyId != _armedFor) {
      // The session moved on; whatever it settles on re-arms from scratch,
      // the same company included.
      _armedFor = null;
      return;
    }
    if (_otherDialogHasLaunch) return;
    _checksLeft -= 1;
    if (_checksLeft < 0) return;
    if (!_quiet!.isQuiet(context)) {
      _timer = Timer(_retry, _tryShow);
      return;
    }
    unawaited(_maybeShow(companyId));
  }

  Future<void> _maybeShow(String companyId) async {
    final services = _services!;
    _showing = true;
    try {
      final company = await services.company.get(companyId);
      if (!mounted || company == null) return;
      if (company.settings.enablePortalKeyLogin ?? false) {
        // Already on: nothing to tell, now or later, whatever the server.
        await services.portalLinksNotice.markSeen(companyId);
        return;
      }
      // Asked only here, at a quiet moment no other dialog has: the probe
      // is a POST the server logs, and asked at every sign-in it went out
      // on every launch the notice never showed on (docs/viewing-the-
      // portal-as-a-contact.md).
      await services.portalAccess.probe();
      if (!mounted) return;
      // Unknown (offline) or an older server: nothing changed for it yet.
      if (services.portalAccess.support.value != true) return;
      if (_candidate != companyId) return;
      // The answer took a round trip: the moment may have passed.
      if (_otherDialogHasLaunch) return;
      if (!_quiet!.isQuiet(context)) {
        _timer = Timer(_retry, _tryShow);
        return;
      }
      AutomaticDialogs.noteShown();
      final review = await showPortalLinksNoticeDialog(context);
      // The shell replaced under the dialog (a 401, the idle timeout)
      // unmounts this host too: not seen, so it comes back next launch. A
      // tap outside or Esc reads as Not Now.
      if (!mounted) return;
      await services.portalLinksNotice.markSeen(companyId);
      if (review != true || !mounted) return;
      final guard = services.unsavedChangesGuard;
      if (!await guard.confirmIfDirty(context)) return;
      if (!mounted) return;
      services.settingsLevel.reset();
      GoRouter.maybeOf(context)?.go(kPortalLinksSettingsPath);
    } finally {
      _showing = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The notice itself: true for "Review Setting", false for "Not Now", null
/// when it was torn down unanswered.
Future<bool?> showPortalLinksNoticeDialog(BuildContext context) =>
    showDialog<bool>(
      context: context,
      anchorPoint: foldAnchorPoint(context),
      builder: (d) => AlertDialog(
        title: Text(d.tr('contact_links_changed_title')),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Text(d.tr('contact_links_changed_body')),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.of(d).pop(false),
            style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
            child: Text(d.tr('not_now')),
          ),
          PrimaryDialogAction(
            label: d.tr('review_setting'),
            onPressed: () => Navigator.of(d).pop(true),
          ),
        ],
      ),
    );
