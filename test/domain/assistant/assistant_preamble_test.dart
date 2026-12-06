import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/assistant/assistant_preamble.dart';

void main() {
  test('small talk before a lookup is a preamble', () {
    for (final text in [
      '',
      'Checking.',
      'Let me look that up.',
      'Ich sehe nach…',
      'Sure, let me go through all of your invoices and see which of them are '
          'overdue right now.',
    ]) {
      expect(isAssistantPreamble(text), isTrue, reason: text);
    }
  });

  test('an answer is not', () {
    for (final text in [
      // Markup: a record or rows, however short.
      'Two: [[results:r1]]',
      'That is [[invoice:A1]].',
      // Longer than a line, stating something.
      'You have three overdue invoices, all from Pinecrest Hotels, and the '
          'oldest of them is more than a month late.',
      'Let me check: 3 invoices are overdue, two of them from Pinecrest '
          'Hotels, and they add up to most of it.',
      // A figure, however short.
      'You have 3 overdue.',
      'لديك ٣ فواتير متأخرة.',
    ]) {
      expect(isAssistantPreamble(text), isFalse, reason: text);
    }
  });

  test('where the turn may be saying something, only an announcement is', () {
    for (final text in [
      'Checking.',
      'Let me look that up.',
      'One moment…',
      "Sure, I'll check the payments too.",
    ]) {
      expect(isAssistantPreamble(text, mayAnswer: true), isTrue, reason: text);
    }
    for (final text in [
      "Acme hasn't paid.",
      "I left out Acme's: it is already paid.",
      "I'll leave out the draft.",
      "I'll send it to Jane instead.",
      'Let me know if you want another template.',
      "Checking. It's already paid.",
      'Marking it paid.',
      'Ich lasse den Entwurf weg.',
    ]) {
      expect(isAssistantPreamble(text, mayAnswer: true), isFalse, reason: text);
    }
  });
}
