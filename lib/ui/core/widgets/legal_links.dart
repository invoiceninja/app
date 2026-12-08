import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/utils/external_url.dart';

/// Invoice Ninja's privacy policy and terms of service, the pages the hosted
/// landing page links (`tools/web_deploy/landing/apps.json`).
const String kPrivacyPolicyUrl = 'https://invoiceninja.com/privacy-policy/';
const String kTermsOfServiceUrl = 'https://invoiceninja.com/terms/';

/// The privacy policy and terms of service as two buttons that open in the
/// browser. The App Store wants both reachable inside the app (App Review
/// 5.1.1(i), and 3.1.2 wherever a subscription is sold), and a link inside a
/// sentence is too small to hit with a finger, so each is a button of its own.
/// A link that doesn't open says so in a toast ([openExternalUrl]).
class LegalLinks extends StatelessWidget {
  const LegalLinks({
    super.key,
    this.alignment = WrapAlignment.start,
    this.buttonStyle,
  });

  final WrapAlignment alignment;

  /// Overrides the theme's text-button style (About's quieter footer links).
  final ButtonStyle? buttonStyle;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: alignment,
      children: [
        TextButton(
          key: const ValueKey('legal_privacy_policy'),
          style: buttonStyle,
          onPressed: () => openExternalUrl(context, kPrivacyPolicyUrl),
          child: Text(context.tr('privacy_policy')),
        ),
        TextButton(
          key: const ValueKey('legal_terms_of_service'),
          style: buttonStyle,
          onPressed: () => openExternalUrl(context, kTermsOfServiceUrl),
          child: Text(context.tr('terms_of_service')),
        ),
      ],
    );
  }
}

/// "By creating an account you agree to our Terms of Service and Privacy
/// Policy", whichever button creates it, with each document a link.
///
/// The sentence carries `:terms` and `:privacy`, so every language puts them
/// where its own grammar does. Each link is a widget rather than a tappable
/// span: Tab reaches it, and on touch it has a finger's height
/// ([LegalLinks] is a pair of buttons for the same reason).
class LegalConsent extends StatelessWidget {
  const LegalConsent({super.key});

  // Private-use characters, in no translation: where each link goes.
  static const String _termsMark = '\uE000';
  static const String _privacyMark = '\uE001';

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final style = TextStyle(fontSize: 13, height: 1.5, color: tokens.ink2);
    final sentence = context.tr('signup_terms_sentence', {
      'terms': _termsMark,
      'privacy': _privacyMark,
    });
    final spans = <InlineSpan>[];
    sentence.splitMapJoin(
      RegExp('$_termsMark|$_privacyMark'),
      onMatch: (m) {
        final terms = m[0] == _termsMark;
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            child: _LegalLink(
              key: ValueKey(
                terms ? 'legal_terms_of_service' : 'legal_privacy_policy',
              ),
              label: context.tr(terms ? 'terms_of_service' : 'privacy_policy'),
              url: terms ? kTermsOfServiceUrl : kPrivacyPolicyUrl,
              style: style,
            ),
          ),
        );
        return '';
      },
      onNonMatch: (text) {
        spans.add(TextSpan(text: text));
        return '';
      },
    );
    return Text.rich(
      TextSpan(style: style, children: spans),
      textAlign: TextAlign.center,
    );
  }
}

class _LegalLink extends StatelessWidget {
  const _LegalLink({
    super.key,
    required this.label,
    required this.url,
    required this.style,
  });

  final String label;
  final String url;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Semantics(
      link: true,
      child: InkWell(
        onTap: () => openExternalUrl(context, url),
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(InRadii.r1),
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: Env.isTouchPrimary ? 6 : 2),
          child: Text(
            label,
            style: style.copyWith(
              color: tokens.ink,
              decoration: TextDecoration.underline,
              decorationColor: tokens.ink3,
            ),
          ),
        ),
      ),
    );
  }
}
