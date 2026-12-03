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

  Map<String, Object?> toJson() => {
    'kind': kind.wire,
    'name': name,
    'content': content,
  };
}

/// A custom design or template as the gallery takes it: the sections under
/// `design` (all four HTML ones present, empty or not), a block design's
/// `blocks` beside them, a template's `entities`. A plain design sends no
/// `blocks` key at all — even `[]` would make it a block design.
GalleryShareDraft shareDraftFromDesign(Design design) {
  final wire = Map<String, Object?>.from(design.template.toApi().toWireJson());
  final blocks = wire.remove('blocks');
  for (final key in const ['includes', 'header', 'body', 'footer']) {
    wire[key] = wire[key] is String ? wire[key] : '';
  }
  final kind = design.isTemplate
      ? GalleryShareKind.template
      : GalleryShareKind.design;
  return GalleryShareDraft(
    kind: kind,
    name: design.name,
    content: {
      'design': wire,
      if (kind == GalleryShareKind.design &&
          blocks is List &&
          blocks.isNotEmpty)
        'blocks': blocks,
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
}

/// The company's own details the check looks for, with the placeholder the
/// server fills for each (HtmlEngine's `$company.*`, checked in the IN
/// source). The state is left out: a two-letter code matches everywhere.
List<(String key, String? value, String placeholder)> _detailsOf(
  CompanySettings s,
) => [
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
  // The logo hosted on the server, as an `<img src>` or a CSS `url()`.
  ('gallery_privacy_logo_url', s.companyLogo, r'$company.logo'),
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

  void add(
    String id,
    String labelKey,
    RegExp pattern,
    PrivacyFix fix, {
    String? placeholder,
    String? shown,
  }) {
    final locations = <PrivacyLocation>[];
    var count = 0;
    String? first;
    for (final e in sections.entries) {
      for (final m in pattern.allMatches(e.value)) {
        count++;
        first ??= m.group(0);
        locations.add((section: e.key, line: _lineOf(e.value, m.start)));
      }
    }
    if (count == 0) return;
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
            : (css && fix == PrivacyFix.placeholder ? PrivacyFix.remove : fix),
        pattern: pattern,
        placeholder: css ? null : placeholder,
      ),
    );
  }

  var i = 0;
  for (final (key, raw, placeholder) in _detailsOf(company)) {
    final value = raw?.trim() ?? '';
    if (value.length < 4 || !seen.add(value.toLowerCase())) continue;
    add(
      'detail_${i++}',
      key,
      switch (key) {
        'gallery_privacy_website' => _websitePattern(value),
        'gallery_privacy_phone' => _phonePattern(value),
        _ when _linkable.contains(key) => _inLink(value),
        _ => _exact(value),
      },
      PrivacyFix.placeholder,
      placeholder: placeholder,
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
  return draft.withSections({
    for (final e in draft.sections.entries)
      e.key: e.value.replaceAll(finding.pattern, replacement),
  });
}

/// [value] on its own: not inside a longer word or number, case-insensitive
/// for letters.
///
/// Not inside a domain, URL or address either: "Acme" in `acme.com` or
/// `https://acme.com/logo.png` is a link to fix as the website, and replacing
/// it as the name would break the link.
RegExp _exact(String value) => RegExp(
  '(?<![\\w@./:-])${RegExp.escape(value)}(?![\\w@]|\\.\\w)',
  caseSensitive: false,
);

/// The hosted service's own hosts: every hosted design may name them.
const Set<String> _sharedHosts = {'invoicing.co', 'app.invoicing.co'};

/// The website by its host, with or without a scheme or `www.`: `acme.com`
/// is found in `https://www.acme.com/about` and the other way round.
RegExp _websitePattern(String website) {
  var host = website.trim().toLowerCase();
  host = host.replaceFirst(RegExp(r'^[a-z]+://'), '');
  host = host.replaceFirst(RegExp(r'^www\.'), '');
  host = host.split('/').first;
  return RegExp(
    '(?<![\\w@.-])(?:https?://)?(?:www\\.)?${RegExp.escape(host)}(?![\\w@]|\\.\\w)',
    caseSensitive: false,
  );
}

/// The phone by its digits, whatever the separators (`+1 (206) 555-0142`,
/// `206.555.0142`, `tel:+12065550142`): its last ten digits (all, when
/// fewer), each allowed a space, dot, dash or bracket between, with an
/// optional `+country` in front.
RegExp _phonePattern(String phone) {
  final digits = phone.replaceAll(RegExp(r'\D'), '');
  final core = digits.length > 10
      ? digits.substring(digits.length - 10)
      : digits;
  if (core.length < 7) return _inLink(phone.trim());
  final body = core.split('').join(r'[\s().-]*');
  return RegExp('(?<![\\w@.-])(?:\\+\\d{1,3}[\\s.-]*)?\\(?$body(?!\\d)');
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
