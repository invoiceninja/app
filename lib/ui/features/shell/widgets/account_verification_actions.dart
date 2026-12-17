import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/domain/account_verification.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/features/shell/widgets/verify_phone_dialog.dart';

/// What the app says about an outstanding [AccountVerificationStep]: the
/// sidebar's and Send Email's notice (React's banner copy), or, when
/// [refused], why an email the user sent was not sent.
String accountVerificationMessage(
  BuildContext context,
  AccountVerificationStep step, {
  bool refused = false,
}) => context.tr(switch (step) {
  // React's `VerifyEmail` banner; a refusal is the server's own sentence,
  // which says what to do.
  AccountVerificationStep.email =>
    refused ? kEmailNotVerifiedRefusalKey : 'confirm_your_email_address',
  AccountVerificationStep.phone => 'verify_phone_number_help',
});

/// The one action that clears [step]: React's Resend Email, or Verify Phone
/// Number.
String accountVerificationActionLabel(
  BuildContext context,
  AccountVerificationStep step,
) => context.tr(switch (step) {
  AccountVerificationStep.email => 'resend_email',
  AccountVerificationStep.phone => 'verify_phone_number',
});

/// Runs that action: sends the confirmation email again (and says so), or
/// opens the number-then-code dialog ([showVerifyPhoneDialog]), the same from
/// the sidebar, Send Email, a refused send's notice and its Outbox row. A
/// refused send is not sent again here: the Outbox keeps it for Retry or
/// Discard (docs/sync.md).
Future<void> startAccountVerification(
  BuildContext context,
  Services services,
  AccountVerificationStep step,
) async {
  final auth = services.auth;
  switch (step) {
    case AccountVerificationStep.email:
      // Captured first: the drawer this may be tapped in is closing, and its
      // context goes with it before the server answers.
      final toasts = Notify.capture(context);
      final sent = context.tr('confirmation_resent');
      final failed = context.tr('error');
      try {
        await auth.resendEmailConfirmation();
        toasts?.success(sent);
      } catch (e) {
        toasts?.error(
          failed,
          detail: e is ApiException && e.message.trim().isNotEmpty
              ? e.message
              : null,
        );
      }
    case AccountVerificationStep.phone:
      final verified = await showVerifyPhoneDialog(
        context,
        sendCode: auth.sendAccountVerificationCode,
        confirm: auth.confirmAccountVerificationCode,
      );
      // The server made the number the user's own too
      // (`TwilioController::confirm`); fetch their row so User Details shows
      // it, as React refreshes here.
      if (verified) unawaited(services.refreshScheduler.requestSoon());
  }
}

/// On Send Email, while the session says the account can't send yet
/// ([pendingAccountVerification]): what is missing, and the action that
/// fixes it, before the user sends something the server would refuse. On a
/// phone the sidebar's notice is in the closed drawer, so this is where it is
/// seen. Gone the moment the session says it is done.
class AccountVerificationNote extends StatelessWidget {
  const AccountVerificationNote({
    super.key,
    required this.services,
    required this.session,
  });

  final Services services;
  final ValueListenable<AuthSession?> session;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<AuthSession?>(
    valueListenable: session,
    builder: (context, value, _) {
      final step = pendingAccountVerification(value);
      if (step == null) return const SizedBox.shrink();
      final tokens = context.inTheme;
      return Container(
        key: ValueKey('account-verification-note-${step.name}'),
        padding: EdgeInsetsDirectional.fromSTEB(
          InSpacing.md(context),
          InSpacing.xs,
          InSpacing.xs,
          InSpacing.xs,
        ),
        decoration: BoxDecoration(
          color: tokens.warningSoft,
          borderRadius: BorderRadius.circular(InRadii.r2),
          border: Border.all(color: tokens.warning),
        ),
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: InSpacing.sm,
          children: [
            Icon(
              step == AccountVerificationStep.email
                  ? Icons.mark_email_unread_outlined
                  : Icons.phone_iphone_outlined,
              size: 18,
              color: tokens.ink2,
            ),
            Text(
              accountVerificationMessage(context, step),
              style: TextStyle(color: tokens.ink, fontWeight: FontWeight.w600),
            ),
            TextButton(
              style: TextButton.styleFrom(
                // A floor, so a large text scale grows it; the explicit width
                // keeps the theme's infinite one out of the `Wrap`.
                minimumSize: Size(
                  64,
                  Env.isTouchPrimary ? InSizes.touchTarget : 36,
                ),
              ),
              onPressed: () =>
                  unawaited(startAccountVerification(context, services, step)),
              child: Text(accountVerificationActionLabel(context, step)),
            ),
          ],
        ),
      );
    },
  );
}
