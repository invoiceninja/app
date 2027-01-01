import 'dart:math' as math;

import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/domain/expenses/mileage.dart';
import 'package:admin/domain/expenses/mileage_rates.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/widgets/back_dismissible_menu_anchor.dart';
import 'package:admin/ui/core/widgets/field_label.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/utils/bidi.dart';
import 'package:admin/utils/formatting.dart';

/// [rate] per [unit] in [currencyId], unrounded: "$0.725 / mi". A plain
/// number while the currencies are loading.
String mileageRateText(
  Formatter formatter,
  Decimal rate,
  MileageUnit unit, {
  required String currencyId,
}) {
  final money = formatter.money(
    rate,
    currencyId: currencyId,
    roundToPrecision: false,
  );
  final amount = money.isNotEmpty
      ? money
      : formatter.decimal(rate.toDouble(), minDecimals: 2);
  return '$amount / ${unit.id}';
}

/// "United States · IRS": the country's name where the statics have it, and
/// the authority that publishes its rates.
String mileagePresetGroupLabel(Formatter formatter, String countryId) {
  final authority = mileageRateAuthority(countryId);
  final country = formatter.countries[countryId]?.name ?? '';
  return [country, authority].where((s) => s.isNotEmpty).join(' · ');
}

/// What sets [preset] apart from the others of its country: "Cars and vans ·
/// First 10,000 mi", "Yukon, NWT and Nunavut · Over 5,000 km", "5 CV"; the
/// standard rate where nothing does.
String mileagePresetTitle(
  BuildContext context,
  Formatter formatter,
  MileageRatePreset preset,
) {
  final kinds = kMileageRatePresets
      .where((p) => p.countryId == preset.countryId)
      .map((p) => p.vehicle)
      .toSet();
  final band = preset.band;
  final horsepower = preset.fiscalHorsepower;
  final parts = [
    if (kinds.length > 1)
      context.tr(switch (preset.vehicle) {
        MileageVehicleKind.car => 'mileage_cars_and_vans',
        MileageVehicleKind.motorcycle => 'mileage_motorcycles',
        MileageVehicleKind.bicycle => 'mileage_bicycles',
      }),
    if (preset.region == MileageRateRegion.canadianTerritories)
      context.tr('mileage_canadian_territories'),
    if (horsepower != null) mileageHorsepowerLabel(context, preset, horsepower),
    if (band != null) mileageBandLabel(context, formatter, preset, band),
  ];
  if (parts.isEmpty) return context.tr('mileage_standard_rate');
  return parts.join(' · ');
}

/// "3 CV or less", "5 CV", "7 CV or more", as France's scale writes its ends.
String mileageHorsepowerLabel(
  BuildContext context,
  MileageRatePreset preset,
  int horsepower,
) {
  final all = mileagePresetHorsepowers(
    preset,
  ).map((p) => p.fiscalHorsepower!).toList();
  final key = all.isNotEmpty && horsepower == all.first
      ? 'mileage_cv_or_less'
      : all.isNotEmpty && horsepower == all.last
      ? 'mileage_cv_or_more'
      : 'mileage_cv';
  return context.tr(key, {'count': '$horsepower'});
}

/// [value] (a rate, a distance) held left to right inside a sentence when
/// the layout is right to left (docs/right-to-left-layout.md): display only.
String mileageLtr(BuildContext context, String value) =>
    Directionality.of(context) == TextDirection.rtl ? ltrIsolate(value) : value;

/// "First 10,000 mi" / "Over 10,000 mi": the stretch of the year's distance.
String mileageBandLabel(
  BuildContext context,
  Formatter formatter,
  MileageRatePreset preset,
  MileageRateBand band,
) {
  final first = band.isFirst;
  final limit = first ? band.upTo : band.over;
  final distance = '${formatter.decimal(limit ?? 0)} ${preset.unit.id}';
  return context.tr(first ? 'mileage_band_first' : 'mileage_band_over', {
    'distance': mileageLtr(context, distance),
  });
}

/// "2026", or "2026, Jan–Jun" where the rate changed during the year.
String mileagePresetYear(Formatter formatter, MileageRatePreset preset) {
  final months = preset.months;
  if (months == null) return preset.taxYear;
  // Any year does: only the month's name is read from it.
  String name(int month) =>
      formatter.dateMonth('2026-${'$month'.padLeft(2, '0')}-01');
  return '${preset.taxYear}, ${name(months.from)}–${name(months.to)}';
}

/// "IRS 2026, Jan–Jun": whose rate it is and when it is for, as a converted
/// rate names what it came from.
String mileagePresetSource(Formatter formatter, MileageRatePreset preset) =>
    '${mileageRateAuthority(preset.countryId)} '
    '${mileagePresetYear(formatter, preset)}';

/// "$0.765 / mi (IRS 2027)": the rate, whose it is and when it is for.
String mileagePresetRateText(
  BuildContext context,
  Formatter formatter,
  MileageRatePreset preset,
) {
  final rate = mileageLtr(
    context,
    mileageRateText(
      formatter,
      preset.rate,
      preset.unit,
      currencyId: preset.currencyId,
    ),
  );
  return '$rate (${mileagePresetSource(formatter, preset)})';
}

/// The preset as one line, for the closed picker: "IRS 2026 · Standard rate".
String mileagePresetLabel(
  BuildContext context,
  Formatter formatter,
  MileageRatePreset preset,
) {
  return context.tr('mileage_preset_label', {
    'authority': mileageRateAuthority(preset.countryId),
    'year': mileagePresetYear(formatter, preset),
    'title': mileagePresetTitle(context, formatter, preset),
  });
}

/// Picks what a vehicle (or a trip) charges: a rate a tax authority published
/// ([kMileageRatePresets]), or the user's own ("Custom rate"). The company's
/// country's rates first, each other country's in a submenu, then Custom.
/// [selected] null is the user's own rate.
class MileageRatePicker extends StatelessWidget {
  const MileageRatePicker({
    super.key,
    required this.formatter,
    required this.label,
    required this.selected,
    required this.onChanged,
  });

  final Formatter formatter;
  final String label;
  final MileageRatePreset? selected;

  /// Null: the user's own rate.
  final ValueChanged<MileageRatePreset?> onChanged;

  @override
  Widget build(BuildContext context) {
    final countryId = formatter.settings.countryId;
    final byCountry = <String, List<MileageRatePreset>>{};
    for (final p in mileageRatePresetsFor(countryId)) {
      (byCountry[p.countryId] ??= []).add(p);
    }
    final own = byCountry.remove(countryId) ?? const [];
    final selected = this.selected;
    return BackDismissibleMenuAnchor(
      consumeOutsideTap: true,
      menuChildren: [
        if (own.isNotEmpty) ...[
          _MenuHeading(mileagePresetGroupLabel(formatter, countryId)),
          for (final p in own) _presetItem(context, p),
          const Divider(height: InSpacing.sm),
        ],
        _MenuHeading(context.tr('mileage_other_countries')),
        for (final MapEntry(key: country, value: presets) in byCountry.entries)
          SubmenuButton(
            key: ValueKey('mileage-country-$country'),
            menuChildren: [for (final p in presets) _presetItem(context, p)],
            // Capped as the rows are: the widest item sets the menu's
            // width, and a long country name at a large text size ran it
            // past a phone's screen.
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: _menuTextWidth(context)),
              child: Text(mileagePresetGroupLabel(formatter, country)),
            ),
          ),
        const Divider(height: InSpacing.sm),
        MenuItemButton(
          key: const ValueKey('mileage-preset-custom'),
          leadingIcon: _Check(on: selected == null),
          onPressed: () => onChanged(null),
          child: _TwoLines(
            title: context.tr('mileage_custom_rate'),
            subtitle: context.tr('mileage_custom_rate_help'),
            maxWidth: _menuTextWidth(context),
          ),
        ),
        ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: math.min(360, _menuTextWidth(context) + 64),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              16,
              InSpacing.sm,
              16,
              InSpacing.xs,
            ),
            child: Text(
              context.tr('mileage_rates_disclaimer'),
              style: TextStyle(fontSize: 12, color: context.inTheme.ink3),
            ),
          ),
        ),
      ],
      builder: (context, controller, _) => _PickerField(
        label: label,
        text: selected == null
            ? context.tr('mileage_custom_rate')
            : mileagePresetLabel(context, formatter, selected),
        onTap: () => controller.isOpen ? controller.close() : controller.open(),
      ),
    );
  }

  /// Whether a preset's rate goes under its name, not beside it: in a
  /// narrow window or at a large text size, where the name and the rate side
  /// by side ran past the screen and cut the rate off.
  static bool _stacked(BuildContext context) =>
      MediaQuery.sizeOf(context).width < Breakpoints.wide ||
      MediaQuery.textScalerOf(context).scale(1) > 1.5;

  /// The widest a row's words may be: 260, or what the window leaves beside
  /// the check and the menu's padding.
  static double _menuTextWidth(BuildContext context) =>
      math.max(120, math.min(260, MediaQuery.sizeOf(context).width - 112));

  Widget _presetItem(BuildContext context, MileageRatePreset p) {
    final rate = LtrText(
      mileageRateText(formatter, p.rate, p.unit, currencyId: p.currencyId),
      style: TextStyle(color: context.inTheme.ink2),
    );
    final stacked = _stacked(context);
    return MenuItemButton(
      key: ValueKey('mileage-preset-${p.id}'),
      leadingIcon: _Check(on: p.id == selected?.id),
      trailingIcon: stacked
          ? null
          : Padding(
              padding: const EdgeInsetsDirectional.only(start: 16),
              child: rate,
            ),
      onPressed: () => onChanged(p),
      child: _TwoLines(
        title: mileagePresetTitle(context, formatter, p),
        subtitle: context.tr('mileage_tax_year', {
          'year': mileagePresetYear(formatter, p),
        }),
        maxWidth: _menuTextWidth(context),
        below: stacked ? rate : null,
      ),
    );
  }
}

/// Kilometers or Miles, each on one line: at a large text size a label
/// shrinks to its half of the button rather than breaking inside the word.
List<ButtonSegment<MileageUnit>> mileageUnitSegments(BuildContext context) => [
  for (final (unit, key) in const [
    (MileageUnit.km, 'kilometers'),
    (MileageUnit.mile, 'miles'),
  ])
    ButtonSegment(
      value: unit,
      label: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(context.tr(key), maxLines: 1),
      ),
    ),
];

/// The closed picker. It draws its own focus: the field's fill covers the
/// highlight of the [InkWell] around it.
class _PickerField extends StatefulWidget {
  const _PickerField({
    required this.label,
    required this.text,
    required this.onTap,
  });

  final String label;
  final String text;
  final VoidCallback onTap;

  @override
  State<_PickerField> createState() => _PickerFieldState();
}

class _PickerFieldState extends State<_PickerField> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) => LabeledField(
    label: widget.label,
    child: InkWell(
      key: const ValueKey('mileage-rate-picker'),
      borderRadius: BorderRadius.circular(InRadii.r2),
      onTap: widget.onTap,
      onFocusChange: (on) => setState(() => _focused = on),
      child: InputDecorator(
        isFocused: _focused,
        decoration: InputDecoration(
          labelText: widget.label,
          suffixIcon: const Icon(Icons.arrow_drop_down),
        ),
        child: Text(widget.text, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    ),
  );
}

class _MenuHeading extends StatelessWidget {
  const _MenuHeading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, InSpacing.sm, 16, InSpacing.xs),
    // Capped as the rows are, so a long country name wraps on a phone.
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: MileageRatePicker._menuTextWidth(context) + 32,
      ),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.4,
          color: context.inTheme.ink3,
        ),
      ),
    ),
  );
}

class _Check extends StatelessWidget {
  const _Check({required this.on});

  final bool on;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 20,
    child: on
        ? Icon(Icons.check, size: 20, color: context.inTheme.accentInk)
        : null,
  );
}

class _TwoLines extends StatelessWidget {
  const _TwoLines({
    required this.title,
    required this.subtitle,
    required this.maxWidth,
    this.below,
  });

  final String title;
  final String subtitle;
  final double maxWidth;

  /// Under the two lines: a preset's rate, where there is no room beside.
  final Widget? below;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(maxWidth: maxWidth),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: InSpacing.xs),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
          Text(
            subtitle,
            style: TextStyle(fontSize: 12.5, color: context.inTheme.ink3),
          ),
          ?below,
        ],
      ),
    ),
  );
}
