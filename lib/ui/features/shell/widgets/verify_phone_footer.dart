import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/shell/widgets/verify_phone_dialog.dart';

/// "Please verify your phone number to send emails" — Verify Phone Number,
/// pinned in the sidebar's footer slot beside [TrialFooter] while a hosted
/// account's phone is unverified ([shows]). The server refuses every email
/// until it is (`SendEmailRequest`), and nothing else in the app could verify
/// it: two-factor's SMS verifies the user's own number, not the account.
/// React shows the same line as a banner (`VerifyPhone`), admin-portal as a
/// warning row in its drawer; both open the same two-step dialog
/// ([showVerifyPhoneDialog]).
class VerifyPhoneFooter extends StatelessWidget {
  const VerifyPhoneFooter({this.compact = false, this.onBeforeOpen, super.key});

  /// Hidden when the wide sidebar is collapsed — the copy doesn't fit.
  final bool compact;

  /// Closes the mobile drawer before the dialog opens over it.
  final VoidCallback? onBeforeOpen;

  /// Pure so the gate is testable without a widget tree.
  static bool shows(AuthSession? s) => s != null && s.needsPhoneVerification;

  @override
  Widget build(BuildContext context) {
    if (compact) return const SizedBox.shrink();
    final services = context.read<Services>();
    final auth = services.auth;
    return ValueListenableBuilder<AuthSession?>(
      valueListenable: auth.session,
      builder: (context, value, _) {
        if (!shows(value)) return const SizedBox.shrink();
        final tokens = context.inTheme;
        // Same insets as `TrialFooter`, whose slot this shares.
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: tokens.warningSoft,
              borderRadius: BorderRadius.circular(InRadii.r2),
              border: Border.all(color: tokens.warning),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.tr('verify_phone_number_help'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: tokens.ink,
                  ),
                ),
                const SizedBox(height: 6),
                // A local ink layer — see `TrialFooter` for why the sidebar's
                // opaque boxes would otherwise swallow the splash.
                Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: () {
                      onBeforeOpen?.call();
                      unawaited(
                        showVerifyPhoneDialog(
                          context,
                          sendCode: auth.sendAccountVerificationCode,
                          confirm: auth.confirmAccountVerificationCode,
                        ).then((verified) {
                          // The server made the number the user's own too
                          // (`TwilioController::confirm`); fetch their row so
                          // User Details shows it, as React refreshes here.
                          if (verified) {
                            unawaited(services.refreshScheduler.requestSoon());
                          }
                        }),
                      );
                    },
                    child: Text(
                      context.tr('verify_phone_number'),
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: tokens.ink,
                        decoration: TextDecoration.underline,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
