import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/l10n/localization.dart';
import 'package:admin/utils/number_label.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => setNumberLabelLanguage('en'));

  test('a number carries a # until a language says otherwise', () {
    expect(numberLabel('0042'), '#0042');
  });

  test(
    'loading German drops it, and another language brings it back',
    () async {
      final de = await Localization.delegate.load(const Locale('de'));
      expect(numberLabel('RE-0042'), 'RE-0042');
      expect(de.lookup('payment_receipt', {'number': '7'}), 'Zahlungsbeleg 7');
      expect(de.lookup('view_expense', {'expense': '7'}), 'Ausgabe 7 ansehen');

      final fr = await Localization.delegate.load(const Locale('fr'));
      expect(numberLabel('0042'), '#0042');
      expect(fr.lookup('payment_receipt', {'number': '7'}), contains('7'));
    },
  );

  test('only a sign before a placeholder goes', () {
    expect(
      withoutNumberSigns({'a': 'Nr. # :n', 'b': 'C# und #1', 'c': 'x #:id'}),
      {'a': 'Nr. :n', 'b': 'C# und #1', 'c': 'x :id'},
    );
  });
}
