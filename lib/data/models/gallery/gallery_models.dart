/// The template gallery's public objects, as invoiceninja.org's read-only API
/// serves them (`docs/gallery-api.md` in the user-portal repo).
///
/// Hand-written and tolerant on purpose: the API promises additive changes
/// within `/v1` and says clients must ignore unknown fields, so a missing or
/// oddly-typed field reads as empty rather than failing the whole page. These
/// are read online only and never stored in Drift (docs/template-gallery.md).
library;

/// What an item is, by what it changes in Invoice Ninja.
enum GalleryKind {
  /// A PDF design (maybe a block design).
  design,

  /// A Twig template (`is_template`).
  template,

  /// The frame around every email (`email_style_custom`).
  emailStyle,

  /// Client portal CSS (`portal_custom_css`).
  portalStyle,

  /// A kind this app does not know yet — shown, never added.
  unknown;

  static GalleryKind fromWire(Object? v) => switch (v) {
    'design' => design,
    'template' => template,
    'email_style' => emailStyle,
    'portal_style' => portalStyle,
    _ => unknown,
  };
}

/// An item ID the app can route to (gallery-api.md: 2-12 `[a-z0-9]`, any
/// case). Anything else is dropped from a list rather than linked to.
bool _validItemId(Object? v) =>
    v is String && RegExp(r'^[a-zA-Z0-9]{2,12}$').hasMatch(v);

String _str(Object? v) => v is String ? v : (v == null ? '' : '$v');
String? _strOrNull(Object? v) {
  final s = v is String ? v.trim() : null;
  return (s == null || s.isEmpty) ? null : s;
}

int _int(Object? v) =>
    v is int ? v : (v is num ? v.toInt() : int.tryParse(_str(v)) ?? 0);
bool _bool(Object? v) => v == true || v == 1 || v == '1' || v == 'true';
List<String> _strings(Object? v) => v is List
    ? [for (final e in v) _str(e)].where((s) => s.isNotEmpty).toList()
    : const [];
Map<String, Object?> _map(Object? v) =>
    v is Map ? v.map((k, v) => MapEntry('$k', v)) : const {};
List<Map<String, Object?>> _maps(Object? v) => v is List
    ? [
        for (final e in v)
          if (e is Map) _map(e),
      ]
    : const [];

class GalleryCreator {
  const GalleryCreator({required this.name, this.url, this.official = false});

  factory GalleryCreator.fromJson(Map<String, Object?> j) => GalleryCreator(
    name: _str(j['name']),
    url: _strOrNull(j['url']),
    official: _bool(j['official']),
  );

  final String name;
  final String? url;

  /// Made by Invoice Ninja.
  final bool official;
}

/// One official preview image. [label] says what the page shows when it is
/// not simply the next page (`dark`, `purchase_order`); null on a server
/// that doesn't send one.
class GalleryPreview {
  const GalleryPreview({
    required this.page,
    required this.url,
    this.width = 0,
    this.height = 0,
    this.label,
  });

  factory GalleryPreview.fromJson(Map<String, Object?> j) => GalleryPreview(
    page: _int(j['page']),
    url: _str(j['url']),
    width: _int(j['width']),
    height: _int(j['height']),
    label: _strOrNull(j['label']),
  );

  final int page;
  final String url;
  final int width;
  final int height;
  final String? label;

  /// Width over height, or a sheet of paper's when the size is unknown.
  double get aspectRatio =>
      width > 0 && height > 0 ? width / height : 1 / 1.294;
}

/// The plain facts behind "Adapts to you".
class GalleryAdaptsTo {
  const GalleryAdaptsTo({
    this.logo = false,
    this.colours = false,
    this.language = false,
    this.visualDesigner = false,
    this.paper = const [],
  });

  factory GalleryAdaptsTo.fromJson(Map<String, Object?> j) => GalleryAdaptsTo(
    logo: _bool(j['logo']),
    colours: _bool(j['colours']),
    language: _bool(j['language']),
    visualDesigner: _bool(j['visual_designer']),
    paper: _strings(j['paper']),
  );

  final bool logo;
  final bool colours;
  final bool language;
  final bool visualDesigner;

  /// Paper sizes it was checked on (`a4`, `letter`).
  final List<String> paper;
}

/// How an item treats the user's Invoice Design field settings, set in
/// moderation (PLAN 3h). Null when the gallery doesn't say.
enum GalleryFields {
  usesSettings,
  partlyFixed,
  fixed;

  static GalleryFields? fromWire(Object? v) => switch (v) {
    'uses_settings' => usesSettings,
    'partly_fixed' => partlyFixed,
    'fixed' => fixed,
    _ => null,
  };
}

/// A set an item belongs to, as the item names it.
class GallerySetMembership {
  const GallerySetMembership({required this.id, required this.name});

  factory GallerySetMembership.fromJson(Map<String, Object?> j) =>
      GallerySetMembership(
        id: _str(j['id']).toLowerCase(),
        name: _str(j['name']),
      );

  final String id;
  final String name;
}

class GalleryItem {
  const GalleryItem({
    required this.id,
    required this.version,
    required this.kind,
    required this.name,
    required this.url,
    required this.creator,
    this.categories = const [],
    this.worksFor = const [],
    this.runsOn = const [],
    this.adaptsTo = const GalleryAdaptsTo(),
    this.minVersion = '',
    this.withdrawn = false,
    this.withdrawnReason,
    this.sets = const [],
    this.previews = const [],
    this.samplePdfUrl,
    this.addedLabel,
    this.description,
    this.fields,
    this.content,
  });

  factory GalleryItem.fromJson(Map<String, Object?> j) => GalleryItem(
    id: _str(j['id']).toLowerCase(),
    version: _int(j['version']),
    kind: GalleryKind.fromWire(j['kind']),
    name: _str(j['name']),
    url: _str(j['url']),
    creator: GalleryCreator.fromJson(_map(j['creator'])),
    categories: _strings(j['categories']),
    worksFor: _strings(j['works_for']),
    runsOn: _strings(j['runs_on']),
    adaptsTo: GalleryAdaptsTo.fromJson(_map(j['adapts_to'])),
    minVersion: _str(j['min_version']),
    withdrawn: j['status'] == 'withdrawn',
    withdrawnReason: _strOrNull(j['withdrawn_reason']),
    sets: [for (final s in _maps(j['sets'])) GallerySetMembership.fromJson(s)],
    previews: [for (final p in _maps(j['previews'])) GalleryPreview.fromJson(p)]
      ..sort((a, b) => a.page.compareTo(b.page)),
    samplePdfUrl: _strOrNull(j['sample_pdf_url']),
    addedLabel: _strOrNull(j['added_label']),
    description: _strOrNull(j['description']),
    fields: GalleryFields.fromWire(j['fields']),
    content: j['content'] is Map ? _map(j['content']) : null,
  );

  /// Short readable ID (`ts2`), lowercase.
  final String id;
  final int version;
  final GalleryKind kind;
  final String name;

  /// The item's page on invoiceninja.org.
  final String url;
  final GalleryCreator creator;

  /// Browse category slugs it appears in.
  final List<String> categories;

  /// "Use it for" targets moderation verified (`invoice`, `statement`, …).
  final List<String> worksFor;

  /// Templates only: the records it's built for (`client`, `project`, …).
  final List<String> runsOn;
  final GalleryAdaptsTo adaptsTo;

  /// "Requires Invoice Ninja X.Y or newer", as a semver string.
  final String minVersion;
  final bool withdrawn;
  final String? withdrawnReason;
  final List<GallerySetMembership> sets;
  final List<GalleryPreview> previews;
  final String? samplePdfUrl;

  /// The rounded number of times it was added ("1,240+"), or null under 10.
  final String? addedLabel;

  /// The "About" text, when the gallery sends one.
  final String? description;

  /// How it treats field settings, when the gallery says.
  final GalleryFields? fields;

  /// The fields an import writes; only on the single-item endpoints.
  final Map<String, Object?>? content;

  bool get isPdf => kind == GalleryKind.design || kind == GalleryKind.template;
}

class GalleryCategory {
  const GalleryCategory({
    required this.slug,
    required this.label,
    required this.short,
    this.count,
  });

  factory GalleryCategory.fromJson(Map<String, Object?> j) {
    final label = _str(j['label']);
    return GalleryCategory(
      slug: _str(j['slug']),
      label: label,
      short: _strOrNull(j['short']) ?? label,
      count: j['count'] == null ? null : _int(j['count']),
    );
  }

  final String slug;
  final String label;

  /// The tab-strip label ("Invoices" for "Invoices, quotes & credits").
  final String short;
  final int? count;
}

/// A set as `GET /sets` lists it: enough for a card, no items.
class GallerySetSummary {
  const GallerySetSummary({
    required this.id,
    required this.name,
    required this.creator,
    this.description,
    this.itemCount = 0,
    this.previews = const [],
  });

  factory GallerySetSummary.fromJson(Map<String, Object?> j) =>
      GallerySetSummary(
        id: _str(j['id']).toLowerCase(),
        name: _str(j['name']),
        creator: GalleryCreator.fromJson(_map(j['creator'])),
        description: _strOrNull(j['description']),
        itemCount: _int(j['item_count']),
        previews: [
          for (final p in _maps(j['previews'])) GalleryPreview.fromJson(p),
        ],
      );

  final String id;
  final String name;
  final GalleryCreator creator;
  final String? description;
  final int itemCount;

  /// A few of its items' first previews, for the card.
  final List<GalleryPreview> previews;
}

class GallerySet {
  const GallerySet({
    required this.id,
    required this.name,
    required this.url,
    required this.creator,
    this.description,
    this.items = const [],
  });

  factory GallerySet.fromJson(Map<String, Object?> j) => GallerySet(
    id: _str(j['id']).toLowerCase(),
    name: _str(j['name']),
    url: _str(j['url']),
    creator: GalleryCreator.fromJson(_map(j['creator'])),
    description: _strOrNull(j['description']),
    items: [
      for (final i in _maps(j['items']))
        if (_validItemId(i['id'])) GalleryItem.fromJson(i),
    ],
  );

  final String id;
  final String name;

  /// The set's page on invoiceninja.org.
  final String url;
  final GalleryCreator creator;
  final String? description;
  final List<GalleryItem> items;
}

/// One page of `GET /browse`.
class GalleryPage {
  const GalleryPage({required this.items, this.nextCursor});

  factory GalleryPage.fromJson(Map<String, Object?> j) => GalleryPage(
    items: [
      for (final i in _maps(j['items']))
        if (_validItemId(i['id'])) GalleryItem.fromJson(i),
    ],
    nextCursor: _strOrNull(j['next_cursor']),
  );

  final List<GalleryItem> items;
  final String? nextCursor;
}

/// The browse order (`sort=`).
enum GallerySort {
  popular,
  newest;

  String get wire => name;
}
