/// How the in-app gallery words an item: its card subtitle, its "Works for"
/// rows and where each one is found in this app, and when "Requires
/// Invoice Ninja X or newer" shows.
///
/// A leaf that returns translation keys, never strings, so the rules are unit
/// testable and the vocabulary stays PLAN 3h's: Templates, Set, Version,
/// Add — never entities, package, revision or Twig.
library;

import 'package:admin/data/models/gallery/gallery_models.dart';

/// The first Invoice Ninja release that can add from the gallery. An item
/// whose `min_version` is above it says "Requires Invoice Ninja X or newer";
/// at or below, it works wherever adding works, so cards stay uncluttered
/// (PLAN 3h).
const String kGalleryBaselineVersion = '5.14.0';

/// The PDF documents a design can be used for, with their list and picker
/// labels, in picker order.
const _documents = [
  (use: 'invoice', listKey: 'invoices', pickerKey: 'invoice_design'),
  (use: 'quote', listKey: 'quotes', pickerKey: 'quote_design'),
  (use: 'credit', listKey: 'credits', pickerKey: 'credit_design'),
  (
    use: 'purchase_order',
    listKey: 'purchase_orders',
    pickerKey: 'purchase_order_design',
  ),
];

/// The record a Run-template or report template is built for, as its list's
/// name — `runs_on` values (IN's `entities`) to translation keys.
const Map<String, String> kGalleryRecordListKeys = {
  'invoice': 'invoices',
  'quote': 'quotes',
  'credit': 'credits',
  'purchase_order': 'purchase_orders',
  'payment': 'payments',
  'client': 'clients',
  'project': 'projects',
  'task': 'tasks',
  'expense': 'expenses',
};

/// The card subtitle: what the item is for, as one short phrase (a list of
/// keys the UI joins with " · ").
List<String> galleryKindKeys(GalleryItem item) {
  final w = item.worksFor;
  String? primary;
  for (final (use, key) in const [
    ('statement', 'statement'),
    ('delivery_note', 'delivery_note'),
    ('payment_receipt', 'gallery_kind_payment_receipt'),
    ('refund_receipt', 'gallery_kind_refund_receipt'),
    ('report', 'report'),
    ('run_template', 'run_template'),
    ('email', 'gallery_kind_email_style'),
    ('portal', 'gallery_kind_portal_style'),
  ]) {
    if (w.contains(use)) {
      primary = key;
      break;
    }
  }
  final forDocuments = _documents.any((d) => w.contains(d.use));
  if (primary == null) {
    if (forDocuments) return const ['gallery_kind_invoice_design'];
    return switch (item.kind) {
      GalleryKind.emailStyle => const ['gallery_kind_email_style'],
      GalleryKind.portalStyle => const ['gallery_kind_portal_style'],
      GalleryKind.design => const ['gallery_kind_invoice_design'],
      _ => const ['template'],
    };
  }
  // A template verified as an invoice design too (UX review 3.3):
  // "Statement · also invoices".
  if (w.contains('invoice')) return [primary, 'gallery_also_invoices'];
  if (w.contains('quote')) return [primary, 'gallery_also_quotes'];
  return [primary];
}

/// One "Works for" row: what it's used for, where that is in the app, and an
/// optional note. Each list is keys the UI translates; [label] joins with
/// ", ", [where] with " › ".
class GalleryWorksForRow {
  const GalleryWorksForRow({
    required this.label,
    required this.where,
    this.settings = const [],
    this.noteKey,
    this.whereParams = const {},
  });

  final List<String> label;

  /// The path to the page, joined with " › ".
  final List<String> where;

  /// The settings on that page it can be chosen in, joined with ", " after
  /// the path ("Settings › Invoice Design: Invoice Design, Quote Design").
  /// Empty when the path ends at the setting itself.
  final List<String> settings;

  /// Placeholder values for a `where` key that carries one (`:records`), as
  /// keys to translate.
  final Map<String, String> whereParams;
  final String? noteKey;

  @override
  bool operator ==(Object other) =>
      other is GalleryWorksForRow &&
      _eq(other.label, label) &&
      _eq(other.where, where) &&
      _eq(other.settings, settings) &&
      other.noteKey == noteKey;

  @override
  int get hashCode => Object.hash(label.join(), where.join(), noteKey);

  @override
  String toString() =>
      'GalleryWorksForRow($label → $where: $settings, $noteKey)';
}

bool _eq(List<String> a, List<String> b) =>
    a.length == b.length &&
    [for (var i = 0; i < a.length; i++) a[i] == b[i]].every((x) => x);

/// The "Works for" rows of [item], in the order the settings list them.
List<GalleryWorksForRow> galleryWorksFor(GalleryItem item) {
  final w = item.worksFor;
  const design = ['settings', 'invoice_design'];
  final docs = _documents.where((d) => w.contains(d.use)).toList();
  final record = item.runsOn.isEmpty
      ? null
      : kGalleryRecordListKeys[item.runsOn.first];
  return [
    if (docs.isNotEmpty)
      GalleryWorksForRow(
        label: [for (final d in docs) d.listKey],
        where: design,
        settings: [for (final d in docs) d.pickerKey],
      ),
    if (w.contains('statement'))
      const GalleryWorksForRow(
        label: ['gallery_for_statements'],
        where: [...design, 'statement_design'],
      ),
    if (w.contains('delivery_note'))
      const GalleryWorksForRow(
        label: ['gallery_for_delivery_notes'],
        where: [...design, 'delivery_note_design'],
      ),
    if (w.contains('payment_receipt'))
      const GalleryWorksForRow(
        label: ['gallery_for_payment_receipts'],
        where: [...design, 'payment_receipt_design'],
        noteKey: 'gallery_receipt_note',
      ),
    if (w.contains('refund_receipt'))
      const GalleryWorksForRow(
        label: ['gallery_for_refund_receipts'],
        where: [...design, 'payment_refund_design'],
        noteKey: 'gallery_receipt_note',
      ),
    if (w.contains('report'))
      GalleryWorksForRow(
        label: const ['reports'],
        where: ['reports', ?record],
        noteKey: 'gallery_report_note',
      ),
    if (w.contains('run_template'))
      GalleryWorksForRow(
        label: [record ?? 'gallery_records'],
        where: const ['gallery_where_run_template'],
        whereParams: {'records': record ?? 'gallery_records'},
      ),
    if (w.contains('email'))
      const GalleryWorksForRow(
        label: ['gallery_for_emails'],
        where: ['settings', 'email_settings', 'email_design'],
      ),
    if (w.contains('portal'))
      const GalleryWorksForRow(
        label: ['gallery_for_portal'],
        where: ['settings', 'client_portal', 'customize'],
      ),
  ];
}

/// The version to show in "Requires Invoice Ninja X or newer" — trailing
/// `.0` dropped ("5.15") — or null when [item] needs nothing above
/// [baseline].
String? galleryRequiresVersion(
  GalleryItem item, {
  String baseline = kGalleryBaselineVersion,
}) {
  final min = item.minVersion.trim();
  if (min.isEmpty || compareSemver(min, baseline) <= 0) return null;
  return min.endsWith('.0') ? min.substring(0, min.length - 2) : min;
}

/// Compares two dotted versions numerically; a missing or non-numeric part
/// reads as 0, so `5.14` == `5.14.0`.
int compareSemver(String a, String b) {
  List<int> parts(String v) => v
      .split(RegExp(r'[.+-]'))
      .take(3)
      .map((p) => int.tryParse(p) ?? 0)
      .toList();
  final x = parts(a), y = parts(b);
  for (var i = 0; i < 3; i++) {
    final xi = i < x.length ? x[i] : 0;
    final yi = i < y.length ? y[i] : 0;
    if (xi != yi) return xi.compareTo(yi);
  }
  return 0;
}

/// The "Adapts to you" fields line's key, when the gallery says how the item
/// treats field settings.
String? galleryFieldsKey(GalleryFields? fields) => switch (fields) {
  GalleryFields.usesSettings => 'gallery_fields_uses_settings',
  GalleryFields.partlyFixed => 'gallery_fields_partly_fixed',
  GalleryFields.fixed => 'gallery_fields_fixed',
  null => null,
};

/// A preview's caption key from its [GalleryPreview.label], or null for a
/// plain next page.
String? galleryPreviewLabelKey(String? label) => switch (label) {
  'dark' => 'gallery_preview_dark',
  'light' => 'gallery_preview_light',
  'purchase_order' => 'purchase_order',
  'quote' => 'quote',
  'credit' => 'credit',
  _ => null,
};

/// The app's own words for the browse categories it knows, by slug — so the
/// tab strip reads in the user's language. The gallery still decides which
/// categories exist, their order and counts (`GET /categories`); a slug not
/// listed here shows the gallery's own (English) label.
const Map<String, String> kGalleryCategoryLabelKeys = {
  'invoices': 'gallery_category_invoices',
  'purchase-orders': 'gallery_category_purchase_orders',
  'statements': 'gallery_category_statements',
  'delivery-notes': 'gallery_category_delivery_notes',
  'receipts': 'gallery_category_receipts',
  'run-on-demand': 'gallery_category_run_on_demand',
  'reports': 'gallery_category_reports',
  'email-styles': 'gallery_category_email_styles',
  'client-portal-styles': 'gallery_category_portal_styles',
  'sets': 'gallery_category_sets',
};
