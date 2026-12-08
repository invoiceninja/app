import 'package:admin/app/design_tokens.dart';
import 'package:material_ui/material_ui.dart';

/// The chat's surfaces: its page is a shade off the cards that sit on it.
extension AssistantColors on InTheme {
  Color get assistantPage =>
      brightness == Brightness.light ? surfaceAlt : surface;
  Color get assistantCard =>
      brightness == Brightness.light ? surface : surfaceAlt;
}

/// How round a card, a bubble and the composer are.
const double kAssistantRadius = InRadii.r4;

/// The chat's inset.
const double kAssistantPad = 16;

/// An amount in the chat: in the words' own face, its digits in columns.
TextStyle assistantAmountStyle({
  required Color color,
  double fontSize = 15,
  FontWeight fontWeight = FontWeight.w600,
}) => TextStyle(
  color: color,
  fontSize: fontSize,
  fontWeight: fontWeight,
  fontFeatures: const [FontFeature.tabularFigures()],
);

/// A card of the chat.
class AssistantCard extends StatelessWidget {
  const AssistantCard({super.key, required this.child, this.border});

  final Widget child;
  final Color? border;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return Material(
      color: theme.assistantCard,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kAssistantRadius),
        side: BorderSide(color: border ?? theme.border),
      ),
      child: child,
    );
  }
}

/// [text] in capitals, as [language] writes them: Turkish dots its İ, and Greek
/// capitals carry no accents.
String assistantCapitals(String text, String language) => switch (language) {
  'tr' => text.replaceAll('i', 'İ').replaceAll('ı', 'I').toUpperCase(),
  'el' => text.toUpperCase().replaceAllMapped(
    RegExp('[ΆΈΉΊΌΎΏ]'),
    (m) => 'ΑΕΗΙΟΥΩ'['ΆΈΉΊΌΎΏ'.indexOf(m[0]!)],
  ),
  _ => text.toUpperCase(),
};

/// A heading in small capitals, over a part of a card or a list of things.
class AssistantCaps extends StatelessWidget {
  const AssistantCaps(this.text, {super.key, this.color, this.level});

  final String text;
  final Color? color;

  /// Its level as a heading; null where it is none.
  final int? level;

  @override
  Widget build(BuildContext context) {
    final words = Text(
      assistantCapitals(text, Localizations.localeOf(context).languageCode),
      // Heard as written: capitals can be spelled out.
      semanticsLabel: text,
      style: TextStyle(
        color: color ?? context.inTheme.ink2,
        fontSize: 12,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.7,
      ),
    );
    if (level == null) return words;
    // A node of its own: merged, all it is merged with would be a heading.
    return Semantics(
      container: true,
      header: true,
      headingLevel: level,
      child: words,
    );
  }
}
