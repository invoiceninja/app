import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/expenses/mileage.dart';
import 'package:admin/domain/expenses/mileage_rates.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/edit/entity_edit_field.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/back_dismissible_menu_anchor.dart';
import 'package:admin/ui/core/widgets/field_action_button.dart';
import 'package:admin/ui/core/widgets/field_label.dart';
import 'package:admin/ui/core/widgets/form_save_scope.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/expenses/view_models/mileage_vehicles_controller.dart';
import 'package:admin/ui/features/expenses/widgets/mileage/mileage_rate_picker.dart';
import 'package:admin/ui/features/settings/widgets/plain_radio_field.dart';
import 'package:admin/utils/formatting.dart';

/// "Miles · IRS 2026 · Standard rate, $0.725 / mi": what a vehicle charges.
String mileageVehicleSummary(
  BuildContext context,
  Formatter formatter,
  MileageVehicle vehicle,
) {
  final unit = vehicle.effectiveUnit;
  final preset = vehicle.preset;
  final rate = vehicle.effectiveRate;
  final rateText = rate == null
      ? ''
      : mileageRateText(
          formatter,
          rate,
          unit,
          currencyId: vehicle.rateCurrencyId(formatter.settings.currencyId),
        );
  final how = preset == null
      ? context.tr('mileage_custom_rate')
      : mileagePresetLabel(context, formatter, preset);
  final params = {
    'unit': context.tr(unit == MileageUnit.km ? 'kilometers' : 'miles'),
    'how': how,
  };
  // No rate (a custom vehicle not yet given one): no rate, and nothing
  // left dangling where it would go.
  if (rateText.isEmpty) return context.tr('mileage_vehicle_summary', params);
  return context.tr('mileage_vehicle_summary_rate', {
    ...params,
    'rate': mileageLtr(context, rateText),
  });
}

IconData mileageVehicleIcon(MileageVehicle vehicle) =>
    switch (vehicle.preset?.vehicle) {
      MileageVehicleKind.bicycle => Icons.pedal_bike_outlined,
      MileageVehicleKind.motorcycle => Icons.two_wheeler_outlined,
      _ => Icons.directions_car_outlined,
    };

/// One line for the company's address, or empty when it has none.
String mileageStartLabel(
  BuildContext context, {
  required String? startAddress,
  required String companyAddress,
}) {
  if (startAddress != null) return startAddress;
  return [
    context.tr('company_address'),
    companyAddress,
  ].where((s) => s.isNotEmpty).join(' · ');
}

/// The user's vehicles, Add vehicle, and where trips start: Expense Settings'
/// Mileage card, and the Mileage dialog's Vehicles. Every change is saved as
/// it is made, through [controller] — these are the user's own settings, not
/// the company's, so the page's Save has nothing to do with them.
class MileageVehiclesSection extends StatefulWidget {
  const MileageVehiclesSection({
    super.key,
    required this.controller,
    required this.formatter,
    required this.companyAddress,
    this.today,
  });

  final MileageVehiclesController controller;
  final Formatter formatter;
  final String companyAddress;

  /// The day a vehicle's rate is checked for; [Date.today] but in a test.
  final Date? today;

  @override
  State<MileageVehiclesSection> createState() => _MileageVehiclesSectionState();
}

enum _Start { company, other }

class _MileageVehiclesSectionState extends State<MileageVehiclesSection> {
  /// The choice the user made, kept as it is: clearing the address under
  /// "Another address" leaves it chosen. Null follows the store.
  _Start? _choice;
  Timer? _startWrite;
  String? _pendingStart;

  /// What the field shows while it has the focus or a save is pending: the
  /// store holds the address trimmed, and reseeding from it would eat a
  /// trailing space mid-word and move the caret.
  String? _typed;
  bool _startFocused = false;

  MileageVehiclesController get _c => widget.controller;

  @override
  void dispose() {
    // Saved without telling anyone: the screen is closing, and a listener
    // mid-teardown must not be called.
    _flushStart(notify: false);
    super.dispose();
  }

  /// A typed start is written a moment after the last key, not on each.
  void _typedStart(String text) {
    // Typing is choosing "Another address", even down to nothing.
    _choice = _Start.other;
    _typed = text;
    _pendingStart = text;
    _startWrite?.cancel();
    _startWrite = Timer(const Duration(milliseconds: 600), _flushStart);
  }

  void _flushStart({bool notify = true}) {
    _startWrite?.cancel();
    _startWrite = null;
    final pending = _pendingStart;
    _pendingStart = null;
    if (pending != null) {
      unawaited(_c.setStartAddress(pending, notify: notify));
    }
    if (notify && !_startFocused && mounted) setState(() => _typed = null);
  }

  Future<void> _edit(MileageVehicle? vehicle) => showMileageVehicleDialog(
    context,
    controller: _c,
    formatter: widget.formatter,
    companyAddress: widget.companyAddress,
    vehicle: vehicle,
  );

  /// Today's published rate, where [vehicle] still charges an earlier one.
  MileageRatePreset? _newerRate(MileageVehicle vehicle) {
    final preset = vehicle.preset;
    if (preset == null) return null;
    final now = mileageRatePresetOn(preset, widget.today ?? Date.today());
    return now != null && now.isNewerThan(preset) ? now : null;
  }

  Future<void> _remove(MileageVehicle vehicle) => _c.removeVehicle(vehicle.id);

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return ListenableBuilder(
      listenable: _c,
      builder: (context, _) {
        final vehicles = _c.vehicles;
        final defaultId = _c.defaultVehicle?.id;
        final start = _c.defaults.startAddress;
        final startChoice =
            _choice ?? (start != null ? _Start.other : _Start.company);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, v) in vehicles.indexed) ...[
              if (i > 0) Divider(height: 1, color: tokens.border),
              _VehicleRow(
                vehicle: v,
                summary: mileageVehicleSummary(context, widget.formatter, v),
                isDefault: v.id == defaultId,
                onEdit: () => _edit(v),
                onMakeDefault: v.id == defaultId
                    ? null
                    : () => _c.makeDefault(v.id),
                onRemove: () => _remove(v),
              ),
              if (_newerRate(v) case final newer?)
                _NewerRate(
                  vehicle: v,
                  text: context.tr('mileage_newer_rate', {
                    'rate': mileagePresetRateText(
                      context,
                      widget.formatter,
                      newer,
                    ),
                  }),
                  onUse: () => unawaited(_c.saveVehicle(v.withPreset(newer))),
                ),
            ],
            const SizedBox(height: InSpacing.sm),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton.icon(
                key: const ValueKey('mileage-add-vehicle'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(64, 40),
                ),
                onPressed: () => _edit(null),
                icon: const Icon(Icons.add, size: 18),
                label: Text(context.tr('add_vehicle')),
              ),
            ),
            PlainRadioField<_Start>(
              label: context.tr('trips_start_from'),
              value: startChoice,
              options: [
                (
                  value: _Start.company,
                  label: mileageStartLabel(
                    context,
                    startAddress: null,
                    companyAddress: widget.companyAddress,
                  ),
                ),
                (value: _Start.other, label: context.tr('another_address')),
              ],
              onChanged: (choice) {
                setState(() => _choice = choice);
                if (choice == _Start.company) {
                  _pendingStart = null;
                  _startWrite?.cancel();
                  unawaited(_c.setStartAddress(null));
                }
              },
            ),
            if (startChoice == _Start.other)
              Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onFocusChange: (focused) {
                  _startFocused = focused;
                  if (!focused && _pendingStart == null) {
                    setState(() => _typed = null);
                  }
                },
                child: EntityEditField(
                  key: const ValueKey('mileage-start-address'),
                  label: context.tr('start_address'),
                  initial: _typed ?? start ?? '',
                  textCapitalization: TextCapitalization.words,
                  keyboardType: TextInputType.streetAddress,
                  autofocus: start == null,
                  onChanged: _typedStart,
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(top: InSpacing.xs),
              child: Text(
                context.tr('trips_start_from_help'),
                style: TextStyle(fontSize: 12.5, color: tokens.ink3),
              ),
            ),
            const SizedBox(height: InSpacing.sm),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline, size: 16, color: tokens.ink3),
                const SizedBox(width: InSpacing.sm),
                Expanded(
                  child: Text(
                    context.tr('mileage_vehicles_are_yours'),
                    style: TextStyle(fontSize: 12.5, color: tokens.ink3),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _VehicleRow extends StatelessWidget {
  const _VehicleRow({
    required this.vehicle,
    required this.summary,
    required this.isDefault,
    required this.onEdit,
    required this.onMakeDefault,
    required this.onRemove,
  });

  final MileageVehicle vehicle;
  final String summary;
  final bool isDefault;
  final VoidCallback onEdit;
  final VoidCallback? onMakeDefault;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        key: ValueKey('mileage-vehicle-${vehicle.id}'),
        onTap: onEdit,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: InSpacing.sm),
            child: Row(
              children: [
                Icon(mileageVehicleIcon(vehicle), size: 22, color: tokens.ink3),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: InSpacing.sm,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            vehicle.name,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          if (isDefault) _DefaultBadge(),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        summary,
                        style: TextStyle(fontSize: 12.5, color: tokens.ink3),
                      ),
                    ],
                  ),
                ),
                BackDismissibleMenuAnchor(
                  consumeOutsideTap: true,
                  menuChildren: [
                    MenuItemButton(
                      leadingIcon: const Icon(Icons.edit_outlined, size: 18),
                      onPressed: onEdit,
                      child: Text(context.tr('edit')),
                    ),
                    if (onMakeDefault != null)
                      MenuItemButton(
                        leadingIcon: const Icon(Icons.star_outline, size: 18),
                        onPressed: onMakeDefault,
                        child: Text(context.tr('make_default')),
                      ),
                    MenuItemButton(
                      leadingIcon: const Icon(Icons.delete_outline, size: 18),
                      onPressed: onRemove,
                      child: Text(context.tr('remove')),
                    ),
                  ],
                  builder: (context, controller, _) => IconButton(
                    key: ValueKey('mileage-vehicle-menu-${vehicle.id}'),
                    tooltip: context.tr('more_actions'),
                    icon: Icon(Icons.more_vert, color: tokens.ink3),
                    onPressed: () => controller.isOpen
                        ? controller.close()
                        : controller.open(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Under a vehicle on an earlier year's rate: what it is now, and Use. The
/// vehicle never moves to it by itself.
class _NewerRate extends StatelessWidget {
  const _NewerRate({
    required this.vehicle,
    required this.text,
    required this.onUse,
  });

  final MileageVehicle vehicle;
  final String text;
  final VoidCallback onUse;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Padding(
      // Under the vehicle's name, past its icon.
      padding: const EdgeInsetsDirectional.only(
        start: 22 + 12,
        bottom: InSpacing.sm,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 12.5, color: tokens.warning),
            ),
          ),
          const SizedBox(width: InSpacing.sm),
          FieldActionButton(
            key: ValueKey('mileage-newer-rate-${vehicle.id}'),
            icon: Icons.check,
            label: context.tr('receipt_use'),
            onPressed: onUse,
          ),
        ],
      ),
    );
  }
}

class _DefaultBadge extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.accentSoft,
        borderRadius: BorderRadius.circular(InRadii.r1),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          context.tr('default'),
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: tokens.accentInk,
          ),
        ),
      ),
    );
  }
}

/// The Mileage dialog's Vehicles: the same list as Expense Settings, over the
/// trip, saved as it changes.
Future<void> showMileageVehiclesDialog(
  BuildContext context, {
  required MileageVehiclesController controller,
  required Formatter formatter,
  required String companyAddress,
}) => showDialog<void>(
  context: context,
  anchorPoint: foldAnchorPoint(context),
  builder: (context) => AlertDialog(
    title: Semantics(
      header: true,
      headingLevel: 1,
      child: Text(context.tr('vehicles')),
    ),
    content: SizedBox(
      width: 520,
      child: SingleChildScrollView(
        child: MileageVehiclesSection(
          controller: controller,
          formatter: formatter,
          companyAddress: companyAddress,
        ),
      ),
    ),
    actions: [
      PrimaryDialogAction(
        label: context.tr('done'),
        onPressed: () => Navigator.of(context).pop(),
      ),
    ],
  ),
);

/// Add a vehicle ([vehicle] null) or edit one, saved through [controller].
Future<void> showMileageVehicleDialog(
  BuildContext context, {
  required MileageVehiclesController controller,
  required Formatter formatter,
  required String companyAddress,
  MileageVehicle? vehicle,
}) => showDialog<void>(
  context: context,
  anchorPoint: foldAnchorPoint(context),
  builder: (_) => MileageVehicleDialog(
    controller: controller,
    formatter: formatter,
    companyAddress: companyAddress,
    vehicle: vehicle,
  ),
);

/// Public so a test can pump it without `Services`.
class MileageVehicleDialog extends StatefulWidget {
  const MileageVehicleDialog({
    super.key,
    required this.controller,
    required this.formatter,
    required this.companyAddress,
    this.vehicle,
  });

  final MileageVehiclesController controller;
  final Formatter formatter;
  final String companyAddress;

  /// Null adds one.
  final MileageVehicle? vehicle;

  @override
  State<MileageVehicleDialog> createState() => _MileageVehicleDialogState();
}

class _MileageVehicleDialogState extends State<MileageVehicleDialog> {
  /// Holds the form across the full screen ⇄ dialog switch.
  final _bodyKey = GlobalKey();

  late String _name = widget.vehicle?.name ?? '';
  late MileageUnit _unit =
      widget.vehicle?.effectiveUnit ??
      MileageUnit.forCountry(widget.formatter.settings.countryId);

  /// The preset charged, or null for [_rate].
  late MileageRatePreset? _preset = widget.vehicle == null
      ? _countryPreset()
      : widget.vehicle!.preset;
  late Decimal? _rate = widget.vehicle?.rate;

  /// The currency of [_rate]: the company's when it is typed, a preset's
  /// when it came from one.
  late String _rateCurrencyId =
      widget.vehicle?.rateCurrencyId(_companyCurrencyId) ?? _companyCurrencyId;

  /// "$0.725 / mi (IRS 2026)": what [_rate] was converted from when the unit
  /// changed under it.
  String? _convertedFrom;

  String get _companyCurrencyId => widget.formatter.settings.currencyId;

  /// "Distance in" changed: the rate is converted to the new unit (a
  /// published rate becomes the vehicle's own, converted), and says so.
  void _switchUnit(MileageUnit to) {
    final preset = _preset;
    final from = preset?.unit ?? _unit;
    final source = preset?.rate ?? _rate;
    if (from != to && source != null) {
      final currencyId = preset?.currencyId ?? _rateCurrencyId;
      final authority = preset == null
          ? ''
          : ' (${mileagePresetSource(widget.formatter, preset)})';
      _convertedFrom =
          '${mileageRateText(widget.formatter, source, from, currencyId: currencyId)}'
          '$authority';
      _rate = mileageRateIn(source, from, to);
      _rateCurrencyId = currencyId;
      _preset = null;
    }
    _unit = to;
  }

  late bool _ownStart = widget.vehicle?.startAddress != null;
  late String _start = widget.vehicle?.startAddress ?? '';
  late bool _makeDefault = widget.vehicle == null
      ? widget.controller.vehicles.isEmpty
      : widget.controller.defaultVehicle?.id == widget.vehicle!.id;

  /// A new vehicle starts on the company's country's rate for cars today, or
  /// its newest where there is none for today: next year's is in the list from
  /// December.
  MileageRatePreset? _countryPreset() {
    final countryId = widget.formatter.settings.countryId;
    for (final p in kMileageRatePresets) {
      if (p.countryId == countryId &&
          p.vehicle == MileageVehicleKind.car &&
          p.region == null &&
          (p.band?.isFirst ?? true)) {
        return mileageRatePresetOn(p, Date.today()) ?? p;
      }
    }
    return null;
  }

  bool get _comma => widget.formatter.settings.useCommaAsDecimalPlace;

  bool get _valid =>
      _name.trim().isNotEmpty &&
      (_preset != null || (_rate != null && _rate! > Decimal.zero)) &&
      (!_ownStart || _start.trim().isNotEmpty);

  void _save() {
    if (!_valid) return;
    final old = widget.vehicle;
    final start = _ownStart ? _start : null;
    final MileageVehicle vehicle;
    if (old == null) {
      vehicle = MileageVehicle.create(
        name: _name,
        unit: _unit,
        preset: _preset,
        rate: _rate,
        currencyId: _rateCurrencyId,
        startAddress: start,
      );
    } else {
      final charged = _preset != null
          ? (old.presetId == _preset!.id ? old : old.withPreset(_preset))
          : (old.preset == null &&
                    old.rate == _rate &&
                    old.unit == _unit &&
                    old.rateCurrencyId(_companyCurrencyId) == _rateCurrencyId
                ? old
                : old.withRate(
                    _rate!,
                    unit: _unit,
                    currencyId: _rateCurrencyId,
                  ));
      vehicle = charged.renamed(_name).withStartAddress(start);
    }
    unawaited(
      widget.controller.saveVehicle(vehicle, makeDefault: _makeDefault),
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final preset = _preset;
    final horsepowers = preset == null
        ? const <MileageRatePreset>[]
        : mileagePresetHorsepowers(preset);
    final general = mileageStartLabel(
      context,
      startAddress: widget.controller.defaults.startAddress,
      companyAddress: widget.companyAddress,
    );
    final title = context.tr(
      widget.vehicle == null ? 'add_vehicle' : 'edit_vehicle',
    );
    final body = FormSaveScope(
      // The same fields in the full screen and the dialog: a fold or a
      // resize across [Breakpoints.wide] moves them, never rebuilds them, so
      // the field being typed in keeps its focus, keyboard and text
      // (docs/foldables.md).
      key: _bodyKey,
      onSubmit: _save,
      enabled: _valid,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            EntityEditField(
              key: const ValueKey('vehicle-name'),
              label: context.tr('name'),
              hintText: context.tr('vehicle_name_hint'),
              initial: _name,
              autofocus: widget.vehicle == null,
              textCapitalization: TextCapitalization.words,
              onChanged: (v) => setState(() => _name = v),
            ),
            const SizedBox(height: InSpacing.sm),
            Text(
              context.tr('distance_in'),
              style: TextStyle(fontSize: 12, color: tokens.ink2),
            ),
            const SizedBox(height: InSpacing.xs),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: SegmentedButton<MileageUnit>(
                showSelectedIcon: false,
                segments: mileageUnitSegments(context),
                selected: {preset?.unit ?? _unit},
                onSelectionChanged: (s) =>
                    setState(() => _switchUnit(s.single)),
              ),
            ),
            const SizedBox(height: InSpacing.sm),
            MileageRatePicker(
              formatter: widget.formatter,
              label: context.tr('rate'),
              selected: preset,
              onChanged: (p) => setState(() {
                _convertedFrom = null;
                if (p == null) {
                  // The published rate, now the vehicle's own to change.
                  final was = _preset;
                  // Already its own rate: it keeps its currency.
                  if (was != null) {
                    _rate = was.rate;
                    _rateCurrencyId = was.currencyId;
                    _unit = was.unit;
                  }
                  _preset = null;
                } else {
                  _preset = p;
                  _unit = p.unit;
                }
              }),
            ),
            if (preset != null && horsepowers.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: InSpacing.sm),
                child: LabeledField(
                  // A preset picked from the menu re-seeds the dropdown.
                  key: ValueKey(preset.id),
                  label: context.tr('fiscal_horsepower'),
                  child: DropdownButtonFormField<String>(
                    key: const ValueKey('vehicle-horsepower'),
                    initialValue: preset.id,
                    decoration: InputDecoration(
                      labelText: context.tr('fiscal_horsepower'),
                    ),
                    items: [
                      for (final p in horsepowers)
                        DropdownMenuItem(
                          value: p.id,
                          child: Text(
                            mileageHorsepowerLabel(
                              context,
                              p,
                              p.fiscalHorsepower!,
                            ),
                          ),
                        ),
                    ],
                    onChanged: (id) => setState(
                      () => _preset = mileageRatePresetById(id) ?? _preset,
                    ),
                  ),
                ),
              ),
            if (preset != null)
              Padding(
                padding: const EdgeInsets.only(top: InSpacing.xs),
                child: Row(
                  children: [
                    Icon(
                      Icons.directions_car_outlined,
                      size: 13,
                      color: tokens.ink3,
                    ),
                    const SizedBox(width: InSpacing.xs),
                    Flexible(
                      child: LtrText(
                        mileageRateText(
                          widget.formatter,
                          preset.rate,
                          preset.unit,
                          currencyId: preset.currencyId,
                        ),
                        style: TextStyle(fontSize: 12.5, color: tokens.ink3),
                      ),
                    ),
                  ],
                ),
              )
            else
              EntityEditField(
                key: const ValueKey('vehicle-rate'),
                numeric: true,
                useCommaAsDecimalPlace: _comma,
                label: context.tr(
                  _unit == MileageUnit.km
                      ? 'rate_per_kilometer'
                      : 'rate_per_mile',
                ),
                initial: _rate == null
                    ? ''
                    : decimalInputText(
                        _rate!,
                      ).replaceAll('.', _comma ? ',' : '.'),
                suffixText: widget.formatter.currencySymbolFor(
                  currencyId: _rateCurrencyId,
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (text) => setState(() {
                  _convertedFrom = null;
                  _rate = text.trim().isEmpty
                      ? null
                      : parseDecimal(text, useCommaAsDecimalPlace: _comma);
                }),
              ),
            if (preset == null && _convertedFrom != null)
              Padding(
                padding: const EdgeInsets.only(top: InSpacing.xs),
                child: Text(
                  context.tr('rate_converted_from', {
                    'rate': mileageLtr(context, _convertedFrom!),
                  }),
                  style: TextStyle(fontSize: 12.5, color: tokens.ink3),
                ),
              ),
            PlainRadioField<bool>(
              label: context.tr('trips_start_from'),
              value: _ownStart,
              options: [
                (value: false, label: general),
                (value: true, label: context.tr('another_address')),
              ],
              onChanged: (v) => setState(() => _ownStart = v),
            ),
            if (_ownStart)
              EntityEditField(
                key: const ValueKey('vehicle-start'),
                label: context.tr('start_address'),
                initial: _start,
                keyboardType: TextInputType.streetAddress,
                textCapitalization: TextCapitalization.words,
                onChanged: (v) => setState(() => _start = v),
              ),
            MergeSemantics(
              child: CheckboxListTile(
                key: const ValueKey('vehicle-default'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _makeDefault,
                title: Text(context.tr('use_vehicle_by_default')),
                onChanged: (v) => setState(() => _makeDefault = v ?? false),
              ),
            ),
          ],
        ),
      ),
    );
    // A phone: the whole screen, Save in the bar, as the Mileage dialog.
    if (MediaQuery.sizeOf(context).width < Breakpoints.wide) {
      return Dialog.fullscreen(
        child: Scaffold(
          appBar: AppBar(
            leading: IconButton(
              icon: const Icon(Icons.close),
              tooltip: context.tr('cancel'),
              onPressed: () => Navigator.of(context).pop(),
            ),
            title: Text(title),
            actions: [
              Padding(
                padding: const EdgeInsetsDirectional.only(end: InSpacing.sm),
                child: PrimaryDialogAction(
                  label: context.tr('save'),
                  enabled: _valid,
                  autofocus: false,
                  showEnterHint: false,
                  onPressed: _save,
                ),
              ),
            ],
          ),
          body: SafeArea(
            child: Padding(
              padding: EdgeInsets.all(InSpacing.lg(context)),
              child: body,
            ),
          ),
        ),
      );
    }
    return AlertDialog(
      title: Semantics(header: true, headingLevel: 1, child: Text(title)),
      content: SizedBox(width: 440, child: body),
      actions: [
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
              onPressed: () => Navigator.of(context).pop(),
              child: Text(context.tr('cancel')),
            ),
            SizedBox(width: InSpacing.md(context)),
            PrimaryDialogAction(
              label: context.tr('save'),
              enabled: _valid,
              autofocus: false,
              showEnterHint: false,
              onPressed: _save,
            ),
          ],
        ),
      ],
    );
  }
}
