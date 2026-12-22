/// Turns a business card's recognised text into client fields — the half of
/// business card OCR that is the same on every platform
/// (`docs/business-card-ocr.md`).
///
/// A leaf: the shared OCR rows and the search fold only, so every rule is
/// unit-testable without an engine. Deterministic and conservative: it fills
/// a field only on evidence (a label, a shape, a legal suffix, the email's
/// own name), never guesses the company or the person, and hands back every
/// line it did not place, so the review can offer it with Use as.
library;

import 'package:admin/domain/ocr/ocr_rows.dart';
import 'package:admin/utils/search_fold.dart';

/// A field a business card can fill on New Client. The address parts are
/// the billing address; the four contact parts go to one contact.
enum CardField {
  name,
  phone,
  website,
  address1,
  address2,
  city,
  state,
  postalCode,
  country,
  firstName,
  lastName,
  email,
  contactPhone,

  /// Only through Use as: a line the user wants kept with the client.
  privateNotes;

  bool get isAddress => _addressFields.contains(this);

  bool get isContact =>
      this == firstName ||
      this == lastName ||
      this == email ||
      this == contactPhone;
}

const _addressFields = {
  CardField.address1,
  CardField.address2,
  CardField.city,
  CardField.state,
  CardField.postalCode,
  CardField.country,
};

/// Why a value carries a note in the review and on its marker.
enum CardNote {
  /// The country was not printed: it follows from the state and postal code
  /// (a US state with a ZIP, a Canadian province with its code, a UK
  /// postcode, an Australian state with its four digits). Sure, so it is a
  /// muted note, never the warning colour.
  countryInferred,

  /// Three or more name words with no particle: where the first name ends is
  /// a guess ("Javier García López"). The one real "check".
  nameSplit,
}

/// One value read off the card.
class CardValue {
  const CardValue(this.text, {this.note});

  /// What the form field gets. For [CardField.country], an ISO 3166-1
  /// alpha-2 code (`US`), resolved to the app's country id by the fill.
  final String text;
  final CardNote? note;

  /// A guess the user should check (the warning colour).
  bool get needsCheck => note == CardNote.nameSplit;

  @override
  bool operator ==(Object other) =>
      other is CardValue && other.text == text && other.note == note;

  @override
  int get hashCode => Object.hash(text, note);

  @override
  String toString() => note == null ? text : '$text ($note)';
}

/// What a card read found.
class BusinessCardScan {
  const BusinessCardScan({this.values = const {}, this.leftovers = const []});

  final Map<CardField, CardValue> values;

  /// Every printed line (or part of one) no field took, in reading order —
  /// the job title, a fax, a VAT number, a company the parser would not
  /// choose between. "Also on the card" in the review.
  final List<String> leftovers;

  bool get isEmpty => values.isEmpty && leftovers.isEmpty;
}

/// What the parser needs from the company's catalogue.
class BusinessCardParseContext {
  const BusinessCardParseContext({this.countries = const {}});

  /// Folded country name, ISO2 or ISO3 code → ISO2, from the static
  /// countries. The common other forms (`USA`, `UK`, `Deutschland`, …) are
  /// the parser's own ([_countryAliases]).
  final Map<String, String> countries;
}

/// [fragments] read as a business card.
BusinessCardScan parseBusinessCard(
  Iterable<OcrFragment> fragments,
  BusinessCardParseContext ctx,
) => parseBusinessCardRows(rebuildRows(fragments), ctx);

/// [rows] read as a business card: the passes below, each taking segments
/// the earlier ones left, and the rest handed back as leftovers.
BusinessCardScan parseBusinessCardRows(
  List<OcrRow> rows,
  BusinessCardParseContext ctx,
) {
  final segs = _segments(rows);
  if (segs.isEmpty) return const BusinessCardScan();
  final values = <CardField, CardValue>{};

  final email = _takeEmail(segs);
  if (email != null) values[CardField.email] = CardValue(email);
  final emailDomain = email == null ? null : _domainOf(email);

  final website = _takeWebsite(segs, emailDomain);
  if (website != null) values[CardField.website] = CardValue(website);

  _takePhones(segs, values);
  _takeAddress(segs, ctx, values);

  for (final s in segs) {
    // "Principal Design LLC" is a company, whatever its words.
    if (!s.used && _hasTitleWord(s.body) && _legalSuffixAt(s.body) == null) {
      s.isTitle = true;
    }
  }

  final labels = <String>{
    if (emailDomain != null) ?_domainLabel(emailDomain),
    if (website != null) ?_domainLabel(_hostOf(website)),
  };
  final localPart = email?.split('@').first;

  // The person the email names comes first: a line that is the person's is
  // never the company, however much of the domain it holds.
  final personCandidates = [
    for (final s in segs)
      if (!s.used &&
          !s.isTitle &&
          _legalSuffixAt(s.body) == null &&
          !_isPlace(s.body))
        if (_personWords(s.body) case final words?) (seg: s, words: words),
  ];
  final byEmail = localPart == null
      ? null
      : _personByEmail(personCandidates, localPart);

  final companies = <_Seg>[
    for (final s in segs)
      if (!s.used &&
          !s.isTitle &&
          !identical(s, byEmail?.seg) &&
          _hasLetter(s.body) &&
          ((_legalSuffixAt(s.body) != null && !_isPlace(s.body)) ||
              _holdsDomainLabel(s.body, labels)))
        s,
  ];
  _Seg? company;
  if (companies.length == 1) {
    company = companies.single;
    company.used = true;
    values[CardField.name] = CardValue(_companyName(company.body));
  }

  final candidates = [
    for (final c in personCandidates)
      if (!c.seg.used && !companies.contains(c.seg)) c,
  ];
  final aboveTitle = _personAboveTitle(candidates, segs);
  // `northwinddesign@gmail.com`: at a mail provider the address may name the
  // business. When a job title is under another line, the one with a trade
  // word is the business (`Doe Photography`), else neither fills.
  final torn =
      byEmail != null &&
      aboveTitle != null &&
      !identical(byEmail.seg, aboveTitle.seg) &&
      _isMailProvider(_registrable(emailDomain!));
  final person = torn
      ? _personNotTrade(byEmail, aboveTitle)
      : (byEmail != null && !byEmail.seg.used ? byEmail : null) ??
            aboveTitle ??
            (company != null && candidates.length == 1
                ? candidates.single
                : null);
  if (person != null) {
    person.seg.used = true;
    final (first, last, unsure) = _splitName(person.words);
    final note = unsure ? CardNote.nameSplit : null;
    if (first.isNotEmpty) {
      values[CardField.firstName] = CardValue(first, note: note);
    }
    if (last.isNotEmpty) {
      values[CardField.lastName] = CardValue(last, note: note);
    }
  }

  return BusinessCardScan(
    values: values,
    leftovers: [
      for (final s in segs)
        if (!s.used) s.text,
    ],
  );
}

// ── Segments ─────────────────────────────────────────────────────────────

enum _Label { phone, mobile, fax, email, web }

/// A piece of a printed row that holds one item: cards print "T 555 0132
/// M 555 0187" or "email · web" on one line, and two columns share a row.
class _Seg {
  _Seg(this.text, this.row, this.left, this.right) {
    final (label, body) = _stripLabel(text);
    this.label = label;
    this.body = body;
  }

  /// As printed, label and all — what a leftover shows.
  final String text;
  final int row;
  final double left;
  final double right;
  late final _Label? label;

  /// [text] without its label.
  late final String body;
  bool used = false;
  bool isTitle = false;

  bool overlaps(_Seg other) =>
      left < other.right + 0.02 && other.left < right + 0.02;
}

/// Splits each row into segments: at a gap wider than about three
/// characters between fragments, at the separators cards print between
/// items (`|`, `•`, `·`, ` / ` between words, a run of spaces), and before a
/// second label inside one ("T 555 0132 M 555 0187").
List<_Seg> _segments(List<OcrRow> rows) {
  final out = <_Seg>[];
  for (final (r, row) in rows.indexed) {
    final runs = <List<OcrFragment>>[];
    for (final f in row.fragments) {
      if (runs.isNotEmpty) {
        final prev = runs.last.last;
        final chars = prev.text.trim().length;
        final charWidth = chars == 0 ? 0.0 : prev.width / chars;
        if (f.left - (prev.left + prev.width) <= charWidth * 3) {
          runs.last.add(f);
          continue;
        }
      }
      runs.add([f]);
    }
    for (final run in runs) {
      final text = run.map((f) => f.text.trim()).join(' ');
      final left = run.first.left;
      final right = run.last.left + run.last.width;
      final parts = _splitItems(text);
      final total = text.length;
      var at = 0;
      for (final p in parts) {
        final i = text.indexOf(p, at);
        at = i < 0 ? at : i + p.length;
        final from = i < 0 || total == 0 ? 0.0 : i / total;
        final to = i < 0 || total == 0 ? 1.0 : (i + p.length) / total;
        out.add(
          _Seg(p, r, left + (right - left) * from, left + (right - left) * to),
        );
      }
    }
  }
  return out;
}

final _itemSeparator = RegExp(r'\s*[|•·▪●◦]\s*|\s{3,}|(?<=\D)\s+/\s+(?=\D)');

List<String> _splitItems(String text) {
  final out = <String>[];
  for (final part in text.split(_itemSeparator)) {
    out.addAll(_splitAtInnerLabels(part.trim()));
  }
  return [
    for (final p in out)
      if (p.trim().isNotEmpty) p.trim(),
  ];
}

/// "T 415 555 0132 M 415 555 0187" → two: a label after a digit, followed
/// by what that label names, starts a new item.
List<String> _splitAtInnerLabels(String text) {
  final out = <String>[];
  var start = 0;
  for (final m in _innerLabel.allMatches(text)) {
    if (m.start < start) continue;
    final rest = text.substring(m.end);
    // "030 1234567 mail@acme.de": an address after a number needs no label.
    final addressAfterNumber =
        RegExp(r'\d$').hasMatch(text.substring(0, m.start)) &&
        _emailPattern.matchAsPrefix(rest) != null;
    if (!addressAfterNumber && _stripLabel(rest).$1 == null) continue;
    out.add(text.substring(start, m.start).trim());
    start = m.end;
  }
  out.add(text.substring(start).trim());
  return out;
}

final _innerLabel = RegExp(r'(?<=\S)\s+(?=\p{L})', unicode: true);

/// Labels by kind, folded, without their `:` or `.`.
const Map<_Label, List<String>> _labelWords = {
  _Label.phone: [
    't',
    'tel',
    'tele',
    'telephone',
    'phone',
    'ph',
    'p',
    'office',
    'o',
    'main',
    'telefon',
    'telefono',
    'tfno',
    'tlf',
    'fon',
  ],
  _Label.mobile: [
    'm',
    'mob',
    'mobile',
    'cell',
    'c',
    'handy',
    'mobil',
    'portable',
    'movil',
    'cellulare',
    'cel',
    'gsm',
    'direct',
    'd',
    'dd',
  ],
  _Label.fax: ['f', 'fax', 'telecopie', 'telefax'],
  _Label.email: ['e', 'email', 'e-mail', 'mail', 'courriel', 'correo'],
  _Label.web: ['w', 'web', 'website', 'internet', 'site', 'url'],
};

/// `Tel.:` is one label's punctuation.
final _labelHead = RegExp(r'^([\p{L}-]{1,10})(\s*[:.]{0,2}\s*)', unicode: true);

/// An address with something before its `@`: `mail@acme.de` is no label and
/// `@acme.de`.
final _addressAhead = RegExp(r'^[^@\s][^@]*@');

/// [text]'s label and the rest, when it starts with one that is followed by
/// what it names (a phone label by a number, an email label by an address,
/// a web label by a host) — `Main Street` is no phone. A bilingual pair
/// (`Tél./Tel.`) is one label.
(_Label?, String) _stripLabel(String text) {
  final t = text.trim();
  final m = _labelHead.firstMatch(t);
  if (m == null) return (null, t);
  final word = m.group(1)!;
  final label = _labelOf(foldSearchText(word));
  if (label == null) return (null, t);
  // `e.jones@acme.com` is an address, not `E.` and `jones@acme.com`; a label
  // printed tight against its address starts with a capital (`E.jo@acme.com`).
  if (label == _Label.email &&
      m.group(2) == '.' &&
      !(_startsUpper(t) && !_startsUpper(t.substring(m.end)))) {
    return (null, t);
  }
  // A one-letter label needs its `:`, `.` or a space: `T415` is none.
  if (word.length == 1 && m.end == 1) return (null, t);
  var after = t.substring(m.end);
  if (after.startsWith('/')) {
    // `Tél./Tel. 514…`: the second label goes too.
    after = after.substring(1).trimLeft();
    final second = _labelHead.firstMatch(after);
    if (second != null && _labelOf(foldSearchText(second.group(1)!)) != null) {
      after = after.substring(second.end);
    }
  }
  if (!_shapeAfter(label, after)) return (null, t);
  return (label, after.trim());
}

bool _startsUpper(String s) => RegExp(r'^\p{Lu}', unicode: true).hasMatch(s);

_Label? _labelOf(String folded) {
  for (final MapEntry(:key, :value) in _labelWords.entries) {
    if (value.contains(folded)) return key;
  }
  return null;
}

bool _shapeAfter(_Label label, String after) => switch (label) {
  // A whole number: `Office 4` is a suite, `Main 12` no phone.
  _Label.phone || _Label.mobile || _Label.fax => _isPhone(after),
  _Label.email => _addressAhead.hasMatch(after),
  _Label.web => _urlShape.hasMatch(after.split(RegExp(r'\s')).first),
};

// ── Email ────────────────────────────────────────────────────────────────

final _emailPattern = RegExp(
  r'[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,24}',
);

/// The first email on the card, its segment taken. Only an email-shaped
/// segment is repaired, and only three ways: spaces around `@` and `.`, a
/// `,` read for the dot before the TLD, a trailing `.`.
String? _takeEmail(List<_Seg> segs) {
  for (final s in segs) {
    if (s.used || !s.body.contains('@')) continue;
    if (s.label != null && s.label != _Label.email) continue;
    final repaired = s.body
        .replaceAll(RegExp(r'\s*@\s*'), '@')
        .replaceAll(RegExp(r'\s*\.\s*(?=[A-Za-z0-9])'), '.')
        .replaceAllMapped(RegExp(r',(?=[A-Za-z]{2,24}$)'), (_) => '.')
        .replaceAll(RegExp(r'\.$'), '');
    final m = _emailPattern.firstMatch(repaired);
    if (m == null) continue;
    // The whole segment is the address (bar its label), or the rest is
    // what a leftover would only repeat.
    final rest = repaired.replaceRange(m.start, m.end, '').trim();
    if (rest.isNotEmpty && _hasLetterOrDigit(rest)) continue;
    s.used = true;
    final email = m.group(0)!;
    final at = email.lastIndexOf('@');
    return email.substring(0, at + 1) + email.substring(at + 1).toLowerCase();
  }
  return null;
}

// ── Website ──────────────────────────────────────────────────────────────

final _urlShape = RegExp(
  r'^(?:https?://)?(?:[A-Za-z0-9-]+\.)+[A-Za-z]{2,24}(?:/\S*)?$',
  caseSensitive: false,
);

/// The card's website: a host with a dot and a TLD that is either `www.`,
/// has a scheme, carries a web label, or shares the email's registrable
/// domain — so `J.Smith` or `Co.Ltd` is never one, and the site is never
/// made up from the email (a gmail.com address is no website).
String? _takeWebsite(List<_Seg> segs, String? emailDomain) {
  for (final s in segs) {
    if (s.used || s.body.contains('@')) continue;
    if (s.label != null && s.label != _Label.web) continue;
    final body = s.body.replaceAll(RegExp(r'[,;]$'), '');
    if (!_urlShape.hasMatch(body)) continue;
    final lower = body.toLowerCase();
    final host = _hostOf(body);
    final evidence =
        lower.startsWith('www.') ||
        lower.startsWith('http') ||
        s.label == _Label.web ||
        (emailDomain != null &&
            _registrable(host) == _registrable(emailDomain));
    if (!evidence) continue;
    s.used = true;
    // The host as a browser shows it; a path as printed.
    final schemeEnd = lower.startsWith('http') ? body.indexOf('://') + 3 : 0;
    final slash = body.indexOf('/', schemeEnd);
    final hostEnd = slash < 0 ? body.length : slash;
    return body.substring(0, hostEnd).toLowerCase() + body.substring(hostEnd);
  }
  return null;
}

String _hostOf(String url) {
  var h = url.toLowerCase().replaceFirst(RegExp(r'^https?://'), '');
  final slash = h.indexOf('/');
  if (slash >= 0) h = h.substring(0, slash);
  return h;
}

String _domainOf(String email) => email.split('@').last.toLowerCase();

/// Second-level names under a country code (`co.uk`, `com.au`).
const _secondLevels = {'co', 'com', 'org', 'net', 'ac', 'gov', 'edu', 'ltd'};

String _registrable(String host) {
  final parts = host.toLowerCase().split('.')..removeWhere((p) => p.isEmpty);
  if (parts.isNotEmpty && parts.first == 'www') parts.removeAt(0);
  if (parts.length <= 2) return parts.join('.');
  final tld = parts.last;
  final sld = parts[parts.length - 2];
  final keep = tld.length == 2 && _secondLevels.contains(sld) ? 3 : 2;
  return parts.sublist(parts.length - keep).join('.');
}

/// Hosts whose page is not the business's own domain.
const _sharedHosts = {
  'facebook.com', 'instagram.com', 'linkedin.com', 'etsy.com', 'linktr.ee', //
  'behance.net', 'wixsite.com', 'wordpress.com', 'squarespace.com',
};

/// The business's own domain, from the card's [website], else its [email]:
/// `acme.com`; null for a mail provider or a shared host.
String? cardCompanyDomain({String website = '', String email = ''}) {
  for (final host in [
    if (website.trim().isNotEmpty) _hostOf(website.trim()),
    if (email.contains('@')) _domainOf(email.trim()),
  ]) {
    final domain = _registrable(host);
    if (domain.contains('.') &&
        !_isMailProvider(domain) &&
        !_sharedHosts.contains(domain)) {
      return domain;
    }
  }
  return null;
}

/// `northwind` for `northwind.design`, `harbourfinch` for
/// `harbourfinch.co.uk`; null under four letters or for a mail provider.
String? _domainLabel(String host) {
  final reg = _registrable(host);
  final label = reg.split('.').first.replaceAll(RegExp('[^a-z0-9]'), '');
  if (label.length < 4 || _isMailProvider(reg)) return null;
  return label;
}

/// Providers under many country domains (`yahoo.co.uk`, `hotmail.fr`).
const _mailFamilies = {
  'gmail', 'googlemail', 'yahoo', 'ymail', 'hotmail', 'outlook', 'gmx', //
  'icloud', 'protonmail',
};

bool _isMailProvider(String domain) =>
    _mailProviders.contains(domain) ||
    _mailFamilies.contains(domain.split('.').first);

const _mailProviders = {
  'msn.com', 'mac.com', 'mail.com', 'live.co.uk', 'live.nl', 'live.fr', //
  'live.ca', 'live.com.au', 'btinternet.com', 'sky.com', 'talktalk.net',
  'virginmedia.com', 'ntlworld.com', 'comcast.net', 'verizon.net', 'att.net',
  'sbcglobal.net', 'bellsouth.net', 'cox.net', 'charter.net', 'shaw.ca',
  'rogers.com', 'telus.net', 'sympatico.ca', 'bigpond.com', 'optusnet.com.au',
  't-online.de', 'freenet.de', 'arcor.de', 'orange.fr', 'wanadoo.fr',
  'free.fr', 'sfr.fr', 'laposte.net', 'libero.it', 'virgilio.it', 'tiscali.it',
  'ziggo.nl', 'kpnmail.nl', 'planet.nl', 'telenet.be', 'skynet.be',
  'bluewin.ch', 'wp.pl', 'onet.pl', 'o2.pl', 'interia.pl', 'seznam.cz',
  'mail.ru', 'yandex.ru', 'zoho.com', 'fastmail.com', 'hey.com',
  'gmail.com',
  'googlemail.com',
  'outlook.com',
  'hotmail.com',
  'live.com',
  'yahoo.com',
  'icloud.com',
  'me.com',
  'aol.com',
  'proton.me',
  'protonmail.com',
  'gmx.de',
  'gmx.net',
  'web.de',
};

// ── Phones ───────────────────────────────────────────────────────────────

final _phoneBody = RegExp(
  r'^\+?[\d\s().\-/]+?(?:\s*(?:x|ext\.?|ext|extn|poste|durchwahl|dw)\s*\d{1,6})?$',
  caseSensitive: false,
);
final _dateLike = RegExp(r'^\d{1,2}[./-]\d{1,2}[./-]\d{2,4}$');

/// Phones: a mobile (or direct) label goes to the contact, a phone (office,
/// main) label to the client; one unlabelled number is the person's, and
/// more are left over. A fax is never filled.
void _takePhones(List<_Seg> segs, Map<CardField, CardValue> values) {
  // Labelled numbers first: an office number printed unlabelled above
  // `M 415 555 0187` must not take the contact's phone from the mobile.
  for (final labelled in const [true, false]) {
    for (final s in segs) {
      if (s.used || (s.label != null) != labelled) continue;
      final label = s.label;
      if (label == _Label.email || label == _Label.web) continue;
      if (!_isPhone(s.body)) continue;
      final field = switch (label) {
        _Label.mobile => CardField.contactPhone,
        _Label.phone => CardField.phone,
        _Label.fax => null,
        _ => CardField.contactPhone,
      };
      if (field == null || values.containsKey(field)) continue;
      values[field] = CardValue(s.body);
      s.used = true;
    }
  }
}

bool _isPhone(String body) {
  final b = body.trim();
  if (!_phoneBody.hasMatch(b) || _dateLike.hasMatch(b)) return false;
  final main = b.split(RegExp(r'\s*(?:x|ext)', caseSensitive: false)).first;
  final digits = main.replaceAll('(0)', '').replaceAll(RegExp(r'\D'), '');
  if (digits.length < 7 || digits.length > 15) return false;
  final runs = RegExp(r'\d+').allMatches(main).length - 1;
  return runs <= 4;
}

// ── Address ──────────────────────────────────────────────────────────────

class _Locality {
  const _Locality({
    this.city = '',
    this.state = '',
    required this.postalCode,
    this.country,
  });

  final String city;
  final String state;
  final String postalCode;

  /// The ISO2 country the shape belongs to; null for the shapes many
  /// countries share.
  final String? country;
}

const _usStates = {
  'AL', 'AK', 'AZ', 'AR', 'CA', 'CO', 'CT', 'DE', 'FL', 'GA', 'HI', 'ID', //
  'IL', 'IN', 'IA', 'KS', 'KY', 'LA', 'ME', 'MD', 'MA', 'MI', 'MN', 'MS',
  'MO', 'MT', 'NE', 'NV', 'NH', 'NJ', 'NM', 'NY', 'NC', 'ND', 'OH', 'OK',
  'OR', 'PA', 'RI', 'SC', 'SD', 'TN', 'TX', 'UT', 'VT', 'VA', 'WA', 'WV',
  'WI', 'WY', 'DC', 'PR', 'GU', 'VI', 'AS', 'MP',
};
const _caProvinces = {
  'AB', 'BC', 'MB', 'NB', 'NL', 'NS', 'NT', 'NU', 'ON', 'PE', 'QC', 'SK', //
  'YT',
};
const _auStates = {'NSW', 'VIC', 'QLD', 'SA', 'WA', 'TAS', 'NT', 'ACT'};

final _usLocality = RegExp(
  r'^(\p{L}[\p{L}\s.\x27-]*?),?\s+([A-Z]{2})\.?,?\s+(\d{5}(?:-\d{4})?)$',
  unicode: true,
);
final _caLocality = RegExp(
  r'^(\p{L}[\p{L}\s.\x27-]*?),?\s+([A-Z]{2}),?\s+([A-Za-z]\d[A-Za-z])\s?(\d[A-Za-z]\d)$',
  unicode: true,
);
final _ukLocality = RegExp(
  r'^(?:(\p{L}[\p{L}\s.\x27-]*?),?\s+)?([A-Z]{1,2}\d[A-Z\d]?)\s?(\d[A-Z]{2})$',
  unicode: true,
);
final _auLocality = RegExp(
  r'^(\p{L}[\p{L}\s.\x27-]*?),?\s+(NSW|VIC|QLD|SA|WA|TAS|NT|ACT),?\s+(\d{4})$',
  unicode: true,
);
final _nlLocality = RegExp(
  r'^(\d{4})\s?([A-Z]{2})\s+(\p{L}[\p{L}\s.\x27-]*)$',
  unicode: true,
);
final _plLocality = RegExp(
  r'^(\d{2}-\d{3})\s+(\p{L}[\p{L}\s.\x27-]*)$',
  unicode: true,
);
final _codeFirstLocality = RegExp(
  r'^(?:[A-Z]{1,2}-)?(\d{4,5})\s+(\p{L}[\p{L}\s.\x27-]*?)(?:\s+\(?([A-Z]{2})\)?)?$',
  unicode: true,
);

/// [text] read as a locality line — `City, ST 12345`, `City QC H2X 1Y4`,
/// `Town BS1 4DJ`, `Suburb NSW 2000`, `1234 AB City`, `12-345 City`,
/// `12345 City` — or null.
_Locality? _localityOf(String text) {
  final t = text.trim();
  if (_usLocality.firstMatch(t) case final m?
      when _usStates.contains(m.group(2))) {
    return _Locality(
      city: m.group(1)!.trim(),
      state: m.group(2)!,
      postalCode: m.group(3)!,
      country: 'US',
    );
  }
  if (_caLocality.firstMatch(t) case final m?
      when _caProvinces.contains(m.group(2))) {
    return _Locality(
      city: m.group(1)!.trim(),
      state: m.group(2)!,
      postalCode: '${m.group(3)} ${m.group(4)}'.toUpperCase(),
      country: 'CA',
    );
  }
  if (_auLocality.firstMatch(t) case final m?
      when _auStates.contains(m.group(2))) {
    return _Locality(
      city: m.group(1)!.trim(),
      state: m.group(2)!,
      postalCode: m.group(3)!,
      country: 'AU',
    );
  }
  if (_ukLocality.firstMatch(t) case final m?) {
    return _Locality(
      city: (m.group(1) ?? '').trim(),
      postalCode: '${m.group(2)} ${m.group(3)}',
      country: 'GB',
    );
  }
  if (_nlLocality.firstMatch(t) case final m? when _cityOk(m.group(3)!)) {
    return _Locality(
      city: m.group(3)!.trim(),
      postalCode: '${m.group(1)} ${m.group(2)}',
    );
  }
  if (_plLocality.firstMatch(t) case final m? when _cityOk(m.group(2)!)) {
    return _Locality(city: m.group(2)!.trim(), postalCode: m.group(1)!);
  }
  if (_codeFirstLocality.firstMatch(t) case final m?
      when _cityOk(m.group(2)!)) {
    return _Locality(
      city: m.group(2)!.trim(),
      state: m.group(3) ?? '',
      postalCode: m.group(1)!,
    );
  }
  return null;
}

/// A city is no street: `1200 Market Street` is a house number and a
/// street, not a postcode and a town.
bool _cityOk(String city) =>
    !_hasStreetWord(city) && !RegExp(r'\d').hasMatch(city);

const _streetWords = {
  'st',
  'street',
  'ave',
  'avenue',
  'rd',
  'road',
  'blvd',
  'boulevard',
  'lane',
  'ln',
  'dr',
  'drive',
  'way',
  'ct',
  'court',
  'pl',
  'place',
  'hwy',
  'highway',
  'pkwy',
  'parkway',
  'sq',
  'square',
  'str',
  'strasse',
  'rue',
  'via',
  'viale',
  'calle',
  'avenida',
  'av',
  'laan',
  'weg',
  'gasse',
  'plein',
  'straat',
  'gracht',
  'piazza',
  'plaza',
  'ul',
  'ulica',
  'chemin',
  'allee',
  'platz',
  'ring',
  'damm',
};

/// Street words that end a compound (`Hauptstraße`, `Keizersgracht`).
const _streetSuffixes = [
  'strasse',
  'straße',
  'str.',
  'weg',
  'gasse',
  'platz',
  'straat',
  'gracht',
  'laan',
  'allee',
  'ring',
  'damm',
  'vej',
  'gatan',
  'gata',
  'veien',
];

bool _hasStreetWord(String text) {
  final folded = foldSearchText(text);
  for (final w in folded.split(RegExp(r'[^\p{L}]+', unicode: true))) {
    if (w.isEmpty) continue;
    if (_streetWords.contains(w)) return true;
    for (final s in _streetSuffixes) {
      final fs = foldSearchText(s).replaceAll('.', '');
      if (w.length > fs.length && w.endsWith(fs)) return true;
    }
  }
  return false;
}

bool _isStreet(String text) =>
    _hasLetter(text) &&
    (RegExp(r'\d').hasMatch(text) || _hasStreetWord(text)) &&
    !text.contains('@') &&
    !_isPhone(text);

final _suitePattern = RegExp(
  r'^(?:suite|ste\.?|unit|floor|fl\.?|apt\.?|apartment|level|lvl|etage|stock|bureau|office|room|rm\.?|#)\s*#?\s*\w+'
  r'|^\d+(?:st|nd|rd|th)\s+floor$',
  caseSensitive: false,
);
final _suiteInside = RegExp(
  r'\s+((?:suite|ste\.?|unit|apt\.?|floor|fl\.?|level|bureau)\s*#?\s*\w+|#\s*\d+\w*)$',
  caseSensitive: false,
);

bool _isSuite(String text) {
  final t = text.trim();
  return _suitePattern.hasMatch(t) && t.split(RegExp(r'\s+')).length <= 3;
}

/// A street line's street and its Apt/Suite part: `1200 Market Street,
/// Suite 400`, `Unit 3, 45 George Street`, `12 Main St #4`.
(String, String) _splitSuite(String line) {
  final parts = line.split(',').map((p) => p.trim()).toList()
    ..removeWhere((p) => p.isEmpty);
  final suites = [
    for (final p in parts)
      if (_isSuite(p)) p,
  ];
  if (suites.isNotEmpty && suites.length < parts.length) {
    return (
      parts.where((p) => !suites.contains(p)).join(', '),
      suites.join(', '),
    );
  }
  if (_suiteInside.firstMatch(line) case final m?) {
    final street = line.substring(0, m.start).trim();
    if (_isStreet(street)) return (street, m.group(1)!.trim());
  }
  return (line.trim(), '');
}

const _ukRegions = {
  'england', 'scotland', 'wales', 'northern ireland', 'avon', //
  'bedfordshire', 'berkshire', 'buckinghamshire', 'cambridgeshire',
  'cheshire', 'cleveland', 'cornwall', 'county durham', 'cumbria',
  'derbyshire', 'devon', 'dorset', 'east sussex', 'east yorkshire', 'essex',
  'gloucestershire', 'greater london', 'greater manchester', 'hampshire',
  'herefordshire', 'hertfordshire', 'isle of wight', 'kent', 'lancashire',
  'leicestershire', 'lincolnshire', 'merseyside', 'middlesex', 'norfolk',
  'north yorkshire', 'northamptonshire', 'northumberland', 'nottinghamshire',
  'oxfordshire', 'rutland', 'shropshire', 'somerset', 'south yorkshire',
  'staffordshire', 'suffolk', 'surrey', 'sussex', 'tyne and wear',
  'warwickshire', 'west midlands', 'west sussex', 'west yorkshire',
  'wiltshire', 'worcestershire', 'yorkshire', 'fife', 'aberdeenshire',
  'ayrshire', 'lanarkshire', 'gwynedd', 'powys', 'dyfed', 'county antrim',
  'county down', 'county armagh', 'county fermanagh', 'county londonderry',
  'county tyrone', 'co. durham', 'co durham', 'co. antrim', 'co. down',
  'co. armagh', 'co. tyrone', 'huntingdonshire', 'east riding of yorkshire',
  'herts', 'bucks', 'berks', 'hants', 'middx', 'lancs', 'lincs', 'leics',
  'notts', 'northants', 'oxon', 'wilts', 'glos', 'cambs', 'beds', 'staffs',
  'worcs', 'warks', 'derbys', 'salop', 'yorks', 'n. yorks', 'w. yorks',
  's. yorks', 'clwyd', 'gwent', 'mid glamorgan', 'south glamorgan',
  'west glamorgan', 'glamorgan', 'pembrokeshire', 'carmarthenshire',
  'ceredigion', 'conwy', 'denbighshire', 'flintshire', 'monmouthshire',
  'anglesey', 'isle of anglesey', 'angus', 'argyll', 'banffshire',
  'berwickshire', 'dumfriesshire', 'dunbartonshire', 'east lothian',
  'inverness-shire', 'kincardineshire', 'kinross-shire', 'midlothian',
  'moray', 'perthshire', 'renfrewshire', 'roxburghshire', 'selkirkshire',
  'stirlingshire', 'west lothian', 'wigtownshire', 'highland',
};

bool _isUkRegion(String text) => _ukRegions.contains(foldSearchText(text));

/// The address, anchored on a locality line found from the bottom of the
/// card up. No locality, or no street with it → no address at all: half an
/// address mixed into a typed one is worse than none.
void _takeAddress(
  List<_Seg> segs,
  BusinessCardParseContext ctx,
  Map<CardField, CardValue> values,
) {
  for (var i = segs.length - 1; i >= 0; i--) {
    final s = segs[i];
    if (s.used || s.label != null) continue;
    var parts = s.body.split(',').map((p) => p.trim()).toList()
      ..removeWhere((p) => p.isEmpty);
    // "75002 Paris, France": a country after the locality on its line.
    String? printedCountry;
    if (parts.length > 1) {
      final c = _countryOf(parts.last, ctx);
      if (c != null) {
        printedCountry = c;
        parts = parts.sublist(0, parts.length - 1);
      }
    }
    _Locality? locality;
    var prefix = const <String>[];
    for (var k = 1; k <= parts.length && k <= 3; k++) {
      final candidate = parts.sublist(parts.length - k).join(', ');
      var found = _localityOf(candidate);
      if (found != null) {
        // "London, SW1A 1AA": the bare postcode matched first; the town is
        // the part before it.
        if (found.city.isEmpty && k < parts.length) {
          var at = parts.length - k - 1;
          // "Guildford, Surrey, GU1 1AA": the county or nation is no town.
          while (at > 0 && _isUkRegion(parts[at])) {
            at--;
          }
          final before = parts[at];
          final town =
              _isStreet(before) || _isSuite(before) || _isUkRegion(before)
              ? null
              : _localityOf('$before, $candidate');
          if (town != null && town.city.isNotEmpty) {
            found = town;
            k = parts.length - at;
          }
        }
        locality = found;
        prefix = parts.sublist(0, parts.length - k);
        break;
      }
    }
    if (locality == null) continue;

    var street = '';
    var suite = '';
    final streetSegs = <_Seg>[];
    if (prefix.isNotEmpty) {
      (street, suite) = _splitSuite(prefix.join(', '));
      if (!_isStreet(street)) continue;
    } else {
      // The segment just above, in the same column: a suite line may sit
      // between the street and the locality.
      final above = _segsAbove(segs, s, 2);
      if (above.isNotEmpty && _isSuite(above.first.body)) {
        suite = above.first.body;
        streetSegs.add(above.first);
        above.removeAt(0);
      }
      if (above.isEmpty || !_isStreet(above.first.body)) continue;
      String streetSuite;
      (street, streetSuite) = _splitSuite(above.first.body);
      streetSegs.add(above.first);
      if (streetSuite.isNotEmpty) {
        suite = suite.isEmpty ? streetSuite : '$streetSuite, $suite';
      }
    }

    // A country line just under the locality (or two, `Schweiz / Suisse`).
    final under = [
      for (final u in segs)
        if (!u.used && u.row == s.row + 1 && u.overlaps(s))
          if (_countryOf(u.body, ctx) case final c?) (seg: u, iso: c),
    ];
    if (printedCountry == null && under.isNotEmpty) {
      final isos = under.map((u) => u.iso).toSet();
      if (isos.length == 1) {
        printedCountry = isos.single;
        for (final u in under) {
          u.seg.used = true;
        }
      }
    }

    s.used = true;
    for (final x in streetSegs) {
      x.used = true;
    }
    values[CardField.address1] = CardValue(street);
    if (suite.isNotEmpty) values[CardField.address2] = CardValue(suite);
    if (locality.city.isNotEmpty) {
      values[CardField.city] = CardValue(locality.city);
    }
    if (locality.state.isNotEmpty) {
      values[CardField.state] = CardValue(locality.state);
    }
    values[CardField.postalCode] = CardValue(locality.postalCode.toUpperCase());
    if (printedCountry != null) {
      values[CardField.country] = CardValue(printedCountry);
    } else if (locality.country != null) {
      values[CardField.country] = CardValue(
        locality.country!,
        note: CardNote.countryInferred,
      );
    }
    return;
  }
}

/// Up to [n] unused segments above [s] in its column, nearest first.
List<_Seg> _segsAbove(List<_Seg> segs, _Seg s, int n) {
  final out = <_Seg>[];
  for (var row = s.row - 1; row >= 0 && out.length < n; row--) {
    final inRow = [
      for (final x in segs)
        if (x.row == row && x.overlaps(s)) x,
    ];
    if (inRow.isEmpty) continue;
    // A used segment (a phone, the email) ends the address block.
    final x = inRow.first;
    if (x.used || x.label != null) break;
    out.add(x);
  }
  return out;
}

const _countryAliases = {
  'usa': 'US',
  'u.s.a.': 'US',
  'u.s.a': 'US',
  'us': 'US',
  'u.s.': 'US',
  'united states': 'US',
  'united states of america': 'US',
  'uk': 'GB',
  'u.k.': 'GB',
  'great britain': 'GB',
  'united kingdom': 'GB',
  'england': 'GB',
  'scotland': 'GB',
  'wales': 'GB',
  'northern ireland': 'GB',
  'deutschland': 'DE',
  'germany': 'DE',
  'osterreich': 'AT',
  'schweiz': 'CH',
  'suisse': 'CH',
  'svizzera': 'CH',
  'switzerland': 'CH',
  'belgique': 'BE',
  'belgie': 'BE',
  'belgien': 'BE',
  'nederland': 'NL',
  'the netherlands': 'NL',
  'holland': 'NL',
  'espana': 'ES',
  'italia': 'IT',
  'sverige': 'SE',
  'norge': 'NO',
  'danmark': 'DK',
  'suomi': 'FI',
  'polska': 'PL',
  'ceska republika': 'CZ',
  'cesko': 'CZ',
  'eire': 'IE',
  'brasil': 'BR',
  'mexico': 'MX',
  'magyarorszag': 'HU',
  'turkiye': 'TR',
  'france': 'FR',
  'canada': 'CA',
  'australia': 'AU',
  'new zealand': 'NZ',
};

/// The ISO2 country [text] names in full — the catalogue's name in English,
/// an ISO code printed in capitals, or a common local form — else null.
String? _countryOf(String text, BusinessCardParseContext ctx) {
  final t = text.trim().replaceAll(RegExp(r'[.,;]$'), '');
  if (t.isEmpty || RegExp(r'\d').hasMatch(t)) return null;
  final folded = foldSearchText(t);
  if (_countryAliases[folded] case final iso?) return iso;
  final isCode = RegExp(r'^[A-Z]{2,3}$').hasMatch(t);
  if (isCode || folded.length > 3) {
    if (ctx.countries[folded] case final iso?) return iso;
  }
  return null;
}

// ── Job titles ───────────────────────────────────────────────────────────

const _titleWords = {
  'ceo',
  'cfo',
  'cto',
  'coo',
  'cmo',
  'cio',
  'founder',
  'co-founder',
  'cofounder',
  'owner',
  'president',
  'director',
  'manager',
  'lead',
  'partner',
  'principal',
  'consultant',
  'engineer',
  'designer',
  'developer',
  'architect',
  'accountant',
  'attorney',
  'officer',
  'vp',
  'vice',
  'specialist',
  'coordinator',
  'associate',
  'representative',
  'agent',
  'gerant',
  'gerante',
  'directeur',
  'directrice',
  'directora',
  'inhaber',
  'inhaberin',
  'executive',
  'head',
  'chairman',
  'secretary',
  'assistant',
  'advisor',
  'adviser',
  'analyst',
  'administrator',
  'supervisor',
  'technician',
  'socio',
  'socia',
  'responsable',
  'amministratore',
  'titolare',
  'eigenaar',
  'directeur-generaal',
};

/// Long title words that also start longer ones (`Geschäftsführerin`).
const _titleStems = ['geschaftsfuhrer', 'prokurist', 'vertriebs'];

bool _hasTitleWord(String text) {
  final words = foldSearchText(
    text,
  ).split(RegExp(r'[^\p{L}-]+', unicode: true));
  for (final w in words) {
    if (w.isEmpty) continue;
    if (_titleWords.contains(w)) return true;
    for (final stem in _titleStems) {
      if (w.startsWith(stem)) return true;
    }
  }
  return false;
}

// ── Company ──────────────────────────────────────────────────────────────

/// Legal suffixes, without dots or spaces, → how they are written.
const _legalSuffixes = {
  'inc': 'Inc',
  'llc': 'LLC',
  'ltd': 'Ltd',
  'limited': 'Limited',
  'co': 'Co',
  'corp': 'Corp',
  'corporation': 'Corporation',
  'company': 'Company',
  'plc': 'PLC',
  'llp': 'LLP',
  'lp': 'LP',
  'gmbh': 'GmbH',
  'ag': 'AG',
  'kg': 'KG',
  'ug': 'UG',
  'ek': 'e.K.',
  'sa': 'SA',
  'sas': 'SAS',
  'sarl': 'SARL',
  'sl': 'SL',
  'srl': 'Srl',
  'spa': 'SpA',
  'bv': 'BV',
  'nv': 'NV',
  'pty': 'Pty',
  'ptyltd': 'Pty Ltd',
  'ab': 'AB',
  'as': 'AS',
  'aps': 'ApS',
  'oy': 'Oy',
  'kk': 'K.K.',
  'pvt': 'Pvt',
  'pvtltd': 'Pvt Ltd',
  'spzoo': 'Sp. z o.o.',
  'sro': 's.r.o.',
  'gmbhcokg': 'GmbH & Co. KG',
  'cokg': 'Co. KG',
};

/// The legal suffix [text] ends with, as its last one to four tokens, or
/// null.
String? _legalSuffixAt(String text) {
  final tokens = text.trim().split(RegExp(r'\s+'));
  for (var n = 4; n >= 1; n--) {
    if (tokens.length <= n) continue;
    final tail = tokens
        .sublist(tokens.length - n)
        .join()
        .replaceAll(RegExp(r'[.,&]'), '')
        .toLowerCase();
    if (_legalSuffixes.containsKey(tail)) return tail;
  }
  return null;
}

final _cityAndState = RegExp(
  r'^(\p{L}[\p{L}\s.\x27-]*?)(,?)\s+([A-Z]{2,3})$',
  unicode: true,
);

/// Cities whose state is also a legal suffix (Colorado, Alberta, Nevada,
/// South Australia): `Denver CO` is a place, `Volvo AB` a company.
const _suffixStateCities = {
  'denver', 'boulder', 'aurora', 'lakewood', 'littleton', 'golden', //
  'colorado springs', 'fort collins', 'pueblo', 'arvada', 'westminster',
  'centennial', 'thornton', 'broomfield', 'longmont', 'loveland', 'greeley',
  'castle rock', 'aspen', 'vail', 'durango', 'grand junction', 'evergreen',
  'calgary', 'edmonton', 'red deer', 'lethbridge', 'airdrie', 'medicine hat',
  'grande prairie', 'banff', 'canmore', 'st. albert', 'st albert',
  'sherwood park', 'las vegas', 'reno', 'henderson', 'carson city', 'sparks',
  'adelaide', 'mount gambier', 'glenelg', 'norwood',
};

/// Whether [text] is a city and its state with no postal code (`Denver, CO`,
/// `New York NY`): neither a company nor a person. `Jane Smith, MD` is one.
bool _isPlace(String text) {
  final m = _cityAndState.firstMatch(text.trim());
  if (m == null) return false;
  final state = m.group(3)!;
  if (!_usStates.contains(state) &&
      !_caProvinces.contains(state) &&
      !_auStates.contains(state)) {
    return false;
  }
  if (_postNominals.contains(state.toLowerCase())) return false;
  // `García, SA` and `Volvo, AB` are companies, comma or not.
  if (_legalSuffixes.containsKey(state.toLowerCase())) {
    return _suffixStateCities.contains(foldSearchText(m.group(1)!));
  }
  return m.group(2)!.isNotEmpty || !_isAllCaps(m.group(1)!);
}

/// Whether [text], letters and digits only, holds one of the domain
/// [labels] (`NORTHWIND DESIGN CO.` holds `northwind`).
bool _holdsDomainLabel(String text, Set<String> labels) {
  if (labels.isEmpty) return false;
  final squashed = foldSearchText(text).replaceAll(RegExp('[^a-z0-9]'), '');
  for (final l in labels) {
    if (squashed.contains(l)) return true;
  }
  return false;
}

/// The company line as the form should hold it: as printed, unless it is
/// all capitals, which are title-cased — a legal suffix as it is written
/// (`INC.` → `Inc.`) and an acronym kept ([_keepsCapitals]).
String _companyName(String text) {
  final t = text.trim();
  if (!_isAllCaps(t)) return t;
  return t
      .split(' ')
      .map((word) {
        final bare = word.replaceAll(RegExp(r'[.,&]'), '').toLowerCase();
        if (_legalSuffixes[bare] case final written?) {
          // Dotted as printed (`S.A.`), else the written form and the trailing
          // dot or comma the card had.
          if (RegExp(r'\w\.\w').hasMatch(word)) return word;
          final tail = RegExp(r'[.,]+$').firstMatch(word)?.group(0) ?? '';
          return written.endsWith('.') ? written : '$written$tail';
        }
        final letters = word.replaceAll(RegExp(r'[^\p{L}]', unicode: true), '');
        if (_keepsCapitals(letters)) return word;
        return _titleCase(word);
      })
      .join(' ');
}

/// An acronym in a line of capitals: two or three letters that are no
/// common word (`IBM`, `BMW`, not `THE`), or up to five with no vowel
/// (`KPMG`). `ACME` and `SONS` are title-cased; so, unavoidably, is `HVAC`.
bool _keepsCapitals(String letters) {
  if (letters.length < 2) return false;
  final lower = letters.toLowerCase();
  if (letters.length <= 3 && !_commonShortWords.contains(lower)) return true;
  return letters.length <= 5 &&
      !RegExp('[aeiouyàâäéèêëïîôöùûüÿáíóú]').hasMatch(lower);
}

const _commonShortWords = {
  'the', 'and', 'for', 'of', 'de', 'du', 'la', 'le', 'les', 'et', 'und', //
  'von', 'van', 'der', 'den', 'des', 'del', 'y', 'e', 'a', 'an', 'to', 'by',
  'at', 'in', 'on', 'my', 'our', 'new', 'big', 'top', 'one', 'two', 'art',
  'bar', 'car', 'pro', 'max', 'sun', 'sea', 'oak', 'red', 'eco', 'zen',
};

// ── Person ───────────────────────────────────────────────────────────────

const _particles = {
  'van', 'von', 'de', 'der', 'den', 'da', 'di', 'del', 'della', 'la', 'le', //
  'du', 'dos', 'das', 'do', 'bin', 'al', 'ter', 'ten', 'zu', 'y', 'e',
};
const _honorifics = {
  'mr', 'mrs', 'ms', 'miss', 'mx', 'dr', 'prof', 'herr', 'frau', 'm', 'mme', //
  'mlle', 'sr', 'sra', 'srta', 'ing', 'dott', 'dottssa', 'avv', 'arch',
  'sig', 'sigra', 'dipl', 'mag',
};
const _postNominals = {
  'phd', 'mba', 'cpa', 'esq', 'jr', 'sr', 'ii', 'iii', 'iv', 'cfa', 'md', //
  'dds', 'pe', 'msc', 'bsc', 'ma', 'ba', 'llm', 'jd', 'rn', 'frcs', 'aia',
  'pmp', 'cfp', 'cma', 'acca', 'aca', 'fca', 'fcca', 'ccim', 'lcsw', 'lmft',
  'aicp',
};

final _nameWord = RegExp(
  r"^(?:\p{Lu}[\p{L}'’-]*|\p{Lu}\.|\p{Ll}+)$",
  unicode: true,
);

/// [text]'s name words — honorifics and post-nominals dropped — when it can
/// be a person's name: two to four words of letters (hyphens, apostrophes,
/// accents, a middle initial, the lower-case particles), no digit, no title
/// word, no legal suffix. Null otherwise.
List<String>? _personWords(String text) {
  if (RegExp(r'[\d@/:]').hasMatch(text)) return null;
  var words = _withoutCredentials(text)
      .replaceAll(',', ' ')
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toList();
  String bare(String w) => foldSearchText(w).replaceAll('.', '');
  while (words.isNotEmpty && _honorifics.contains(bare(words.first))) {
    words = words.sublist(1);
  }
  while (words.isNotEmpty && _postNominals.contains(bare(words.last))) {
    words = words.sublist(0, words.length - 1);
  }
  if (words.length < 2 || words.length > 4) return null;
  var named = 0;
  for (final w in words) {
    if (!_nameWord.hasMatch(w)) return null;
    final lower = w == w.toLowerCase();
    if (lower && !_particles.contains(w)) return null;
    if (!lower && !w.endsWith('.')) named++;
  }
  if (named < 2) return null;
  if (_particles.contains(words.first.toLowerCase()) &&
      words.first == words.first.toLowerCase()) {
    return null;
  }
  return words;
}

final _credential = RegExp(r'^\p{Lu}{2,5}$', unicode: true);

/// `Jane Smith` of `Jane Smith, LEED AP`: capitals after a comma are
/// credentials, on a line not itself in capitals (`VAN DER BERG, JAN`).
String _withoutCredentials(String text) {
  final comma = text.indexOf(',');
  if (comma < 0) return text;
  final head = text.substring(0, comma).trim();
  final after = text.substring(comma + 1).trim();
  // `Smith, Jane`: the last name first.
  if (!head.contains(' ') &&
      after.isNotEmpty &&
      !after.contains(',') &&
      _isAllCaps(head) == _isAllCaps(after) &&
      !_postNominals.contains(foldSearchText(after))) {
    return '$after $head';
  }
  if (!head.contains(' ') || _isAllCaps(head)) return text;
  final tail = text
      .substring(comma + 1)
      .split(RegExp(r'[\s,]+'))
      .where((w) => w.isNotEmpty);
  return tail.isNotEmpty && tail.every(_credential.hasMatch) ? head : text;
}

typedef _Person = ({_Seg seg, List<String> words});

/// The candidate the email's local part names: `maria@`, `m.vanderberg@`,
/// `mvdberg@`, `jgarcia@` (a name word of three letters or more inside it,
/// or the initials and the last name). Null when none or more than one does.
_Person? _personByEmail(List<_Person> candidates, String local) {
  final l = foldSearchText(local).replaceAll(RegExp('[^a-z]'), '');
  if (l.length < 3) return null;
  _Person? best;
  var bestScore = 0;
  var tie = false;
  for (final c in candidates) {
    final folded = [
      for (final w in c.words)
        foldSearchText(w).replaceAll(RegExp('[^a-z]'), ''),
    ];
    var score = 0;
    for (final w in folded) {
      if (w.length >= 3 && !_particles.contains(w) && l.contains(w)) {
        score += w.length;
      }
    }
    final initials = folded.map((w) => w.isEmpty ? '' : w[0]).join();
    if (score == 0 && l == initials) score = initials.length;
    if (score == 0) continue;
    if (score > bestScore) {
      best = c;
      bestScore = score;
      tie = false;
    } else if (score == bestScore) {
      tie = true;
    }
  }
  return tie ? null : best;
}

/// Words of a business's name, not a person's.
const _tradeWords = {
  'photography', 'photo', 'photos', 'design', 'designs', 'studio', 'studios', //
  'consulting', 'consultancy', 'services', 'solutions', 'group', 'estate',
  'realty', 'properties', 'marketing', 'media', 'interiors', 'construction',
  'landscaping', 'cleaning', 'plumbing', 'electrical', 'catering', 'bakery',
  'architecture', 'architects', 'accounting', 'bookkeeping', 'insurance',
  'travel', 'events', 'productions', 'creative', 'digital', 'fitness', 'yoga',
  'dental', 'joinery', 'carpentry', 'roofing', 'painting', 'repairs', 'motors',
  'garage', 'salon', 'spa', 'partners', 'associates', 'agency', 'works', 'shop',
  'store', 'web', 'software', 'tech', 'systems', 'translations', 'films',
};

/// Of the line the address names ([a]) and the one above a job title ([b]),
/// the person: the one without a trade word, else [a] when the two share a
/// name; null when nothing tells them apart.
_Person? _personNotTrade(_Person a, _Person b) {
  bool trade(_Person p) =>
      p.words.any((w) => _tradeWords.contains(foldSearchText(w)));
  final (ta, tb) = (trade(a), trade(b));
  if (ta != tb) return ta ? b : a;
  // `Jane Doe` and `Doe Florals`: one name in both is the person's own, and
  // the address is theirs.
  final shared = {for (final w in a.words) foldSearchText(w)}
    ..retainAll({for (final w in b.words) foldSearchText(w)})
    ..removeAll(_particles);
  return shared.isEmpty ? null : a;
}

/// The candidate directly above a job-title line, in its column.
_Person? _personAboveTitle(List<_Person> candidates, List<_Seg> segs) {
  for (final t in segs) {
    if (!t.isTitle) continue;
    for (final c in candidates) {
      if (c.seg.row == t.row - 1 && c.seg.overlaps(t)) return c;
    }
  }
  return null;
}

/// First and last name: a particle and everything after it is the last name
/// ("Maria" / "van der Berg"); else the last word ("Mary Ann" / "Smith"),
/// unless one word alone is in capitals among mixed-case ones ("SMITH
/// Jane"). Three words or more with no particle are unsure, and so is a short
/// word in capitals: `AJ Smith` has initials first, `LEE Jane` a last name.
/// A line in capitals is title-cased.
(String, String, bool) _splitName(List<String> raw) {
  final allCaps = _isAllCaps(raw.join(' '));
  final words = allCaps ? raw.map(_titleCaseName).toList() : raw;
  var initials = false;
  if (!allCaps) {
    final caps = [
      for (final (i, w) in raw.indexed)
        if (w.length > 1 && _isAllCaps(w)) i,
    ];
    final letters = caps.length == 1
        ? raw[caps.single].replaceAll(RegExp(r'[^\p{L}]', unicode: true), '')
        : '';
    initials =
        caps.length == 1 &&
        caps.single == 0 &&
        !_shortSurnames.contains(foldSearchText(letters)) &&
        (letters.length <= 2 ||
            (letters.length == 3 && !_vowel.hasMatch(foldSearchText(letters))));
    if (caps.length == 1 && !initials) {
      final last = _titleCaseName(raw[caps.single]);
      final first = [
        for (final (i, w) in raw.indexed)
          if (i != caps.single) w,
      ].join(' ');
      return (first, last, letters.length <= 3);
    }
  }
  for (var i = 1; i < words.length; i++) {
    if (_particles.contains(words[i].toLowerCase())) {
      return (words.sublist(0, i).join(' '), words.sublist(i).join(' '), false);
    }
  }
  final initialsOnly = words
      .sublist(1, words.length - 1)
      .every((w) => w.endsWith('.') && w.length <= 2);
  return (
    words.sublist(0, words.length - 1).join(' '),
    words.last,
    initials || (words.length >= 3 && !initialsOnly),
  );
}

final _vowel = RegExp('[aeiouy]');

/// Two-letter surnames, so capitals in front are no initials: `LI Wei`.
const _shortSurnames = {
  'li', 'wu', 'xu', 'ma', 'hu', 'ng', 'le', 'vo', 'ho', 'lu', 'yu', 'he', //
  'gu', 'su', 'du', 'ko', 'oh', 'an', 'do', 'ha', 'ly', 'ye', 'yi', 'qi',
  'lo', 'mo', 'ku', 'fu', 'ge', 'ni', 'ou', 'ip', 'xi', 'yo', 'bu', 'to',
  'au', 'tu', 'so', 'go', 'sy', 'uy', 'ta', 'no',
};

String _titleCaseName(String word) {
  final lower = word.toLowerCase();
  if (_particles.contains(lower)) return lower;
  return _titleCase(word);
}

/// `O'NEILL` → `O'Neill`, `JEAN-LUC` → `Jean-Luc`.
String _titleCase(String word) {
  final buf = StringBuffer();
  var start = true;
  for (final ch in word.split('')) {
    final isLetter = RegExp(r'\p{L}', unicode: true).hasMatch(ch);
    if (isLetter) {
      buf.write(start ? ch.toUpperCase() : ch.toLowerCase());
      start = false;
    } else {
      buf.write(ch);
      start = ch == '-' || ch == "'" || ch == '’' || ch == ' ';
    }
  }
  return buf.toString();
}

bool _isAllCaps(String text) {
  final letters = text.replaceAll(RegExp(r'[^\p{L}]', unicode: true), '');
  return letters.length >= 2 &&
      letters == letters.toUpperCase() &&
      letters != letters.toLowerCase();
}

bool _hasLetter(String text) => RegExp(r'\p{L}', unicode: true).hasMatch(text);

bool _hasLetterOrDigit(String text) =>
    RegExp(r'[\p{L}\d]', unicode: true).hasMatch(text);
