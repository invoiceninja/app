/// What a business card read does to a New Client draft
/// (`docs/business-card-ocr.md`): which contact the person lands on, which
/// fields start ticked in the review, the one draft update the ticked values
/// make, and the per-field Undo.
///
/// The automatic rule is the receipt's: blank fields only. A row the review
/// shows over a value the form already has starts unticked, and the user may
/// tick it to replace that value — so [fillClientFromCard] applies exactly
/// what was ticked.
library;

import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/contact.dart';
import 'package:admin/data/models/value/parsing.dart'
    show isPortalPlaceholderEmail;
import 'package:admin/domain/clients/business_card_parser.dart';
import 'package:admin/utils/notes_html.dart';

/// Index of an existing contact that duplicates a person — by email, then by
/// phone (digits only), then by a **full** first+last match. -1 when none
/// does. The name pass needs both parts, so a single name ("Cher") never
/// silently skips a *different* person who shares it.
int findDuplicateContact(
  List<Contact> contacts, {
  required String email,
  required String phone,
  required String first,
  required String last,
}) {
  final e = email.trim().toLowerCase();
  if (e.isNotEmpty) {
    final i = contacts.indexWhere((c) => c.email.trim().toLowerCase() == e);
    if (i >= 0) return i;
  }
  final p = digitsOnly(phone);
  if (p.isNotEmpty) {
    final i = contacts.indexWhere((c) => digitsOnly(c.phone) == p);
    if (i >= 0) return i;
  }
  final f = first.trim().toLowerCase();
  final l = last.trim().toLowerCase();
  if (f.isEmpty || l.isEmpty) return -1;
  return contacts.indexWhere(
    (c) =>
        c.firstName.trim().toLowerCase() == f &&
        c.lastName.trim().toLowerCase() == l,
  );
}

String digitsOnly(String s) => s.replaceAll(RegExp(r'\D'), '');

/// Where the card's person goes on [Client.contacts].
class CardContactTarget {
  const CardContactTarget._(this.index, {this.duplicate = false});

  /// No contact value chosen: nothing goes to a contact.
  static const none = CardContactTarget._(null);

  /// A new contact, appended.
  static const append = CardContactTarget._(-1);

  /// The contact at [index]; null for [none], -1 for [append].
  final int? index;

  /// The person matched an existing contact ([findDuplicateContact]): only
  /// its blank fields start ticked.
  final bool duplicate;

  bool get appends => index == -1;
}

/// The contact the card's person lands on: the one it duplicates, else the
/// first blank one (a new client always has one), else a new one — as
/// importing a device contact does. A blank one first would put a person
/// already on the client there twice, which the server refuses.
CardContactTarget cardContactTarget(
  List<Contact> contacts,
  Map<CardField, String> values,
) {
  String of(CardField f) => values[f]?.trim() ?? '';
  final person = [
    CardField.firstName,
    CardField.lastName,
    CardField.email,
    CardField.contactPhone,
  ].any((f) => of(f).isNotEmpty);
  if (!person) return CardContactTarget.none;
  final dup = findDuplicateContact(
    contacts,
    email: of(CardField.email),
    phone: of(CardField.contactPhone),
    first: of(CardField.firstName),
    last: of(CardField.lastName),
  );
  if (dup >= 0) return CardContactTarget._(dup, duplicate: true);
  final blank = contacts.indexWhere((c) => c.isBlank);
  if (blank >= 0) return CardContactTarget._(blank);
  return CardContactTarget.append;
}

/// What [field] holds on [client] now — for a contact field, on the contact
/// at [contactIndex] (blank when there is none). The country is its id.
String cardFieldValue(Client client, CardField field, int? contactIndex) {
  final contacts = client.contacts;
  final contact =
      contactIndex != null &&
          contactIndex >= 0 &&
          contactIndex < contacts.length
      ? contacts[contactIndex]
      : null;
  return switch (field) {
    CardField.name => client.name,
    CardField.phone => client.phone,
    CardField.website => client.website,
    CardField.address1 => client.address1,
    CardField.address2 => client.address2,
    CardField.city => client.city,
    CardField.state => client.state,
    CardField.postalCode => client.postalCode,
    CardField.country => client.countryId,
    CardField.privateNotes => client.privateNotes,
    CardField.firstName => contact?.firstName ?? '',
    CardField.lastName => contact?.lastName ?? '',
    CardField.email => contact?.email ?? '',
    CardField.contactPhone => contact?.phone ?? '',
  };
}

/// Whether [field] is blank on [client] — the automatic rule. A portal
/// placeholder email (`docs/contacts-and-invitations.md`) counts as blank.
/// Private notes are added to, never replaced, so they always take a line.
bool cardFieldIsBlank(Client client, CardField field, int? contactIndex) {
  if (field == CardField.privateNotes) return true;
  final value = cardFieldValue(client, field, contactIndex).trim();
  if (field == CardField.email && isPortalPlaceholderEmail(value)) return true;
  return value.isEmpty;
}

/// What one fill did, for the markers and Undo.
class CardFill {
  const CardFill({
    required this.next,
    required this.filled,
    required this.before,
    required this.contactIndex,
    this.appendedContact,
  });

  /// The draft after the fill.
  final Client next;

  /// Each field the fill changed → the value it left (the country id; the
  /// whole notes after the added line).
  final Map<CardField, String> filled;

  /// Each of those fields → what it held before.
  final Map<CardField, String> before;

  /// The contact the person landed on; null when no contact field filled.
  final int? contactIndex;

  /// The contact the fill appended, as it left it; null when it filled one
  /// that was there.
  final Contact? appendedContact;

  bool get isEmpty => filled.isEmpty;
}

/// [draft] with the [chosen] values in it: one update, so one notify. Each
/// chosen value is applied — the review only hands over what is ticked, and
/// a ticked row over a value the form has is the user replacing it. A
/// country is applied as [countryId] (empty: not filled); a private-notes
/// line is added under the notes; a placeholder-shaped email never fills.
///
/// [target] is the contact the review showed — worked out from every value
/// the card read, not only the ticked ones (an email left unticked because
/// the contact already has it still says which contact it is). Null: worked
/// out here from [chosen].
CardFill fillClientFromCard(
  Client draft,
  Map<CardField, String> chosen, {
  String countryId = '',
  CardContactTarget? target,
}) {
  final values = <CardField, String>{
    for (final MapEntry(:key, :value) in chosen.entries)
      if (value.trim().isNotEmpty) key: value.trim(),
  };
  if (isPortalPlaceholderEmail(values[CardField.email] ?? '')) {
    values.remove(CardField.email);
  }
  if (countryId.isEmpty) {
    values.remove(CardField.country);
  } else if (values.containsKey(CardField.country)) {
    values[CardField.country] = countryId;
  }

  var next = draft;
  final filled = <CardField, String>{};
  final before = <CardField, String>{};

  void set(CardField f, String v, Client Function(Client c) apply) {
    final was = cardFieldValue(next, f, null);
    if (was == v) return;
    before[f] = was;
    filled[f] = v;
    next = apply(next);
  }

  for (final MapEntry(key: f, value: v) in values.entries) {
    switch (f) {
      case CardField.name:
        set(f, v, (c) => c.copyWith(name: v, displayName: v));
      case CardField.phone:
        set(f, v, (c) => c.copyWith(phone: v));
      case CardField.website:
        set(f, v, (c) => c.copyWith(website: v));
      case CardField.address1:
        set(f, v, (c) => c.copyWith(address1: v));
      case CardField.address2:
        set(f, v, (c) => c.copyWith(address2: v));
      case CardField.city:
        set(f, v, (c) => c.copyWith(city: v));
      case CardField.state:
        set(f, v, (c) => c.copyWith(state: v));
      case CardField.postalCode:
        set(f, v, (c) => c.copyWith(postalCode: v));
      case CardField.country:
        set(f, v, (c) => c.copyWith(countryId: v));
      case CardField.privateNotes:
        final notes = '${next.privateNotes}${htmlFromPlainText(v)}';
        set(f, notes, (c) => c.copyWith(privateNotes: notes));
      case CardField.firstName ||
          CardField.lastName ||
          CardField.email ||
          CardField.contactPhone:
        break;
    }
  }

  // ── The person ──
  final person = values.keys.any((f) => f.isContact);
  final into = !person
      ? CardContactTarget.none
      : target != null &&
            (target.appends ||
                (target.index != null && target.index! < next.contacts.length))
      ? target
      : cardContactTarget(next.contacts, values);
  int? contactIndex;
  Contact? appended;
  if (into.index != null) {
    final contacts = [...next.contacts];
    final int index;
    if (into.appends) {
      contacts.add(blankCardContact(isPrimary: contacts.isEmpty));
      index = contacts.length - 1;
    } else {
      index = into.index!;
    }
    var contact = contacts[index];
    for (final f in const [
      CardField.firstName,
      CardField.lastName,
      CardField.email,
      CardField.contactPhone,
    ]) {
      final v = values[f];
      if (v == null) continue;
      final was = cardFieldValue(next, f, into.appends ? null : index);
      if (was == v) continue;
      before[f] = was;
      filled[f] = v;
      contact = switch (f) {
        CardField.firstName => contact.copyWith(firstName: v),
        CardField.lastName => contact.copyWith(lastName: v),
        CardField.email => contact.copyWith(email: v),
        _ => contact.copyWith(phone: v),
      };
    }
    contacts[index] = contact;
    if (into.appends) {
      if (contact.isBlank) {
        contacts.removeLast();
      } else {
        appended = contact;
      }
    }
    if (!into.appends || appended != null) {
      next = next.copyWith(contacts: contacts);
      contactIndex = index;
    }
  }
  return CardFill(
    next: next,
    filled: filled,
    before: before,
    contactIndex: contactIndex,
    appendedContact: appended,
  );
}

/// [current] with [fill] taken back, field by field: a field goes back only
/// while it still holds what the card put there, so anything typed since is
/// kept. An appended contact goes only while untouched.
Client undoCardFill(Client current, CardFill fill) {
  var next = current;
  for (final MapEntry(key: f, value: v) in fill.filled.entries) {
    if (f.isContact) continue;
    if (cardFieldValue(next, f, null) != v) continue;
    final was = fill.before[f] ?? '';
    next = switch (f) {
      CardField.name => next.copyWith(name: was, displayName: was),
      CardField.phone => next.copyWith(phone: was),
      CardField.website => next.copyWith(website: was),
      CardField.address1 => next.copyWith(address1: was),
      CardField.address2 => next.copyWith(address2: was),
      CardField.city => next.copyWith(city: was),
      CardField.state => next.copyWith(state: was),
      CardField.postalCode => next.copyWith(postalCode: was),
      CardField.country => next.copyWith(countryId: was),
      CardField.privateNotes => next.copyWith(privateNotes: was),
      _ => next,
    };
  }
  final index = fill.contactIndex;
  if (index == null || index >= next.contacts.length) return next;
  final contacts = [...next.contacts];
  final appended = fill.appendedContact;
  if (appended != null) {
    if (contacts[index] == appended) {
      contacts.removeAt(index);
      return next.copyWith(contacts: contacts);
    }
    return next;
  }
  var contact = contacts[index];
  for (final MapEntry(key: f, value: v) in fill.filled.entries) {
    if (!f.isContact) continue;
    if (cardFieldValue(next, f, index) != v) continue;
    final was = fill.before[f] ?? '';
    contact = switch (f) {
      CardField.firstName => contact.copyWith(firstName: was),
      CardField.lastName => contact.copyWith(lastName: was),
      CardField.email => contact.copyWith(email: was),
      _ => contact.copyWith(phone: was),
    };
  }
  contacts[index] = contact;
  return next.copyWith(contacts: contacts);
}

/// A new contact for the card's person: on the To line, as every new
/// contact is; primary only when the client has none.
Contact blankCardContact({required bool isPrimary}) => Contact(
  id: '',
  firstName: '',
  lastName: '',
  email: '',
  phone: '',
  isPrimary: isPrimary,
  sendEmail: true,
  updatedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
  isDeleted: false,
);
