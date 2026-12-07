import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/gallery/gallery_models.dart';
import 'package:admin/domain/gallery/gallery_by_hand.dart';
import 'package:admin/domain/gallery/gallery_presentation.dart';

GalleryItem _item({
  GalleryKind kind = GalleryKind.template,
  List<String> worksFor = const [],
  List<String> runsOn = const [],
  String minVersion = '5.14.0',
  Map<String, Object?>? content,
}) => GalleryItem(
  id: 'ts2',
  version: 3,
  kind: kind,
  name: 'Color statement',
  url: 'https://www.invoiceninja.org/templates/ts2/color-statement',
  creator: const GalleryCreator(name: 'Invoice Ninja', official: true),
  worksFor: worksFor,
  runsOn: runsOn,
  minVersion: minVersion,
  content: content,
);

void main() {
  group('galleryKindKeys', () {
    test('a template for quotes says quotes, not invoices', () {
      expect(galleryKindKeys(_item(worksFor: ['quote', 'run_template'])), [
        'run_template',
        'gallery_also_quotes',
      ]);
    });

    test('an invoice design', () {
      expect(
        galleryKindKeys(
          _item(
            kind: GalleryKind.design,
            worksFor: ['invoice', 'quote', 'credit', 'purchase_order'],
          ),
        ),
        ['gallery_kind_invoice_design'],
      );
    });

    test('a statement', () {
      expect(galleryKindKeys(_item(worksFor: ['statement'])), ['statement']);
    });

    test('a statement verified as an invoice too', () {
      expect(galleryKindKeys(_item(worksFor: ['statement', 'invoice'])), [
        'statement',
        'gallery_also_invoices',
      ]);
    });

    test('email and portal styles', () {
      expect(
        galleryKindKeys(
          _item(kind: GalleryKind.emailStyle, worksFor: ['email']),
        ),
        ['gallery_kind_email_style'],
      );
      expect(
        galleryKindKeys(
          _item(kind: GalleryKind.portalStyle, worksFor: ['portal']),
        ),
        ['gallery_kind_portal_style'],
      );
    });
  });

  group('galleryWorksFor', () {
    test('a design names every document picker it fits', () {
      expect(
        galleryWorksFor(
          _item(kind: GalleryKind.design, worksFor: ['invoice', 'quote']),
        ),
        [
          const GalleryWorksForRow(
            label: ['invoices', 'quotes'],
            where: ['settings', 'invoice_design'],
            settings: ['invoice_design', 'quote_design'],
          ),
        ],
      );
    });

    test('a statement points at Statement Design', () {
      expect(galleryWorksFor(_item(worksFor: ['statement'])), [
        const GalleryWorksForRow(
          label: ['gallery_for_statements'],
          where: ['settings', 'invoice_design', 'statement_design'],
        ),
      ]);
    });

    test('a receipt says when it is attached', () {
      final rows = galleryWorksFor(_item(worksFor: ['payment_receipt']));
      expect(rows.single.noteKey, 'gallery_receipt_note');
      expect(rows.single.where.last, 'payment_receipt_design');
    });

    test('Run template names the list it runs from', () {
      final row = galleryWorksFor(
        _item(worksFor: ['run_template'], runsOn: ['project']),
      ).single;
      expect(row.label, ['projects']);
      expect(row.whereParams, {'records': 'projects'});
    });

    test('a report names its report', () {
      final row = galleryWorksFor(
        _item(worksFor: ['report'], runsOn: ['invoice']),
      ).single;
      expect(row.where, ['reports', 'invoices']);
    });

    test('email and portal point at their settings', () {
      expect(galleryWorksFor(_item(worksFor: ['email'])).single.where, [
        'settings',
        'email_settings',
        'email_design',
      ]);
      expect(galleryWorksFor(_item(worksFor: ['portal'])).single.where, [
        'settings',
        'client_portal',
        'customize',
      ]);
    });
  });

  group('galleryRequiresVersion', () {
    test('nothing at or below the baseline', () {
      expect(galleryRequiresVersion(_item(minVersion: '5.14.0')), isNull);
      expect(galleryRequiresVersion(_item(minVersion: '5.13.2')), isNull);
      expect(galleryRequiresVersion(_item(minVersion: '')), isNull);
    });

    test('above it, the short version', () {
      expect(galleryRequiresVersion(_item(minVersion: '5.15.0')), '5.15');
      expect(galleryRequiresVersion(_item(minVersion: '5.14.3')), '5.14.3');
    });

    test('compareSemver reads numbers, not strings', () {
      expect(compareSemver('5.9.0', '5.14.0'), lessThan(0));
      expect(compareSemver('5.14', '5.14.0'), 0);
      expect(compareSemver('6.0.0', '5.99.99'), greaterThan(0));
    });
  });

  group('galleryByHandCode', () {
    test('a template is the Custom Designs export, still a template', () {
      final code = galleryByHandCode(
        _item(
          content: {
            'design': {'body': '<b>x</b>', 'header': '', 'footer': ''},
            'entities': 'client',
          },
        ),
      );
      final json = jsonDecode(code!) as Map;
      expect(json['name'], 'Color statement (Invoice Ninja)');
      expect(json['is_template'], isTrue);
      expect(json['entities'], 'client');
      expect((json['design'] as Map)['body'], '<b>x</b>');
    });

    test('a block design carries its blocks inside the design', () {
      final code = galleryByHandCode(
        _item(
          kind: GalleryKind.design,
          content: {
            'design': {'body': ''},
            'blocks': [
              {'id': 'a'},
            ],
          },
        ),
      );
      final json = jsonDecode(code!) as Map;
      expect(json['is_template'], isFalse);
      expect((json['design'] as Map)['blocks'], [
        {'id': 'a'},
      ]);
    });

    test('email and portal styles are their own text', () {
      expect(
        galleryByHandCode(
          _item(
            kind: GalleryKind.emailStyle,
            content: {'email_style_custom': r'<p>$body</p>'},
          ),
        ),
        r'<p>$body</p>',
      );
      expect(
        galleryByHandCode(
          _item(
            kind: GalleryKind.portalStyle,
            content: {'portal_custom_css': ':root{}'},
          ),
        ),
        ':root{}',
      );
    });

    test('no content, no code', () {
      expect(galleryByHandCode(_item()), isNull);
    });
  });

  test('every category the gallery serves today has the app\'s own words', () {
    for (final slug in [
      'invoices',
      'purchase-orders',
      'statements',
      'delivery-notes',
      'receipts',
      'run-on-demand',
      'reports',
      'email-styles',
      'client-portal-styles',
      'sets',
    ]) {
      expect(kGalleryCategoryLabelKeys[slug], isNotNull, reason: slug);
    }
  });
}
