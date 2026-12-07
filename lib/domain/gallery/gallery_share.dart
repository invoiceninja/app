/// "Share to gallery" (PLAN 3g, UX review §11): what the app sends to
/// invoiceninja.org's `POST /drafts`, and the privacy check that runs first.
///
/// A leaf: content in, content out, so the check is unit-testable and the
/// sheet only draws it.
///
/// **What is sent** is the content alone, in the gallery's shapes (a design's
/// sections and blocks, a template's sections and `entities`, an email
/// style's HTML, a portal style's CSS) and a name. **Never sent:** company
/// details, clients, the portal's header, footer or JavaScript, the user's
/// email, the server's address, tokens.
library;

import 'package:admin/data/models/api/design_api_model.dart';
import 'package:admin/data/models/domain/company_settings.dart';
import 'package:admin/data/models/domain/design.dart';
import 'package:admin/data/models/domain/design_block_wire.dart';
import 'package:admin/domain/gallery/gallery_content.dart';

/// The gallery's item kinds, as `POST /drafts` names them.
enum GalleryShareKind {
  design('design'),
  template('template'),
  emailStyle('email_style'),
  portalStyle('portal_style');

  const GalleryShareKind(this.wire);

  final String wire;

  /// Code the app must never rewrite: a fix in a template only points.
  bool get isCode => this == template;
}

/// One thing to share: its kind, a name, and the content `POST /drafts`
/// takes.
class GalleryShareDraft {
  const GalleryShareDraft({
    required this.kind,
    required this.name,
    required this.content,
  });

  final GalleryShareKind kind;
  final String name;
  final Map<String, Object?> content;

  /// Every text the privacy check reads, by its path in [content]
  /// (`design.body`, `blocks.3.properties.text`, `email_style_custom`): the
  /// HTML sections, a block design's blocks, a design's own extras (its
  /// `customCss`) — everything that is sent, so nothing leaves unread.
  Map<String, String> get sections {
    final out = <String, String>{};
    void walk(Object? node, String path) {
      if (node is String) {
        if (node.isNotEmpty) out[path] = node;
      } else if (node is Map) {
        for (final e in node.entries) {
          walk(e.value, path.isEmpty ? '${e.key}' : '$path.${e.key}');
        }
      } else if (node is List) {
        for (var i = 0; i < node.length; i++) {
          walk(node[i], '$path.$i');
        }
      }
    }

    // The name is sent too ("Acme Ltd invoice").
    if (name.isNotEmpty) out['name'] = name;
    for (final e in content.entries) {
      // `entities` is the records a template runs on, not text.
      if (e.key != 'entities') walk(e.value, e.key);
    }
    return out;
  }

  /// This draft with the texts at [sections]' paths replaced.
  GalleryShareDraft withSections(Map<String, String> sections) {
    Object? rebuild(Object? node, String path) {
      if (node is String) return sections[path] ?? node;
      if (node is Map) {
        return <String, Object?>{
          for (final e in node.entries)
            '${e.key}': rebuild(
              e.value,
              path.isEmpty ? '${e.key}' : '$path.${e.key}',
            ),
        };
      }
      if (node is List) {
        return [
          for (var i = 0; i < node.length; i++) rebuild(node[i], '$path.$i'),
        ];
      }
      return node;
    }

    return GalleryShareDraft(
      kind: kind,
      name: sections['name'] ?? name,
      content: {
        for (final e in content.entries) e.key: rebuild(e.value, e.key),
      },
    );
  }

  /// The longest name the gallery takes; the website's form is where it is
  /// really chosen.
  static const int maxNameLength = 80;

  Map<String, Object?> toJson() => {
    'kind': kind.wire,
    'name': String.fromCharCodes(name.runes.take(maxNameLength)).trim(),
    'content': content,
  };
}

/// A custom design or template as the gallery takes it: the sections under
/// `design` (all four HTML ones present, empty or not), a block design's
/// `blocks` and their settings beside them, a template's `entities`. A plain
/// design sends no `blocks` key at all — even `[]` would make it a block
/// design.
///
/// **Only the fields the gallery takes, where it takes them**
/// ([kGalleryBlockSettings]): it refuses a design carrying any other
/// (`unknown_field`), which no edit here could fix.
GalleryShareDraft shareDraftFromDesign(Design design) {
  final wire = design.template.toApi().toWireJson();
  final blocks = wire['blocks'];
  final sections = <String, Object?>{
    for (final key in const ['includes', 'header', 'body', 'footer'])
      key: wire[key] is String ? wire[key] : '',
    for (final key in const ['product', 'task'])
      if (wire[key] is String) key: wire[key],
  };
  final kind = design.isTemplate
      ? GalleryShareKind.template
      : GalleryShareKind.design;
  return GalleryShareDraft(
    kind: kind,
    name: design.name,
    content: {
      'design': sections,
      if (kind == GalleryShareKind.design &&
          blocks is List &&
          blocks.isNotEmpty) ...{
        'blocks': blocks,
        ...galleryBlockSettings(wire),
      },
      if (kind == GalleryShareKind.template)
        'entities': design.entities.join(','),
    },
  );
}

/// The custom email design (Email Settings › Email Design: Custom).
GalleryShareDraft shareDraftFromEmailStyle(String html, {String name = ''}) =>
    GalleryShareDraft(
      kind: GalleryShareKind.emailStyle,
      name: name,
      content: {'email_style_custom': html},
    );

/// The portal's Custom CSS — only the CSS: the header, footer and
/// JavaScript are never shared.
GalleryShareDraft shareDraftFromPortalCss(String css, {String name = ''}) =>
    GalleryShareDraft(
      kind: GalleryShareKind.portalStyle,
      name: name,
      content: {'portal_custom_css': css},
    );

// ─────────────────────────── Privacy check ───────────────────────────

/// What a finding offers.
enum PrivacyFix {
  /// Swap it for the placeholder that fills in each company's own value.
  placeholder,

  /// Delete it (someone else's email address, a bank account number).
  remove,

  /// Code: point at it, never rewrite it.
  none,
}

/// Where a finding is: a section and its 1-based line.
typedef PrivacyLocation = ({String section, int line});

/// One of the company's details (or a detail-shaped value) found in the
/// content.
class PrivacyFinding {
  const PrivacyFinding({
    required this.id,
    required this.labelKey,
    required this.shown,
    required this.count,
    required this.locations,
    required this.fix,
    required this.pattern,
    this.placeholder,
    this.wordsOnly = false,
  });

  /// Stable within one check, for the sheet's Keep / Undo state.
  final String id;

  /// What it is ("Your company name"), as a translation key.
  final String labelKey;

  /// The text found, shortened for display.
  final String shown;
  final int count;
  final List<PrivacyLocation> locations;
  final PrivacyFix fix;

  /// The `$company.*` variable [PrivacyFix.placeholder] swaps in.
  final String? placeholder;

  /// What it matches, for [applyPrivacyFix].
  final RegExp pattern;

  /// Looked for in what is read, never in code: a city called Orange is not
  /// `color: orange`, a postal code 1000 not `z-index: 1000` ([_codeRanges]).
  final bool wordsOnly;
}

/// The company's own details the check looks for, with the placeholder the
/// server fills for each (HtmlEngine's `$company.*`, checked in the IN
/// source). The state is left out: a two-letter code matches everywhere.
List<(String key, String? value, String placeholder)> _detailsOf(
  CompanySettings s,
) => [
  // First, and fixes are applied in this order: it is a URL the website's own
  // host may be part of. An `<img src>` or a CSS `url()`.
  ('gallery_privacy_logo_url', s.companyLogo, r'$company.logo'),
  ('gallery_privacy_company_name', s.name, r'$company.name'),
  ('gallery_privacy_email', s.email, r'$company.email'),
  ('gallery_privacy_phone', s.phone, r'$company.phone'),
  ('gallery_privacy_website', s.website, r'$company.website'),
  ('gallery_privacy_vat_number', s.vatNumber, r'$company.vat_number'),
  ('gallery_privacy_id_number', s.idNumber, r'$company.id_number'),
  ('gallery_privacy_address', s.address1, r'$company.address1'),
  ('gallery_privacy_address', s.address2, r'$company.address2'),
  ('gallery_privacy_address', s.city, r'$company.city'),
  ('gallery_privacy_address', s.postalCode, r'$company.postal_code'),
  ('gallery_privacy_custom_field', s.customValue1, r'$company.custom1'),
  ('gallery_privacy_custom_field', s.customValue2, r'$company.custom2'),
  ('gallery_privacy_custom_field', s.customValue3, r'$company.custom3'),
  ('gallery_privacy_custom_field', s.customValue4, r'$company.custom4'),
];

/// An email address: a letters-only top-level domain, and not a retina file
/// name (`logo@2x.png`) or a path.
final RegExp _emailShape = RegExp(
  r'(?<![\w/.+-])[\w.+-]+@[\w-]+(?:\.[\w-]+)*\.(?!(?:png|jpe?g|gif|webp|svg|avif|ico|css|js)\b)[A-Za-z]{2,}\b',
);
final RegExp _ibanShape = RegExp(
  r'\b[A-Z]{2}\d{2}(?:[ ]?[A-Z0-9]{4}){3,7}(?:[ ]?[A-Z0-9]{1,3})?\b',
);

/// An embedded image big enough to be a logo: under ~1.5 KB it's an icon.
final RegExp _bigImage = RegExp(
  r'data:image/[a-zA-Z+.\-]+;base64,[A-Za-z0-9+/=\s]{2000,}',
);

/// Finds the company's own details in [draft]: exact values from its
/// settings (a word boundary on each side, so a postal code isn't found
/// inside a longer number), email addresses and bank account numbers by
/// shape, and embedded images big enough to be a logo. Never blocks; the
/// sheet offers Fix / Keep, and moderation checks again.
List<PrivacyFinding> checkPrivacy(
  GalleryShareDraft draft,
  CompanySettings company, {
  String? serverHost,
}) {
  final sections = draft.sections;
  final code = draft.kind.isCode;
  final css = draft.kind == GalleryShareKind.portalStyle;
  final findings = <PrivacyFinding>[];
  final seen = <String>{};
  final ranges = <String, List<_Range>>{};
  List<_Range> codeOf(String path, String text) =>
      ranges[path] ??= _codeRanges(path, text, css: css);

  void add(
    String id,
    String labelKey,
    RegExp pattern,
    PrivacyFix fix, {
    String? placeholder,
    String? shown,
    bool wordsOnly = false,
  }) {
    final locations = <PrivacyLocation>[];
    var count = 0;
    String? first;
    for (final e in sections.entries) {
      final skip = wordsOnly ? codeOf(e.key, e.value) : const <_Range>[];
      for (final m in pattern.allMatches(e.value)) {
        if (_inCode(m, skip)) continue;
        count++;
        first ??= m.group(0);
        locations.add((section: e.key, line: _lineOf(e.value, m.start)));
      }
    }
    if (count == 0) return;
    // A title has no placeholders: "$company.name invoice" is what would show.
    final inNameOnly = locations.every((l) => l.section == 'name');
    findings.add(
      PrivacyFinding(
        id: id,
        labelKey: labelKey,
        shown: shown ?? _shorten(first!),
        count: count,
        locations: locations,
        fix: code
            ? PrivacyFix.none
            // Portal CSS is printed as it is: a `$company.*` there would
            // reach every portal as that literal text.
            : ((css || inNameOnly) && fix == PrivacyFix.placeholder
                  ? PrivacyFix.remove
                  : fix),
        pattern: pattern,
        placeholder: css || inNameOnly ? null : placeholder,
        wordsOnly: wordsOnly,
      ),
    );
  }

  var i = 0;
  for (final (key, raw, placeholder) in _detailsOf(company)) {
    final value = raw?.trim() ?? '';
    if (value.length < 4 || !seen.add(value.toLowerCase())) continue;
    final pattern = switch (key) {
      'gallery_privacy_website' => _websitePattern(value),
      'gallery_privacy_phone' => _phonePattern(value),
      'gallery_privacy_vat_number' ||
      'gallery_privacy_id_number' => _numberPattern(value),
      _ when _linkable.contains(key) => _inLink(value),
      _ => _exact(value),
    };
    if (pattern == null) continue;
    add(
      'detail_${i++}',
      key,
      pattern,
      PrivacyFix.placeholder,
      placeholder: placeholder,
      wordsOnly: !_linkable.contains(key),
    );
  }

  // Other email addresses: a client's, a colleague's. The company's own was
  // found above, and a `$variable` is not an address.
  final own = (company.email ?? '').trim().toLowerCase();
  final others = <String>{
    for (final text in sections.values)
      for (final m in _emailShape.allMatches(text))
        if (m.group(0)!.toLowerCase() != own && !m.group(0)!.contains(r'$'))
          m.group(0)!,
  };
  for (final address in others) {
    add(
      'email_${i++}',
      'gallery_privacy_other_email',
      _inLink(address),
      PrivacyFix.remove,
    );
  }

  // This server's own address (a self-hosted install's domain in a link or
  // an asset URL): pointed at, never rewritten — removing a host from a URL
  // would leave a broken one.
  final host = serverHost?.trim().toLowerCase() ?? '';
  if (host.length >= 4 && !_sharedHosts.contains(host)) {
    add('server', 'gallery_privacy_server', _inLink(host), PrivacyFix.none);
  }

  add('iban', 'gallery_privacy_bank_account', _ibanShape, PrivacyFix.remove);

  // Matched by length, never by its text: a real logo is tens of KB, far
  // past what a regex may spell out.
  final images = [
    for (final text in sections.values)
      for (final m in _bigImage.allMatches(text)) m.group(0)!,
  ];
  if (images.isNotEmpty) {
    final kb = (images.first.length * 3 / 4 / 1024).round();
    add(
      'image',
      'gallery_privacy_image',
      _bigImage,
      PrivacyFix.placeholder,
      placeholder: r'$company.logo',
      shown: '$kb KB',
    );
  }
  return findings;
}

/// [draft] with [finding] fixed: every match swapped for its placeholder or
/// removed. A code finding is never applied.
GalleryShareDraft applyPrivacyFix(
  GalleryShareDraft draft,
  PrivacyFinding finding,
) {
  if (finding.fix == PrivacyFix.none) return draft;
  final replacement = finding.fix == PrivacyFix.placeholder
      ? finding.placeholder ?? ''
      : '';
  final css = draft.kind == GalleryShareKind.portalStyle;
  final fixed = draft.withSections({
    for (final e in draft.sections.entries)
      e.key: _replaceIn(
        e.key,
        e.value,
        finding,
        e.key == 'name' ? '' : replacement,
        css: css,
      ),
  });
  return _logoBlocks(fixed);
}

String _replaceIn(
  String path,
  String text,
  PrivacyFinding finding,
  String replacement, {
  required bool css,
}) {
  final skip = finding.wordsOnly
      ? _codeRanges(path, text, css: css)
      : const <_Range>[];
  final out = text.replaceAllMapped(
    finding.pattern,
    (m) => _inCode(m, skip) ? m.group(0)! : replacement,
  );
  if (path != 'name' || out == text) return out;
  // "Acme Ltd - invoice" → "invoice".
  return out
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'^[\s·,|:–—-]+|[\s·,|:–—-]+$'), '');
}

/// An image block whose picture became `$company.logo` is a logo block: the
/// server fills a variable into a logo's source alone ([wireBlockType]).
GalleryShareDraft _logoBlocks(GalleryShareDraft draft) {
  final blocks = draft.content['blocks'];
  if (blocks is! List) return draft;
  return GalleryShareDraft(
    kind: draft.kind,
    name: draft.name,
    content: {
      ...draft.content,
      'blocks': [
        for (final b in blocks)
          if (b is Map && b['type'] is String && b['properties'] is Map)
            {
              ...b,
              'type': wireBlockType(
                b['type'] as String,
                (b['properties'] as Map).map((k, v) => MapEntry('$k', v)),
              ),
            }
          else
            b,
      ],
    },
  );
}

typedef _Range = ({int start, int end});

/// A match that touches code without taking in the whole of it: part of an
/// entity, a word in a style sheet. One that spans a `<br>` is still words.
bool _inCode(Match m, List<_Range> code) => code.any(
  (r) =>
      m.start < r.end &&
      m.end > r.start &&
      !(m.start <= r.start && m.end >= r.end),
);

final RegExp _styleSheet = RegExp(
  r'<style\b[^>]*>([\s\S]*?)</style>',
  caseSensitive: false,
);
final RegExp _tag = RegExp(r'<[a-zA-Z/][^>]*>');
final RegExp _readAttribute = RegExp(
  r'''\b(?:href|src|alt|title|content|placeholder|aria-label|value)\s*=\s*("[^"]*"|'[^']*')''',
  caseSensitive: false,
);
final RegExp _entity = RegExp(r'&#?[a-zA-Z0-9]{2,8};');
final RegExp _cssWords = RegExp(r'''"[^"]*"|'[^']*'|/\*[\s\S]*?\*/''');

/// A visual design's settings, as against its words: a block's id, type,
/// colour, alignment.
final RegExp _blockSetting = RegExp(
  r'^(?:id|type|key|field|.*(?:align|color|colour|weight|style|size|width|height|font|border|position|format|layout|justify|fit|variant|display|padding|margin).*)$',
  caseSensitive: false,
);

/// The parts of [text] that are code rather than words — a style sheet outside
/// its quotes and comments, a tag but for the attributes people read or
/// follow, an HTML entity. A plain detail (a name, a city, a postal code)
/// found there is a coincidence, and replacing it breaks the design.
List<_Range> _codeRanges(String path, String text, {required bool css}) {
  if (path == 'name') return const [];
  // Wider than the text, so a match that is all of it is still inside.
  final whole = [(start: -1, end: text.length + 1)];
  if (path.startsWith('blocks.')) {
    final key = path.split('.').lastWhere((s) => int.tryParse(s) == null);
    if (_blockSetting.hasMatch(key)) return whole;
  }
  // A visual design's page settings are values, its own CSS a style sheet.
  final field = path.split('.').first;
  if (field != 'customCss' && kGalleryBlockSettings.contains(field)) {
    return whole;
  }
  final out = <_Range>[];
  void addBut(int start, int end, Iterable<_Range> words) {
    var from = start;
    for (final w in words) {
      if (w.start > from) out.add((start: from, end: w.start));
      from = w.end;
    }
    if (end > from) out.add((start: from, end: end));
  }

  void addCss(int start, int end) => addBut(start, end, [
    for (final m in _cssWords.allMatches(text.substring(start, end)))
      (start: start + m.start, end: start + m.end),
  ]);

  if (css || field == 'customCss') {
    addCss(0, text.length);
    return out;
  }
  for (final m in _styleSheet.allMatches(text)) {
    final end = m.end - '</style>'.length;
    addCss(end - m.group(1)!.length, end);
  }
  for (final m in _tag.allMatches(text)) {
    addBut(m.start, m.end, [
      for (final a in _readAttribute.allMatches(m.group(0)!))
        (start: m.start + a.end - a.group(1)!.length, end: m.start + a.end),
    ]);
  }
  for (final m in _entity.allMatches(text)) {
    out.add((start: m.start, end: m.end));
  }
  return out;
}

/// [value] as HTML may spell it: `&` as `&amp;`, a space as a line break or
/// `&nbsp;`.
String _asWritten(String value) => [
  for (final word in value.split(RegExp(r'\s+')))
    RegExp.escape(word)
        .replaceAll('&', '(?:&amp;|&#38;|&)')
        .replaceAll("'", "(?:'|’|&#0?39;|&apos;|&rsquo;)"),
].join(r'(?:\s|&nbsp;|&#160;|<br\s*/?>)+');

/// [value] on its own: not inside a longer word or number, case-insensitive
/// for letters.
///
/// Not inside a domain, URL or address either: "Acme" in `acme.com` or
/// `https://acme.com/logo.png` is a link to fix as the website, and replacing
/// it as the name would break the link.
RegExp _exact(String value) => RegExp(
  '(?<![\\w@./-])${_asWritten(value)}(?![\\w@]|\\.\\w)',
  caseSensitive: false,
);

/// A VAT or ID number by its letters and digits, however it is spaced:
/// `GB 123 4567 89` is `GB123456789`.
RegExp _numberPattern(String value) {
  final bare = value.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
  if (bare.length < 6 || !bare.contains(RegExp(r'\d'))) return _exact(value);
  return RegExp(
    '(?<![\\w@./-])${bare.split('').join(r'(?:[\s./-]|&nbsp;)*')}(?![\\w@])',
    caseSensitive: false,
  );
}

/// The hosted service's own hosts: every hosted design may name them.
const Set<String> _sharedHosts = {'invoicing.co', 'app.invoicing.co'};

/// The website by its host, with or without a scheme, `www.` or another
/// subdomain: `acme.com` is found in `https://shop.acme.com/about`, and
/// `www.acme.com` in `acme.com`. Null when there is no host in it at all
/// (`https://`) — an empty one would match everywhere.
RegExp? _websitePattern(String website) {
  var host = website.trim().toLowerCase();
  host = host.replaceFirst(RegExp(r'^[a-z]+://'), '');
  host = host.replaceFirst(RegExp(r'^www\.'), '');
  host = host.split(RegExp(r'[/?#]')).first;
  if (host.length < 4 || !host.contains('.')) return null;
  return RegExp(
    '(?<![\\w@.-])(?:https?://)?(?:[\\w-]+\\.)*${RegExp.escape(host)}(?![\\w@]|\\.\\w)',
    caseSensitive: false,
  );
}

/// The phone by its digits, whatever the separators and however it is
/// prefixed: its last nine digits, after up to five more — a country code, an
/// area code's trunk `0`, both — so `+44 20 7946 0958`, `020 7946 0958` and
/// `tel:+442079460958` are one number.
RegExp _phonePattern(String phone) {
  final digits = phone
      .replaceAll(RegExp(r'\D'), '')
      .replaceFirst(RegExp('^0+'), '');
  final core = digits.length > 9 ? digits.substring(digits.length - 9) : digits;
  if (core.length < 7) return _inLink(phone.trim());
  const gap = r'(?:[\s()./-]|&nbsp;)*';
  return RegExp(
    '(?<![\\w@.-])\\+?\\(?(?:\\d$gap){0,5}${core.split('').join(gap)}(?!\\d)',
  );
}

/// Details that live inside links too — `mailto:`, `tel:`, `https://` — so
/// may follow a `:` or `/`, which [_exact] refuses.
const Set<String> _linkable = {
  'gallery_privacy_email',
  'gallery_privacy_phone',
  'gallery_privacy_website',
  'gallery_privacy_logo_url',
};

/// [value] on its own or inside a link: may follow `:` or `/` (`mailto:`,
/// `tel:`, `//`), never another word or address character.
RegExp _inLink(String value) => RegExp(
  '(?<![\\w@.-])${RegExp.escape(value)}(?![\\w@]|\\.\\w)',
  caseSensitive: false,
);

int _lineOf(String text, int offset) =>
    '\n'.allMatches(text.substring(0, offset)).length + 1;

String _shorten(String s) {
  final flat = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return flat.length <= 60 ? flat : '${flat.substring(0, 57)}…';
}
