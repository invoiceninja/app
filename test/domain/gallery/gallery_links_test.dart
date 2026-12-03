import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/gallery/gallery_links.dart';

void main() {
  group('parseGalleryReference', () {
    test('a bare item ID, any case', () {
      expect(parseGalleryReference('ts2'), const GalleryItemRef('ts2'));
      expect(parseGalleryReference(' TS2 '), const GalleryItemRef('ts2'));
      // Seed items are plain words.
      expect(parseGalleryReference('ledger'), const GalleryItemRef('ledger'));
    });

    test('a bare set ID', () {
      expect(
        parseGalleryReference('s-nordic'),
        const GallerySetRef('s-nordic'),
      );
    });

    test('an item page, with its slug', () {
      expect(
        parseGalleryReference(
          'https://www.invoiceninja.org/templates/ts2/color-statement',
        ),
        const GalleryItemRef('ts2'),
      );
      expect(
        parseGalleryReference(
          'https://www.invoiceninja.org/templates/TS2/color-statement/',
        ),
        const GalleryItemRef('ts2'),
      );
    });

    test('a short link', () {
      expect(
        parseGalleryReference('https://www.invoiceninja.org/t/ts2'),
        const GalleryItemRef('ts2'),
      );
      expect(
        parseGalleryReference('http://user-portal.test/t/k7m2q/'),
        const GalleryItemRef('k7m2q'),
      );
    });

    test('a set page', () {
      expect(
        parseGalleryReference(
          'https://www.invoiceninja.org/templates/sets/s-studio/studio',
        ),
        const GallerySetRef('s-studio'),
      );
    });

    test('website pages that are not items are refused', () {
      for (final url in [
        // A category page has one segment, though "statements" fits the
        // ID pattern.
        'https://www.invoiceninja.org/templates/statements/',
        'https://www.invoiceninja.org/templates/',
        'https://www.invoiceninja.org/templates/snippets/aging-table',
        'https://www.invoiceninja.org/templates/how-it-works/',
        'https://www.invoiceninja.org/creators/invoice-ninja',
      ]) {
        expect(parseGalleryReference(url), isNull, reason: url);
      }
    });

    test('JSON, prose and other schemes are not references', () {
      for (final input in [
        '{"name":"x"}',
        'my design',
        '',
        'x',
        'ftp://www.invoiceninja.org/t/ts2',
        'invoiceninja.org/t/ts2',
        'a' * 13,
      ]) {
        expect(parseGalleryReference(input), isNull, reason: input);
      }
    });
  });

  group('parseGalleryRoute', () {
    test('the gallery, an item and a set', () {
      expect(parseGalleryRoute('/gallery'), isTrue);
      expect(parseGalleryRoute('/gallery/ts2'), const GalleryItemRef('ts2'));
      expect(
        parseGalleryRoute('/gallery/set/s-studio'),
        const GallerySetRef('s-studio'),
      );
    });

    test('anything else is refused', () {
      for (final route in [
        '/gallery/ts2/edit',
        '/gallery/set/studio',
        '/gallery/set',
        '/galleryx',
        '/gallery/a',
      ]) {
        expect(parseGalleryRoute(route), isNull, reason: route);
      }
    });
  });

  test('routes', () {
    expect(const GalleryItemRef('ts2').route, '/gallery/ts2');
    expect(const GallerySetRef('s-studio').route, '/gallery/set/s-studio');
    expect(
      galleryCategoryRoute('delivery-notes'),
      '/gallery?category=delivery-notes',
    );
  });

  test('every Invoice Design picker has a Find more category', () {
    expect(kGalleryCategoryForPicker.keys, {
      'invoice_design_id',
      'quote_design_id',
      'credit_design_id',
      'purchase_order_design_id',
      'statement_design_id',
      'delivery_note_design_id',
      'payment_receipt_design_id',
      'payment_refund_design_id',
    });
  });

  test(
    'routes ignore case: a capitalised ID is sent to its lowercase route',
    () {
      expect(parseGalleryRoute('/gallery/TS2'), const GalleryItemRef('ts2'));
      expect(galleryRecordRedirect('ts2'), isNull);
      expect(galleryRecordRedirect('TS2'), '/gallery/ts2');
      expect(
        galleryRecordRedirect('S-Studio', set: true),
        '/gallery/set/s-studio',
      );
      expect(galleryRecordRedirect('s-studio', set: true), isNull);
      // A set ID on the item route moves to the set route; an item ID is no
      // set.
      expect(galleryRecordRedirect('s-studio'), '/gallery/set/s-studio');
      expect(galleryRecordRedirect('ts2', set: true), '/gallery');
      expect(galleryRecordRedirect('not an id'), '/gallery');
      expect(galleryRecordRedirect(null), '/gallery');
    },
  );
}
