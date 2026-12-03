/// Gallery IDs and links: what the app accepts as a reference to a gallery
/// item or set, and the in-app routes it lands on.
///
/// A leaf, so the deep-link parser, the import box and the screens share one
/// pattern (gallery-api.md, "IDs and versions"). **A pasted URL is parsed for
/// its ID and never fetched** — the server's import rule, kept here too: the
/// app reads only the gallery's own API, and only by ID.
library;

/// The gallery's in-app route.
const String kGalleryRoute = '/gallery';

/// The set pages' route segment (`/gallery/set/<s-id>`).
const String kGallerySetSegment = 'set';

/// Item IDs: 2-12 characters, `[a-z0-9]`, case-insensitive.
final RegExp kGalleryItemIdPattern = RegExp(r'^[a-z0-9]{2,12}$');

/// Set IDs: `s-` and 2-40 characters `[a-z0-9-]`.
final RegExp kGallerySetIdPattern = RegExp(r'^s-[a-z0-9-]{2,40}$');

/// What a reference names.
sealed class GalleryRef {
  const GalleryRef(this.id);

  /// Lowercase.
  final String id;

  /// Where it opens in the app.
  String get route;
}

final class GalleryItemRef extends GalleryRef {
  const GalleryItemRef(super.id);

  @override
  String get route => '$kGalleryRoute/$id';

  @override
  bool operator ==(Object other) => other is GalleryItemRef && other.id == id;

  @override
  int get hashCode => Object.hash(GalleryItemRef, id);

  @override
  String toString() => 'GalleryItemRef($id)';
}

final class GallerySetRef extends GalleryRef {
  const GallerySetRef(super.id);

  @override
  String get route => '$kGalleryRoute/$kGallerySetSegment/$id';

  @override
  bool operator ==(Object other) => other is GallerySetRef && other.id == id;

  @override
  int get hashCode => Object.hash(GallerySetRef, id);

  @override
  String toString() => 'GallerySetRef($id)';
}

/// `set` fits the pattern but is the set pages' route segment, so it is
/// never an item.
bool isGalleryItemId(String s) =>
    kGalleryItemIdPattern.hasMatch(s) && s != kGallerySetSegment;
bool isGallerySetId(String s) => kGallerySetIdPattern.hasMatch(s);

// The website's own paths (user-portal `routes/web.php`): an item is
// `/templates/<id>/<slug>` or `/t/<id>`, a set `/templates/sets/<s-id>/<slug>`.
// A single segment under `/templates/` is a category page
// (`/templates/statements/`), not an item, even though the name fits the ID
// pattern — so the item form needs its slug.
final RegExp _setPath = RegExp(r'^/templates/sets/(s-[a-z0-9-]{2,40})(?:/|$)');
final RegExp _itemPath = RegExp(
  r'^/templates/([a-z0-9]{2,12})/[a-z0-9-]+(?:/|$)',
);
final RegExp _shortPath = RegExp(r'^/t/([a-z0-9]{2,12})/?$');

/// Website sections whose sub-pages share the item path's shape.
const Set<String> _siteSections = {'sets', 'snippets'};

/// Reads [input] — an item ID, a set ID, or a gallery link — as a reference,
/// or null when it is none of those (JSON, prose, another kind of link).
///
/// A link may be on any host (http for a local User Portal): the ID is all
/// that is taken from it, and the gallery is then asked by ID.
GalleryRef? parseGalleryReference(String input) {
  final text = input.trim();
  if (text.isEmpty || text.length > 2048) return null;
  final lower = text.toLowerCase();
  if (isGallerySetId(lower)) return GallerySetRef(lower);
  if (isGalleryItemId(lower)) return GalleryItemRef(lower);
  final uri = Uri.tryParse(text);
  if (uri == null ||
      !(uri.scheme == 'https' || uri.scheme == 'http') ||
      uri.host.isEmpty) {
    return null;
  }
  // A self-hosted or sub-path install of the site keeps its own prefix.
  final path = uri.path.toLowerCase();
  for (var i = path.indexOf('/'); i >= 0; i = path.indexOf('/', i + 1)) {
    final tail = path.substring(i);
    final set = _setPath.firstMatch(tail);
    if (set != null) return GallerySetRef(set.group(1)!);
    final item = _itemPath.firstMatch(tail) ?? _shortPath.firstMatch(tail);
    if (item != null && !_siteSections.contains(item.group(1))) {
      return GalleryItemRef(item.group(1)!);
    }
  }
  return null;
}

/// Reads an in-app gallery route (`/gallery`, `/gallery/<id>`,
/// `/gallery/set/<s-id>`): true for the gallery itself, a [GalleryRef] for an
/// item or set, null for anything else.
Object? parseGalleryRoute(String route) {
  if (route == kGalleryRoute) return true;
  if (!route.startsWith('$kGalleryRoute/')) return null;
  // IDs are case-insensitive; the routes are lowercase.
  final segments = route
      .substring(kGalleryRoute.length + 1)
      .toLowerCase()
      .split('/');
  if (segments.length == 1 && isGalleryItemId(segments.single)) {
    return GalleryItemRef(segments.single);
  }
  if (segments.length == 2 &&
      segments.first == kGallerySetSegment &&
      isGallerySetId(segments.last)) {
    return GallerySetRef(segments.last);
  }
  return null;
}

/// The gallery opened on [category] (a `GET /categories` slug).
String galleryCategoryRoute(String category) => Uri(
  path: kGalleryRoute,
  queryParameters: {'category': category},
).toString();

/// The browse category each Invoice Design picker's "Find more" opens.
/// A slug the gallery stops listing opens All (`GalleryBrowseViewModel`).
const Map<String, String> kGalleryCategoryForPicker = {
  'invoice_design_id': 'invoices',
  'quote_design_id': 'invoices',
  'credit_design_id': 'invoices',
  'purchase_order_design_id': 'purchase-orders',
  'statement_design_id': 'statements',
  'delivery_note_design_id': 'delivery-notes',
  'payment_receipt_design_id': 'receipts',
  'payment_refund_design_id': 'receipts',
};

/// The categories for the email and portal settings' links.
const String kGalleryEmailStylesCategory = 'email-styles';
const String kGalleryPortalStylesCategory = 'client-portal-styles';

/// The redirect for an item route's (or, with [set], a set route's) [id]:
/// null when it is already a valid lowercase ID of that kind; the right
/// lowercase route when only its case is off (IDs are case-insensitive) or
/// a set ID reached the item route; the gallery itself otherwise.
String? galleryRecordRedirect(String? id, {bool set = false}) {
  final raw = id ?? '';
  final lower = raw.toLowerCase();
  final GalleryRef? ref = isGallerySetId(lower)
      ? GallerySetRef(lower)
      : (!set && isGalleryItemId(lower))
      ? GalleryItemRef(lower)
      : null;
  if (ref == null) return kGalleryRoute;
  final right = (ref is GallerySetRef) == set;
  return raw == lower && right ? null : ref.route;
}
