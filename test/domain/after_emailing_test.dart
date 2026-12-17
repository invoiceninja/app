import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/after_emailing.dart';

void main() {
  group('AfterEmailingPrefs', () {
    test('round-trips every choice', () {
      const prefs = AfterEmailingPrefs(
        print: true,
        printer: ChosenPrinter(url: 'ipp://hp', name: 'HP LaserJet'),
        save: true,
        folder: r'C:\Invoices',
        folderBookmark: 'Ym9va21hcms=',
      );
      expect(AfterEmailingPrefs.decode(prefs.encode()), prefs);
    });

    test('unset, empty or unreadable is everything off', () {
      for (final raw in [null, '', 'not json', '[1]', '{"print":"yes"}']) {
        final prefs = AfterEmailingPrefs.decode(raw);
        expect(prefs.any, isFalse, reason: '$raw');
        expect(prefs.printer, isNull);
        expect(prefs.folder, '');
      }
    });

    test('clearing the printer goes back to the print dialog', () {
      const prefs = AfterEmailingPrefs(
        print: true,
        printer: ChosenPrinter(url: 'hp', name: 'HP'),
      );
      expect(prefs.copyWith(clearPrinter: true).printer, isNull);
      expect(prefs.copyWith(clearPrinter: true).print, isTrue);
    });
  });

  group('afterEmailingFileName', () {
    test('is the number, .pdf', () {
      expect(
        afterEmailingFileName(number: '0042', fallbackBase: 'x'),
        '0042.pdf',
      );
    });

    test('a number with separators or reserved characters is made safe', () {
      expect(
        afterEmailingFileName(number: 'INV/2026:7', fallbackBase: 'x'),
        'INV-2026-7.pdf',
      );
      expect(
        afterEmailingFileName(number: 'CON', fallbackBase: 'x'),
        'CON-file.pdf',
      );
    });

    test('no number: the fallback name', () {
      expect(
        afterEmailingFileName(number: ' ', fallbackBase: 'invoice_abc'),
        'invoice_abc.pdf',
      );
    });
  });
}
