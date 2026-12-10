import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/app_reload.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/dialogs/confirm_action_dialog.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';

/// Account Management → Overview's Web App card: a self-hosted owner or admin
/// chooses what the server opens at its web address — this app, or Invoice
/// Ninja Web (React) — through `set_react_as_default_ap`, as admin-portal's
/// dashboard banner did.
///
/// The caller decides whether it shows (`webAppDefaultSectionShown`). Off,
/// the card offers Use Invoice Ninja Web; on, it says so and offers Switch
/// back. Invoice Ninja Web has no switch back of its own, so this card (in
/// the desktop or mobile app, once the web address opens React) is the way
/// back (docs/web-deploy.md).
///
/// A synchronous write (`AuthRepository.setReactAsDefaultWebApp`), never
/// queued: the screen needs the server's answer at the tap.
class WebAppSection extends StatefulWidget {
  const WebAppSection({
    required this.session,
    super.key,
    this.isWeb = kIsWeb,
    this.onReload = reloadApp,
  });

  final AuthSession session;

  /// On the web the server's address is where this page came from, so a
  /// success offers to reload it; a native app only hears that the web
  /// address changed.
  final bool isWeb;
  final VoidCallback onReload;

  @override
  State<WebAppSection> createState() => _WebAppSectionState();
}

class _WebAppSectionState extends State<WebAppSection> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final isReact = widget.session.reactIsDefaultWebApp;
    return FormSection(
      title: context.tr('web_app'),
      description: isReact ? null : context.tr('web_app_default_help'),
      children: [
        if (isReact) ...[
          Text(
            context.tr('web_app_default_is_react'),
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: tokens.ink2),
          ),
          SizedBox(height: InSpacing.md(context)),
        ],
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: FilledButton.tonal(
            style: FilledButton.styleFrom(minimumSize: const Size(160, 44)),
            onPressed: _busy ? null : () => unawaited(_onSwitch(!isReact)),
            child: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(
                    context.tr(
                      isReact ? 'switch_back' : 'use_invoice_ninja_web',
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  /// [toReact] true makes the web address open Invoice Ninja Web; false
  /// opens this app there again.
  Future<void> _onSwitch(bool toReact) async {
    // Always asked, whatever Confirm actions says: it changes the server for
    // every user.
    final confirmed = await showConfirmActionDialog(
      context,
      title: context.tr(toReact ? 'use_invoice_ninja_web' : 'switch_back'),
      message: context.tr(
        toReact
            ? 'web_app_default_confirm'
            : 'web_app_default_switch_back_confirm',
      ),
    );
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    final auth = context.read<Services>().auth;
    try {
      await auth.setReactAsDefaultWebApp(toReact);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        Notify.error(context, context.tr('error_refresh_page'), error: e);
      }
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (!widget.isWeb) {
      Notify.success(
        context,
        context.tr(
          toReact
              ? 'web_app_default_switched_native'
              : 'web_app_default_switched_back_native',
        ),
      );
      return;
    }
    final reload = await _askToReload(
      context,
      context.tr(
        toReact
            ? 'web_app_default_switched_web'
            : 'web_app_default_switched_back_web',
      ),
    );
    if (reload) widget.onReload();
  }
}

/// The web build's success: the page the user is on came from the server's
/// address, which now serves the other app — offer to load it now.
Future<bool> _askToReload(BuildContext context, String message) async {
  final reload = await showDialog<bool>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    builder: (ctx) => AlertDialog(
      title: Text(ctx.tr('web_app')),
      content: Text(message),
      actions: [
        OutlinedButton(
          style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(ctx.tr('not_now')),
        ),
        PrimaryDialogAction(
          label: ctx.tr('reload_now'),
          onPressed: () => Navigator.of(ctx).pop(true),
        ),
      ],
    ),
  );
  return reload ?? false;
}
