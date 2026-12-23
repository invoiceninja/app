import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/l10n/localization.dart';

/// Shared auth-screen building blocks. Used by both the login and signup
/// screens so the two stay visually identical and we don't copy-paste form
/// chrome. Moved verbatim out of `login_screen.dart` (private `_SurfaceCard`
/// / `_InField` / `_PasswordField`).

// ─── Page ────────────────────────────────────────────────────────────────

/// The login and signup screens' page: one narrow column on the app's
/// background, the logo over it.
class AuthPage extends StatelessWidget {
  const AuthPage({super.key, required this.child, this.showLogo = true});

  final Widget child;

  /// False on a white-labelled account's own server, which shows no Invoice
  /// Ninja logo before sign-in.
  final bool showLogo;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: context.inTheme.bg,
      body: SafeArea(
        child: ListView(
          addAutomaticKeepAlives: false,
          padding: const EdgeInsets.symmetric(
            horizontal: InSpacing.xl,
            vertical: InSpacing.xxl,
          ),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 400),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (showLogo) ...[
                      Image.asset(
                        isDark
                            ? 'assets/images/logo_dark.png'
                            : 'assets/images/logo_light.png',
                        height: 40,
                      ),
                      const SizedBox(height: InSpacing.xxl),
                    ],
                    child,
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The page's title, and under it a line of plain text ([subtitle]).
class AuthHeading extends StatelessWidget {
  const AuthHeading(this.title, {super.key, this.subtitle});

  final String title;
  final Widget? subtitle;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final subtitle = this.subtitle;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          headingLevel: 1,
          child: Text(
            title,
            style: Theme.of(context).textTheme.headlineMedium?.copyWith(
              fontSize: 26,
              height: 1.2,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.4,
              color: tokens.ink,
            ),
          ),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: InSpacing.sm),
          DefaultTextStyle.merge(
            style: TextStyle(fontSize: 14, height: 1.5, color: tokens.ink2),
            child: subtitle,
          ),
        ],
      ],
    );
  }
}

// ─── Buttons ─────────────────────────────────────────────────────────────

/// The form's one filled button.
class AuthPrimaryButton extends StatelessWidget {
  const AuthPrimaryButton({
    super.key,
    this.buttonKey,
    required this.label,
    required this.spinning,
    required this.onPressed,
  });

  final Key? buttonKey;
  final String label;
  final bool spinning;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return FilledButton(
      key: buttonKey,
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: tokens.accent,
        foregroundColor: tokens.onAccent,
        minimumSize: const Size.fromHeight(48),
        shape: authButtonShape,
      ),
      child: spinning ? AuthSpinner(color: tokens.onAccent) : Text(label),
    );
  }
}

/// "Sign in / up with …": another way in, above the email form.
class AuthProviderButton extends StatelessWidget {
  const AuthProviderButton({
    super.key,
    required this.icon,
    required this.label,
    required this.spinning,
    required this.onPressed,
    this.filled = false,
  });

  final Widget icon;
  final String label;

  /// While this provider's own request runs.
  final bool spinning;
  final VoidCallback? onPressed;

  /// Apple's: black on light and white on dark, as its guidelines ask. `ink`
  /// already inverts with brightness, so the button flips for free.
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    if (!filled) {
      return OutlinedButton.icon(
        onPressed: onPressed,
        icon: spinning ? const AuthSpinner() : icon,
        label: Text(label),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(48),
          shape: authButtonShape,
        ),
      );
    }
    return FilledButton.icon(
      onPressed: onPressed,
      icon: spinning ? AuthSpinner(color: tokens.surface) : icon,
      label: Text(label),
      style: FilledButton.styleFrom(
        backgroundColor: tokens.ink,
        foregroundColor: tokens.surface,
        minimumSize: const Size.fromHeight(48),
        shape: authButtonShape,
      ),
    );
  }
}

/// The corners every full-width button on the auth pages shares.
final OutlinedBorder authButtonShape = RoundedRectangleBorder(
  borderRadius: BorderRadius.circular(InRadii.r2),
);

/// [buttons] one under another, then the divider before the email form.
/// Nothing at all with no buttons.
class AuthProviders extends StatelessWidget {
  const AuthProviders({super.key, required this.buttons});

  final List<Widget> buttons;

  @override
  Widget build(BuildContext context) {
    if (buttons.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, button) in buttons.indexed) ...[
          if (i > 0) SizedBox(height: InSpacing.md(context)),
          button,
        ],
        SizedBox(height: InSpacing.lg(context)),
        const AuthOrDivider(),
        SizedBox(height: InSpacing.lg(context)),
      ],
    );
  }
}

class AuthSpinner extends StatelessWidget {
  const AuthSpinner({super.key, this.color, this.size = 16});

  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CircularProgressIndicator(
        strokeWidth: 2,
        valueColor: color == null ? null : AlwaysStoppedAnimation(color),
      ),
    );
  }
}

/// The last thing on the page, under a rule: the way to the other screen.
class AuthFooterLink extends StatelessWidget {
  const AuthFooterLink({
    super.key,
    this.buttonKey,
    required this.label,
    required this.onPressed,
  });

  final Key? buttonKey;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: InSpacing.lg(context)),
        Divider(height: 1, thickness: 1, color: tokens.border),
        const SizedBox(height: InSpacing.sm),
        TextButton(
          key: buttonKey,
          style: TextButton.styleFrom(minimumSize: const Size(64, 44)),
          onPressed: onPressed,
          child: Text(label, textAlign: TextAlign.center),
        ),
      ],
    );
  }
}

// ─── Section label ───────────────────────────────────────────────────────

/// Names a control that isn't a field, in a field label's style.
class AuthSectionLabel extends StatelessWidget {
  const AuthSectionLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(text, style: _labelStyle(context)),
    );
  }
}

TextStyle _labelStyle(BuildContext context) => TextStyle(
  fontSize: 13,
  fontWeight: FontWeight.w500,
  color: context.inTheme.ink2,
);

// ─── Field with above-the-field label (v2 convention) ──────────────────

class AuthField extends StatefulWidget {
  const AuthField({
    super.key,
    required this.label,
    this.hint,
    this.helper,
    this.initialValue,
    this.keyboardType,
    this.errorText,
    this.obscureText = false,
    this.onChanged,
    this.onSubmitted,
    this.onEditingComplete,
    this.suffix,
    this.autofillHints,
    this.readOnly = false,
    this.autofocus = false,
    this.focusNode,
    this.textInputAction,
    this.labelTrailing,
  });

  final String label;
  final String? hint;

  /// A line under the field, until an [errorText] takes its place.
  final String? helper;
  final String? initialValue;
  final TextInputType? keyboardType;
  final String? errorText;
  final bool obscureText;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  /// Passed straight to the `TextField`. A field whose [textInputAction] is
  /// `next` but whose [onSubmitted] decides where focus goes must pass a
  /// no-op here: without it the framework runs its own `nextFocus()` *before*
  /// `onSubmitted`, which from a password field lands on the reveal button.
  final VoidCallback? onEditingComplete;
  final Widget? suffix;
  final Iterable<String>? autofillHints;

  /// Read-only fields still take part in the surrounding `AutofillGroup` with
  /// their current value (so a password manager sees the username on a
  /// two-step login's second page), but reject text an autofill tries to
  /// write into them.
  final bool readOnly;
  final bool autofocus;
  final FocusNode? focusNode;

  /// Keep this fixed for the field's lifetime: `EditableText` only pushes a
  /// new configuration to the platform when `obscureText` or `keyboardType`
  /// changes, so a `textInputAction` that flips while the keyboard is up
  /// never reaches it.
  final TextInputAction? textInputAction;

  /// Right-aligned on the label row (e.g. "Forgot your password?"). When the
  /// label and this widget don't fit on one line, this one wraps beneath.
  final Widget? labelTrailing;

  @override
  State<AuthField> createState() => _AuthFieldState();
}

class _AuthFieldState extends State<AuthField> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final label = Text(
      widget.label,
      maxLines: widget.labelTrailing == null ? null : 1,
      overflow: widget.labelTrailing == null ? null : TextOverflow.ellipsis,
      style: _labelStyle(context),
    );
    final trailing = widget.labelTrailing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: trailing == null
              ? label
              // Label left, trailing widget right; when the two don't fit on
              // one line the trailing one wraps beneath instead of either
              // being ellipsized. A `Wrap` (not a `LayoutBuilder`) so the
              // field still reports intrinsic sizes — an `AlertDialog` lays
              // its content out under `IntrinsicWidth`.
              : Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: InSpacing.sm,
                  runSpacing: 2,
                  children: [label, trailing],
                ),
        ),
        TextField(
          controller: _controller,
          focusNode: widget.focusNode,
          autofocus: widget.autofocus,
          readOnly: widget.readOnly,
          decoration: InputDecoration(
            hintText: widget.hint,
            helperText: widget.helper,
            helperMaxLines: 3,
            errorText: widget.errorText,
            // Null is one line, ellipsized: a server-URL error is a
            // sentence and its fix, and the fix was the part cut off.
            errorMaxLines: 5,
            suffixIcon: widget.suffix,
          ),
          keyboardType: widget.keyboardType,
          textInputAction: widget.textInputAction,
          obscureText: widget.obscureText,
          // An email, an address, a code or a password, shown or hidden: a
          // corrected one is a wrong one, and a revealed password must not
          // reach the keyboard's dictionary.
          autocorrect: false,
          enableSuggestions: false,
          autofillHints: widget.autofillHints,
          onChanged: widget.onChanged,
          onSubmitted: widget.onSubmitted,
          onEditingComplete: widget.onEditingComplete,
        ),
      ],
    );
  }
}

class AuthPasswordField extends StatefulWidget {
  const AuthPasswordField({
    super.key,
    required this.label,
    this.helper,
    this.initialValue,
    this.errorText,
    this.onChanged,
    this.onSubmitted,
    this.onEditingComplete,
    this.autofillHints = const [AutofillHints.password],
    this.autofocus = false,
    this.focusNode,
    this.textInputAction,
    this.labelTrailing,
  });

  final String label;

  /// See [AuthField.helper].
  final String? helper;
  final String? initialValue;
  final String? errorText;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  /// See [AuthField.onEditingComplete].
  final VoidCallback? onEditingComplete;
  final bool autofocus;
  final FocusNode? focusNode;

  /// See [AuthField.textInputAction].
  final TextInputAction? textInputAction;

  /// See [AuthField.labelTrailing].
  final Widget? labelTrailing;

  /// Autofill hints for the obscured field. Defaults to the account-password
  /// hint (the common case). Pass `null` for an obscured field that isn't the
  /// account password (e.g. a config secret) so it's excluded from the
  /// surrounding `AutofillGroup` and the OS password manager won't offer the
  /// saved login password there. (An empty list would NOT disable autofill —
  /// Flutter gates on null vs non-null, so a non-null empty list is still an
  /// enabled autofill participant, identical to the framework default.)
  final Iterable<String>? autofillHints;

  @override
  State<AuthPasswordField> createState() => _AuthPasswordFieldState();
}

class _AuthPasswordFieldState extends State<AuthPasswordField> {
  bool _obscured = true;

  @override
  Widget build(BuildContext context) {
    return AuthField(
      label: widget.label,
      helper: widget.helper,
      initialValue: widget.initialValue,
      errorText: widget.errorText,
      obscureText: _obscured,
      autofillHints: widget.autofillHints,
      autofocus: widget.autofocus,
      focusNode: widget.focusNode,
      textInputAction: widget.textInputAction,
      labelTrailing: widget.labelTrailing,
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
      onEditingComplete: widget.onEditingComplete,
      suffix: IconButton(
        tooltip: _obscured
            ? context.tr('show_password')
            : context.tr('hide_password'),
        icon: Icon(
          _obscured ? Icons.visibility_outlined : Icons.visibility_off_outlined,
          size: 18,
          color: context.inTheme.ink3,
        ),
        onPressed: () => setState(() => _obscured = !_obscured),
      ),
    );
  }
}

// ─── "── or ──" divider ──────────────────────────────────────────────────

/// Separates the email form from the other ways in. Shared by the login and
/// signup screens.
class AuthOrDivider extends StatelessWidget {
  const AuthOrDivider({super.key});

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Row(
      children: [
        Expanded(child: Divider(color: tokens.border)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: InSpacing.sm),
          child: Text(
            context.tr('or'),
            style: TextStyle(fontSize: 13, color: tokens.ink3),
          ),
        ),
        Expanded(child: Divider(color: tokens.border)),
      ],
    );
  }
}
