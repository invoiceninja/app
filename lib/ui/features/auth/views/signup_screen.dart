import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/serving_server.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/services/web_sign_in.dart';
import 'package:admin/domain/upgrade/client_limit.dart';
import 'package:admin/domain/upgrade/store_build.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/form_save_scope.dart';
import 'package:admin/ui/core/widgets/google_logo.dart';
import 'package:admin/ui/core/widgets/legal_links.dart';
import 'package:admin/ui/core/widgets/microsoft_logo.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/features/auth/view_models/signup_view_model.dart';
import 'package:admin/ui/core/utils/external_url.dart';
import 'package:admin/ui/features/auth/widgets/auth_fields.dart';
import 'package:admin/ui/features/auth/widgets/turnstile_check.dart';

/// Where email signup goes on a device that cannot show Cloudflare's check
/// (Linux): the web app's own signup, which shows it.
const String kBrowserSignupUrl = 'https://app.invoicing.co/#/register';

/// In-app account creation. Hosted-only: the login screen offers its "Create
/// your account" link only when "Hosted" is selected, matching React's
/// hosted-only `/register` link — self-hosted accounts are created on the
/// server. On success the session activates and the router's auth-page
/// redirect lands the now-logged-in user on the post-login route
/// automatically.
class SignupScreen extends StatefulWidget {
  const SignupScreen({super.key});

  @override
  State<SignupScreen> createState() => _SignupScreenState();
}

class _SignupScreenState extends State<SignupScreen> {
  late final SignupViewModel _vm;

  /// Cloudflare's check for an email signup, where the device can show it
  /// (docs/signup-turnstile.md).
  final TurnstileController? _turnstile = turnstileAvailable
      ? TurnstileController()
      : null;

  @override
  void initState() {
    super.initState();
    final services = context.read<Services>();
    _vm = SignupViewModel(
      auth: services.auth,
      passwordCache: services.passwordCache,
      served: context.read<ServingServer?>(),
      turnstile: _turnstile,
    );
    // Web: ready the providers' windows before anyone taps (WebSignIn).
    WebSignIn.prepare();
  }

  @override
  void dispose() {
    _vm.dispose();
    _turnstile?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AuthPage(
      child: ListenableBuilder(
        listenable: _vm,
        builder: (context, _) => _SignupBody(vm: _vm),
      ),
    );
  }
}

class _SignupBody extends StatelessWidget {
  const _SignupBody({required this.vm});

  final SignupViewModel vm;

  String? _resolveError(BuildContext context) {
    if (vm.errorKey != null) return context.tr(vm.errorKey!, vm.errorParams);
    return vm.errorMessage;
  }

  Future<void> _onSubmit(BuildContext context) => _finish(context, vm.submit());

  Future<void> _finish(BuildContext context, Future<bool> attempt) async {
    final ok = await attempt;
    if (!context.mounted) return;
    // No toast: the router lands the new account on the setup wizard, and
    // sign-up into the wizard is one continuous flow
    // (docs/first-run-welcome.md).
    if (ok) return;
    // Said under its field already.
    if (vm.hasFieldError) return;
    // A social sheet dismissed returns false with no error — say nothing.
    final msg = _resolveError(context);
    final detailKey = vm.errorDetailKey;
    if (msg != null) {
      Notify.error(
        context,
        msg,
        detail: detailKey == null ? null : context.tr(detailKey),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final busy = vm.busy;
    return FormSaveScope(
      onSubmit: () => _onSubmit(context),
      enabled: !busy,
      // Correlates email + password so the OS / password manager offers to
      // save them together. Without it the hints below still fill, but the
      // "save password" prompt never fires — same reasoning as
      // `login_screen.dart`, which has had this since it shipped.
      child: AutofillGroup(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AuthHeading(
              context.tr('signup_heading'),
              // What Free includes, said before the account exists rather
              // than learned from a refused sixth client — the surprise
              // behind the previous app's one-star reviews. Signup is
              // hosted-only, so it is never shown to a self-hosted user
              // (docs/free-plan-limits.md). A store build leaves out
              // "Upgrade any time": before an account exists nothing says
              // the hosted service sells in this app
              // (docs/in-app-purchases.md).
              subtitle: Text(
                key: const ValueKey('signup_free_plan_note'),
                context.tr(
                  isStoreBillingBuild
                      ? 'free_plan_signup_note_info'
                      : 'free_plan_signup_note',
                  {'count': '$kFreePlanClientLimit'},
                ),
              ),
            ),
            const SizedBox(height: InSpacing.xl),
            // Google, Microsoft, then Apple: the login screen's order.
            AuthProviders(
              buttons: [
                if (vm.googleEnabled)
                  AuthProviderButton(
                    key: const ValueKey('signup_google'),
                    icon: const GoogleLogo(),
                    label: context.tr('sign_up_with_google'),
                    spinning: vm.busyAction == SignupAction.google,
                    onPressed: busy
                        ? null
                        : () => _finish(context, vm.submitGoogle()),
                  ),
                if (vm.microsoftEnabled)
                  AuthProviderButton(
                    key: const ValueKey('signup_microsoft'),
                    icon: const MicrosoftLogo(),
                    label: context.tr('microsoft_sign_up'),
                    spinning: vm.busyAction == SignupAction.microsoft,
                    onPressed: busy
                        ? null
                        : () => _finish(context, vm.submitMicrosoft()),
                  ),
                if (vm.appleEnabled)
                  AuthProviderButton(
                    key: const ValueKey('signup_apple'),
                    icon: const Icon(Icons.apple, size: 18),
                    label: context.tr('sign_up_with_apple'),
                    spinning: vm.busyAction == SignupAction.apple,
                    onPressed: busy
                        ? null
                        : () => _finish(context, vm.submitApple()),
                    filled: true,
                  ),
              ],
            ),
            if (vm.turnstile case final turnstile?) ...[
              AuthField(
                key: const ValueKey('signup_email'),
                label: context.tr('email_address'),
                initialValue: vm.email,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
                errorText: vm.emailErrorKey != null
                    ? context.tr(vm.emailErrorKey!)
                    : vm.fieldErrors['email']?.first,
                autofillHints: const [
                  AutofillHints.username,
                  AutofillHints.email,
                ],
                onChanged: vm.setEmail,
              ),
              SizedBox(height: InSpacing.md(context)),
              // Once, with the eye to check it by: the server asks for no
              // confirmation, and a second box is a second chance to mistype.
              AuthPasswordField(
                key: const ValueKey('signup_password'),
                label: context.tr('password'),
                helper: context.tr('password_min_length', {
                  'count': '$kSignupPasswordMinLength',
                }),
                errorText: vm.passwordErrorKey != null
                    ? context.tr(vm.passwordErrorKey!)
                    : vm.fieldErrors['password']?.first,
                textInputAction: TextInputAction.done,
                // `onSubmitted` owns what Enter does: a failed signup leaves
                // the caret where it was.
                onEditingComplete: () {},
                onChanged: vm.setPassword,
                onSubmitted: busy ? null : (_) => _onSubmit(context),
                // `newPassword`, not the widget's `password` default: this is
                // account creation, so the OS should offer to generate and
                // save rather than fill an existing credential.
                autofillHints: const [AutofillHints.newPassword],
              ),
              SizedBox(height: InSpacing.lg(context)),
              // Cloudflare's check: out of sight unless it asks something.
              Center(child: TurnstileCheck(controller: turnstile)),
              AuthPrimaryButton(
                buttonKey: const ValueKey('signup_submit'),
                label: context.tr('create_account'),
                spinning: vm.busyAction == SignupAction.email,
                onPressed: busy ? null : () => _onSubmit(context),
              ),
            ] else
              // No web view to show the check in (Linux): the web app's
              // signup shows it, and the new account then signs in here.
              AuthPrimaryButton(
                buttonKey: const ValueKey('signup_in_browser'),
                label: context.tr('sign_up_with_email_in_browser'),
                spinning: false,
                onPressed: busy
                    ? null
                    : () => launchExternalUri(Uri.parse(kBrowserSignupUrl)),
              ),
            SizedBox(height: InSpacing.md(context)),
            const LegalConsent(),
            AuthFooterLink(
              buttonKey: const ValueKey('signup_login'),
              label: context.tr('login_label'),
              // Leaving mid-request would strand a signup that still lands a
              // session behind the login screen.
              onPressed: busy ? null : () => context.go('/login'),
            ),
          ],
        ),
      ),
    );
  }
}
