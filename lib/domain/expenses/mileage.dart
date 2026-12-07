import 'package:decimal/decimal.dart';
import 'package:flutter/foundation.dart';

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

/// The rate and unit last used, in `company_user.settings`, so they follow the
/// user and stay with the company whose currency the rate is in.
@immutable
class MileageDefaults {
  const MileageDefaults({this.rate, this.unit});

  static const String settingsKey = 'flutter_mileage';

  factory MileageDefaults.fromSettings(Map<String, dynamic>? settings) {
    final raw = settings?[settingsKey];
    if (raw is! Map) return const MileageDefaults();
    final rate = Decimal.tryParse('${raw['rate']}');
    return MileageDefaults(
      rate: rate != null && rate > Decimal.zero ? rate : null,
      unit: MileageUnit.byId(raw['unit']),
    );
  }

  final Decimal? rate;
  final MileageUnit? unit;

  /// For `UserSettingsRepository.patchSettings`.
  Map<String, Object?> toPatch() => {
    '$settingsKey.rate': rate?.toString(),
    '$settingsKey.unit': unit?.id,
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
