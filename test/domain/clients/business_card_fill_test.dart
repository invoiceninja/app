import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/contact.dart';
import 'package:admin/domain/clients/business_card_fill.dart';
import 'package:admin/domain/clients/business_card_parser.dart';
import 'package:admin/ui/features/clients/view_models/client_edit_view_model.dart'
    show emptyClient;

/// What a business card read does to a New Client draft
/// (`docs/business-card-ocr.md` § the fill rules).
void main() {
  Contact person({
    String first = '',
    String last = '',
    String email = '',
    String phone = '',
    bool primary = true,
  }) => blankCardContact(
    isPrimary: primary,
  ).copyWith(firstName: first, lastName: last, email: email, phone: phone);

  const card = {
    CardField.name: 'Northwind Design Co.',
    CardField.phone: '415 555 0132',
    CardField.website: 'www.northwind.design',
    CardField.address1: '1200 Market Street',
    CardField.city: 'San Francisco',
    CardField.firstName: 'Maria',
    CardField.lastName: 'van der Berg',
    CardField.email: 'maria@northwind.design',
    CardField.contactPhone: '415 555 0187',
  };

  group('the contact target', () {
    test('the first blank contact: a new client has one', () {
      final t = cardContactTarget(emptyClient().contacts, card);
      expect(t.index, 0);
      expect(t.duplicate, isFalse);
    });

    test('the contact it duplicates comes before a blank one', () {
      final t = cardContactTarget([
        person(first: 'Maria', email: 'maria@northwind.design'),
        blankCardContact(isPrimary: false),
      ], card);
      expect(t.index, 0);
      expect(t.duplicate, isTrue);
    });

    test('else the contact it duplicates, by email, phone or full name', () {
      final contacts = [
        person(first: 'Ann', last: 'Lee', email: 'ann@x.io'),
        person(first: 'Maria', last: 'Berg', email: 'MARIA@northwind.design'),
      ];
      final t = cardContactTarget(contacts, card);
      expect(t.index, 1);
      expect(t.duplicate, isTrue);
      expect(
        cardContactTarget([
          person(first: 'Bo', phone: '(415) 555-0187'),
        ], card).index,
        0,
      );
      expect(
        cardContactTarget(
          [person(first: 'maria', last: 'VAN DER BERG')],
          {CardField.firstName: 'Maria', CardField.lastName: 'van der Berg'},
        ).index,
        0,
      );
    });

    test('a first name alone never matches a different person', () {
      final t = cardContactTarget(
        [person(first: 'Maria', last: 'Lopez')],
        {CardField.firstName: 'Maria'},
      );
      expect(t.appends, isTrue);
    });

    test('no person on the card: no contact', () {
      expect(
        cardContactTarget(emptyClient().contacts, {CardField.name: 'X'}).index,
        isNull,
      );
    });
  });

  group('blank', () {
    test('a portal placeholder email counts as blank', () {
      final c = emptyClient().copyWith(
        contacts: [person(first: 'A', email: 'Ab12Cd@example.com')],
      );
      expect(cardFieldIsBlank(c, CardField.email, 0), isTrue);
      expect(cardFieldIsBlank(c, CardField.firstName, 0), isFalse);
    });
  });

  group('fill', () {
    test('one update fills the client and its blank contact', () {
      final fill = fillClientFromCard(emptyClient(), card, countryId: '840');
      final c = fill.next;
      expect(c.name, 'Northwind Design Co.');
      expect(c.displayName, 'Northwind Design Co.');
      expect(c.phone, '415 555 0132');
      expect(c.address1, '1200 Market Street');
      expect(c.contacts, hasLength(1));
      expect(c.contacts.single.firstName, 'Maria');
      expect(c.contacts.single.phone, '415 555 0187');
      expect(c.contacts.single.isPrimary, isTrue);
      expect(c.contacts.single.sendEmail, isTrue);
      expect(fill.contactIndex, 0);
      expect(fill.appendedContact, isNull);
      // No country chosen: the id alone fills nothing.
      expect(c.countryId, '');
    });

    test('a ticked row over a typed value replaces it', () {
      final draft = emptyClient().copyWith(name: 'Northwind');
      final fill = fillClientFromCard(draft, {
        CardField.name: 'Northwind Design Co.',
      });
      expect(fill.next.name, 'Northwind Design Co.');
      expect(fill.before[CardField.name], 'Northwind');
    });

    test('a contact with someone on it: the person is appended, To, '
        'not primary', () {
      final draft = emptyClient().copyWith(
        contacts: [person(first: 'Ann', last: 'Lee', email: 'ann@x.io')],
      );
      final fill = fillClientFromCard(draft, card);
      expect(fill.next.contacts, hasLength(2));
      final added = fill.next.contacts[1];
      expect(added.firstName, 'Maria');
      expect(added.isPrimary, isFalse);
      expect(added.sendEmail, isTrue);
      expect(fill.appendedContact, added);
      expect(fill.contactIndex, 1);
    });

    test('a duplicate gets only the values handed over', () {
      final draft = emptyClient().copyWith(
        contacts: [person(first: 'Maria', email: 'maria@northwind.design')],
      );
      final fill = fillClientFromCard(draft, {
        CardField.email: 'maria@northwind.design',
        CardField.contactPhone: '415 555 0187',
      });
      expect(fill.next.contacts, hasLength(1));
      expect(fill.next.contacts.single.firstName, 'Maria');
      expect(fill.next.contacts.single.phone, '415 555 0187');
      // The email was already there: not a change.
      expect(fill.filled.keys, [CardField.contactPhone]);
    });

    test('the contact the review showed, even when the value that matched '
        'it is not handed over', () {
      // Contact 0 already has the card's email (so that row is unticked);
      // the names still belong on it, not on a new contact.
      final draft = emptyClient().copyWith(
        contacts: [person(email: 'jane@x.com', phone: '1')],
      );
      final all = {
        CardField.firstName: 'Jane',
        CardField.lastName: 'Doe',
        CardField.email: 'jane@x.com',
      };
      final target = cardContactTarget(draft.contacts, all);
      expect(target.index, 0);
      final fill = fillClientFromCard(draft, {
        CardField.firstName: 'Jane',
        CardField.lastName: 'Doe',
      }, target: target);
      expect(fill.next.contacts, hasLength(1));
      expect(fill.next.contacts.single.firstName, 'Jane');
      expect(fill.next.contacts.single.email, 'jane@x.com');
    });

    test('a placeholder-shaped email never fills', () {
      final fill = fillClientFromCard(emptyClient(), {
        CardField.firstName: 'Ann',
        CardField.email: 'Ab12Cd@example.com',
      });
      expect(fill.next.contacts.single.email, '');
      expect(fill.filled.containsKey(CardField.email), isFalse);
    });

    test('the country fills as the resolved id', () {
      final fill = fillClientFromCard(emptyClient(), {
        CardField.country: 'US',
      }, countryId: '840');
      expect(fill.next.countryId, '840');
      expect(fill.filled[CardField.country], '840');
    });

    test('a notes line is added under the notes, as HTML', () {
      final draft = emptyClient().copyWith(privateNotes: '<p>Met at expo</p>');
      final fill = fillClientFromCard(draft, {
        CardField.privateNotes: 'Creative Director',
      });
      expect(
        fill.next.privateNotes,
        '<p>Met at expo</p><p>Creative Director</p>',
      );
    });

    test('nothing chosen, nothing filled', () {
      expect(fillClientFromCard(emptyClient(), const {}).isEmpty, isTrue);
    });
  });

  group('undo', () {
    test('takes back each field that still holds the card\'s value', () {
      final draft = emptyClient().copyWith(website: 'typed.example');
      final fill = fillClientFromCard(draft, card, countryId: '840');
      // Typed since: the phone is the user's now.
      final edited = fill.next.copyWith(phone: '000');
      final back = undoCardFill(edited, fill);
      expect(back.name, '');
      expect(back.displayName, '');
      expect(back.phone, '000');
      expect(back.website, 'typed.example');
      expect(back.contacts.single.firstName, '');
      expect(back.contacts.single.isBlank, isTrue);
    });

    test('an appended contact goes only while untouched', () {
      final draft = emptyClient().copyWith(
        contacts: [person(first: 'Ann', email: 'ann@x.io')],
      );
      final fill = fillClientFromCard(draft, card);
      expect(undoCardFill(fill.next, fill).contacts, hasLength(1));
      final touched = fill.next.copyWith(
        contacts: [
          fill.next.contacts[0],
          fill.next.contacts[1].copyWith(lastName: 'Berg'),
        ],
      );
      expect(undoCardFill(touched, fill).contacts, hasLength(2));
    });
  });

  test('findDuplicateContact: email, then phone digits, then full name', () {
    final contacts = [
      person(first: 'Ann', last: 'Lee', email: 'a@x.io', phone: '1-555-0100'),
      person(first: 'Bo', last: 'Ek'),
    ];
    int find({
      String email = '',
      String phone = '',
      String first = '',
      String last = '',
    }) => findDuplicateContact(
      contacts,
      email: email,
      phone: phone,
      first: first,
      last: last,
    );
    expect(find(email: ' A@X.IO '), 0);
    expect(find(phone: '(1) 555 0100'), 0);
    expect(find(first: 'bo', last: 'ek'), 1);
    expect(find(first: 'Bo'), -1);
  });
}
