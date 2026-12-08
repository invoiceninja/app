// The consent sentence on sign-up: in the user's language, with each document
// a link a keyboard can reach, wherever that language puts it.

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/legal_links.dart';

import '../../../../_localization_helper.dart';

class _Delegate extends LocalizationsDelegate<Localization> {
  const _Delegate(this.sentence);

  final String? sentence;

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<Localization> load(Locale locale) => SynchronousFuture(
    Localization.forTesting(
      strings: {...enStrings(), 'signup_terms_sentence': ?sentence},
      pending: pendingStrings(),
    ),
  );

  @override
  bool shouldReload(LocalizationsDelegate<Localization> old) => false;
}

void main() {
  Future<void> pump(WidgetTester tester, {String? sentence}) =>
      tester.pumpWidget(
        MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: [_Delegate(sentence)],
          home: const Scaffold(body: Center(child: LegalConsent())),
        ),
      );
  final terms = find.byKey(const ValueKey('legal_terms_of_service'));
  final privacy = find.byKey(const ValueKey('legal_privacy_policy'));

  testWidgets('says it once, with both documents linked', (tester) async {
    await pump(tester);
    expect(
      tester
          .widget<RichText>(
            find.byWidgetPredicate(
              (w) =>
                  w is RichText &&
                  w.text.toPlainText().startsWith('By creating an account'),
            ),
          )
          .text
          .toPlainText(),
      'By creating an account you agree to our ￼ and ￼.',
    );
    expect(find.text('Terms of Service'), findsOneWidget);
    expect(find.text('Privacy Policy'), findsOneWidget);
    for (final link in [terms, privacy]) {
      expect(
        Focus.of(
          tester.element(
            find.descendant(of: link, matching: find.byType(Text)),
          ),
        ).canRequestFocus,
        isTrue,
      );
    }
  });

  testWidgets("a language's own order is kept", (tester) async {
    await pump(tester, sentence: ':privacy, :terms: agreed.');
    expect(
      tester.getTopLeft(privacy).dx,
      lessThan(tester.getTopLeft(terms).dx),
    );
  });

  testWidgets(
    'a finger can hit each link',
    (tester) async {
      await pump(tester);
      expect(tester.getSize(terms).height, greaterThanOrEqualTo(30));
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
}
