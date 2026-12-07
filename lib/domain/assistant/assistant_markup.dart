/// The inline markup the AI assistant's system prompt asks the model to use
/// (docs/ai-assistant.md), parsed into typed spans the transcript renderer
/// draws.
///
/// The model never writes a label the app trusts: a record span carries the
/// type and id, and the renderer looks the label up in what was read or in
/// Drift — so text planted in a record cannot make one invoice read as
/// another. Words the model wrote for a record ([AssistantRecordSpan.anchor])
/// are the last resort, for one the app knows nothing about. Money and dates
/// arrive raw and are formatted by the app's `Formatter`.
///
/// Anything that does not parse cleanly stays plain text, exactly as written.
/// Images, HTML and links are not markup here; the renderer shows them as the
/// literal characters.
library;

import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/result_projector.dart';

/// The record types a `[[type:id]]` span may name.
const Set<String> kAssistantRecordTypes = {
  'invoice',
  'quote',
  'recurring_invoice',
  'client',
  'payment',
  'product',
  'vendor',
  'expense',
  'project',
  'task',
};

sealed class AssistantSpan {
  const AssistantSpan();
}

/// Plain text, shown verbatim.
class AssistantTextSpan extends AssistantSpan {
  const AssistantTextSpan(this.text);
  final String text;

  @override
  bool operator ==(Object other) =>
      other is AssistantTextSpan && other.text == text;
  @override
  int get hashCode => text.hashCode;
  @override
  String toString() => 'Text($text)';
}

/// `[[invoice:<id>]]` — a chip that opens the record.
class AssistantRecordSpan extends AssistantSpan {
  const AssistantRecordSpan(this.type, this.id, {this.anchor});
  final String type;
  final String id;

  /// What the model called it (`[[invoice:id|0042]]`), cleaned: shown only
  /// when neither the conversation nor the device can name the record.
  final String? anchor;

  @override
  bool operator ==(Object other) =>
      other is AssistantRecordSpan &&
      other.type == type &&
      other.id == id &&
      other.anchor == anchor;
  @override
  int get hashCode => Object.hash(type, id, anchor);
  @override
  String toString() => 'Record($type:$id${anchor == null ? '' : '|$anchor'})';
}

/// `[[results:<ref>]]` — the rows of a projected list result.
class AssistantResultsSpan extends AssistantSpan {
  const AssistantResultsSpan(this.ref);
  final String ref;

  @override
  bool operator ==(Object other) =>
      other is AssistantResultsSpan && other.ref == ref;
  @override
  int get hashCode => ref.hashCode;
  @override
  String toString() => 'Results($ref)';
}

/// `[[money:<amount>|<currency_id>]]`. [amount] is the decimal string as
/// written (validated), never a double.
class AssistantMoneySpan extends AssistantSpan {
  const AssistantMoneySpan(this.amount, this.currencyId);
  final String amount;
  final String currencyId;

  @override
  bool operator ==(Object other) =>
      other is AssistantMoneySpan &&
      other.amount == amount &&
      other.currencyId == currencyId;
  @override
  int get hashCode => Object.hash(amount, currencyId);
  @override
  String toString() => 'Money($amount|$currencyId)';
}

/// `[[date:YYYY-MM-DD]]`. [iso] is a validated calendar date.
class AssistantDateSpan extends AssistantSpan {
  const AssistantDateSpan(this.iso);
  final String iso;

  @override
  bool operator ==(Object other) =>
      other is AssistantDateSpan && other.iso == iso;
  @override
  int get hashCode => iso.hashCode;
  @override
  String toString() => 'Date($iso)';
}

final RegExp _token = RegExp(r'\[\[([a-z_]+):([^\[\]]{1,64})\]\]');
final RegExp _ref = RegExp(r'^[A-Za-z0-9_-]{1,16}$');
final RegExp _decimal = RegExp(r'^-?\d{1,15}(\.\d{1,6})?$');
final RegExp _currencyId = RegExp(r'^\d{1,4}$');
final RegExp _isoDate = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

/// Splits [text] into spans. Adjacent text runs are merged, so a malformed
/// token reads as part of the sentence around it.
List<AssistantSpan> parseAssistantMarkup(String text) {
  final spans = <AssistantSpan>[];
  final buffer = StringBuffer();

  void flush() {
    if (buffer.isEmpty) return;
    spans.add(AssistantTextSpan(buffer.toString()));
    buffer.clear();
  }

  var at = 0;
  for (final match in _token.allMatches(text)) {
    buffer.write(text.substring(at, match.start));
    at = match.end;
    final span = _spanFor(match.group(1)!, match.group(2)!);
    if (span == null) {
      buffer.write(match.group(0));
    } else {
      flush();
      spans.add(span);
    }
  }
  buffer.write(text.substring(at));
  flush();
  return spans;
}

AssistantSpan? _spanFor(String kind, String body) {
  if (kAssistantRecordTypes.contains(kind)) {
    final bar = body.indexOf('|');
    final id = bar < 0 ? body : body.substring(0, bar);
    if (!kAssistantRecordId.hasMatch(id)) return null;
    final anchor = bar < 0
        ? ''
        : assistantCleanText(
            body.substring(bar + 1),
            max: AssistantResultProjector.maxLineLength,
          );
    return AssistantRecordSpan(
      kind,
      id,
      anchor: anchor.isEmpty ? null : anchor,
    );
  }
  switch (kind) {
    case 'results':
      return _ref.hasMatch(body) ? AssistantResultsSpan(body) : null;
    case 'money':
      final parts = body.split('|');
      if (parts.length != 2) return null;
      final amount = parts[0].trim();
      final currency = parts[1].trim();
      if (!_decimal.hasMatch(amount) || !_currencyId.hasMatch(currency)) {
        return null;
      }
      return AssistantMoneySpan(amount, currency);
    case 'date':
      return isValidIsoDate(body) ? AssistantDateSpan(body) : null;
  }
  return null;
}

/// [text] so far, without a token at its end that is still being written:
/// while a reply streams its characters would show as they are. Bounded, so
/// text that only starts like one still appears.
String assistantSettledText(String text) {
  final at = text.lastIndexOf('[[');
  if (at >= 0) {
    final m = _unfinishedToken.firstMatch(text.substring(at));
    final kind = m?.group(1) ?? '';
    if (m != null &&
        (m.group(2) == null
            ? _kinds.any((k) => k.startsWith(kind))
            : _kinds.contains(kind))) {
      return text.substring(0, at);
    }
  }
  return text.endsWith('[') ? text.substring(0, text.length - 1) : text;
}

const Set<String> _kinds = {
  ...kAssistantRecordTypes,
  'results',
  'money',
  'date',
};
final RegExp _unfinishedToken = RegExp(
  r'^\[\[([a-z_]*)(:[^\[\]\n]{0,64}\]?)?$',
);

/// True for a real calendar date written `YYYY-MM-DD` (rejects 2026-02-30).
bool isValidIsoDate(String value) {
  final m = _isoDate.firstMatch(value);
  if (m == null) return false;
  final y = int.parse(m.group(1)!);
  final mo = int.parse(m.group(2)!);
  final d = int.parse(m.group(3)!);
  if (mo < 1 || mo > 12 || d < 1) return false;
  final dt = DateTime.utc(y, mo, d);
  return dt.year == y && dt.month == mo && dt.day == d;
}
