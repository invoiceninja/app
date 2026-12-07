import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/gallery/gallery_content.dart';
import 'package:admin/domain/gallery/gallery_import.dart';
import 'package:admin/domain/gallery/gallery_links.dart';

String _envelope(String kind, Map<String, Object?> content) => jsonEncode({
  'gallery': {'id': 'ts2', 'version': 3, 'hash': 'sha256:abc'},
  'kind': kind,
  'content': content,
});

void main() {
  group('once the gallery is live', () {
    DesignImport resolve(String s) => resolveDesignImport(s, galleryLive: true);

    test('an ID opens its item', () {
      final r = resolve('  TS2 ') as OpenGalleryImport;
      expect(r.ref, const GalleryItemRef('ts2'));
    });

    test('an item link opens its item; the URL is only parsed', () {
      final r =
          resolve('https://www.invoiceninja.org/templates/ts2/color-statement')
              as OpenGalleryImport;
      expect(r.ref, const GalleryItemRef('ts2'));
      expect(
        (resolve('https://www.invoiceninja.org/t/ts2') as OpenGalleryImport)
            .ref,
        const GalleryItemRef('ts2'),
      );
    });

    test('a set ID or link opens its set', () {
      expect(
        (resolve('s-nordic') as OpenGalleryImport).ref,
        const GallerySetRef('s-nordic'),
      );
      expect(
        (resolve('https://www.invoiceninja.org/templates/sets/s-nordic/nordic')
                as OpenGalleryImport)
            .ref,
        const GallerySetRef('s-nordic'),
      );
    });

    test('design JSON keeps today\'s flow, untouched', () {
      const json = '{"name":"Mine","design":{"body":"<b>x</b>"}}';
      expect((resolve(json) as DesignJsonImport).json, json);
    });

    test(
      'an email style envelope opens its page, which says where it goes',
      () {
        final r =
            resolve(_envelope('email_style', {'email_style_custom': r'$body'}))
                as OpenGalleryImport;
        expect(r.ref, const GalleryItemRef('ts2'));
      },
    );
  });

  test('before the gallery is live, an ID or link is just text, as it was', () {
    for (final s in ['ts2', 'https://www.invoiceninja.org/t/ts2']) {
      expect(
        (resolveDesignImport(s, galleryLive: false) as DesignJsonImport).json,
        s,
      );
    }
  });

  group('a gallery envelope ("Copy design code")', () {
    test('a template imports as a template, with its entities', () {
      final r =
          resolveDesignImport(
                _envelope('template', {
                  'design': {'body': '<b>x</b>', 'header': ''},
                  'entities': 'client',
                }),
                galleryLive: false,
              )
              as DesignJsonImport;
      final json = jsonDecode(r.json) as Map;
      expect(json['is_template'], isTrue);
      expect(json['entities'], 'client');
      expect((json['design'] as Map)['body'], '<b>x</b>');
      expect(json.containsKey('gallery'), isFalse);
    });

    test('a block design keeps its blocks inside the design', () {
      final r =
          resolveDesignImport(
                _envelope('design', {
                  'design': {'body': ''},
                  'blocks': [
                    {'id': 'b1', 'type': 'text'},
                  ],
                }),
                galleryLive: true,
              )
              as DesignJsonImport;
      final json = jsonDecode(r.json) as Map;
      expect(json['is_template'], isFalse);
      expect((json['design'] as Map)['blocks'], hasLength(1));
    });
  });

  test('a style envelope before the gallery is live is no design, not a '
      'blank one', () {
    expect(
      resolveDesignImport(
        _envelope('portal_style', {'portal_custom_css': ':root{}'}),
        galleryLive: false,
      ),
      isA<NotADesignImport>(),
    );
  });

  test(
    'a template envelope drops blocks: they would make it a plain design',
    () {
      final r =
          resolveDesignImport(
                _envelope('template', {
                  'design': {'body': '<b>x</b>'},
                  'blocks': [
                    {'id': 'b1'},
                  ],
                  'entities': 'client',
                }),
                galleryLive: true,
              )
              as DesignJsonImport;
      final json = jsonDecode(r.json) as Map;
      expect(json['is_template'], isTrue);
      expect((json['design'] as Map).containsKey('blocks'), isFalse);
    },
  );

  test('an Invoice Ninja id is not taken for a gallery ID', () {
    expect(
      resolveDesignImport('Wpmbk5ezJn', galleryLive: true),
      isA<DesignJsonImport>(),
    );
    // A docs code in capitals still is.
    expect(
      resolveDesignImport('TS2', galleryLive: true),
      isA<OpenGalleryImport>(),
    );
  });

  test('designJsonFromEnvelope: the website code for the visual designer', () {
    expect(designJsonFromEnvelope('{"design":{"body":""}}'), isNull);
    expect(
      designJsonFromEnvelope(
        _envelope('email_style', {'email_style_custom': r'$body'}),
      ),
      isNull,
    );
    final json =
        jsonDecode(
              designJsonFromEnvelope(
                _envelope('design', {
                  'design': {'body': ''},
                  'blocks': [
                    {'id': 'b1'},
                  ],
                }),
              )!,
            )
            as Map;
    expect((json['design'] as Map)['blocks'], hasLength(1));
  });

  group('a visual design', () {
    const content = <String, Object?>{
      'design': {'includes': '', 'header': '', 'body': '', 'footer': ''},
      'blocks': [
        {'id': 'b1', 'type': 'text'},
      ],
      'documentSettings': {'pageSize': 'a4'},
      'customCss': 'p{}',
      'templateId': '',
    };

    test('is stored as Invoice Ninja stores it: blocks and settings inside '
        'the design', () {
      final design = designFromGalleryContent(content, template: false)!;
      expect(design['blocks'], hasLength(1));
      expect(design['documentSettings'], {'pageSize': 'a4'});
      expect(design['customCss'], 'p{}');
      expect(design.containsKey('templateId'), isFalse, reason: 'empty');
    });

    test('keeps them pasted as design code', () {
      final json = designJsonFromEnvelope(
        jsonEncode({
          'gallery': {'id': 'vis1'},
          'kind': 'design',
          'content': content,
        }),
      );
      final design = (jsonDecode(json!) as Map)['design'] as Map;
      expect(design['documentSettings'], {'pageSize': 'a4'});
    });

    test(
      'settings without blocks are left out, and a template has neither',
      () {
        expect(
          designFromGalleryContent({
            ...content,
            'blocks': <Object>[],
          }, template: false)!.keys,
          ['includes', 'header', 'body', 'footer'],
        );
        expect(designFromGalleryContent(content, template: true)!.keys, [
          'includes',
          'header',
          'body',
          'footer',
        ]);
      },
    );
  });
}
