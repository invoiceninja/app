import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/company_settings.dart';
import 'package:admin/data/models/value/currency.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/services/road_distance.dart';
import 'package:admin/domain/expenses/mileage.dart';
import 'package:admin/domain/expenses/mileage_rates.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/edit/entity_edit_field.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/client_picker_field.dart';
import 'package:admin/ui/core/widgets/field_action_button.dart';
import 'package:admin/ui/core/widgets/field_label.dart';
import 'package:admin/ui/core/widgets/form_save_scope.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/core/widgets/searchable_dropdown_field.dart';
import 'package:admin/ui/features/expenses/view_models/mileage_vehicles_controller.dart';
import 'package:admin/ui/features/expenses/widgets/mileage/mileage_rate_picker.dart';
import 'package:admin/ui/features/expenses/widgets/mileage/mileage_vehicles_section.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/ui/features/help/open_help.dart';
import 'package:admin/domain/help/help_dialogs.dart';

/// What the dialog works out: the expense's amount, the line of its notes
/// that says how, and the client a Trip to client picked for an expense that
/// had none (null otherwise), for the form to set as its own client picker
/// does (`ExpenseEditViewModel.selectClient`).
typedef MileageResult = ({Decimal amount, String note, Client? client});

/// Picks a client for Trip to client, or null when the user backed out.
typedef MileageClientPicker = Future<Client?> Function(BuildContext context);

/// [address] on one line, or empty when it has nothing.
String mileageAddressLine(Formatter formatter, Address address) =>
    formatter.address(address, delimiter: ', ').trim();

/// The company's address on one line: where trips start when nothing else
/// says. Empty when it has none.
String mileageCompanyAddress(Formatter formatter, CompanySettings? settings) {
  if (settings == null) return '';
  return mileageAddressLine(
    formatter,
    Address(
      address1: settings.address1 ?? '',
      address2: settings.address2 ?? '',
      city: settings.city ?? '',
      state: settings.state ?? '',
      postalCode: settings.postalCode ?? '',
      countryId: settings.countryId ?? '',
    ),
  );
}

/// Where a trip to [client] goes: its shipping address, else its billing
/// address; empty when it has neither.
String mileageClientAddress(Formatter formatter, Client client) {
  final shipping = mileageAddressLine(
    formatter,
    Address(
      address1: client.shippingAddress1,
      address2: client.shippingAddress2,
      city: client.shippingCity,
      state: client.shippingState,
      postalCode: client.shippingPostalCode,
      countryId: client.shippingCountryId,
    ),
  );
  if (client.shippingAddress1.trim().isNotEmpty ||
      client.shippingCity.trim().isNotEmpty) {
    return shipping;
  }
  if (client.address1.trim().isEmpty && client.city.trim().isEmpty) return '';
  return mileageAddressLine(
    formatter,
    Address(
      address1: client.address1,
      address2: client.address2,
      city: client.city,
      state: client.state,
      postalCode: client.postalCode,
      countryId: client.countryId,
    ),
  );
}

/// Asks for a trip and returns what it costs, or null when cancelled. The
/// vehicle charged, its rate and the rate last used are saved for the next
/// one ([MileageVehiclesController]).
Future<MileageResult?> showMileageDialog(
  BuildContext context, {
  required String companyId,
  required String currencyId,
  String clientId = '',
  Date? date,
}) async {
  final services = context.read<Services>();
  final formatter = await services.formatterFor(companyId);
  Map<String, dynamic>? settings;
  try {
    settings = await services.userSettings.getSettings(companyId);
  } catch (_) {}
  var companyAddress = '';
  try {
    final company = await services.company.get(companyId);
    companyAddress = mileageCompanyAddress(formatter, company?.settings);
  } catch (_) {}
  Future<Client?> loadClient(Duration timeout) async {
    try {
      return await services.clients
          .watch(companyId: companyId, id: clientId)
          .first
          .timeout(timeout);
    } catch (_) {
      return null;
    }
  }

  Client? client;
  if (clientId.isNotEmpty) {
    client = await loadClient(const Duration(seconds: 2));
  }
  if (!context.mounted) return null;
  final controller = MileageVehiclesController(
    settings: settings,
    rememberedName: context.tr('my_vehicle'),
    fallbackUnit: MileageUnit.forCountry(formatter.settings.countryId),
    write: (patch) =>
        services.userSettings.patchSettings(companyId: companyId, patch: patch),
    updates: services.userSettings.watchSettings(companyId),
  );
  try {
    return await showDialog<MileageResult>(
      context: context,
      anchorPoint: foldAnchorPoint(context),
      builder: helpScoped(
        HelpDialogs.mileage,
        (_) => MileageDialog(
          formatter: formatter,
          currencyId: currencyId,
          controller: controller,
          companyAddress: companyAddress,
          date: date,
          client: client,
          // The expense's own client, not loaded in time: Trip to client
          // tries again, and never offers another client in its place.
          loadClient: clientId.isEmpty || client != null
              ? null
              : () => loadClient(const Duration(seconds: 10)),
          pickClient: clientId.isNotEmpty
              ? null
              : (context) =>
                    showMileageClientPicker(context, companyId: companyId),
          roadDistance: ChannelRoadDistance(),
        ),
      ),
    );
  } finally {
    controller.dispose();
  }
}

/// Trip to client on an expense with no client: pick one, searching the
/// server too. Its address fills To and it becomes the expense's client.
Future<Client?> showMileageClientPicker(
  BuildContext context, {
  required String companyId,
}) => showDialog<Client>(
  context: context,
  anchorPoint: foldAnchorPoint(context),
  builder: (context) => AlertDialog(
    title: Text(context.tr('trip_to_client')),
    content: SizedBox(
      width: 400,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClientPickerField(
            companyId: companyId,
            selectedClientId: '',
            autofocus: true,
            onSelected: (client) {
              if (client != null) Navigator.of(context).pop(client);
            },
          ),
          const SizedBox(height: InSpacing.sm),
          Text(
            context.tr('trip_to_client_help'),
            style: TextStyle(fontSize: 12.5, color: context.inTheme.ink3),
          ),
        ],
      ),
    ),
    actions: [
      OutlinedButton(
        style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
        onPressed: () => Navigator.of(context).pop(),
        child: Text(context.tr('cancel')),
      ),
    ],
  ),
);

enum _FromSource { company, everyone, vehicle, typed }

enum _Getting { idle, asking }

/// Public so a test can pump it without `Services`.
class MileageDialog extends StatefulWidget {
  const MileageDialog({
    super.key,
    required this.formatter,
    required this.currencyId,
    required this.controller,
    this.companyAddress = '',
    this.date,
    this.client,
    this.loadClient,
    this.pickClient,
    this.roadDistance,
  });

  final Formatter formatter;

  /// The expense's currency — the one the rate is taken to be in.
  final String currencyId;

  /// The user's vehicles; a trip's rate is saved through it.
  final MileageVehiclesController controller;

  /// On one line: where trips start when nothing else says.
  final String companyAddress;

  /// The day of the trip, the expense's own: a published rate for another year
  /// offers the one for this day. Null offers nothing.
  final Date? date;

  /// The expense's client, whose address Trip to client fills To with.
  final Client? client;

  /// The expense has a client that wasn't loaded when the dialog opened:
  /// Trip to client loads it (null when it still can't be had), and never
  /// picks another.
  final Future<Client?> Function()? loadClient;

  /// For Trip to client on an expense with no client.
  final MileageClientPicker? pickClient;

  /// Get distance, where the platform has it ([RoadDistance.isAvailable]).
  final RoadDistance? roadDistance;

  @override
  State<MileageDialog> createState() => _MileageDialogState();
}

class _MileageDialogState extends State<MileageDialog> {
  MileageVehiclesController get _c => widget.controller;

  /// Holds the form across the full screen ⇄ dialog switch at
  /// [Breakpoints.wide]: a fold or a resize moves the fields, never rebuilds
  /// them, so the one being typed in keeps its focus, keyboard and text
  /// (docs/foldables.md).
  final _formKey = GlobalKey();

  String? _vehicleId;

  /// The vehicle as it was when picked: a change to it (in Vehicles) is
  /// taken up, an unrelated save is not.
  MileageVehicle? _picked;
  MileageUnit _unit = MileageUnit.km;

  /// The published rate charged, or null for [_ownRate].
  MileageRatePreset? _preset;

  /// The trip's own rate per [_unit], in [_ownCurrencyId]: the vehicle's, or
  /// the one typed (in the expense's currency).
  Decimal? _ownRate;
  late String _ownCurrencyId = _companyCurrencyId;

  /// Whether [_pick] has run: the first one has no unit to convert from.
  bool _ready = false;

  /// The distance field takes the focus when it is first shown and when Get
  /// distance fails (to type it); never after a distance came back.
  bool _focusDistance = true;

  bool _odometer = false;
  bool _roundTrip = false;
  Decimal? _oneWay;
  Decimal? _start;
  Decimal? _end;

  /// Each value as it was entered (typed, or the vehicle's), in the unit it
  /// was entered in. A change of unit converts from these, never from the
  /// last conversion, so switching back gives exactly what was entered:
  /// 100 km at 0.30 is 100 km at 0.30 again, not 99.9 at 0.3 (each way
  /// rounds). Null when there is nothing to convert from.
  _Entered? _oneWayEntered;
  _Entered? _startEntered;
  _Entered? _endEntered;
  _Entered? _ownRateEntered;

  String _from = '';
  _FromSource? _fromSource;
  String _to = '';

  /// Whose address To holds, while it holds it unchanged.
  String? _toClient;

  /// The client a Trip to client picked; set on the expense on Apply, unless
  /// To was changed since.
  Client? _pickedClient;

  /// [MileageDialog.loadClient]'s answer, once it had one.
  Client? _loadedClient;

  /// Trip to client found the expense's client not loaded.
  bool _clientUnavailable = false;

  _Getting _getting = _Getting.idle;
  int _ask = 0;
  RoadDistanceAnswer? _road;
  RoadDistanceFailure? _failure;

  @override
  void initState() {
    super.initState();
    _pick(_c.defaultVehicle);
    _c.addListener(_vehiclesChanged);
  }

  @override
  void dispose() {
    _c.removeListener(_vehiclesChanged);
    if (_getting == _Getting.asking) unawaited(widget.roadDistance?.cancel());
    super.dispose();
  }

  MileageVehicle? get _vehicle => _c.defaults.vehicleById(_vehicleId);

  String get _companyCurrencyId => widget.formatter.settings.currencyId;

  /// The currency the trip is charged in: the expense's.
  String get _expenseCurrencyId =>
      widget.currencyId.isEmpty ? _companyCurrencyId : widget.currencyId;

  /// Charges the trip as [vehicle] does, from where its trips start.
  void _pick(MileageVehicle? vehicle) {
    final previousUnit = _ready ? _unit : null;
    final previousFrom = _from;
    _vehicleId = vehicle?.id;
    _picked = vehicle;
    if (vehicle == null) {
      _unit =
          _c.defaults.unit ??
          MileageUnit.forCountry(widget.formatter.settings.countryId);
      _preset = null;
      _setOwnRate(_c.defaults.rate);
      _ownCurrencyId = _c.defaults.currencyId ?? _companyCurrencyId;
    } else {
      _unit = vehicle.effectiveUnit;
      _preset = vehicle.preset;
      _setOwnRate(vehicle.preset == null ? vehicle.rate : null);
      _ownCurrencyId = vehicle.rateCurrencyId(_companyCurrencyId);
    }
    if (_fromSource != _FromSource.typed) {
      final own = vehicle?.startAddress;
      final everyone = _c.defaults.startAddress;
      if (own != null) {
        _from = own;
        _fromSource = _FromSource.vehicle;
      } else if (everyone != null) {
        _from = everyone;
        _fromSource = _FromSource.everyone;
      } else {
        _from = widget.companyAddress;
        _fromSource = widget.companyAddress.isEmpty
            ? null
            : _FromSource.company;
      }
    }
    // A distance by road was between the old From and To.
    if (_ready && _from != previousFrom) {
      if (_road != null) _oneWay = null;
      _addressChanged();
    }
    if (previousUnit != null) _convertDistances(previousUnit);
    _ready = true;
  }

  void _vehiclesChanged() {
    if (!mounted) return;
    setState(() {
      final now = _vehicle;
      if (now == null) {
        // Its vehicle removed (or the first one added): the default. A trip
        // with no vehicle keeps what the user typed while there is none.
        final next = _c.defaultVehicle;
        if (next != null || _vehicleId != null) _pick(next);
      } else if (now != _picked) {
        _pick(now);
      }
    });
  }

  /// [rate] as the trip's own, entered in [_unit].
  void _setOwnRate(Decimal? rate) {
    _ownRate = rate;
    _ownRateEntered = _Entered.of(rate, _unit);
  }

  /// [value] (in [from]) in [_unit], converted from [entered] when there is
  /// one: exactly what was entered when [_unit] is its unit again.
  Decimal? _distanceIn(Decimal? value, MileageUnit from, _Entered? entered) {
    if (value == null) return null;
    if (entered != null) {
      return mileageDistanceIn(entered.value, entered.unit, _unit);
    }
    return mileageDistanceIn(value, from, _unit);
  }

  /// The trip's distances follow a change of unit from [from]: one from
  /// Apple Maps from its metres, a typed one or the odometer readings
  /// converted from what was typed.
  void _convertDistances(MileageUnit from) {
    if (from == _unit) return;
    final road = _road;
    if (road != null) {
      _oneWay = road.distanceIn(_unit);
    } else {
      _oneWay = _distanceIn(_oneWay, from, _oneWayEntered);
    }
    _start = _distanceIn(_start, from, _startEntered);
    _end = _distanceIn(_end, from, _endEntered);
  }

  /// The trip's rate follows a change of unit from [from], so the amount
  /// stays what it was: a published rate becomes the trip's own, converted.
  void _convertRate(MileageUnit from) {
    if (from == _unit) return;
    final preset = _preset;
    if (preset != null) {
      _ownRate = mileageRateIn(preset.rate, preset.unit, _unit);
      _ownRateEntered = _Entered.of(preset.rate, preset.unit);
      _ownCurrencyId = preset.currencyId;
      _preset = null;
      return;
    }
    final own = _ownRate;
    if (own == null) return;
    final entered = _ownRateEntered;
    _ownRate = entered == null
        ? mileageRateIn(own, from, _unit)
        : mileageRateIn(entered.value, entered.unit, _unit);
  }

  /// An address changed while Apple Maps was asked: its answer would be for
  /// the old one, so it is dropped.
  void _addressChanged() {
    _road = null;
    if (_getting != _Getting.asking) return;
    _ask++;
    _getting = _Getting.idle;
    unawaited(widget.roadDistance?.cancel());
  }

  void _usePreset(MileageRatePreset? preset) {
    setState(() {
      if (preset == null) {
        // Custom: what the field shows, now the trip's own.
        _setOwnRate(_charge.rate);
        _ownCurrencyId = _expenseCurrencyId;
        _preset = null;
        return;
      }
      final previousUnit = _unit;
      _preset = preset;
      _unit = preset.unit;
      _convertDistances(previousUnit);
    });
  }

  /// What a [_unit] costs in the expense's currency: the rate (a published
  /// one, or the trip's own) converted at the exchange rate the form uses
  /// for its invoice currency ([crossCurrencyRate]), with what it was
  /// converted from. Null with no rate, or none to convert it with
  /// ([noExchangeRate]): never the plain number in another currency.
  ({Decimal? rate, String? convertedFrom, bool noExchangeRate}) get _charge {
    final preset = _preset;
    final source = preset?.rate ?? _ownRate;
    final currencyId = preset?.currencyId ?? _ownCurrencyId;
    if (source == null) {
      return (rate: null, convertedFrom: null, noExchangeRate: false);
    }
    if (currencyId == _expenseCurrencyId) {
      return (rate: source, convertedFrom: null, noExchangeRate: false);
    }
    final factor = crossCurrencyRate(
      widget.formatter.currencies,
      fromExpenseCurrencyId: currencyId,
      toInvoiceCurrencyId: _expenseCurrencyId,
    );
    if (factor == null || factor <= Decimal.zero) {
      return (rate: null, convertedFrom: null, noExchangeRate: true);
    }
    final from = mileageLtr(
      context,
      mileageRateText(widget.formatter, source, _unit, currencyId: currencyId),
    );
    return (
      rate: (source * factor).round(scale: 4),
      convertedFrom: preset == null
          ? from
          : '$from (${mileagePresetSource(widget.formatter, preset)})',
      noExchangeRate: false,
    );
  }

  Decimal? get _rate => _charge.rate;

  /// The published rate for the trip's own day, where the one charged is for
  /// another: last year's in January, or this year's for a trip in December.
  /// Offered, never charged by itself.
  MileageRatePreset? get _presetForDate {
    final preset = _preset;
    final date = widget.date;
    if (preset == null || date == null) return null;
    final onDate = mileageRatePresetOn(preset, date);
    return onDate?.id == preset.id ? null : onDate;
  }

  /// Whether the trip is charged at the rate its day had, older than
  /// [vehicle]'s: this trip's alone, so entering one from last year doesn't
  /// take the vehicle back to last year's rate.
  bool _isTripOnly(MileageVehicle vehicle) {
    final preset = _preset;
    final date = widget.date;
    final own = vehicle.preset;
    return preset != null &&
        date != null &&
        own != null &&
        own.isNewerThan(preset) &&
        preset.appliesOn(date);
  }

  bool get _comma => widget.formatter.settings.useCommaAsDecimalPlace;

  Decimal? _parse(String text) => text.trim().isEmpty
      ? null
      : parseDecimal(text, useCommaAsDecimalPlace: _comma);

  String _inputText(Decimal? value) => value == null
      ? ''
      : decimalInputText(value).replaceAll('.', _comma ? ',' : '.');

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

  bool get _canApply => _amount != null && _getting == _Getting.idle;

  /// [value] as money, or as a plain amount while the currencies are loading,
  /// when the formatter has none to write it in.
  String _money(Decimal value) {
    final text = widget.formatter.money(value, currencyId: widget.currencyId);
    if (text.isNotEmpty) return text;
    return widget.formatter.decimal(value.toDouble(), minDecimals: 2);
  }

  String _number(Decimal value) => widget.formatter.decimal(value.toDouble());

  /// The vehicle as this trip charged it: unchanged unless its rate was.
  /// Its own rate keeps the currency it is in. An older rate the trip's day
  /// had is the trip's only ([_isTripOnly]).
  MileageVehicle? _charged() {
    final vehicle = _vehicle;
    if (vehicle == null) return null;
    if (_isTripOnly(vehicle)) return vehicle;
    final preset = _preset;
    if (preset != null) {
      return preset.id == vehicle.preset?.id
          ? vehicle
          : vehicle.withPreset(preset);
    }
    final own = _ownRate;
    if (own == null) return vehicle;
    if (vehicle.preset == null &&
        own == vehicle.rate &&
        _unit == vehicle.effectiveUnit &&
        _ownCurrencyId == vehicle.rateCurrencyId(_companyCurrencyId)) {
      return vehicle;
    }
    return vehicle.withRate(own, unit: _unit, currencyId: _ownCurrencyId);
  }

  void _submit() {
    final amount = _amount;
    final distance = _distance;
    final rate = _rate;
    if (!_canApply || amount == null || distance == null || rate == null) {
      return;
    }
    unawaited(
      _c.saveTrip(
        used: MileageDefaults(
          rate: rate,
          unit: _unit,
          currencyId: _expenseCurrencyId,
        ),
        vehicle: _charged(),
      ),
    );
    Navigator.of(context).pop<MileageResult>((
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
      client: _pickedClient,
    ));
  }

  Future<void> _getDistance() async {
    final road = widget.roadDistance;
    if (road == null) return;
    final ask = ++_ask;
    final unit = _unit;
    setState(() {
      _getting = _Getting.asking;
      _failure = null;
      _focusDistance = false;
    });
    try {
      final answer = await road.distance(
        from: _from.trim(),
        to: _to.trim(),
        unit: unit,
      );
      if (!mounted || ask != _ask) return;
      setState(() {
        _getting = _Getting.idle;
        _road = answer;
        _oneWayEntered = null;
        _oneWay = unit == _unit ? answer.distance : answer.distanceIn(_unit);
      });
    } on RoadDistanceException catch (e) {
      if (!mounted || ask != _ask) return;
      setState(() {
        _getting = _Getting.idle;
        _failure = e.failure == RoadDistanceFailure.cancelled
            ? null
            : e.failure;
        // There to type in, unless the user stopped it.
        _focusDistance = _failure != null;
      });
    }
  }

  void _cancelDistance() {
    _ask++;
    setState(() => _getting = _Getting.idle);
    unawaited(widget.roadDistance?.cancel());
  }

  Future<void> _tripToClient() async {
    // The expense's own client, or one picked here: picked again each time,
    // so the trip can go to another client.
    var client = widget.client ?? _loadedClient;
    final load = widget.loadClient;
    if (client == null && load != null) {
      client = await load();
      if (!mounted) return;
      if (client == null) {
        setState(() => _clientUnavailable = true);
        return;
      }
      _loadedClient = client;
    }
    if (client == null) {
      final pick = widget.pickClient;
      if (pick == null) return;
      client = await pick(context);
      if (client == null || !mounted) return;
      _pickedClient = client;
    }
    final address = mileageClientAddress(widget.formatter, client);
    setState(() {
      _clientUnavailable = false;
      if (address.isEmpty) return;
      _to = address;
      _toClient = clientPickerLabel(client!, noun: context.tr('client'));
      _addressChanged();
    });
  }

  Future<void> _manageVehicles() => showMileageVehiclesDialog(
    context,
    controller: _c,
    formatter: widget.formatter,
    companyAddress: widget.companyAddress,
  );

  Widget _numberField({
    required Key key,
    required String label,
    required ValueChanged<Decimal?> onChanged,
    Decimal? initial,
    bool autofocus = false,
    String? suffix,
  }) => EntityEditField(
    key: key,
    numeric: true,
    useCommaAsDecimalPlace: _comma,
    label: label,
    initial: _inputText(initial),
    autofocus: autofocus,
    suffixText: suffix,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    onChanged: (text) => setState(() => onChanged(_parse(text))),
  );

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < Breakpoints.wide;
    final form = FormSaveScope(
      key: _formKey,
      onSubmit: _submit,
      enabled: _canApply,
      child: ListenableBuilder(
        listenable: _c,
        builder: (context, _) => _form(context, narrow: narrow),
      ),
    );
    if (narrow) {
      return Dialog.fullscreen(
        child: Scaffold(
          appBar: AppBar(
            leading: IconButton(
              icon: const Icon(Icons.close),
              tooltip: context.tr('cancel'),
              onPressed: () => Navigator.of(context).pop(),
            ),
            title: Text(context.tr('mileage')),
            actions: [
              Padding(
                padding: const EdgeInsetsDirectional.only(end: InSpacing.sm),
                child: PrimaryDialogAction(
                  label: context.tr('apply'),
                  enabled: _canApply,
                  autofocus: false,
                  showEnterHint: false,
                  onPressed: _submit,
                ),
              ),
            ],
          ),
          body: SafeArea(
            child: SingleChildScrollView(
              padding: EdgeInsets.all(InSpacing.lg(context)),
              child: form,
            ),
          ),
        ),
      );
    }
    return AlertDialog(
      title: Semantics(
        header: true,
        headingLevel: 1,
        child: Text(context.tr('mileage')),
      ),
      content: SizedBox(width: 560, child: SingleChildScrollView(child: form)),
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
              label: context.tr('apply'),
              enabled: _canApply,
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

  Widget _form(BuildContext context, {required bool narrow}) {
    final tokens = context.inTheme;
    final amount = _amount;
    final distance = _distance;
    final vehicles = _c.vehicles;
    final vehicle = _vehicle;
    final gap = SizedBox(width: InSpacing.md(context));
    final from = _fromField(context);
    final to = _toField(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (vehicles.isNotEmpty)
          SearchableDropdownField<MileageVehicle>(
            key: const ValueKey('mileage-vehicle'),
            label: context.tr('vehicle'),
            items: vehicles,
            initialValue: vehicle,
            displayString: (v) => v.name,
            idOf: (v) => v.id,
            clearable: false,
            optionLeadingBuilder: (context, v) =>
                Icon(mileageVehicleIcon(v), size: 18, color: tokens.ink3),
            onChanged: (v) {
              if (v != null && v.id != _vehicleId) setState(() => _pick(v));
            },
          )
        else
          SegmentedButton<MileageUnit>(
            showSelectedIcon: false,
            segments: mileageUnitSegments(context),
            selected: {_unit},
            onSelectionChanged: (s) => setState(() {
              final previousUnit = _unit;
              _unit = s.single;
              _convertRate(previousUnit);
              _convertDistances(previousUnit);
            }),
          ),
        _FieldFoot(
          action: FieldActionButton(
            icon: Icons.tune,
            label: context.tr('vehicles'),
            onPressed: _manageVehicles,
          ),
        ),
        // One Flex whose direction flips, From and To in the same slots
        // either way: a Column in one branch and a Row in the other rebuilt
        // the field being typed in across the breakpoint.
        Flex(
          direction: narrow ? Axis.vertical : Axis.horizontal,
          crossAxisAlignment: narrow
              ? CrossAxisAlignment.stretch
              : CrossAxisAlignment.start,
          mainAxisSize: narrow ? MainAxisSize.min : MainAxisSize.max,
          children: [
            Flexible(flex: narrow ? 0 : 1, fit: FlexFit.tight, child: from),
            SizedBox(width: narrow ? 0 : InSpacing.md(context)),
            Flexible(flex: narrow ? 0 : 1, fit: FlexFit.tight, child: to),
          ],
        ),
        if (_odometer)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _numberField(
                  key: const ValueKey('odometer-start'),
                  label: context.tr('odometer_start'),
                  initial: _start,
                  autofocus: true,
                  onChanged: (v) {
                    _start = v;
                    _startEntered = _Entered.of(v, _unit);
                  },
                ),
              ),
              gap,
              Expanded(
                child: _numberField(
                  key: const ValueKey('odometer-end'),
                  label: context.tr('odometer_end'),
                  initial: _end,
                  onChanged: (v) {
                    _end = v;
                    _endEntered = _Entered.of(v, _unit);
                  },
                ),
              ),
            ],
          )
        else
          _distanceField(context),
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
              label: context.tr(_odometer ? 'enter_distance' : 'use_odometer'),
              onPressed: () => setState(() => _odometer = !_odometer),
            ),
          ],
        ),
        _rateFields(context, vehicle: vehicle),
        const SizedBox(height: InSpacing.sm),
        Divider(height: 1, color: tokens.border),
        const SizedBox(height: 12),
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
                fontSize: 20,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _fromField(BuildContext context) {
    final source = switch (_fromSource) {
      _FromSource.company => (
        Icons.home_outlined,
        context.tr('company_address'),
      ),
      _FromSource.everyone => (
        Icons.home_outlined,
        context.tr('your_start_address'),
      ),
      _FromSource.vehicle => (
        Icons.directions_car_outlined,
        context.tr('vehicle_start_address', {'name': _vehicle?.name ?? ''}),
      ),
      _FromSource.typed || null => null,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        EntityEditField(
          key: const ValueKey('from'),
          label: context.tr('from'),
          hintText: context.tr('start_address'),
          initial: _from,
          keyboardType: TextInputType.streetAddress,
          textCapitalization: TextCapitalization.words,
          onChanged: (v) => setState(() {
            _from = v;
            _fromSource = _FromSource.typed;
            _addressChanged();
          }),
        ),
        _FieldFoot(source: source),
      ],
    );
  }

  Widget _toField(BuildContext context) {
    final client = _toClient;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        EntityEditField(
          key: const ValueKey('to'),
          label: context.tr('to'),
          hintText: context.tr('destination_address'),
          initial: _to,
          keyboardType: TextInputType.streetAddress,
          textCapitalization: TextCapitalization.words,
          onChanged: (v) => setState(() {
            _to = v;
            _toClient = null;
            // Somewhere else: not the picked client's trip any more.
            _pickedClient = null;
            _addressChanged();
          }),
        ),
        _FieldFoot(
          source: client == null
              ? null
              : (
                  Icons.person_outline,
                  context.tr('client_address_of', {'client': client}),
                ),
          warning: _clientUnavailable
              ? (
                  Icons.cloud_off_outlined,
                  context.tr('trip_client_unavailable'),
                )
              : null,
          action: FieldActionButton(
            icon: Icons.person_outline,
            label: context.tr('trip_to_client'),
            onPressed:
                widget.client == null &&
                    widget.loadClient == null &&
                    widget.pickClient == null
                ? null
                : _tripToClient,
          ),
        ),
      ],
    );
  }

  Widget _distanceField(BuildContext context) {
    final tokens = context.inTheme;
    final label = context.tr('distance_one_way');
    final road = widget.roadDistance;
    final canAsk = road != null && road.isAvailable;
    final Widget field;
    if (_getting == _Getting.asking) {
      field = LabeledField(
        label: label,
        child: InputDecorator(
          key: const ValueKey('distance-getting'),
          decoration: InputDecoration(labelText: label),
          child: Row(
            children: [
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: tokens.accent,
                ),
              ),
              const SizedBox(width: InSpacing.sm),
              Expanded(
                child: Text(
                  context.tr('getting_distance'),
                  style: TextStyle(color: tokens.ink3),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              TextButton(
                onPressed: _cancelDistance,
                child: Text(context.tr('cancel')),
              ),
            ],
          ),
        ),
      );
    } else {
      field = _numberField(
        key: const ValueKey('distance'),
        label: label,
        initial: _oneWay,
        autofocus: _focusDistance,
        suffix: _unit.id,
        onChanged: (v) {
          _oneWay = v;
          _oneWayEntered = _Entered.of(v, _unit);
          _road = null;
          _failure = null;
        },
      );
    }
    final failure = _failure;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        field,
        _FieldFoot(
          source: _road == null
              ? null
              : (Icons.directions_outlined, context.tr('distance_by_road')),
          warning: failure == null
              ? null
              : (
                  failure == RoadDistanceFailure.offline
                      ? Icons.cloud_off_outlined
                      : Icons.error_outline,
                  context.tr(switch (failure) {
                    RoadDistanceFailure.offline => 'distance_failed_offline',
                    RoadDistanceFailure.notFound => 'distance_failed_not_found',
                    _ => 'distance_failed',
                  }),
                ),
          action: !canAsk || _getting == _Getting.asking
              ? null
              : FieldActionButton(
                  icon: Icons.directions_outlined,
                  label: context.tr(
                    _road == null ? 'get_distance' : 'get_again',
                  ),
                  onPressed: _from.trim().isEmpty || _to.trim().isEmpty
                      ? null
                      : _getDistance,
                ),
        ),
      ],
    );
  }

  Widget _rateFields(BuildContext context, {required MileageVehicle? vehicle}) {
    final charge = _charge;
    final rate = charge.rate;
    final preset = _preset;
    final bands = preset == null
        ? const <MileageRatePreset>[]
        : mileagePresetBands(preset);
    final rateField = _numberField(
      key: const ValueKey('rate'),
      label: context.tr(
        _unit == MileageUnit.km ? 'rate_per_kilometer' : 'rate_per_mile',
      ),
      initial: rate,
      suffix: widget.formatter.currencySymbolFor(
        currencyId: _expenseCurrencyId,
      ),
      onChanged: (v) {
        // Typed in the expense's currency: the trip's own rate from now on,
        // unless it is what the field already showed.
        if (v != null && v == _charge.rate) return;
        _preset = null;
        _setOwnRate(v);
        _ownCurrencyId = _expenseCurrencyId;
      },
    );
    final stacked = MediaQuery.textScalerOf(context).scale(1) >= 1.3;
    final picker = MileageRatePicker(
      formatter: widget.formatter,
      label: context.tr('published_rate'),
      selected: preset,
      onChanged: _usePreset,
    );
    final unchanged =
        vehicle != null &&
        rate != null &&
        _charged() == vehicle &&
        !_c.isUnsaved(vehicle.id);
    final tripOnly = vehicle != null && _isTripOnly(vehicle);
    final forDate = _presetForDate;
    final convertedFrom = charge.convertedFrom;
    final currency = widget.formatter.currencies[_expenseCurrencyId];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Side by side on a phone too: the picker's text ellipsizes. At a
        // large text size it was cut to a few letters, so it goes under the
        // rate. One Flex, so the field being typed in keeps its place.
        Flex(
          direction: stacked ? Axis.vertical : Axis.horizontal,
          crossAxisAlignment: stacked
              ? CrossAxisAlignment.stretch
              : CrossAxisAlignment.start,
          mainAxisSize: stacked ? MainAxisSize.min : MainAxisSize.max,
          children: [
            Flexible(
              flex: stacked ? 0 : 5,
              fit: FlexFit.tight,
              child: rateField,
            ),
            SizedBox(width: stacked ? 0 : InSpacing.md(context)),
            // The gap the rate's own field keeps, so the two boxes are level.
            Flexible(
              flex: stacked ? 0 : 7,
              fit: FlexFit.tight,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: kFieldVerticalGap,
                ),
                child: picker,
              ),
            ),
          ],
        ),
        if (forDate != null)
          _FieldFoot(
            warning: (
              Icons.event_outlined,
              context.tr('mileage_rate_for_date', {
                'date': widget.formatter.date(widget.date!.toIso()),
                'rate': mileagePresetRateText(
                  context,
                  widget.formatter,
                  forDate,
                ),
              }),
            ),
            action: FieldActionButton(
              key: const ValueKey('mileage-use-rate-for-date'),
              icon: Icons.check,
              label: context.tr('receipt_use'),
              onPressed: () => _usePreset(forDate),
            ),
          ),
        if (bands.length > 1)
          Padding(
            padding: const EdgeInsets.only(top: InSpacing.sm),
            child: SegmentedButton<String>(
              key: const ValueKey('mileage-band'),
              showSelectedIcon: false,
              segments: [
                for (final b in bands)
                  ButtonSegment(
                    value: b.id,
                    label: Text(
                      mileageBandLabel(context, widget.formatter, b, b.band!),
                    ),
                  ),
              ],
              selected: {preset!.id},
              onSelectionChanged: (s) =>
                  _usePreset(mileageRatePresetById(s.single)),
            ),
          ),
        if (convertedFrom != null)
          _FieldFoot(
            source: (
              Icons.currency_exchange,
              context.tr('rate_converted_from', {'rate': convertedFrom}),
            ),
          ),
        if (charge.noExchangeRate)
          _FieldFoot(
            warning: (
              Icons.error_outline,
              context.tr('rate_no_exchange_rate', {
                'currency': currency?.code ?? currency?.name ?? '',
              }),
            ),
          ),
        if (vehicle != null)
          _FieldFoot(
            source: (
              mileageVehicleIcon(vehicle),
              context.tr(
                tripOnly
                    ? 'mileage_rate_trip_only'
                    : unchanged
                    ? 'vehicle_rate'
                    : 'saved_with_vehicle',
                {'name': vehicle.name},
              ),
            ),
          ),
      ],
    );
  }
}

/// The line under a field: where its value came from (or why there is none)
/// at the start, an action on it at the end.
class _FieldFoot extends StatelessWidget {
  const _FieldFoot({this.source, this.warning, this.action});

  final (IconData, String)? source;
  final (IconData, String)? warning;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final note = warning ?? source;
    final color = warning != null ? tokens.warning : tokens.ink3;
    if (note == null && action == null) {
      return const SizedBox(height: InSpacing.xs);
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: InSpacing.xs),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // With no note the action has the whole line.
          Expanded(
            flex: note == null ? 0 : 3,
            child: note == null
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(top: InSpacing.xs),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 1),
                          child: Icon(note.$1, size: 14, color: color),
                        ),
                        const SizedBox(width: InSpacing.xs),
                        Expanded(
                          child: Text(
                            note.$2,
                            style: TextStyle(fontSize: 12.5, color: color),
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
          // Its label wraps rather than pushing the row past the field's
          // width (a long translation, a large text size).
          if (action case final action?) Flexible(flex: 2, child: action),
        ],
      ),
    );
  }
}

/// A value as it was entered, and the unit it was entered in.
class _Entered {
  const _Entered(this.value, this.unit);

  static _Entered? of(Decimal? value, MileageUnit unit) =>
      value == null ? null : _Entered(value, unit);

  final Decimal value;
  final MileageUnit unit;
}
