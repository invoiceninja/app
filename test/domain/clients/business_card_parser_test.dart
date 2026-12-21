import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/clients/business_card_parser.dart';
import 'package:admin/domain/ocr/ocr_rows.dart';

/// Business card OCR's rules (`docs/business-card-ocr.md`). The fixtures in
/// `test/fixtures/business_cards/<engine>/` are cards rendered and read by
/// that engine — real fragment boxes, two columns sharing a row included —
/// each with the values a read must find. The groups after them pin each
/// rule's edges on hand-laid rows.
void main() {
  const ctx = BusinessCardParseContext(
    countries: {
      'united states': 'US',
      'usa': 'US',
      'us': 'US',
      'canada': 'CA',
      'germany': 'DE',
      'france': 'FR',
      'netherlands': 'NL',
      'switzerland': 'CH',
      'united kingdom': 'GB',
      'gb': 'GB',
      'australia': 'AU',
    },
  );

  const fields = {
    'name': CardField.name,
    'phone': CardField.phone,
    'website': CardField.website,
    'address1': CardField.address1,
    'address2': CardField.address2,
    'city': CardField.city,
    'state': CardField.state,
    'postalCode': CardField.postalCode,
    'country': CardField.country,
    'firstName': CardField.firstName,
    'lastName': CardField.lastName,
    'email': CardField.email,
    'contactPhone': CardField.contactPhone,
  };

  group('fixtures', () {
    for (final engine in Directory('test/fixtures/business_cards').listSync()) {
      if (engine is! Directory) continue;
      final files =
          engine
              .listSync()
              .whereType<File>()
              .where((f) => f.path.endsWith('.json'))
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));
      for (final file in files) {
        final name = file.uri.pathSegments.last;
        test('${engine.uri.pathSegments.reversed.skip(1).first}/$name', () {
          final json = jsonDecode(file.readAsStringSync()) as Map;
          final expected = (json['expected'] as Map).cast<String, Object?>();
          final scan = parseBusinessCard([
            for (final m in json['fragments'] as List) ?OcrFragment.fromMap(m),
          ], ctx);
          for (final MapEntry(:key, :value) in fields.entries) {
            expect(
              scan.values[value]?.text,
              expected[key],
              reason: '$name: $key',
            );
          }
          final country = scan.values[CardField.country];
          if (expected['countryConf'] case final conf?) {
            expect(
              country?.note == CardNote.countryInferred ? 'check' : 'sure',
              conf,
              reason: '$name: country confidence',
            );
          }
          expect(
            scan.values[CardField.firstName]?.needsCheck ?? false,
            expected['nameCheck'] ?? false,
            reason: '$name: name split',
          );
          for (final line in (expected['leftovers'] as List?) ?? const []) {
            expect(scan.leftovers, contains(line), reason: '$name: leftover');
          }
          // Never from one line twice: nothing filled is also left over.
          for (final v in scan.values.values) {
            expect(scan.leftovers, isNot(contains(v.text)));
          }
        });
      }
    }
  });

  /// One fragment per line, stacked down the card's left edge.
  BusinessCardScan read(List<String> lines) => parseBusinessCard([
    for (final (i, l) in lines.indexed)
      OcrFragment(l, 0.05, 0.05 + i * 0.08, l.length * 0.012, 0.04),
  ], ctx);

  String? v(BusinessCardScan s, CardField f) => s.values[f]?.text;

  group('segments', () {
    test('two columns on one printed row stay apart', () {
      final scan = parseBusinessCard([
        const OcrFragment('Jane Doe', 0.05, 0.4, 0.2, 0.05),
        const OcrFragment('22 Oak Road', 0.6, 0.4, 0.2, 0.05),
        const OcrFragment('Designer', 0.05, 0.47, 0.15, 0.04),
        const OcrFragment('Austin, TX 78701', 0.6, 0.47, 0.3, 0.04),
      ], ctx);
      expect(v(scan, CardField.address1), '22 Oak Road');
      expect(v(scan, CardField.city), 'Austin');
      expect(v(scan, CardField.firstName), 'Jane');
      expect(v(scan, CardField.lastName), 'Doe');
    });

    test('a label inside a line starts a new item', () {
      final scan = read(['T 555 010 0132 M 555 010 0187']);
      expect(v(scan, CardField.phone), '555 010 0132');
      expect(v(scan, CardField.contactPhone), '555 010 0187');
    });

    test('separators split items; a slash between digits does not', () {
      final scan = read([
        'jo@acme-tools.com | www.acme-tools.com',
        'Tel 030 / 1234567',
      ]);
      expect(v(scan, CardField.email), 'jo@acme-tools.com');
      expect(v(scan, CardField.website), 'www.acme-tools.com');
      expect(v(scan, CardField.phone), '030 / 1234567');
    });
  });

  group('labels', () {
    test('a label needs what it names after it', () {
      // `Main` is a phone label, `Main Street` is not a phone.
      final scan = read(['12 Main Street', 'Springfield, IL 62701']);
      expect(v(scan, CardField.address1), '12 Main Street');
      expect(v(scan, CardField.phone), isNull);
    });

    test('a one-letter label needs a gap, a colon or a dot', () {
      expect(v(read(['T: 020 7946 0958']), CardField.phone), '020 7946 0958');
      expect(v(read(['T. 020 7946 0958']), CardField.phone), '020 7946 0958');
      // No label: the one number is the person's.
      expect(
        v(read(['020 7946 0958']), CardField.contactPhone),
        '020 7946 0958',
      );
    });

    test('a bilingual label pair is one label', () {
      expect(
        v(read(['Tél./Tel. 613 555 0150']), CardField.phone),
        '613 555 0150',
      );
    });
  });

  group('email', () {
    test('three repairs only: spaces, a comma for the dot, a trailing dot', () {
      expect(
        v(read(['maria @ northwind . design']), CardField.email),
        'maria@northwind.design',
      );
      expect(
        v(read(['E: maria@northwind,design']), CardField.email),
        'maria@northwind.design',
      );
      expect(
        v(read(['maria@northwind.design.']), CardField.email),
        'maria@northwind.design',
      );
    });

    test('no other correction, and the first email wins', () {
      final scan = read(['ann@0ne.com', 'sales@0ne.com']);
      expect(v(scan, CardField.email), 'ann@0ne.com');
      expect(scan.leftovers, contains('sales@0ne.com'));
    });

    test('the domain is lower-cased, the local part kept', () {
      expect(
        v(read(['Ann.Lee@ACME.COM']), CardField.email),
        'Ann.Lee@acme.com',
      );
    });
  });

  group('website', () {
    test('needs www, a scheme, a web label or the email domain', () {
      expect(v(read(['www.acme.io']), CardField.website), 'www.acme.io');
      expect(
        v(read(['https://acme.io/team']), CardField.website),
        'https://acme.io/team',
      );
      expect(v(read(['Web: acme.io']), CardField.website), 'acme.io');
      expect(v(read(['ann@acme.io', 'acme.io']), CardField.website), 'acme.io');
    });

    test('a dotted word or a mail provider is no website', () {
      expect(v(read(['J.Smith']), CardField.website), isNull);
      expect(v(read(['Co.Ltd']), CardField.website), isNull);
      // Never made up from the email.
      expect(v(read(['ann.lee@gmail.com']), CardField.website), isNull);
      expect(v(read(['ann@acme.io', 'other.io']), CardField.website), isNull);
    });
  });

  group('phones', () {
    test('a fax is never filled', () {
      final scan = read(['Fax 0171 555 0100']);
      expect(scan.values, isEmpty);
      expect(scan.leftovers, ['Fax 0171 555 0100']);
    });

    test('two unlabelled numbers: the first is the person\'s', () {
      final scan = read(['0171 555 0100', '0171 555 0101']);
      expect(v(scan, CardField.contactPhone), '0171 555 0100');
      expect(v(scan, CardField.phone), isNull);
      expect(scan.leftovers, ['0171 555 0101']);
    });

    test('a labelled mobile beats an unlabelled number above it', () {
      final scan = read(['+1 415 555 0100', 'M 415 555 0187']);
      expect(v(scan, CardField.contactPhone), '415 555 0187');
      expect(scan.leftovers, ['+1 415 555 0100']);
    });

    test('an extension stays in the number', () {
      expect(
        v(read(['Office 312 555 0100 ext. 42']), CardField.phone),
        '312 555 0100 ext. 42',
      );
    });

    test('a date, a short number or a postcode line is no phone', () {
      expect(read(['12/03/2026']).values, isEmpty);
      expect(read(['555 01']).values, isEmpty);
      expect(read(['10115 Berlin']).values, isEmpty);
    });
  });

  group('address', () {
    test('one line holding everything is split on its commas', () {
      final scan = read([
        '1200 Market Street, Suite 400, San Francisco, CA 94103',
      ]);
      expect(v(scan, CardField.address1), '1200 Market Street');
      expect(v(scan, CardField.address2), 'Suite 400');
      expect(v(scan, CardField.city), 'San Francisco');
      expect(v(scan, CardField.state), 'CA');
      expect(v(scan, CardField.postalCode), '94103');
      expect(scan.values[CardField.country]?.note, CardNote.countryInferred);
    });

    test('a suite line between the street and the locality', () {
      final scan = read(['500 Lake Shore Dr', 'Suite 12', 'Chicago, IL 60611']);
      expect(v(scan, CardField.address1), '500 Lake Shore Dr');
      expect(v(scan, CardField.address2), 'Suite 12');
    });

    test('an Office suite line is no phone label', () {
      final scan = read(['100 Collins St', 'Office 4', 'Melbourne VIC 3000']);
      expect(v(scan, CardField.address1), '100 Collins St');
      expect(v(scan, CardField.address2), 'Office 4');
      expect(v(scan, CardField.phone), isNull);
    });

    test('no locality, or no street above it, fills no address', () {
      final noLocality = read(['1200 Market Street', 'Suite 400']);
      expect(noLocality.values, isEmpty);
      expect(noLocality.leftovers, ['1200 Market Street', 'Suite 400']);
      final noStreet = read(['Creative Director', 'San Francisco, CA 94103']);
      expect(noStreet.values, isEmpty);
    });

    test('a postcode-first locality infers no country', () {
      final scan = read(['Hauptstraße 12', '10115 Berlin']);
      expect(v(scan, CardField.city), 'Berlin');
      expect(v(scan, CardField.postalCode), '10115');
      expect(v(scan, CardField.country), isNull);
    });

    test('a printed country is sure, after the locality or under it', () {
      final under = read(['8 Rue Cler', '75007 Paris', 'France']);
      expect(v(under, CardField.country), 'FR');
      expect(under.values[CardField.country]?.note, isNull);
      final sameLine = read(['8 Rue Cler', '75007 Paris, France']);
      expect(v(sameLine, CardField.country), 'FR');
      expect(v(sameLine, CardField.city), 'Paris');
    });

    test('a street number and street is no postcode and city', () {
      // `1200 Market Street` would read as a 4-digit postcode and a town.
      final scan = read(['1200 Market Street']);
      expect(v(scan, CardField.city), isNull);
    });

    test('UK, Canadian, Australian, Dutch and Polish localities', () {
      expect(
        v(read(['1 High St', 'London SW1A 1AA']), CardField.postalCode),
        'SW1A 1AA',
      );
      expect(
        v(read(['1 King St W', 'Toronto ON M5H 1A1']), CardField.country),
        'CA',
      );
      expect(v(read(['9 Smith St', 'Darwin NT 0800']), CardField.state), 'NT');
      expect(
        v(read(['Damrak 1', '1012 LG Amsterdam']), CardField.postalCode),
        '1012 LG',
      );
      expect(
        v(read(['ul. Długa 5', '00-238 Warszawa']), CardField.city),
        'Warszawa',
      );
    });
  });

  group('company', () {
    test('a legal suffix makes the company', () {
      expect(
        v(read(['Acme Widgets GmbH']), CardField.name),
        'Acme Widgets GmbH',
      );
    });

    test('the email\'s name in the line makes the company', () {
      final scan = read(['NORTHWIND', 'maria@northwind.design']);
      expect(v(scan, CardField.name), 'Northwind');
    });

    test('two candidates: neither is chosen', () {
      final scan = read(['Blue Harbor LLC', 'Oceanic Group Inc.']);
      expect(v(scan, CardField.name), isNull);
      expect(scan.leftovers, ['Blue Harbor LLC', 'Oceanic Group Inc.']);
    });

    test('a line in capitals is title-cased, acronyms and suffixes kept', () {
      expect(
        v(read(['IBM CONSULTING LLC']), CardField.name),
        'IBM Consulting LLC',
      );
      expect(
        v(read(['GREEN & SONS LTD.']), CardField.name),
        'Green & Sons Ltd.',
      );
    });

    test('a title word in a company with a legal suffix', () {
      expect(
        v(read(['Principal Design LLC']), CardField.name),
        'Principal Design LLC',
      );
    });

    test('no evidence, no company', () {
      expect(read(['Wedding Photography']).values, isEmpty);
    });
  });

  group('person', () {
    test('chosen by the email\'s local part', () {
      final scan = read(['Anna Berg', 'Tom Lund', 'tlund@example.org']);
      expect(v(scan, CardField.firstName), 'Tom');
      expect(v(scan, CardField.lastName), 'Lund');
      expect(scan.leftovers, contains('Anna Berg'));
    });

    test('initials and the last name match the local part', () {
      final scan = read(['Maria van der Berg', 'mvdberg@example.org']);
      expect(v(scan, CardField.firstName), 'Maria');
      expect(v(scan, CardField.lastName), 'van der Berg');
    });

    test('chosen as the line above a job title', () {
      final scan = read(['Anna Berg', 'Head of Sales']);
      expect(v(scan, CardField.firstName), 'Anna');
      expect(scan.leftovers, ['Head of Sales']);
    });

    test('the only candidate, once the company is known', () {
      final scan = read(['Acme Tools Ltd', 'Anna Berg']);
      expect(v(scan, CardField.name), 'Acme Tools Ltd');
      expect(v(scan, CardField.lastName), 'Berg');
    });

    test('no evidence, no person', () {
      final scan = read(['Anna Berg']);
      expect(scan.values, isEmpty);
      expect(scan.leftovers, ['Anna Berg']);
    });

    test('honorifics and post-nominals are dropped', () {
      final scan = read(['Dr. Anna Berg, PhD', 'Partner']);
      expect(v(scan, CardField.firstName), 'Anna');
      expect(v(scan, CardField.lastName), 'Berg');
    });

    test('one word in capitals among mixed case is the last name', () {
      final scan = read(['SMITH Jane', 'Director']);
      expect(v(scan, CardField.firstName), 'Jane');
      expect(v(scan, CardField.lastName), 'Smith');
    });

    test('a name in capitals is title-cased, particles lower', () {
      final scan = read(['MARIA VAN DER BERG', 'Director']);
      expect(v(scan, CardField.firstName), 'Maria');
      expect(v(scan, CardField.lastName), 'van der Berg');
    });

    test('three words without a particle are marked to check', () {
      final scan = read(['Mary Ann Smith', 'Director']);
      expect(v(scan, CardField.firstName), 'Mary Ann');
      expect(v(scan, CardField.lastName), 'Smith');
      expect(scan.values[CardField.firstName]?.note, CardNote.nameSplit);
    });

    test('a middle initial is no reason to check', () {
      final scan = read(['John F. Kennedy', 'President']);
      expect(v(scan, CardField.firstName), 'John F.');
      expect(scan.values[CardField.firstName]?.note, isNull);
    });
  });

  test('nothing read, nothing found', () {
    final scan = parseBusinessCard(const [], ctx);
    expect(scan.isEmpty, isTrue);
  });
}
