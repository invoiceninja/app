import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/services.dart';
import 'package:admin/domain/expenses/mileage.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/edit/entity_edit_field.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/field_action_button.dart';
import 'package:admin/ui/core/widgets/form_save_scope.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/utils/formatting.dart';

/// What the dialog works out: the expense's amount, and the line of its notes
/// that says how.
typedef MileageResult = ({Decimal amount, String note});

/// Asks for a trip and returns what it costs, or null when cancelled. The rate
/// and unit used are remembered for the next one ([MileageDefaults]).
Future<MileageResult?> showMileageDialog(
  BuildContext context, {
  required String companyId,
  required String currencyId,
}) async {
  final services = context.read<Services>();
  final formatter = await services.formatterFor(companyId);
  MileageDefaults defaults;
  try {
    defaults = MileageDefaults.fromSettings(
      await services.userSettings.getSettings(companyId),
    );
  } catch (_) {
    defaults = const MileageDefaults();
  }
  if (!context.mounted) return null;
  final answer = await showDialog<(MileageResult, MileageDefaults)>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    builder: (_) => MileageDialog(
      formatter: formatter,
      currencyId: currencyId,
      defaults: defaults,
    ),
  );
  if (answer == null) return null;
  final (result, used) = answer;
  // A convenience: a rate that can't be kept is typed again next time.
  unawaited(
    services.userSettings
        .patchSettings(companyId: companyId, patch: used.toPatch())
        .catchError((Object _) => false),
  );
  return result;
}

/// Public so a test can pump it without `Services`.
class MileageDialog extends StatefulWidget {
  const MileageDialog({
    super.key,
    required this.formatter,
    required this.currencyId,
    this.defaults = const MileageDefaults(),
  });

  final Formatter formatter;

  /// The expense's currency — the one the rate is taken to be in.
  final String currencyId;
  final MileageDefaults defaults;

  @override
  State<MileageDialog> createState() => _MileageDialogState();
}

class _MileageDialogState extends State<MileageDialog> {
  late MileageUnit _unit =
      widget.defaults.unit ??
      MileageUnit.forCountry(widget.formatter.settings.countryId);
  late Decimal? _rate = widget.defaults.rate;
  bool _odometer = false;
  bool _roundTrip = false;
  Decimal? _oneWay;
  Decimal? _start;
  Decimal? _end;
  String _from = '';
  String _to = '';

  bool get _comma => widget.formatter.settings.useCommaAsDecimalPlace;

  Decimal? _parse(String text) => text.trim().isEmpty
      ? null
      : parseDecimal(text, useCommaAsDecimalPlace: _comma);

  Decimal? get _distance => mileageDistance(
    odometer: _odometer,
    distance: _oneWay,
    odometerStart: _start,
    odometerEnd: _end,
    roundTrip: _roundTrip,
  );

  Decimal? get _amount => mileageAmount(
    distance: _distance,
    rate: _rate,
    precision: widget.formatter.precisionFor(currencyId: widget.currencyId),
  );

  /// [value] as money, or as a plain amount while the currencies are loading,
  /// when the formatter has none to write it in.
  String _money(Decimal value) {
    final text = widget.formatter.money(value, currencyId: widget.currencyId);
    if (text.isNotEmpty) return text;
    return widget.formatter.decimal(value.toDouble(), minDecimals: 2);
  }

  String _number(Decimal value) => widget.formatter.decimal(value.toDouble());

  void _submit() {
    final amount = _amount;
    final distance = _distance;
    final rate = _rate;
    if (amount == null || distance == null || rate == null) return;
    Navigator.of(context).pop((
      (
        amount: amount,
        note: mileageNote(
          from: _from,
          to: _to,
          distance: _number(distance),
          unit: _unit,
          rate: _number(rate),
          roundTripLabel: _roundTrip && !_odometer
              ? context.tr('round_trip').toLowerCase()
              : null,
        ),
      ),
      MileageDefaults(rate: rate, unit: _unit),
    ));
  }

  Widget _numberField({
    required Key key,
    required String label,
    required ValueChanged<Decimal?> onChanged,
    Decimal? initial,
    bool autofocus = false,
    String? suffix,
    String? error,
  }) => EntityEditField(
    key: key,
    numeric: true,
    useCommaAsDecimalPlace: _comma,
    label: label,
    initial: initial == null
        ? ''
        : decimalInputText(initial).replaceAll('.', _comma ? ',' : '.'),
    autofocus: autofocus,
    suffixText: suffix,
    errorText: error,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    onChanged: (text) => setState(() => onChanged(_parse(text))),
  );

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final amount = _amount;
    final distance = _distance;
    final start = _start;
    final end = _end;
    final gap = SizedBox(width: InSpacing.md(context));
    return AlertDialog(
      title: Text(context.tr('mileage')),
      content: SizedBox(
        width: 420,
        child: FormSaveScope(
          onSubmit: _submit,
          enabled: amount != null,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SegmentedButton<MileageUnit>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: MileageUnit.km,
                      label: Text(context.tr('kilometers')),
                    ),
                    ButtonSegment(
                      value: MileageUnit.mile,
                      label: Text(context.tr('miles')),
                    ),
                  ],
                  selected: {_unit},
                  onSelectionChanged: (s) => setState(() => _unit = s.single),
                ),
                const SizedBox(height: InSpacing.sm),
                if (_odometer)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _numberField(
                          key: const ValueKey('odometer-start'),
                          label: context.tr('odometer_start'),
                          initial: start,
                          autofocus: true,
                          onChanged: (v) => _start = v,
                        ),
                      ),
                      gap,
                      Expanded(
                        child: _numberField(
                          key: const ValueKey('odometer-end'),
                          label: context.tr('odometer_end'),
                          initial: end,
                          onChanged: (v) => _end = v,
                        ),
                      ),
                    ],
                  )
                else
                  _numberField(
                    key: const ValueKey('distance'),
                    label: context.tr('distance'),
                    initial: _oneWay,
                    autofocus: true,
                    suffix: _unit.id,
                    onChanged: (v) => _oneWay = v,
                  ),
                Wrap(
                  spacing: InSpacing.sm,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (!_odometer)
                      MergeSemantics(
                        child: InkWell(
                          onTap: () => setState(() => _roundTrip = !_roundTrip),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Checkbox(
                                visualDensity: Env.isTouchPrimary
                                    ? null
                                    : VisualDensity.compact,
                                value: _roundTrip,
                                onChanged: (v) =>
                                    setState(() => _roundTrip = v ?? false),
                              ),
                              Text(context.tr('round_trip')),
                              const SizedBox(width: InSpacing.sm),
                            ],
                          ),
                        ),
                      ),
                    FieldActionButton(
                      icon: _odometer ? Icons.straighten : Icons.speed,
                      label: context.tr(
                        _odometer ? 'enter_distance' : 'use_odometer',
                      ),
                      onPressed: () => setState(() => _odometer = !_odometer),
                    ),
                  ],
                ),
                _numberField(
                  key: const ValueKey('rate'),
                  label: context.tr(
                    _unit == MileageUnit.km
                        ? 'rate_per_kilometer'
                        : 'rate_per_mile',
                  ),
                  initial: widget.defaults.rate,
                  suffix: widget.formatter.currencySymbolFor(
                    currencyId: widget.currencyId,
                  ),
                  onChanged: (v) => _rate = v,
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: EntityEditField(
                        label: context.tr('from'),
                        initial: '',
                        textCapitalization: TextCapitalization.words,
                        onChanged: (v) => _from = v,
                      ),
                    ),
                    gap,
                    Expanded(
                      child: EntityEditField(
                        label: context.tr('to'),
                        initial: '',
                        textCapitalization: TextCapitalization.words,
                        onChanged: (v) => _to = v,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: InSpacing.sm),
                Row(
                  children: [
                    Expanded(
                      child: distance == null
                          ? Text(
                              context.tr('total'),
                              style: TextStyle(color: tokens.ink2),
                            )
                          : LtrText(
                              '${_number(distance)} ${_unit.id}',
                              style: TextStyle(color: tokens.ink2),
                            ),
                    ),
                    LtrText(
                      _money(amount ?? Decimal.zero),
                      style: moneyTextStyle(
                        color: amount == null ? tokens.ink3 : tokens.ink,
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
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
            gap,
            PrimaryDialogAction(
              label: context.tr('apply'),
              enabled: amount != null,
              // The distance field has the focus, and Enter there applies —
              // but the button starts disabled, when Enter can't.
              autofocus: false,
              showEnterHint: false,
              onPressed: _submit,
            ),
          ],
        ),
      ],
    );
  }
}
