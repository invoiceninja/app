import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/design.dart';
import 'package:admin/data/models/domain/project.dart';
import 'package:admin/data/models/domain/vendor.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/assigned_user_picker_field.dart';
import 'package:admin/ui/core/widgets/entity_tags_field.dart';
import 'package:admin/ui/core/widgets/field_label.dart';
import 'package:admin/ui/core/widgets/form_save_scope.dart';
import 'package:admin/ui/core/widgets/searchable_dropdown_field.dart';
import 'package:admin/ui/core/widgets/watch_builder.dart';
import 'package:admin/ui/features/billing_shared/edit/billing_edit_field_decoration.dart';

/// The bottom-notes "Settings" tab shared by every billing-doc edit
/// screen. Mirrors the old admin-portal Settings tab: Design / Project
/// / Exchange Rate on the left, User / Vendor / Auto Bill / Inclusive
/// Taxes on the right. VM-agnostic — the host passes the current values + setters.
class BillingDocSettingsTab extends StatelessWidget {
  const BillingDocSettingsTab({
    super.key,
    required this.companyId,
    required this.entityType,
    required this.tagIds,
    required this.onTagIdsChanged,
    required this.designId,
    required this.onDesignChanged,
    required this.userId,
    required this.onUserChanged,
    required this.projectId,
    required this.onProjectChanged,
    required this.vendorId,
    required this.onVendorChanged,
    required this.exchangeRate,
    required this.onExchangeRateChanged,
    required this.usesInclusiveTaxes,
    required this.onInclusiveTaxesChanged,
    this.autoBillEnabled,
    this.onAutoBillEnabledChanged,
    this.showVendor = true,
    this.showProject = true,
  });

  final String companyId;
  final String entityType;
  final List<String> tagIds;
  final ValueChanged<List<String>> onTagIdsChanged;
  final String designId;
  final ValueChanged<String> onDesignChanged;
  final String userId;
  final ValueChanged<String> onUserChanged;
  final String projectId;
  final ValueChanged<String> onProjectChanged;
  final String vendorId;
  final ValueChanged<String> onVendorChanged;
  final String exchangeRate;
  final ValueChanged<String> onExchangeRateChanged;

  /// The document's `uses_inclusive_taxes`. It lives here, with React's, and
  /// not beside the tax pickers: a new document is seeded from the company's
  /// `inclusive_taxes` setting, so for most users it never changes, and on
  /// the totals card it was a full-width row of noise (beta feedback).
  final bool usesInclusiveTaxes;
  final ValueChanged<bool> onInclusiveTaxesChanged;

  /// Auto Bill applies to invoices + recurring invoices only. Null for
  /// quotes / credits / purchase orders → the toggle is hidden.
  final bool? autoBillEnabled;
  final ValueChanged<bool>? onAutoBillEnabledChanged;

  /// Hidden for purchase orders (their top card is already the vendor
  /// picker — duplicating it here is confusing).
  final bool showVendor;

  /// Only for purchase orders: a document with a client has its project beside
  /// it on the Details card (`BillingDocProjectField`).
  final bool showProject;

  @override
  Widget build(BuildContext context) {
    final services = context.read<Services>();
    final tokens = context.inTheme;

    // Each list is made once per company (`WatchBuilder`), not per build:
    // this tab rebuilds on every keystroke in the document, and a stream
    // made in `build` re-read and re-decoded the whole list each time.
    Widget design() => WatchBuilder<List<Design>>(
      cacheKey: companyId,
      create: () => services.designs.watchAll(companyId: companyId),
      builder: (context, snap) {
        final designs = snap.data ?? const <Design>[];
        Design? sel;
        for (final d in designs) {
          if (d.id == designId) {
            sel = d;
            break;
          }
        }
        return SearchableDropdownField<Design>(
          label: context.tr('design'),
          items: designs,
          initialValue: sel,
          displayString: (d) => d.name,
          idOf: (d) => d.id,
          onChanged: (d) => onDesignChanged(d?.id ?? ''),
          // "Loading" only until the stream answers; an empty list then
          // reads None.
          emptyHintKey: snap.hasData ? 'none' : 'loading',
        );
      },
    );

    // `labelKey: 'user'` keeps the label this field has always had on the five
    // billing edit screens — the shared leaf defaults to `assigned_user`, which
    // is what its other five hosts use.
    Widget user() => AssignedUserPickerField(
      companyId: companyId,
      selectedId: userId,
      onChanged: onUserChanged,
      labelKey: 'user',
    );

    Widget project() => WatchBuilder<List<Project>>(
      cacheKey: companyId,
      create: () =>
          services.projects.watchPage(companyId: companyId, loadedPages: 100),
      builder: (context, snap) {
        final projects = snap.data ?? const <Project>[];
        Project? sel;
        for (final p in projects) {
          if (p.id == projectId) {
            sel = p;
            break;
          }
        }
        return SearchableDropdownField<Project>(
          label: context.tr('project'),
          items: projects,
          initialValue: sel,
          displayString: (p) => p.name,
          idOf: (p) => p.id,
          onChanged: (p) => onProjectChanged(p?.id ?? ''),
          // "Loading" only until the stream answers; an empty list then
          // reads None.
          emptyHintKey: snap.hasData ? 'none' : 'loading',
        );
      },
    );

    Widget vendor() => WatchBuilder<List<Vendor>>(
      cacheKey: companyId,
      create: () =>
          services.vendors.watchPage(companyId: companyId, loadedPages: 100),
      builder: (context, snap) {
        final vendors = snap.data ?? const <Vendor>[];
        Vendor? sel;
        for (final v in vendors) {
          if (v.id == vendorId) {
            sel = v;
            break;
          }
        }
        return SearchableDropdownField<Vendor>(
          label: context.tr('vendor'),
          items: vendors,
          initialValue: sel,
          displayString: (v) => v.name,
          idOf: (v) => v.id,
          onChanged: (v) => onVendorChanged(v?.id ?? ''),
          // "Loading" only until the stream answers; an empty list then
          // reads None.
          emptyHintKey: snap.hasData ? 'none' : 'loading',
        );
      },
    );

    // TextFormField (not TextField + a build-created controller): its
    // State retains the controller across the parent's frequent
    // AnimatedBuilder rebuilds, so typing doesn't reset the cursor.
    // Enter saves the document (§ Forms — Enter to save).
    final saveScope = FormSaveScope.maybeOf(context);
    final exchangeRate = LabeledField(
      label: context.tr('exchange_rate'),
      child: TextFormField(
        initialValue: this.exchangeRate,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: billingFieldDecoration(
          context,
          label: context.tr('exchange_rate'),
        ),
        onChanged: onExchangeRateChanged,
        textInputAction: TextInputAction.done,
        onFieldSubmitted: (_) => saveScope?.trySubmit(),
      ),
    );

    final inclusiveTaxes = SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(
        context.tr('inclusive_taxes'),
        style: TextStyle(color: tokens.ink, fontSize: 14),
      ),
      value: usesInclusiveTaxes,
      onChanged: onInclusiveTaxesChanged,
    );

    final autoBill = onAutoBillEnabledChanged == null
        ? null
        : SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              context.tr('auto_bill_enabled'),
              style: TextStyle(color: tokens.ink, fontSize: 14),
            ),
            value: autoBillEnabled ?? false,
            onChanged: onAutoBillEnabledChanged,
          );

    final gap = SizedBox(height: InSpacing.md(context));
    return Padding(
      padding: EdgeInsets.all(InSpacing.lg(context)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    design(),
                    gap,
                    if (showProject) ...[project(), gap],
                    exchangeRate,
                  ],
                ),
              ),
              SizedBox(width: InSpacing.lg(context)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    user(),
                    if (showVendor) ...[gap, vendor()],
                    if (autoBill != null) ...[gap, autoBill],
                    gap,
                    inclusiveTaxes,
                  ],
                ),
              ),
            ],
          ),
          SizedBox(height: InSpacing.lg(context)),
          EntityTagsField(
            entityType: entityType,
            selectedIds: tagIds,
            onChanged: onTagIdsChanged,
          ),
        ],
      ),
    );
  }
}
