import 'package:collection/collection.dart';
import 'package:decimal/decimal.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import 'package:admin/domain/expenses/mileage_rates.dart';

/// A trip charged by distance, worked out on the expense form
/// (invoiceninja/invoiceninja#2053, #4809). The server knows nothing of it:
/// what it makes is an ordinary expense's amount and a line of its notes.

enum MileageUnit {
  km('km'),
  mile('mi');

  const MileageUnit(this.id);

  /// Stored, and shown: the abbreviation is the same in every language.
  final String id;

  static MileageUnit? byId(Object? id) {
    for (final unit in values) {
      if (unit.id == id) return unit;
    }
    return null;
  }

  /// What a company in [countryId] (ISO 3166 numeric) measures roads in: miles
  /// in the United States, the United Kingdom, Liberia and Myanmar.
  static MileageUnit forCountry(String countryId) =>
      const {'840', '826', '430', '104'}.contains(countryId) ? mile : km;
}

/// A vehicle the user charges trips for: its own rate, or a statutory one
/// ([MileageRatePreset]) that a new tax year's entry replaces when the user
/// picks it.
///
/// Stored in `flutter_mileage.vehicles`, an object keyed by [id], so each
/// vehicle is its own settings path ([MileageDefaults.vehiclePatch]): saving
/// one never writes over another, even one edited on another device.
@immutable
class MileageVehicle {
  const MileageVehicle({
    required this.id,
    required this.name,
    required this.unit,
    this.presetId,
    this.rate,
    this.currencyId,
    this.startAddress,
    Map<String, Object?> extra = const {},
  }) : _extra = extra;

  /// A new vehicle with a fresh id. With a [preset], its rate and unit are
  /// stored too, so a build that doesn't know the preset still charges it.
  factory MileageVehicle.create({
    required String name,
    required MileageUnit unit,
    MileageRatePreset? preset,
    Decimal? rate,
    String? currencyId,
    String? startAddress,
  }) => MileageVehicle(
    id: const Uuid().v4(),
    name: cappedName(name),
    unit: preset?.unit ?? unit,
    presetId: preset?.id,
    rate: preset?.rate ?? rate,
    currencyId: preset?.currencyId ?? currencyId,
    startAddress: cappedAddress(startAddress),
  );

  static const int maxNameLength = 100;

  /// A start address longer than this is cut: more than any postal address,
  /// and a bound on what one vehicle adds to the user's settings.
  static const int maxAddressLength = 300;

  /// [address] trimmed and cut to [maxAddressLength], or null when blank:
  /// null is "where trips start for every vehicle"
  /// ([MileageDefaults.startAddress]).
  static String? cappedAddress(Object? address) {
    if (address is! String) return null;
    final trimmed = address.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.length <= maxAddressLength) return trimmed;
    return String.fromCharCodes(
      trimmed.runes.take(maxAddressLength),
    ).trimRight();
  }

  /// What an id may be: it is a segment of a dotted settings path, so no dot.
  static final RegExp _idPattern = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

  static String cappedName(String name) {
    final trimmed = name.trim();
    if (trimmed.length <= maxNameLength) return trimmed;
    // Cut on a whole character, never half of a surrogate pair.
    return String.fromCharCodes(trimmed.runes.take(maxNameLength)).trimRight();
  }

  /// [raw] as a vehicle, or null when it can't be one: no usable id or name,
  /// no unit, or no rate (neither a preset this build knows nor its own).
  /// [id] is the key it was stored under, which wins over a stored `id`.
  static MileageVehicle? fromJson(Object? raw, {String? id}) {
    if (raw is! Map) return null;
    final vehicleId = id ?? raw['id'];
    if (vehicleId is! String || !_idPattern.hasMatch(vehicleId)) return null;
    final name = raw['name'];
    if (name is! String || name.trim().isEmpty) return null;
    final storedPreset = raw['preset_id'];
    final presetId = storedPreset is String && _idPattern.hasMatch(storedPreset)
        ? storedPreset
        : null;
    final preset = mileageRatePresetById(presetId);
    final parsedRate = raw['rate'] == null
        ? null
        : Decimal.tryParse('${raw['rate']}');
    final rate = parsedRate != null && parsedRate > Decimal.zero
        ? parsedRate
        : null;
    final unit = MileageUnit.byId(raw['unit']) ?? preset?.unit;
    if (unit == null || (preset == null && rate == null)) return null;
    return MileageVehicle(
      id: vehicleId,
      name: cappedName(name),
      unit: unit,
      presetId: presetId,
      rate: rate,
      currencyId: currencyIdFrom(raw['currency_id']),
      startAddress: cappedAddress(raw['start_address']),
      extra: {
        for (final MapEntry(:key, :value) in raw.entries)
          if (key is String && !_ownKeys.contains(key)) key: value,
      },
    );
  }

  static const Set<String> _ownKeys = {
    'id',
    'name',
    'unit',
    'preset_id',
    'rate',
    'start_address',
    'currency_id',
  };

  /// A stored currency id ('1', '9'), or null for none or junk.
  static String? currencyIdFrom(Object? raw) {
    final id = raw is num ? '${raw.toInt()}' : raw;
    return id is String && RegExp(r'^[0-9]{1,6}$').hasMatch(id) ? id : null;
  }

  final String id;
  final String name;

  /// The unit of the vehicle's own [rate]; a known preset's unit wins
  /// ([effectiveUnit]).
  final MileageUnit unit;

  /// Kept as stored even when this build doesn't know it, so editing the
  /// vehicle here doesn't take a newer build's choice away.
  final String? presetId;

  /// The vehicle's own rate, per [unit]: what it charges without a preset,
  /// or with one this build doesn't know.
  final Decimal? rate;

  /// The currency of the vehicle's own [rate]: the company's when it was
  /// typed (null in a store from before currencies, read as the company's).
  final String? currencyId;

  /// Where this vehicle's trips start (a home address); null when they start
  /// where every vehicle's do ([MileageDefaults.startAddress]).
  final String? startAddress;

  /// Keys a newer build stored on the vehicle, written back unchanged.
  final Map<String, Object?> _extra;

  MileageRatePreset? get preset => mileageRatePresetById(presetId);

  Decimal? get effectiveRate => preset?.rate ?? rate;

  MileageUnit get effectiveUnit => preset?.unit ?? unit;

  /// The currency [effectiveRate] is in: a preset's own, else the one the
  /// vehicle's rate was entered in, else [companyCurrencyId].
  String rateCurrencyId(String companyCurrencyId) =>
      preset?.currencyId ?? currencyId ?? companyCurrencyId;

  /// The vehicle charging [preset]'s rate, or its own (null) from now on.
  MileageVehicle withPreset(MileageRatePreset? preset) => MileageVehicle(
    id: id,
    name: name,
    unit: preset?.unit ?? unit,
    presetId: preset?.id,
    rate: preset?.rate ?? rate,
    currencyId: preset?.currencyId ?? currencyId,
    startAddress: startAddress,
    extra: _extra,
  );

  /// The vehicle charging its own [rate] per [unit] in [currencyId], with no
  /// preset.
  MileageVehicle withRate(
    Decimal rate, {
    MileageUnit? unit,
    String? currencyId,
  }) => MileageVehicle(
    id: id,
    name: name,
    unit: unit ?? this.unit,
    rate: rate,
    currencyId: currencyId ?? this.currencyId,
    startAddress: startAddress,
    extra: _extra,
  );

  MileageVehicle renamed(String name) => MileageVehicle(
    id: id,
    name: cappedName(name),
    unit: unit,
    presetId: presetId,
    rate: rate,
    currencyId: currencyId,
    startAddress: startAddress,
    extra: _extra,
  );

  /// The vehicle starting its trips at [address]; null (or blank) for where
  /// every vehicle's start.
  MileageVehicle withStartAddress(String? address) => MileageVehicle(
    id: id,
    name: name,
    unit: unit,
    presetId: presetId,
    rate: rate,
    currencyId: currencyId,
    startAddress: cappedAddress(address),
    extra: _extra,
  );

  /// As stored under `flutter_mileage.vehicles.<id>`: the key is the id.
  Map<String, Object?> toJson() => {
    ..._extra,
    'name': name,
    'unit': unit.id,
    'preset_id': ?presetId,
    'rate': ?rate?.toString(),
    'currency_id': ?currencyId,
    'start_address': ?startAddress,
  };

  @override
  bool operator ==(Object other) =>
      other is MileageVehicle &&
      other.id == id &&
      other.name == name &&
      other.unit == unit &&
      other.presetId == presetId &&
      other.rate == rate &&
      other.currencyId == currencyId &&
      other.startAddress == startAddress &&
      const DeepCollectionEquality().equals(other._extra, _extra);

  @override
  int get hashCode =>
      Object.hash(id, name, unit, presetId, rate, currencyId, startAddress);

  @override
  String toString() => 'MileageVehicle($id, $name)';
}

/// The rate and unit last used, and the user's vehicles, in
/// `company_user.settings`, so they follow the user and stay with the company
/// whose currency the rates are in. [rate] and [unit] are what a trip charges
/// with no vehicle (and all a store from before vehicles holds).
@immutable
class MileageDefaults {
  const MileageDefaults({
    this.rate,
    this.unit,
    this.currencyId,
    this.vehicles = const [],
    this.defaultVehicleId,
    this.startAddress,
  });

  static const String settingsKey = 'flutter_mileage';

  /// The id of the vehicle made from the rate and unit last used
  /// ([withRememberedVehicle]): fixed, so every device that makes it makes
  /// the same one, and saving it on one is the vehicle the others show.
  static const String rememberedVehicleId = 'remembered';

  /// More than anyone drives; a bound on what a corrupt store can cost.
  static const int maxVehicles = 50;

  factory MileageDefaults.fromSettings(Map<String, dynamic>? settings) {
    final raw = settings?[settingsKey];
    if (raw is! Map) return const MileageDefaults();
    final rate = Decimal.tryParse('${raw['rate']}');
    final defaultId = raw['default_vehicle_id'];
    return MileageDefaults(
      rate: rate != null && rate > Decimal.zero ? rate : null,
      unit: MileageUnit.byId(raw['unit']),
      currencyId: MileageVehicle.currencyIdFrom(raw['currency_id']),
      vehicles: _vehiclesFrom(raw['vehicles']),
      defaultVehicleId: defaultId is String && defaultId.isNotEmpty
          ? defaultId
          : null,
      startAddress: MileageVehicle.cappedAddress(raw['start_address']),
    );
  }

  /// The stored vehicles, by name. An object keyed by id is the shape this
  /// app writes; a list (what PHP makes of an emptied object, or a hand edit)
  /// is read too, each entry carrying its `id`.
  static List<MileageVehicle> _vehiclesFrom(Object? raw) {
    final Iterable<MileageVehicle?> parsed;
    if (raw is Map) {
      parsed = raw.entries.map(
        (e) => e.key is String
            ? MileageVehicle.fromJson(e.value, id: e.key as String)
            : null,
      );
    } else if (raw is List) {
      parsed = raw.map(MileageVehicle.fromJson);
    } else {
      return const [];
    }
    final byId = <String, MileageVehicle>{};
    for (final vehicle in parsed) {
      if (vehicle != null) byId.putIfAbsent(vehicle.id, () => vehicle);
    }
    final sorted = byId.values.toList()
      ..sort((a, b) {
        final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        return byName != 0 ? byName : a.id.compareTo(b.id);
      });
    return List.unmodifiable(sorted.take(maxVehicles));
  }

  final Decimal? rate;
  final MileageUnit? unit;

  /// The currency [rate] was charged in; null in a store from before
  /// currencies, read as the company's.
  final String? currencyId;

  /// By name (case folded), then id.
  final List<MileageVehicle> vehicles;

  /// As stored; it may name a vehicle since removed ([defaultVehicle]).
  final String? defaultVehicleId;

  /// Where trips start (From) for a vehicle with no start of its own; null
  /// for the company's address.
  final String? startAddress;

  /// Where a trip on [vehicle] starts: its own address, else [startAddress];
  /// null for the company's address.
  String? startFor(MileageVehicle? vehicle) =>
      vehicle?.startAddress ?? startAddress;

  /// These defaults with the rate and unit last used as a vehicle named
  /// [name], when there are no vehicles yet: how a store from before vehicles
  /// (or a trip charged with none) becomes the first one. It is stored only
  /// once it is saved or used ([vehiclePatch]); [unit] stands in for a rate
  /// stored without one.
  MileageDefaults withRememberedVehicle({
    required String name,
    required MileageUnit unit,
  }) {
    final rate = this.rate;
    if (vehicles.isNotEmpty || rate == null) return this;
    return MileageDefaults(
      rate: rate,
      unit: this.unit,
      currencyId: currencyId,
      vehicles: [
        MileageVehicle(
          id: rememberedVehicleId,
          name: MileageVehicle.cappedName(name),
          unit: this.unit ?? unit,
          rate: rate,
          currencyId: currencyId,
        ),
      ],
      defaultVehicleId: defaultVehicleId,
      startAddress: startAddress,
    );
  }

  MileageVehicle? vehicleById(String? id) {
    if (id == null) return null;
    for (final vehicle in vehicles) {
      if (vehicle.id == id) return vehicle;
    }
    return null;
  }

  /// The vehicle a new trip starts on: the chosen default while it is still
  /// there, else the first; null with no vehicles.
  MileageVehicle? get defaultVehicle =>
      vehicleById(defaultVehicleId) ??
      (vehicles.isEmpty ? null : vehicles.first);

  /// What a trip on [vehicle] charges per what unit; with none, the rate and
  /// unit last used.
  ({Decimal? rate, MileageUnit? unit}) rateFor(MileageVehicle? vehicle) =>
      vehicle == null
      ? (rate: rate, unit: unit)
      : (rate: vehicle.effectiveRate, unit: vehicle.effectiveUnit);

  /// For `UserSettingsRepository.patchSettings`: the rate and unit last used.
  /// Vehicles are written one at a time ([vehiclePatch]), so a value built
  /// without them takes none away.
  Map<String, Object?> toPatch() => {
    '$settingsKey.rate': rate?.toString(),
    '$settingsKey.unit': unit?.id,
    '$settingsKey.currency_id': currencyId,
  };

  /// Adds [vehicle], or replaces the one with its id, leaving the others.
  static Map<String, Object?> vehiclePatch(MileageVehicle vehicle) => {
    '$settingsKey.vehicles.${vehicle.id}': vehicle.toJson(),
  };

  /// Removes the vehicle [id], and the default when it named that vehicle.
  /// Removing the last one (or the one made from the rate last used) forgets
  /// that rate too, or it would come straight back as the remembered vehicle
  /// ([withRememberedVehicle]).
  Map<String, Object?> removeVehiclePatch(String id) => {
    '$settingsKey.vehicles.$id': null,
    if (defaultVehicleId == id) '$settingsKey.default_vehicle_id': null,
    if (id == rememberedVehicleId || vehicles.every((v) => v.id == id)) ...{
      '$settingsKey.rate': null,
      '$settingsKey.unit': null,
      '$settingsKey.currency_id': null,
    },
  };

  /// Makes [address] where trips start for a vehicle with none of its own;
  /// null (or blank) for the company's address.
  static Map<String, Object?> startAddressPatch(String? address) => {
    '$settingsKey.start_address': MileageVehicle.cappedAddress(address),
  };

  /// Makes [id] the vehicle a new trip starts on; null clears it.
  static Map<String, Object?> defaultVehiclePatch(String? id) => {
    '$settingsKey.default_vehicle_id': id,
  };
}

/// How far a trip was, or null until enough has been entered to say: an
/// odometer reading at each end, else a distance one way ([roundTrip]
/// doubles it). An odometer measures the whole trip, so it is never doubled.
Decimal? mileageDistance({
  required bool odometer,
  Decimal? distance,
  Decimal? odometerStart,
  Decimal? odometerEnd,
  bool roundTrip = false,
}) {
  final Decimal? total;
  if (odometer) {
    total = odometerStart == null || odometerEnd == null
        ? null
        : odometerEnd - odometerStart;
  } else {
    total = distance == null || !roundTrip
        ? distance
        : distance * Decimal.fromInt(2);
  }
  return total == null || total <= Decimal.zero ? null : total;
}

/// What the trip costs, to the currency's [precision]. Null with no distance
/// or no rate.
Decimal? mileageAmount({
  required Decimal? distance,
  required Decimal? rate,
  int precision = 2,
}) => distance == null || rate == null || rate <= Decimal.zero
    ? null
    : (distance * rate).round(scale: precision);

/// The trip as a line of the expense's notes, which print on an invoice the
/// expense is billed on: "Office - Acme: 84 km × 0.3".
String mileageNote({
  required String from,
  required String to,
  required String distance,
  required MileageUnit unit,
  required String rate,
  String? roundTripLabel,
}) {
  final route = [
    from.trim(),
    to.trim(),
  ].where((place) => place.isNotEmpty).join(' - ');
  final sum = '$distance ${unit.id} × $rate';
  return [
    if (route.isNotEmpty) '$route: ',
    sum,
    if (roundTripLabel != null) ' ($roundTripLabel)',
  ].join();
}

/// [notes] with [note] on a line of its own at the end, in place of [previous]
/// — the one this form put there before — while it is still there unchanged.
String notesWithMileage(String notes, String note, {String? previous}) {
  if (previous != null && notes.split('\n').contains(previous)) {
    return notes
        .split('\n')
        .map((line) => line == previous ? note : line)
        .join('\n');
  }
  final kept = notes.trimRight();
  return kept.isEmpty ? note : '$kept\n$note';
}

/// Metres in one [MileageUnit].
double _metresPer(MileageUnit unit) => switch (unit) {
  MileageUnit.km => 1000,
  MileageUnit.mile => 1609.344,
};

/// [rate] per [from] as a rate per [to], to four places: 0.725 a mile is
/// 0.4505 a kilometre.
Decimal mileageRateIn(Decimal rate, MileageUnit from, MileageUnit to) {
  if (from == to) return rate;
  final factor = Decimal.parse('${_metresPer(to) / _metresPer(from)}');
  return (rate * factor).round(scale: 4);
}

/// [distance] in [from] as a distance in [to], to a tenth: 42 miles is
/// 67.6 kilometres.
Decimal mileageDistanceIn(Decimal distance, MileageUnit from, MileageUnit to) {
  if (from == to) return distance;
  final factor = Decimal.parse('${_metresPer(from) / _metresPer(to)}');
  return (distance * factor).round(scale: 1);
}
