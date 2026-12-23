import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/domain/account_verification.dart';
import 'package:admin/ui/features/shell/widgets/account_verification_actions.dart';

/// What a hosted account still has to do before the server sends its email,
/// pinned in the sidebar's footer slot beside [TrialFooter] ([shows]), one
/// step at a time as React shows its banners:
///
///  * the user's email address not confirmed — "Please confirm your email
///    address" with Resend Email (React's `VerifyEmail`). The server refuses
///    phone verification until it is, so the phone is not asked for yet;
///  * then the account's phone not verified — "Please verify your phone
///    number to send emails" with Verify Phone Number (React's `VerifyPhone`,
///    admin-portal's drawer warning), which opens the number-then-code
///    dialog. Nothing else in the app verifies it: two-factor's SMS verifies
///    the user's own number, not the account.
class VerifyPhoneFooter extends StatelessWidget {
  const VerifyPhoneFooter({this.compact = false, this.onBeforeOpen, super.key});

  /// Hidden when the wide sidebar is collapsed — the copy doesn't fit.
  final bool compact;

  /// Closes the mobile drawer before the dialog opens over it.
  final VoidCallback? onBeforeOpen;

  /// Pure so the gate is testable without a widget tree.
  static bool shows(AuthSession? s) => pendingAccountVerification(s) != null;

  @override
  Widget build(BuildContext context) {
    if (compact) return const SizedBox.shrink();
    final services = context.read<Services>();
    return ValueListenableBuilder<AuthSession?>(
      valueListenable: services.auth.session,
      builder: (context, value, _) {
        final step = pendingAccountVerification(value);
        if (step == null) return const SizedBox.shrink();
        final tokens = context.inTheme;
        // Same insets as `TrialFooter`, whose slot this shares.
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Container(
            key: ValueKey('verify-account-footer-${step.name}'),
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
                  accountVerificationMessage(context, step),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: tokens.ink,
                  ),
                ),
                const SizedBox(height: 6),
                // A local ink layer — see `TrialFooter` for why the sidebar's
                // opaque boxes would otherwise swallow the splash.
                Semantics(
                  button: true,
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: () {
                        onBeforeOpen?.call();
                        unawaited(
                          startAccountVerification(context, services, step),
                        );
                      },
                      // A touch target on touch, the link's own height
                      // elsewhere; a floor, so a large text scale grows it.
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: Env.isTouchPrimary
                              ? InSizes.sidebarTouchTarget
                              : 0,
                        ),
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          widthFactor: 1,
                          heightFactor: 1,
                          child: Text(
                            accountVerificationActionLabel(context, step),
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: tokens.ink,
                              decoration: TextDecoration.underline,
                            ),
                          ),
                        ),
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
