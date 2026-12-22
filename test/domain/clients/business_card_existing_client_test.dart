import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/clients/business_card_parser.dart';
import 'package:admin/domain/clients/business_card_scanner.dart';

/// "May already be a client" (`docs/business-card-ocr.md`): the email, then
/// the company's name, then the business's own domain.
void main() {
  const names = [
    (id: 'a', name: 'Acme Tools'),
    (id: 'n', name: 'Northwind'),
    (id: 'x', name: 'Acme Group'),
  ];

  Future<CardExistingClient?> find(
    Map<String, List<String>> contacts, {
    String email = '',
    String name = '',
    String website = '',
  }) => findCardClient(
    email: email,
    name: name,
    website: website,
    names: names,
    // As the store answers: the start of the domain is enough.
    emailsAt: (domains) async => {
      for (final MapEntry(:key, :value) in contacts.entries)
        if (value.any((e) => domains.any((d) => e.contains('@$d')))) key: value,
    },
  );

  test('the email itself, and it is named', () async {
    final e = await find({
      'n': ['jo@northwind.design'],
    }, email: 'Jo@northwind.design');
    expect(e, (id: 'n', name: 'Northwind', email: 'Jo@northwind.design'));
  });

  test("the website's domain, when one client alone has it", () async {
    final contacts = {
      'a': ['bo@acme.co.uk'],
    };
    expect(await find(contacts, website: 'www.acme.co.uk/team'), (
      id: 'a',
      name: 'Acme Tools',
      email: null,
    ));
    expect(await find(contacts, email: 'jane@acme.co.uk'), (
      id: 'a',
      name: 'Acme Tools',
      email: null,
    ));
    expect(
      await find({
        ...contacts,
        'x': ['al@acme.co.uk'],
      }, website: 'acme.co.uk'),
      isNull,
    );
  });

  test('never a domain that only starts the same, a mail provider or a '
      'shared host', () async {
    expect(
      await find({
        'a': ['bo@acme.com'],
      }, website: 'acme.co'),
      isNull,
    );
    expect(
      await find({
        'a': ['bo@gmail.com'],
      }, email: 'jane@gmail.com'),
      isNull,
    );
    expect(cardCompanyDomain(website: 'www.facebook.com/acme'), isNull);
    for (final d in ['yahoo.co.uk', 'hotmail.fr', 'btinternet.com']) {
      expect(cardCompanyDomain(email: 'jo@$d'), isNull, reason: d);
    }
    expect(
      cardCompanyDomain(website: 'linkedin.com/in/jo', email: 'jo@acme.com'),
      'acme.com',
    );
  });
}
