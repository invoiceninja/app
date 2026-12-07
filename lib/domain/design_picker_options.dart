/// Which designs each Invoice Design picker offers, by what the server does
/// with the setting it writes.
///
/// A leaf so the rules are unit-testable away from the settings form. They
/// mirror the IN server, not a guess (`~/Code/invoiceninja`):
///
///  * **invoice / quote / credit / purchase order** — `PdfConfiguration` loads
///    any design by id, so every built-in and every custom design whose
///    `entities` name the document (or name nothing) is offered.
///  * **statement** — `Client\Statement` renders a template through
///    `templateStatement` and anything else through `getDesign()`, and every
///    built-in carries the `#statement-*-table` sections. So built-ins, every
///    HTML custom design and the templates written for clients. **Not a visual
///    design**: that path joins the HTML sections and never reads `blocks`, so
///    one prints a blank statement. A statement
///    template is stored with the entity **`client`**: the server has no
///    `statement` entity (`DesignFilters::entities` maps `statement` →
///    `client`), which is why filtering on `'statement'` hid every one.
///  * **delivery note** — `GenerateDeliveryNote` uses the setting only when
///    it is a template (`is_template`); otherwise the invoice's own design is
///    printed in delivery-note mode. So templates for invoices only.
///  * **payment receipt / refund** — `PaymentEmailEngine` attaches a PDF only
///    for a template. So templates for payments only.
///
/// The saved value stays in the list whenever the device can name it (a
/// built-in or an active design), so the form shows what is stored.
/// One the server ignores (a built-in or plain design on a template-only
/// setting, which the old app allowed) is flagged
/// [DesignPickerOption.ignored], so the field can say why it has no effect.
library;

import 'package:admin/data/models/domain/design.dart';
import 'package:admin/data/static/built_in_designs_catalog.dart';

/// The setting a design picker writes.
enum DesignPickerUse {
  invoice('invoice'),
  quote('quote'),
  credit('credit'),
  purchaseOrder('purchase_order'),
  statement('client'),
  deliveryNote('invoice'),
  paymentReceipt('payment'),
  paymentRefund('payment');

  const DesignPickerUse(this.entity);

  /// The `designs.entities` value a template must carry to be offered here.
  final String entity;

  /// True where the server uses only a template and ignores anything else.
  bool get templatesOnly =>
      this == deliveryNote || this == paymentReceipt || this == paymentRefund;
}

/// One row of a design picker.
class DesignPickerOption {
  const DesignPickerOption({
    required this.id,
    required this.name,
    this.ignored = false,
  });

  /// The design's hashed id; `''` for the blank row.
  final String id;
  final String name;

  /// True for a saved value that doesn't work for this setting: one the server
  /// ignores, prints blank, or can't read.
  final bool ignored;

  @override
  bool operator ==(Object other) =>
      other is DesignPickerOption &&
      other.id == id &&
      other.name == name &&
      other.ignored == ignored;

  @override
  int get hashCode => Object.hash(id, name, ignored);

  @override
  String toString() => 'DesignPickerOption($id, $name, ignored: $ignored)';
}

/// Whether the server would use [d] for [use].
bool designServesUse(Design d, DesignPickerUse use) {
  // The server's own checks test only `is_template`; `entities` is where a
  // template is *offered*, and a template that names nothing (the designer
  // saves one with nothing ticked) is offered everywhere, as before.
  if (d.isTemplate) {
    return d.entities.isEmpty || d.entities.contains(use.entity);
  }
  if (use.templatesOnly) return false;
  if (use == DesignPickerUse.statement) return d.template.blocks.isEmpty;
  // A built-in (`is_custom = false`) works for every document; a custom design
  // is offered where its `entities` name the document or name nothing.
  return !d.isCustom || d.entities.isEmpty || d.entities.contains(use.entity);
}

/// The rows a picker for [use] offers, sorted by name, with the blank row
/// (named [blankName]) first when [blankName] is given.
///
/// [designs] are the company's active designs (`DesignRepository.watchAll`);
/// [builtIns] is the static catalog that lets the picker render before the
/// bundle lands; once [designs] carries the server's own built-ins it is left
/// out altogether, since its ids need not be this server's — merged by id, it
/// listed every built-in twice. [currentId] is the saved value: if it names a
/// design that doesn't work here, it is kept and marked
/// [DesignPickerOption.ignored].
List<DesignPickerOption> designPickerOptions({
  required DesignPickerUse use,
  required List<Design> designs,
  String? currentId,
  String? blankName,
  List<BuiltInDesign> builtIns = kBuiltInDesigns,
}) {
  final byId = <String, DesignPickerOption>{};
  // Names of every design this picker could be holding, whether or not the
  // server uses it here — to name an ignored saved value.
  final known = <String, String>{};
  final serverBuiltIns = designs.any((d) => !d.isCustom);
  for (final d in serverBuiltIns ? const <BuiltInDesign>[] : builtIns) {
    known[d.id] = d.name;
    if (!use.templatesOnly) {
      byId[d.id] = DesignPickerOption(id: d.id, name: d.name);
    }
  }
  for (final d in designs) {
    known[d.id] = d.name;
    if (designServesUse(d, use)) {
      byId[d.id] = DesignPickerOption(id: d.id, name: d.name);
    } else {
      // A bundled row wins over the static catalog — including when it rules
      // the catalog's row out.
      byId.remove(d.id);
    }
  }
  // A saved value the device can name stays selectable, so the field shows
  // what is stored rather than blanking: the server still uses a design whose
  // `entities` don't match (it loads any design by id), and ignores only a
  // non-template on a template-only setting.
  final current = currentId ?? '';
  if (current.isNotEmpty &&
      !byId.containsKey(current) &&
      known.containsKey(current)) {
    final saved = designs.where((d) => d.id == current).firstOrNull;
    final isTemplate = saved?.isTemplate ?? false;
    final blankStatement =
        use == DesignPickerUse.statement &&
        !isTemplate &&
        (saved?.template.blocks.isNotEmpty ?? false);
    byId[current] = DesignPickerOption(
      id: current,
      name: known[current]!,
      ignored: (use.templatesOnly && !isTemplate) || blankStatement,
    );
  }
  // One of the ids no server can read: shown, so the field isn't blank over a
  // stored value, and flagged.
  final unreadable = kUnreadableBuiltInDesignIds[current];
  if (unreadable != null && !known.containsKey(current)) {
    byId[current] = DesignPickerOption(
      id: current,
      name: unreadable,
      ignored: true,
    );
  }
  final list = byId.values.toList()
    ..sort((a, b) {
      final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      return byName != 0 ? byName : a.id.compareTo(b.id);
    });
  if (blankName != null) {
    list.insert(0, DesignPickerOption(id: '', name: blankName));
  }
  return list;
}
