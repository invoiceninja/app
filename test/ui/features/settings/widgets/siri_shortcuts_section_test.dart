import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/services/home_widget_bridge.dart';
import 'package:admin/ui/features/settings/widgets/siri_shortcuts_section.dart';

import '../../../../_localization_helper.dart';

/// Device Settings → Siri and Shortcuts (docs/timer-everywhere.md § Siri's
/// phrases): a few things to say, read back from the native phrase files in
/// the phone's language.

class _FakeBridge extends HomeWidgetBridge {
  _FakeBridge(this.phrases, {this.language = 'fr'}) : super(supported: true);

  final List<String> phrases;
  final String language;
  int asked = 0;

  @override
  Future<SiriPhrases> siriPhrases() async {
    asked++;
    return SiriPhrases(
      language: language,
      phrases: [
        for (final p in phrases)
          SiriPhrase(text: p, mayAskApp: p.contains('facture')),
      ],
    );
  }
}

void main() {
  Future<void> pump(
    WidgetTester tester,
    HomeWidgetBridge bridge, {
    required bool shown,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: SiriShortcutsSection(
              key: UniqueKey(),
              bridge: bridge,
              shown: shown,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('lists the phrases the native side reads back, unquoted', (
    tester,
  ) async {
    final bridge = _FakeBridge(const [
      'Démarre mon chrono dans Invoice Ninja',
      'Prépare une facture dans Invoice Ninja',
    ]);
    await pump(tester, bridge, shown: true);
    expect(find.text('Siri and Shortcuts'), findsOneWidget);
    expect(
      find.text('Ask Siri, or use these in the Shortcuts app:'),
      findsOneWidget,
    );
    expect(find.text('Démarre mon chrono dans Invoice Ninja'), findsOneWidget);
    expect(find.text('Prépare une facture dans Invoice Ninja'), findsOneWidget);
    expect(find.textContaining('“'), findsNothing);
    // Under the invoice phrase only, once.
    expect(find.text('Siri may ask which app the first time.'), findsOneWidget);
  });

  testWidgets("a phrase is laid out in its own language's direction", (
    tester,
  ) async {
    await pump(
      tester,
      _FakeBridge(const ['ابدأ ساعة الإيقاف في Invoice Ninja'], language: 'ar'),
      shown: true,
    );
    final text = find.text('ابدأ ساعة الإيقاف في Invoice Ninja');
    expect(Directionality.of(tester.element(text)), TextDirection.rtl);
    await pump(tester, _FakeBridge(const ['Start my timer']), shown: true);
    expect(
      Directionality.of(tester.element(find.text('Start my timer'))),
      TextDirection.ltr,
    );
  });

  testWidgets('the title shows before the phrases, never where none can be', (
    tester,
  ) async {
    final hidden = _FakeBridge(const ['Start my timer in Invoice Ninja']);
    await pump(tester, hidden, shown: false);
    expect(find.text('Siri and Shortcuts'), findsNothing);
    expect(hidden.asked, 0);
    // A settings search that lands on the card finds its title.
    await pump(tester, _FakeBridge(const []), shown: true);
    expect(find.text('Siri and Shortcuts'), findsOneWidget);
    // No "Ask Siri, or use these…:" over nothing.
    expect(
      find.text('Ask Siri, or use these in the Shortcuts app:'),
      findsNothing,
    );
  });
}
