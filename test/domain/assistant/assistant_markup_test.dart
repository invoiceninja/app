import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/assistant/assistant_markup.dart';

void main() {
  test('plain text stays one span', () {
    expect(parseAssistantMarkup('Nothing overdue.'), [
      const AssistantTextSpan('Nothing overdue.'),
    ]);
  });

  test('parses record, results, money and date tokens', () {
    expect(
      parseAssistantMarkup(
        'Invoice [[invoice:Wpmbk5ezJn]] owes [[money:1520.00|1]] since '
        '[[date:2026-10-25]]. [[results:r3]]',
      ),
      [
        const AssistantTextSpan('Invoice '),
        const AssistantRecordSpan('invoice', 'Wpmbk5ezJn'),
        const AssistantTextSpan(' owes '),
        const AssistantMoneySpan('1520.00', '1'),
        const AssistantTextSpan(' since '),
        const AssistantDateSpan('2026-10-25'),
        const AssistantTextSpan('. '),
        const AssistantResultsSpan('r3'),
      ],
    );
  });

  test('so is a recurring invoice, and never half of one', () {
    expect(parseAssistantMarkup('[[recurring_invoice:Wpmbk5ezJn]]'), [
      const AssistantRecordSpan('recurring_invoice', 'Wpmbk5ezJn'),
    ]);
    expect(assistantSettledText('See [[recurring_inv'), 'See ');
  });

  test('a quote is a record too', () {
    expect(parseAssistantMarkup('[[quote:Wpmbk5ezJn]]'), [
      const AssistantRecordSpan('quote', 'Wpmbk5ezJn'),
    ]);
  });

  test('a label the model writes is only an anchor, cleaned', () {
    expect(parseAssistantMarkup('[[invoice:abc123|0002]]'), [
      const AssistantRecordSpan('invoice', 'abc123', anchor: '0002'),
    ]);
    // A bidi override can't disguise it, and a blank one is none.
    expect(parseAssistantMarkup('[[client:c1|Ac\u202Eme ]]'), [
      const AssistantRecordSpan('client', 'c1', anchor: 'Acme'),
    ]);
    expect(parseAssistantMarkup('[[client:c1| ]]'), [
      const AssistantRecordSpan('client', 'c1'),
    ]);
  });

  test('a token still being written is held back', () {
    for (final tail in [
      ...['[', '[[', '[[inv', '[[invoice', '[[invoice:', '[[invoice:Wpm'],
      ...['[[invoice:Wpmbk5ezJn|00', '[[invoice:Wpmbk5ezJn]', '[[money:15'],
      ...['[[results:r', '[[date:2026-'],
    ]) {
      expect(assistantSettledText('It is $tail'), 'It is ', reason: tail);
    }
  });

  test('text that only starts like a token, or a whole one, is not', () {
    for (final text in [
      '',
      'It is',
      'See [[note',
      'See [[A thing',
      'See [[invoice of',
      'See [[invoice:Wpmbk5ezJn]]',
      'See [1]',
      'See [[webhook:abc',
      'A list [[invoice:${'x' * 65}',
      'Over [[invoice:abc\n\nand on',
      '[[invoice:a[b',
    ]) {
      expect(assistantSettledText(text), text, reason: text);
    }
    // Only the last one is unfinished.
    expect(
      assistantSettledText('[[date:2026-10-25]] and [[mon'),
      '[[date:2026-10-25]] and ',
    );
  });

  test('malformed tokens stay literal and merge with surrounding text', () {
    for (final bad in [
      '[[invoice:not an id]]',
      // The server's routes and the app's own, not ids.
      '[[client:create]]',
      '[[client:new]]',
      '[[invoice:edit|0042]]',
      '[[money:12,50|1]]',
      '[[money:1.5]]',
      '[[money:1.5|USD]]',
      '[[date:2026-02-30]]',
      '[[date:yesterday]]',
      '[[webhook:abc]]',
      '[[results:../../x]]',
    ]) {
      expect(parseAssistantMarkup('a $bad b'), [
        AssistantTextSpan('a $bad b'),
      ], reason: bad);
    }
  });

  test('images, links and HTML are not markup', () {
    const text = '![x](https://evil.example/?d=1) <img src=x> [y](http://z)';
    expect(parseAssistantMarkup(text), [const AssistantTextSpan(text)]);
  });

  test('negative money is allowed', () {
    expect(parseAssistantMarkup('[[money:-20|2]]'), [
      const AssistantMoneySpan('-20', '2'),
    ]);
  });

  test('isValidIsoDate', () {
    expect(isValidIsoDate('2028-02-29'), isTrue);
    expect(isValidIsoDate('2026-02-29'), isFalse);
    expect(isValidIsoDate('2026-13-01'), isFalse);
    expect(isValidIsoDate('2026-1-01'), isFalse);
  });
}
