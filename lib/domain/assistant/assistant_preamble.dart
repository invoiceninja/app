import 'package:admin/domain/assistant/assistant_markup.dart';

/// The longest a turn's text may be and still be taken for small talk before
/// a lookup. Until a turn's text is longer than this the transcript holds it
/// back, so words about to be dropped are never seen.
const int kAssistantPreambleMax = 80;

/// Whether [text], which a model turn wrote before calling a tool, only
/// announces the call ("Checking.", "Let me look that up."): the tool row
/// already says so, and merged into the answer it reads as a false start.
///
/// Short text is always that. Longer text is an answer, kept, unless it opens
/// like an announcement and states nothing (no figure). Text with markup (a
/// record, a result list) is an answer whatever its length.
bool isAssistantPreamble(String text) {
  final t = text.trim();
  if (t.isEmpty) return true;
  if (hasAssistantMarkup(t)) return false;
  if (t.length <= kAssistantPreambleMax) return true;
  return t.length <= 2 * kAssistantPreambleMax &&
      _announcement.hasMatch(t) &&
      !_figure.hasMatch(t);
}

/// Whether [text] holds a token the app draws (a record, rows, an amount).
bool hasAssistantMarkup(String text) =>
    text.contains('[[') &&
    parseAssistantMarkup(text).any((s) => s is! AssistantTextSpan);

// English only, on purpose: it decides only long text, where a miss keeps a
// sentence the user can read past.
final RegExp _announcement = RegExp(
  r'^(sure|ok(ay)?|of course|got it|right|great)?[\s,.!:]*'
  r"(let me|let's|i['’]ll|i will|i['’]m going to|i am going to|"
  r'checking|looking|searching|fetching|pulling|finding|one moment)\b',
  caseSensitive: false,
);
final RegExp _figure = RegExp(r'\d');
