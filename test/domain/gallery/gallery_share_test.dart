import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/company_settings.dart';
import 'package:admin/data/models/domain/design.dart';
import 'package:admin/domain/gallery/gallery_share.dart';

const _company = CompanySettings(
  name: 'Brightline Studio',
  email: 'hello@brightline.example',
  phone: '+1 (206) 555-0142',
  website: 'brightline.example',
  vatNumber: 'US-99-1234567',
  address1: '48 Harbor Lane',
  city: 'Seattle',
  postalCode: '98121',
  state: 'WA',
);

Design _design({
  bool isTemplate = false,
  String body = '',
  String footer = '',
  List<String> entities = const [],
}) => Design(
  id: 'd1',
  name: 'Harbor statement',
  isCustom: true,
  isActive: true,
  isTemplate: isTemplate,
  isFree: false,
  entities: entities,
  template: DesignTemplate(body: body, footer: footer),
  updatedAt: DateTime.utc(2026),
  createdAt: DateTime.utc(2026),
  archivedAt: null,
  isDeleted: false,
);

void main() {
  group('what is sent', () {
    test('a plain design: its sections, no blocks key, no entities', () {
      final draft = shareDraftFromDesign(_design(body: '<b>x</b>'));
      expect(draft.kind, GalleryShareKind.design);
      expect(draft.name, 'Harbor statement');
      final design = draft.content['design']! as Map;
      expect(design['body'], '<b>x</b>');
      for (final key in ['includes', 'header', 'footer']) {
        expect(design[key], '', reason: key);
      }
      expect(draft.content.containsKey('blocks'), isFalse);
      expect(draft.content.containsKey('entities'), isFalse);
    });

    test('a template: its entities, as the server stores them', () {
      final draft = shareDraftFromDesign(
        _design(isTemplate: true, entities: ['client']),
      );
      expect(draft.kind, GalleryShareKind.template);
      expect(draft.content['entities'], 'client');
      expect(draft.toJson()['kind'], 'template');
    });

    test('a portal style is its CSS only', () {
      final draft = shareDraftFromPortalCss(':root{}');
      expect(draft.content, {'portal_custom_css': ':root{}'});
      expect(draft.kind.wire, 'portal_style');
    });
  });

  group('the privacy check', () {
    test('finds the company name and offers its placeholder', () {
      final draft = shareDraftFromDesign(
        _design(
          body: '<h1>Brightline Studio</h1>\n<p>brightline studio rocks</p>',
        ),
      );
      final findings = checkPrivacy(draft, _company);
      final name = findings.singleWhere(
        (f) => f.labelKey == 'gallery_privacy_company_name',
      );
      expect(name.count, 2);
      expect(name.locations.map((l) => l.line), [1, 2]);
      expect(name.fix, PrivacyFix.placeholder);
      expect(name.placeholder, r'$company.name');

      final fixed = applyPrivacyFix(draft, name);
      expect(
        (fixed.content['design']! as Map)['body'],
        '<h1>\$company.name</h1>\n<p>\$company.name rocks</p>',
      );
    });

    test('a postal code inside a longer number is not the postal code', () {
      final draft = shareDraftFromDesign(
        _design(body: 'Order 1981210 · zip 98121'),
      );
      final postal = checkPrivacy(
        draft,
        _company,
      ).where((f) => f.placeholder == r'$company.postal_code');
      expect(postal.single.count, 1);
    });

    test('the email is found once, as the company email, not twice', () {
      final draft = shareDraftFromDesign(
        _design(footer: 'Write to hello@brightline.example'),
      );
      final findings = checkPrivacy(draft, _company);
      expect(
        findings.where((f) => f.labelKey == 'gallery_privacy_email'),
        hasLength(1),
      );
      expect(
        findings.where((f) => f.labelKey == 'gallery_privacy_other_email'),
        isEmpty,
      );
      // `brightline.example` inside the address is not the website.
      expect(
        findings.where((f) => f.labelKey == 'gallery_privacy_website'),
        isEmpty,
      );
    });

    test('someone else\'s email and a bank account are offered for removal', () {
      final draft = shareDraftFromEmailStyle(
        r'<p>$body</p><p>maya@harlowfinch.example · GB29 NWBK 6016 1331 9268 19</p>',
      );
      final findings = checkPrivacy(draft, _company);
      final other = findings.singleWhere(
        (f) => f.labelKey == 'gallery_privacy_other_email',
      );
      expect(other.fix, PrivacyFix.remove);
      final iban = findings.singleWhere(
        (f) => f.labelKey == 'gallery_privacy_bank_account',
      );
      final fixed = applyPrivacyFix(draft, iban);
      expect(fixed.content['email_style_custom'], isNot(contains('GB29')));
    });

    test('a big embedded image is offered the logo placeholder; an icon is '
        'not', () {
      final big = 'data:image/png;base64,${'A' * 4000}';
      final small = 'data:image/png;base64,${'B' * 100}';
      final draft = shareDraftFromDesign(
        _design(body: '<img src="$big"><img src="$small">'),
      );
      final image = checkPrivacy(
        draft,
        _company,
      ).singleWhere((f) => f.labelKey == 'gallery_privacy_image');
      expect(image.count, 1);
      final body =
          (applyPrivacyFix(draft, image).content['design']! as Map)['body']
              as String;
      expect(body, contains(r'<img src="$company.logo">'));
      expect(body, contains(small));
    });

    test('a template is code: findings point, nothing is rewritten', () {
      final draft = shareDraftFromDesign(
        _design(
          isTemplate: true,
          entities: ['client'],
          body: '{{ "Brightline Studio" }}',
        ),
      );
      final finding = checkPrivacy(draft, _company).single;
      expect(finding.fix, PrivacyFix.none);
      expect(identical(applyPrivacyFix(draft, finding), draft), isTrue);
    });

    test('the state is not looked for: two letters match everywhere', () {
      final draft = shareDraftFromDesign(_design(body: 'WA WA WA'));
      expect(checkPrivacy(draft, _company), isEmpty);
    });

    test('placeholders are not addresses', () {
      final draft = shareDraftFromEmailStyle(r'$company.email $body');
      expect(checkPrivacy(draft, _company), isEmpty);
    });
  });

  test('a real-size logo (60 KB) is found and replaced', () {
    final logo = 'data:image/png;base64,${'A' * 80000}';
    final draft = shareDraftFromDesign(_design(body: '<img src="$logo">'));
    final image = checkPrivacy(
      draft,
      _company,
    ).singleWhere((f) => f.labelKey == 'gallery_privacy_image');
    expect(image.shown, '59 KB');
    expect(
      (applyPrivacyFix(draft, image).content['design']! as Map)['body'],
      r'<img src="$company.logo">',
    );
  });

  test('the name inside a domain or URL is not the name: replacing it would '
      'break the link', () {
    const acme = CompanySettings(name: 'Acme', website: 'acme.com');
    final draft = shareDraftFromDesign(
      _design(
        body: 'Acme · visit acme.com · <img src="https://acme.com/a.png">',
      ),
    );
    final name = checkPrivacy(
      draft,
      acme,
    ).singleWhere((f) => f.labelKey == 'gallery_privacy_company_name');
    expect(name.count, 1);
    final body =
        (applyPrivacyFix(draft, name).content['design']! as Map)['body']
            as String;
    expect(body, startsWith(r'$company.name · visit acme.com'));
    expect(body, contains('https://acme.com/a.png'));
  });

  test("a visual design's blocks are read too, and fixed in place", () {
    final draft = GalleryShareDraft(
      kind: GalleryShareKind.design,
      name: 'Nordic',
      content: {
        'design': {'body': '', 'customCss': '.x{}'},
        'blocks': [
          {
            'id': 'b1',
            'type': 'text',
            'properties': {'content': 'Brightline Studio, 48 Harbor Lane'},
          },
        ],
      },
    );
    final findings = checkPrivacy(draft, _company);
    final name = findings.singleWhere(
      (f) => f.labelKey == 'gallery_privacy_company_name',
    );
    expect(name.locations.single.section, 'blocks.0.properties.content');
    final fixed = applyPrivacyFix(draft, name);
    final block = ((fixed.content['blocks']! as List).single as Map);
    expect(
      (block['properties'] as Map)['content'],
      r'$company.name, 48 Harbor Lane',
    );
    expect(block['id'], 'b1');
  });

  test('portal CSS gets no placeholders: it is printed as it is', () {
    final draft = shareDraftFromPortalCss(
      '.brand::after{content:"Brightline Studio"}',
    );
    final name = checkPrivacy(draft, _company).single;
    expect(name.fix, PrivacyFix.remove);
    expect(name.placeholder, isNull);
  });

  test('a retina file name is not an email address', () {
    final draft = shareDraftFromEmailStyle(
      r'<img src="https://cdn.test/logo@2x.png"> $body',
    );
    expect(
      checkPrivacy(
        draft,
        _company,
      ).where((f) => f.labelKey == 'gallery_privacy_other_email'),
      isEmpty,
    );
  });

  test('details inside links are found: mailto, tel, https', () {
    final draft = shareDraftFromEmailStyle(
      '<a href="mailto:hello@brightline.example">Write</a> '
      '<a href="tel:+1 (206) 555-0142">Call</a> '
      '<a href="https://brightline.example">Site</a> '
      '<a href="mailto:bob@client.example">Bob</a> \$body',
    );
    final labels = checkPrivacy(draft, _company).map((f) => f.labelKey).toSet();
    expect(
      labels,
      containsAll(<String>[
        'gallery_privacy_email',
        'gallery_privacy_phone',
        'gallery_privacy_website',
        'gallery_privacy_other_email',
      ]),
    );
  });

  group('details in their other forms', () {
    test('the website by its host, any scheme or www', () {
      const c = CompanySettings(website: 'brightline.example');
      final draft = shareDraftFromEmailStyle(
        '<a href="https://www.brightline.example/about">Site</a> \$body',
      );
      expect(checkPrivacy(draft, c).single.labelKey, 'gallery_privacy_website');
    });

    test('the phone by its digits, whatever the separators', () {
      const c = CompanySettings(phone: '+1 (206) 555-0142');
      for (final written in [
        '206-555-0142',
        '206.555.0142',
        'tel:+12065550142',
        '(206) 555 0142',
      ]) {
        final draft = shareDraftFromEmailStyle('$written \$body');
        expect(checkPrivacy(draft, c).map((f) => f.labelKey), [
          'gallery_privacy_phone',
        ], reason: written);
      }
      // Not inside a longer number.
      expect(
        checkPrivacy(shareDraftFromEmailStyle('12065550142999 \$body'), c),
        isEmpty,
      );
    });

    test('the logo hosted on the server is offered the logo placeholder', () {
      const c = CompanySettings(
        companyLogo: 'https://billing.acme.test/storage/logo.png',
      );
      final draft = shareDraftFromDesign(
        _design(body: '<img src="https://billing.acme.test/storage/logo.png">'),
      );
      final f = checkPrivacy(draft, c).single;
      expect(f.labelKey, 'gallery_privacy_logo_url');
      expect(
        (applyPrivacyFix(draft, f).content['design']! as Map)['body'],
        r'<img src="$company.logo">',
      );
    });

    test("the server's own host is pointed at, never rewritten", () {
      final draft = shareDraftFromDesign(
        _design(body: '<a href="https://billing.acme.test/x">x</a>'),
      );
      final f = checkPrivacy(
        draft,
        const CompanySettings(),
        serverHost: 'billing.acme.test',
      ).single;
      expect(f.labelKey, 'gallery_privacy_server');
      expect(f.fix, PrivacyFix.none);
      // The hosted service's own host is not a detail.
      expect(
        checkPrivacy(
          shareDraftFromDesign(_design(body: 'https://invoicing.co')),
          const CompanySettings(),
          serverHost: 'invoicing.co',
        ),
        isEmpty,
      );
    });

    test('the name is checked and fixed too', () {
      final draft = GalleryShareDraft(
        kind: GalleryShareKind.emailStyle,
        name: 'Brightline Studio email',
        content: const {'email_style_custom': r'$body'},
      );
      final f = checkPrivacy(draft, _company).single;
      expect(f.locations.single.section, 'name');
      expect(applyPrivacyFix(draft, f).name, r'$company.name email');
    });
  });
}
