/// Adding a gallery item through the Invoice Ninja server (PLAN 3h, 3j, 5a):
/// what "Use it for" can set, at which level, and what the server's gallery
/// endpoints exchange (`GET /api/v1/gallery/items`, `POST …/import`,
/// `POST …/imports/{id}/undo`).
///
/// Those endpoints are server PR A and don't exist yet; these types are the
/// app's side of the contract, used by a fake until then
/// (docs/template-gallery.md § Add, until the server can add from the
/// gallery).
library;

import 'package:admin/data/models/gallery/gallery_models.dart';

/// A setting "Use it for" can point at the added copy, with its picker's
/// label.
enum GalleryUseTarget {
  invoice('invoice', 'invoice_design_id', 'invoice_design'),
  quote('quote', 'quote_design_id', 'quote_design'),
  credit('credit', 'credit_design_id', 'credit_design'),
  purchaseOrder(
    'purchase_order',
    'purchase_order_design_id',
    'purchase_order_design',
  ),
  statement('statement', 'statement_design_id', 'statement_design'),
  deliveryNote(
    'delivery_note',
    'delivery_note_design_id',
    'delivery_note_design',
  ),
  paymentReceipt(
    'payment_receipt',
    'payment_receipt_design_id',
    'payment_receipt_design',
  ),
  refundReceipt(
    'refund_receipt',
    'payment_refund_design_id',
    'payment_refund_design',
  ),
  email('email', 'email_style', 'email_design'),
  portal('portal', 'portal_custom_css', 'custom_css');

  const GalleryUseTarget(this.wire, this.settingKey, this.labelKey);

  /// The gallery's `works_for` value.
  final String wire;

  /// The company setting it writes.
  final String settingKey;
  final String labelKey;

  static GalleryUseTarget? fromWire(String v) {
    for (final t in values) {
      if (t.wire == v) return t;
    }
    return null;
  }

  /// A document whose existing records "Also restyle" can move
  /// (`designs/set/default`).
  bool get restylesDocuments =>
      this == invoice ||
      this == quote ||
      this == credit ||
      this == purchaseOrder;

  /// Replaces the current value outright (a backup is kept) rather than
  /// pointing at a new design.
  bool get replaces => this == email || this == portal;

  /// Company-wide only: purchase-order designs are not a group or client
  /// setting on the server.
  bool get companyOnly => this == purchaseOrder;
}

/// The "Use it for" targets [item] offers, in picker order. Reports and
/// Run-template items offer none: they are found where they are run.
List<GalleryUseTarget> galleryUseTargets(GalleryItem item) => [
  for (final t in GalleryUseTarget.values)
    if (item.worksFor.contains(t.wire)) t,
];

/// The target ticked when the dialog opens: the item's main purpose. A
/// design that fits every document opens on invoices only — restyling
/// quotes and credits too is the user's choice.
GalleryUseTarget? galleryMainTarget(GalleryItem item) {
  final targets = galleryUseTargets(item);
  if (targets.isEmpty) return null;
  for (final t in const [
    GalleryUseTarget.statement,
    GalleryUseTarget.deliveryNote,
    GalleryUseTarget.paymentReceipt,
    GalleryUseTarget.refundReceipt,
    GalleryUseTarget.email,
    GalleryUseTarget.portal,
  ]) {
    if (targets.contains(t)) return t;
  }
  return targets.first;
}

/// Where the settings are applied (PLAN 3j): the company default, a client
/// group, or one client. The copy itself is always company-wide.
sealed class GalleryLevel {
  const GalleryLevel();

  /// `company`, `group:<id>`, `client:<id>`.
  String get wire;
}

final class GalleryCompanyLevel extends GalleryLevel {
  const GalleryCompanyLevel();

  @override
  String get wire => 'company';

  @override
  bool operator ==(Object other) => other is GalleryCompanyLevel;

  @override
  int get hashCode => 0;
}

final class GalleryGroupLevel extends GalleryLevel {
  const GalleryGroupLevel(this.id, this.name);

  final String id;
  final String name;

  @override
  String get wire => 'group:$id';

  @override
  bool operator ==(Object other) =>
      other is GalleryGroupLevel && other.id == id;

  @override
  int get hashCode => Object.hash('group', id);
}

final class GalleryClientLevel extends GalleryLevel {
  const GalleryClientLevel(this.id, this.name);

  final String id;
  final String name;

  @override
  String get wire => 'client:$id';

  @override
  bool operator ==(Object other) =>
      other is GalleryClientLevel && other.id == id;

  @override
  int get hashCode => Object.hash('client', id);
}

/// "You added Plain statement (version 3) on 12 Mar".
class GalleryAlreadyAdded {
  const GalleryAlreadyAdded({
    required this.addedAt,
    required this.version,
    this.designId,
  });

  final DateTime addedAt;
  final int version;

  /// The copy in Custom Designs, for "Open it"; null for an email or portal
  /// style.
  final String? designId;
}

/// What the server says about one item for this company, at a level
/// (`GET /api/v1/gallery/items`).
class GalleryAddInfo {
  const GalleryAddInfo({
    required this.id,
    this.planAllows = true,
    this.serverVersionOk = true,
    this.alreadyAdded,
    this.currentValues = const {},
    this.overriddenBelow = const {},
  });

  final String id;

  /// False on a hosted plan that can't hold custom designs (Free).
  final bool planAllows;

  /// False when this server is older than the item's `min_version`.
  final bool serverVersionOk;
  final GalleryAlreadyAdded? alreadyAdded;

  /// What each target uses now at the level, already worded ("Built-in
  /// Clean", "Custom").
  final Map<GalleryUseTarget, String> currentValues;

  /// How many clients below the level keep their own value for a target.
  final Map<GalleryUseTarget, int> overriddenBelow;
}

/// `POST /api/v1/gallery/import`.
class GalleryAddRequest {
  const GalleryAddRequest({
    required this.ids,
    required this.useFor,
    required this.level,
    this.setId,
    this.restyleExisting = false,
    this.changeOverrides = false,
    this.turnOnAttachPdf = false,
  });

  final List<String> ids;
  final String? setId;

  /// For each item, the targets ticked.
  final Map<String, Set<GalleryUseTarget>> useFor;
  final GalleryLevel level;

  /// "Also restyle invoices you've already sent".
  final bool restyleExisting;

  /// "Change them too": clients below the level that have their own value.
  final bool changeOverrides;

  /// Turn on Attach PDF so a receipt is sent at all.
  final bool turnOnAttachPdf;

  Map<String, Object?> toJson() => {
    'ids': ids,
    'set_id': ?setId,
    'use_for': {
      for (final e in useFor.entries) e.key: [for (final t in e.value) t.wire],
    },
    'level': level.wire,
    'restyle_existing': restyleExisting,
    'change_overrides': changeOverrides,
    if (turnOnAttachPdf) 'settings': {'pdf_email_attachment': true},
  };
}

/// One item's outcome. A set may add some items and not others.
class GalleryAddItemResult {
  const GalleryAddItemResult({
    required this.id,
    required this.added,
    this.importId,
    this.designId,
    this.errorCode,
  });

  final String id;
  final bool added;

  /// For Undo.
  final String? importId;

  /// The new copy, for "Open it".
  final String? designId;

  /// Why it wasn't added: `plan_required`, `rejected` (the server's safety
  /// check), `too_old`, `unreachable` (the server couldn't reach the
  /// gallery), `withdrawn`.
  final String? errorCode;
}

/// A preview the server rendered (`POST /api/v1/gallery/preview`): a PDF,
/// or — from the fake, or for an email or portal style — an image.
class GalleryAddPreview {
  const GalleryAddPreview({this.imageUrl, this.pdf});

  final String? imageUrl;
  final List<int>? pdf;
}
