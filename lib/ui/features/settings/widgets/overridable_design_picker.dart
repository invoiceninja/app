import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/data/models/domain/design.dart';
import 'package:admin/data/static/built_in_designs_catalog.dart';
import 'package:admin/domain/design_picker_options.dart';
import 'package:admin/domain/gallery/gallery_links.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/gallery/widgets/gallery_links.dart';
import 'package:admin/ui/features/settings/view_models/settings_draft_view_model.dart';
import 'package:admin/ui/features/settings/widgets/overridable_searchable_dropdown_field.dart';
import 'package:admin/ui/features/settings/widgets/settings_field_bindings.dart';

/// Cascade-aware design picker for `company.settings.*_design_id` keys.
///
/// Which designs it offers is [designPickerOptions]'s call, by what the server
/// does with the setting ([use]): a delivery note, receipt or refund uses only
/// a template, a statement takes templates written for clients, and so on.
/// The static [kBuiltInDesigns] catalog lets the picker render before the
/// first /refresh delivers `data[N].company.designs`, and gives way to the
/// server's own built-ins after it.
///
/// When [allowBlank] is true (used for the optional pickers — delivery_note,
/// statement, payment_receipt, payment_refund) the user can clear the field
/// to fall back to the server default, and the blank row says what that
/// default is where it isn't obvious. A saved value the server ignores stays
/// selected, with a line under the field saying why it has no effect.
class OverridableDesignPicker extends StatelessWidget {
  const OverridableDesignPicker({
    super.key,
    required this.label,
    required this.apiKey,
    required this.use,
    this.allowBlank = false,
    this.bundledDesigns = const <Design>[],
  });

  final String label;
  final String apiKey;
  final bool allowBlank;

  /// The setting this picker writes — decides which designs it offers.
  final DesignPickerUse use;

  /// Bundled `Design` rows from `services.designs.watchAll`. Optional — the
  /// picker falls back to the built-in catalog when empty (offline / first
  /// paint).
  final List<Design> bundledDesigns;

  @override
  Widget build(BuildContext context) {
    final binding = settingsBindingOf(apiKey);
    final host = context.watch<SettingsDraftHost>();
    final value = binding.read(host.settings);

    final items = designPickerOptions(
      use: use,
      designs: bundledDesigns,
      currentId: value,
      // Below the company, blank removes the override: the company's own
      // design applies, whatever it is, so it must not say "None".
      blankName: !allowBlank
          ? null
          : host.isCascadeScope
          ? '—'
          : _blankName(context),
    );
    final selectedIgnored = items.any((o) => o.ignored && o.id == value);
    final galleryCategory = kGalleryCategoryForPicker[apiKey];
    final field = OverridableSearchableDropdownField<DesignPickerOption>(
      label: label,
      apiKey: apiKey,
      value: value,
      items: items,
      displayString: (d) => d.name,
      idOf: (d) => d.id,
      helperText: selectedIgnored ? _ignoredHelp(context, value ?? '') : null,
      onChanged: (id) {
        if (id == null || id.isEmpty) {
          // Required pickers (invoice/quote/credit/PO design) have no blank
          // option — the searchable field's always-present clear-X must not
          // persist '' (the server would silently fall back to the
          // hard-coded default design). Ignore it; the committed value
          // re-renders.
          if (!allowBlank) return;
          // Blankable pickers: sentinel by scope (see
          // SettingsDraftHost.isCascadeScope). Company scope writes '' so
          // the reset survives the rawSettings PUT merge ('' is also the
          // server default for these ids); cascade scope writes null so the
          // override is removed rather than left as a phantom.
          host.updateSettings(
            (s) => binding.write(s, host.isCascadeScope ? null : ''),
          );
          return;
        }
        host.updateSettings((s) => binding.write(s, id));
      },
    );
    if (galleryCategory == null) return field;
    // "Find more" opens the gallery on this picker's category; it draws
    // nothing until the gallery is live. Always in the tree, so the field
    // never moves (docs/form-fields.md).
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        field,
        GalleryFindMoreLink(category: galleryCategory),
      ],
    );
  }

  /// The blank row, named for what the server does without a design.
  String _blankName(BuildContext context) => switch (use) {
    DesignPickerUse.deliveryNote => context.tr('delivery_note_design_none'),
    DesignPickerUse.paymentReceipt => context.tr('payment_receipt_design_none'),
    DesignPickerUse.paymentRefund => context.tr('payment_refund_design_none'),
    _ => '—',
  };

  String? _ignoredHelp(BuildContext context, String id) => switch (use) {
    _ when kUnreadableBuiltInDesignIds.containsKey(id) => context.tr(
      'design_choose_again',
    ),
    DesignPickerUse.statement => context.tr('statement_design_visual'),
    DesignPickerUse.deliveryNote => context.tr('delivery_note_design_ignored'),
    DesignPickerUse.paymentReceipt => context.tr(
      'payment_receipt_design_ignored',
    ),
    DesignPickerUse.paymentRefund => context.tr(
      'payment_refund_design_ignored',
    ),
    _ => null,
  };
}
