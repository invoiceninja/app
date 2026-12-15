import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/review_prompt_controller.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/version.dart';
import 'package:admin/app/whats_new_controller.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/domain/desktop_app_promo.dart';
import 'package:admin/domain/mobile_app_promo.dart';
import 'package:admin/domain/self_update.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/widgets/legal_links.dart';
import 'package:admin/ui/core/widgets/copyable_value.dart';
import 'package:admin/ui/core/widgets/key_cap.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/features/shell/widgets/health_check_dialog.dart';
import 'package:admin/ui/features/mobile_promo/desktop_app_promo_dialog.dart';
import 'package:admin/ui/features/mobile_promo/mobile_app_promo_dialog.dart';
import 'package:admin/ui/features/review_prompt/review_listing.dart';
import 'package:admin/ui/features/shell/widgets/keyboard_shortcuts_dialog.dart';
import 'package:admin/ui/features/shell/widgets/self_update_dialog.dart';
import 'package:admin/ui/features/welcome/welcome_dialog.dart';
import 'package:admin/ui/features/whats_new/whats_new_dialog.dart';
import 'package:admin/ui/features/feedback/contact_us_dialog.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/features/help/open_help.dart';
import 'package:admin/domain/help/help_dialogs.dart';

/// Pushes Flutter's bundled `LicensePage`. Modal sub-flow (not page
/// navigation) — see the routing rule in `docs/architecture.md` § Navigation.
Future<void> showAppLicensePage(BuildContext context, String version) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => LicensePage(
        applicationName: 'Invoice Ninja',
        applicationVersion: version,
      ),
    ),
  );
}

/// Opens the themed About dialog. Hand-rolled rather than Flutter's built-in
/// `showAboutDialog` so it matches the rest of the app's `InTheme` look.
/// "View Licenses" still pushes Flutter's bundled `LicensePage`, which is the
/// right tool for that subpage.
Future<void> showAppAboutDialog(BuildContext context) async {
  final services = context.read<Services>();
  final session = services.auth.session.value;
  final company = session?.currentCompany;
  // Capture the caller's context for the Health Check chain so the
  // re-open survives popping the About dialog (the builder's `ctx`
  // unmounts on pop).
  final outerContext = context;
  final whatsNew = whatsNewOnRequest(context);
  final updateOffer = selfUpdateOffer(session);
  final reviewPrompt = context.read<ReviewPromptController?>();
  await showDialog<void>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    builder: helpScoped(
      HelpDialogs.about,
      (ctx) => _AboutDialog(
        serverVersion: services.serverVersion,
        isSelfHosted: session?.isSelfHosted,
        // A white-labeled install shows nothing of Invoice Ninja's own.
        showLegalLinks: !(session?.isWhiteLabeledSelfHost ?? false),
        isOwner: company?.isOwner ?? false,
        isAdmin: company?.isAdmin ?? false,
        onShowHealthCheck: _canShowHealthCheck(session)
            ? () {
                Navigator.of(ctx).pop();
                if (outerContext.mounted) {
                  showHealthCheckDialog(outerContext);
                }
              }
            : null,
        // admin-portal's Update App / Force Update button: a newer release,
        // or a re-download of the current one (never on Docker).
        selfUpdateLabelKey: updateOffer == SelfUpdateOffer.update
            ? 'update_app'
            : 'force_update',
        onShowSelfUpdate: updateOffer == SelfUpdateOffer.none
            ? null
            : () {
                Navigator.of(ctx).pop();
                if (outerContext.mounted) showSelfUpdateDialog(outerContext);
              },
        // Hidden on mobile (iOS/Android): there's no physical keyboard, so the
        // shortcuts never fire and the button is dead UI. Web keeps it — a
        // browser has a keyboard. Null → the action button isn't rendered.
        onShowKeyboardShortcuts: Env.isMobile
            ? null
            : () {
                Navigator.of(ctx).pop();
                if (outerContext.mounted) {
                  showKeyboardShortcutsDialog(outerContext);
                }
              },
        onShowDebugPanel: () {
          Navigator.of(ctx).pop();
          services.debugPanelRevealed.value = true;
        },
        // The promo's permanent way back — still offered after "Don't show
        // again", which only ends the automatic opens. Null wherever the promo
        // has nothing to offer: on a phone, or a demo / localhost session.
        onShowMobileApp:
            currentMobilePromoTargets().isNotEmpty &&
                mobilePromoEligible(session)
            ? () {
                Navigator.of(ctx).pop();
                if (outerContext.mounted) {
                  showMobileAppPromoDialog(outerContext, isManual: true);
                }
              }
            : null,
        // The reverse on a phone: the desktop app (docs/desktop-app-promo.md).
        onShowDesktopApp:
            currentDesktopPromoTargets().isNotEmpty &&
                desktopPromoEligible(session)
            ? () {
                Navigator.of(ctx).pop();
                if (outerContext.mounted) {
                  showDesktopAppPromoDialog(outerContext, isManual: true);
                }
              }
            : null,
        // A static link to the review page — never the OS sheet, which a
        // button may not trigger (docs/review-prompt.md). Hidden in beta, on
        // the demo, and on Apple until the listing's id is known.
        onRateApp: (reviewPrompt?.offersManualRatingTo(session) ?? false)
            ? () => rateAppManually(ctx, reviewPrompt!)
            : null,
        // The notes' permanent way back (docs/whats-new-dialog.md): the
        // update's when one is waiting, else this build's release.
        // The first-run Welcome's way back (docs/first-run-welcome.md) — only
        // where a session can show it.
        onShowWelcome: welcomeAvailable(context)
            ? () {
                Navigator.of(ctx).pop();
                if (outerContext.mounted) openWelcomeOnRequest(outerContext);
              }
            : null,
        // About is where a desktop user looks for a way to reach us
        // (invoiceninja/app#191).
        onContactUs: () {
          // About's own exit, so it isn't in Contact Us's screenshot.
          final closing = (ModalRoute.of(ctx) as TransitionRoute?)?.completed;
          Navigator.of(ctx).pop();
          if (outerContext.mounted) {
            showContactUsDialog(outerContext, afterClosing: closing);
          }
        },
        whatsNewVersion: whatsNew?.first.version,
        // Unread notes get the accent banner; notes already seen are a row.
        whatsNewPending:
            context.read<WhatsNewController?>()?.pending.isNotEmpty ?? false,
        onShowWhatsNew: whatsNew == null
            ? null
            : () {
                Navigator.of(ctx).pop();
                if (outerContext.mounted) openWhatsNewOnRequest(outerContext);
              },
      ),
    ),
  );
}

/// Self-hosted admins/owners only; `kDebugMode` lets devs probe against the
/// demo server without flipping a build flag.
bool _canShowHealthCheck(AuthSession? s) {
  if (s == null) return false;
  final me = s.currentCompany;
  if (me == null) return false;
  if (!(me.isAdmin || me.isOwner)) return false;
  return !s.isHosted || kDebugMode;
}

class _AboutDialog extends StatelessWidget {
  const _AboutDialog({
    required this.serverVersion,
    required this.isSelfHosted,
    this.showLegalLinks = true,
    required this.isOwner,
    required this.isAdmin,
    required this.onShowHealthCheck,
    this.onShowSelfUpdate,
    this.selfUpdateLabelKey = 'update_app',
    required this.onShowKeyboardShortcuts,
    required this.onShowDebugPanel,
    this.onShowMobileApp,
    this.onShowDesktopApp,
    this.onRateApp,
    this.whatsNewVersion,
    this.whatsNewPending = false,
    this.onShowWhatsNew,
    this.onShowWelcome,
    this.onContactUs,
  });

  final ValueListenable<String?> serverVersion;
  final bool? isSelfHosted;

  /// Invoice Ninja's privacy policy and terms; off on a white-labeled
  /// self-hosted install.
  final bool showLegalLinks;
  final bool isOwner;
  final bool isAdmin;
  final VoidCallback? onShowHealthCheck;
  final VoidCallback? onShowSelfUpdate;
  final String selfUpdateLabelKey;
  final VoidCallback? onShowKeyboardShortcuts;
  final VoidCallback onShowDebugPanel;
  final VoidCallback? onShowMobileApp;
  final VoidCallback? onShowDesktopApp;
  final VoidCallback? onRateApp;
  final String? whatsNewVersion;

  /// Unread notes are waiting, so What's New leads as the accent banner;
  /// otherwise it is an ordinary row offering this build's notes again.
  final bool whatsNewPending;
  final VoidCallback? onShowWhatsNew;
  final VoidCallback? onShowWelcome;
  final VoidCallback? onContactUs;

  /// Combined `v<server>-<platformLetter><clientBuild>` label (see
  /// [AppVersion.versionLabel]). [server] is the live `x-app-version` value.
  String _versionLabel(String? server) => AppVersion.versionLabel(
    serverVersion: server,
    platformLetter: Env.platformLetter,
  );

  /// `<Self-Hosted|Hosted> • <Owner|Admin>` identity line, mirroring
  /// admin-portal's About subtitle. Owner outranks admin; with neither flag
  /// it's just the hosting word. Null when logged out, so the line is omitted.
  String? _identityLine(BuildContext context) {
    final selfHosted = isSelfHosted;
    if (selfHosted == null) return null;
    final hosting = context.tr(selfHosted ? 'selfhosted' : 'hosted');
    if (isOwner) return '$hosting • ${context.tr('owner')}';
    if (isAdmin) return '$hosting • ${context.tr('admin')}';
    return hosting;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final identity = _identityLine(context);
    // On phones, shrink the dialog inset so it uses more of the screen, and
    // cap the content to the available width.
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isNarrow = screenWidth < Breakpoints.wide;
    final horizontalInset = isNarrow ? 16.0 : 40.0;
    final available = screenWidth - horizontalInset * 2;
    final contentWidth = available < 420 ? available : 420.0;
    // Esc and `?` only mean something with a keyboard.
    final showKeyHints = !Env.isMobile;
    final isUpdate = selfUpdateLabelKey == 'update_app';

    final whatsNewLabel = context.tr('see_whats_new', {
      'version': whatsNewVersion ?? '',
    });
    final chevron = Icon(Icons.chevron_right, size: 18, color: tokens.ink3);
    final external = Icon(Icons.open_in_new, size: 16, color: tokens.ink3);

    // Each group drops out whole when the session offers none of its rows,
    // and a divider is drawn only between groups that are there.
    final groups = <List<Widget>>[
      [
        if (onShowWelcome != null)
          _AboutRow(
            key: const ValueKey('about_getting_started'),
            label: context.tr('getting_started'),
            onTap: onShowWelcome!,
            trailing: chevron,
          ),
        if (onShowWhatsNew != null && !whatsNewPending)
          _AboutRow(
            key: const ValueKey('about_whats_new'),
            label: whatsNewLabel,
            onTap: onShowWhatsNew!,
            trailing: chevron,
          ),
        if (onContactUs != null)
          _AboutRow(
            key: const ValueKey('about_contact_us'),
            label: context.tr('contact_us'),
            onTap: onContactUs!,
            trailing: chevron,
          ),
      ],
      [
        if (onShowMobileApp != null)
          _AboutRow(
            label: context.tr('mobile_app_promo_entry'),
            onTap: onShowMobileApp!,
            trailing: chevron,
          ),
        if (onShowDesktopApp != null)
          _AboutRow(
            label: context.tr('desktop_app_promo_entry'),
            onTap: onShowDesktopApp!,
            trailing: chevron,
          ),
        // Opens the store listing or the review page, outside the app.
        if (onRateApp != null)
          _AboutRow(
            label: context.tr('rate_the_app'),
            onTap: onRateApp!,
            trailing: external,
          ),
      ],
      [
        if (onShowKeyboardShortcuts != null)
          _AboutRow(
            label: context.tr('keyboard_shortcuts'),
            onTap: onShowKeyboardShortcuts!,
            trailing: showKeyHints
                ? ExcludeSemantics(
                    child: KeyCap(label: '?', color: tokens.ink3),
                  )
                : chevron,
          ),
        if (onShowHealthCheck != null)
          _AboutRow(
            label: context.tr('health_check'),
            onTap: onShowHealthCheck!,
            trailing: chevron,
          ),
        if (onShowSelfUpdate != null && !isUpdate)
          _AboutRow(
            label: context.tr(selfUpdateLabelKey),
            onTap: onShowSelfUpdate!,
            trailing: chevron,
          ),
        _AboutRow(
          label: context.tr('debug_panel'),
          onTap: onShowDebugPanel,
          trailing: chevron,
          muted: true,
        ),
      ],
    ].where((g) => g.isNotEmpty).toList();

    final rows = <Widget>[
      for (var i = 0; i < groups.length; i++) ...[
        if (i > 0)
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: InSpacing.xs,
            ),
            child: Divider(height: 1, thickness: 1, color: tokens.border),
          ),
        ...groups[i],
      ],
    ];

    return Dialog(
      clipBehavior: Clip.antiAlias,
      insetPadding: EdgeInsets.symmetric(
        horizontal: horizontalInset,
        vertical: 24,
      ),
      child: SizedBox(
        width: contentWidth,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(context, identity, showKeyHints),
            Flexible(
              child: SingleChildScrollView(
                primary: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: _versionStrip(context, identity),
                    ),
                    if (onShowSelfUpdate != null && isUpdate)
                      Padding(
                        padding: const EdgeInsetsDirectional.fromSTEB(
                          24,
                          InSpacing.sm,
                          24,
                          0,
                        ),
                        child: _AboutBanner(
                          key: const ValueKey('about_update_app'),
                          leading: Icon(
                            Icons.system_update_alt,
                            size: 18,
                            color: tokens.accentInk,
                          ),
                          label: context.tr(selfUpdateLabelKey),
                          onTap: onShowSelfUpdate!,
                        ),
                      ),
                    if (onShowWhatsNew != null && whatsNewPending)
                      Padding(
                        padding: const EdgeInsetsDirectional.fromSTEB(
                          24,
                          InSpacing.sm,
                          24,
                          0,
                        ),
                        child: _AboutBanner(
                          key: const ValueKey('about_whats_new'),
                          leading: _NewBadge(label: context.tr('new')),
                          label: whatsNewLabel,
                          onTap: onShowWhatsNew!,
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: rows,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            _footer(context),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context, String? identity, bool showKeyHints) {
    final tokens = context.inTheme;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(24, 20, 12, 16),
      child: Row(
        children: [
          Image.asset('assets/images/icon.png', width: 48, height: 48),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  context.tr('about'),
                  style: TextStyle(fontSize: 12, color: tokens.ink3),
                ),
                Semantics(
                  header: true,
                  headingLevel: 1,
                  namesRoute: true,
                  child: Text(
                    'Invoice Ninja',
                    style: TextStyle(
                      fontSize: 20,
                      height: 1.2,
                      fontWeight: FontWeight.w600,
                      color: tokens.ink,
                    ),
                  ),
                ),
                if (identity != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    identity,
                    style: TextStyle(fontSize: 13, color: tokens.ink3),
                  ),
                ],
              ],
            ),
          ),
          if (showKeyHints)
            ExcludeSemantics(
              child: KeyCap(label: 'Esc', color: tokens.ink3),
            ),
          IconButton(
            key: const ValueKey('about_close'),
            // The desktop theme is compact, which would take the 44 down to
            // 36 (docs/touch-targets.md, trap 2).
            visualDensity: VisualDensity.standard,
            style: IconButton.styleFrom(
              minimumSize: const Size.square(InSizes.touchTarget),
            ),
            tooltip: context.tr('close'),
            icon: Icon(Icons.close, color: tokens.ink3),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }

  /// The version, with one button that copies it for a support request.
  Widget _versionStrip(BuildContext context, String? identity) {
    final tokens = context.inTheme;
    final touch = Env.isTouchPrimary;
    return DecoratedBox(
      // The dialog itself is `surfaceAlt` (`surfaceContainerHigh`); `surface`
      // is one step from it in every preset, where `bg` is the page colour
      // (pure black in Carbon) and would read as a hole in the card.
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(InRadii.r3),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(14, 10, 6, 10),
        child: ValueListenableBuilder<String?>(
          valueListenable: serverVersion,
          builder: (context, server, _) {
            final label = _versionLabel(server);
            return Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        context.tr('app_version'),
                        style: TextStyle(fontSize: 12, color: tokens.ink3),
                      ),
                      const SizedBox(height: 3),
                      LtrText(
                        label,
                        style: TextStyle(
                          fontFamily: kMonoFontFamily,
                          fontSize: 14,
                          color: tokens.ink,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  key: const ValueKey('about_copy_version'),
                  visualDensity: VisualDensity.standard,
                  style: IconButton.styleFrom(
                    minimumSize: Size.square(touch ? InSizes.touchTarget : 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  tooltip: context.tr('copy'),
                  icon: Icon(Icons.content_copy, size: 16, color: tokens.ink3),
                  onPressed: () => copyToClipboard(
                    context,
                    identity == null ? label : '$label · $identity',
                    label: label,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _footer(BuildContext context) {
    final tokens = context.inTheme;
    final touch = Env.isTouchPrimary;
    final linkStyle = TextButton.styleFrom(
      foregroundColor: tokens.ink2,
      // From the theme, or the link loses the app's font family.
      textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 13),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      minimumSize: Size(0, touch ? InSizes.touchTarget : 32),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.standard,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: tokens.border)),
      ),
      child: Padding(
        // The links' own 8px padding lines their text up with the rows'.
        padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 24, 8),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          runSpacing: InSpacing.xs,
          children: [
            Wrap(
              children: [
                if (showLegalLinks) LegalLinks(buttonStyle: linkStyle),
                TextButton(
                  key: const ValueKey('about_licenses'),
                  style: linkStyle,
                  onPressed: () => showAppLicensePage(
                    context,
                    _versionLabel(serverVersion.value),
                  ),
                  child: Text(context.tr('view_licenses')),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 8),
              child: Text(
                '© ${DateTime.now().year} Invoice Ninja',
                style: TextStyle(fontSize: 12, color: tokens.ink3),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One About entry: a full-width row with its label and a trailing hint
/// (› opens something in the app, ↗ leaves it, a key cap names its key).
class _AboutRow extends StatelessWidget {
  const _AboutRow({
    super.key,
    required this.label,
    required this.onTap,
    required this.trailing,
    this.muted = false,
  });

  final String label;
  final VoidCallback onTap;
  final Widget trailing;

  /// The Debug Panel: still there for support to point at, one step quieter.
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final radius = BorderRadius.circular(InRadii.r2);
    return Semantics(
      button: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: Env.isTouchPrimary ? 48 : 40,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 15,
                        color: muted ? tokens.ink2 : tokens.ink,
                      ),
                    ),
                  ),
                  const SizedBox(width: InSpacing.sm),
                  trailing,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The accent-tinted entry above the list: an update to install, or release
/// notes the user hasn't read yet.
class _AboutBanner extends StatelessWidget {
  const _AboutBanner({
    super.key,
    required this.leading,
    required this.label,
    required this.onTap,
  });

  final Widget leading;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final radius = BorderRadius.circular(InRadii.r3);
    return Semantics(
      button: true,
      child: Material(
        color: tokens.accentSoft,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: tokens.accent.withValues(alpha: 0.35)),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                children: [
                  leading,
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: tokens.accentInk,
                      ),
                    ),
                  ),
                  Icon(Icons.chevron_right, size: 18, color: tokens.accentInk),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The "New" tag on unread release notes: a filled rounded rectangle in the
/// accent, its text in `onAccent` (the accent may be white).
class _NewBadge extends StatelessWidget {
  const _NewBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.accent,
        borderRadius: BorderRadius.circular(InRadii.r1),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: tokens.onAccent,
          ),
        ),
      ),
    );
  }
}
