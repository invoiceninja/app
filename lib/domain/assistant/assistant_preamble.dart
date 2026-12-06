import 'package:admin/domain/assistant/assistant_markup.dart';

/// The longest a turn's text may be and still be taken for small talk before
/// a lookup. Until a turn's text is longer than this the transcript holds it
/// back, so words about to be dropped are never seen.
const int kAssistantPreambleMax = 80;

/// Whether [text], which a model turn wrote before calling a tool, only
/// announces the call ("Checking.", "Let me look that up."): the tool row
/// already says so, and merged into the answer it reads as a false start.
///
/// Losing a real sentence is worse than showing a "Checking.", so text with a
/// figure or markup (a record, a result list) always stays. [mayAnswer]: the
/// turn can be saying something (it proposes a change, or follows a read), so
/// only an announcement goes; otherwise any short text does.
bool isAssistantPreamble(String text, {bool mayAnswer = false}) {
  final t = text.trim();
  if (t.isEmpty) return true;
  if (hasAssistantMarkup(t) || _figure.hasMatch(t)) return false;
  if (!mayAnswer && t.length <= kAssistantPreambleMax) return true;
  return t.length <= 2 * kAssistantPreambleMax && _announcement.hasMatch(t);
}

/// Whether [text] holds a token the app draws (a record, rows, an amount).
bool hasAssistantMarkup(String text) =>
    text.contains('[[') &&
    parseAssistantMarkup(text).any((s) => s is! AssistantTextSpan);

// One clause about looking something up, with nothing after it: "I'll leave
// out Acme's" is no lookup, and "Checking. It's already paid" says something.
// English only, on purpose: a miss keeps a sentence the user can read past.
final RegExp _announcement = RegExp(
  r'^((sure|ok(ay)?|of course|got it|right|great)\b[\s,.!:]*)?'
  r"((let me|let['’]s|i['’]ll|i will|i['’]m going to|i am going to)\s+"
  r'((just|first|now|also|quickly)\s+)?'
  r'(check|look|search|fetch|pull|find|see|go|take a look)\b'
  r'|(checking|looking|searching|fetching|pulling|finding|one moment)\b)'
  r'[^.,;:!?—–\n]*[.…!]*$',
  caseSensitive: false,
);
final RegExp _figure = RegExp(r'\p{Nd}', unicode: true);
