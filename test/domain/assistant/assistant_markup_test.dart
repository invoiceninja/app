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

  test('malformed tokens stay literal and merge with surrounding text', () {
    for (final bad in [
      '[[invoice:not an id]]',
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
