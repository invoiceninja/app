import 'package:decimal/decimal.dart';
import 'package:flutter/foundation.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/expenses/mileage.dart';

/// Statutory per-distance rates a mileage vehicle can charge at, so a user
/// picks "HMRC, car, first 10,000 miles" instead of typing 0.55 (and typing
/// last year's number in January). Every number was read off the official
/// source named in [MileageRatePreset.sourceUrl], on the date noted with it.
///
/// A preset's [MileageRatePreset.id] is stored in `flutter_mileage`, so it is
/// never renamed and never reused: a new tax year is a new entry. A build that
/// doesn't know an id (a newer one wrote it) falls back to the vehicle's own
/// rate ([MileageVehicle.effectiveRate]).

/// What a rate is for. The UK's rates differ by vehicle; the others are cars
/// (and vans, pickups) only.
enum MileageVehicleKind { car, motorcycle, bicycle }

/// Where in a country a rate applies, where it isn't the whole country.
enum MileageRateRegion {
  /// Canada's three territories: Yukon, the Northwest Territories, Nunavut.
  canadianTerritories,
}

/// The stretch of a tax year's distance a rate applies to: over [over] (0 for
/// the first unit) up to and including [upTo] (null: no limit).
@immutable
class MileageRateBand {
  const MileageRateBand({this.over = 0, this.upTo});

  final int over;
  final int? upTo;

  bool get isFirst => over == 0;

  @override
  bool operator ==(Object other) =>
      other is MileageRateBand && other.over == over && other.upTo == upTo;

  @override
  int get hashCode => Object.hash(over, upTo);
}

/// The months of a tax year a rate applies to, both included (1 is January),
/// where the authority changed it during the year: the IRS did in July 2026.
@immutable
class MileageRateMonths {
  const MileageRateMonths(this.from, this.to);

  final int from;
  final int to;

  @override
  bool operator ==(Object other) =>
      other is MileageRateMonths && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(from, to);
}

/// A year's total allowance for a band of distance, as France writes it:
/// `d × perUnit + fixed`, where `d` is the whole year's distance (not only the
/// part inside the band).
@immutable
class MileageRateFormula {
  const MileageRateFormula({
    required this.band,
    required String perUnit,
    String fixed = '0',
  }) : _perUnit = perUnit,
       _fixed = fixed;

  final MileageRateBand band;
  final String _perUnit;
  final String _fixed;

  Decimal get perUnit => Decimal.parse(_perUnit);
  Decimal get fixed => Decimal.parse(_fixed);

  /// The year's allowance for [distance] (the whole year's), in the preset's
  /// currency, unrounded.
  Decimal annual(Decimal distance) => distance * perUnit + fixed;
}

@immutable
class MileageRatePreset {
  const MileageRatePreset({
    required this.id,
    required this.countryId,
    required this.currencyId,
    required this.unit,
    required this.taxYear,
    required String rate,
    required this.sourceUrl,
    this.vehicle = MileageVehicleKind.car,
    this.months,
    this.band,
    this.region,
    this.fiscalHorsepower,
    this.annualFormulas = const [],
  }) : _rate = rate;

  /// Stored in the user's settings: never renamed, never reused.
  final String id;

  /// ISO 3166 numeric, as `company.settings.country_id` and
  /// [MileageUnit.forCountry] have it ('840' is the United States).
  final String countryId;

  /// The app's (server's) currency id: '1' USD, '2' GBP, '3' EUR, '9' CAD.
  final String currencyId;

  final MileageUnit unit;

  /// The tax year the rate is for, as the source writes it: '2026' for a
  /// calendar year, '2026-27' for the UK's year from 6 April. France's is the
  /// year of the income it is declared with.
  final String taxYear;

  /// The part of [taxYear] the rate is for; null when it is the whole year's.
  final MileageRateMonths? months;

  final String _rate;

  /// Per [unit], in the [currencyId] currency. For France, the first band's
  /// coefficient: what one trip is charged at.
  Decimal get rate => Decimal.parse(_rate);

  final MileageVehicleKind vehicle;

  /// The stretch of the year's distance this rate is for; null when one rate
  /// covers every mile.
  final MileageRateBand? band;

  final MileageRateRegion? region;

  /// France's puissance administrative (CV). 3 is "3 CV and less", 7 is
  /// "7 CV and more".
  final int? fiscalHorsepower;

  /// The whole year's scale, every band (France). [rate] is the first band's
  /// `perUnit`; the later bands only work out a year's total.
  final List<MileageRateFormula> annualFormulas;

  final String sourceUrl;

  /// The first and last day the rate is for: a calendar year or the part of
  /// one in [months], and the UK's year from 6 April to 5 April.
  ({Date from, Date to}) get period {
    final year = int.parse(taxYear.substring(0, 4));
    if (countryId == '826') {
      return (from: Date(year, 4, 6), to: Date(year + 1, 4, 5));
    }
    final last = months?.to ?? 12;
    return (
      from: Date(year, months?.from ?? 1, 1),
      to: last == 12 ? Date(year, 12, 31) : Date(year, last + 1, 1).addDays(-1),
    );
  }

  bool appliesOn(Date date) {
    final (:from, :to) = period;
    return from.compareTo(date) <= 0 && to.compareTo(date) >= 0;
  }

  /// Whether the two are one authority's rate for the same vehicle and place,
  /// in any year and for any stretch of the year's distance.
  bool isSameScaleAs(MileageRatePreset other) =>
      other.countryId == countryId &&
      other.vehicle == vehicle &&
      other.region == region &&
      other.fiscalHorsepower == fiscalHorsepower;

  /// Whether this is the same rate as [other] from a later year, or from later
  /// in the year.
  bool isNewerThan(MileageRatePreset other) =>
      isSameScaleAs(other) && period.from.compareTo(other.period.from) > 0;

  @override
  String toString() => 'MileageRatePreset($id)';
}

const _irs2027 =
    'https://www.irs.gov/newsroom/irs-sets-an-increase-in-the-business-standard-mileage-rate-to-76-point-5-cents-per-mile-for-2027';
const _irsRates =
    'https://www.irs.gov/tax-professionals/standard-mileage-rates';
const _irs2026 =
    'https://www.irs.gov/newsroom/irs-sets-2026-business-standard-mileage-rate-at-725-cents-per-mile-up-25-cents';
const _irs2025 = 'https://www.irs.gov/pub/irs-drop/n-25-05.pdf';
const _hmrc =
    'https://www.gov.uk/government/publications/rates-and-allowances-travel-mileage-and-fuel-allowances/travel-mileage-and-fuel-rates-and-allowances';
const _cra =
    'https://www.canada.ca/en/revenue-agency/services/tax/businesses/topics/payroll/benefits-allowances/automobile/automobile-motor-vehicle-allowances.html';
const _finance2027 =
    'https://www.canada.ca/en/department-finance/news/2026/12/government-announces-the-2027-automobile-deduction-limits-and-expense-benefit-rates-for-businesses.html';
const _france =
    'https://www.service-public.gouv.fr/particuliers/actualites/A14686';

const _hmrcFirst = MileageRateBand(upTo: 10000);
const _hmrcOver = MileageRateBand(over: 10000);
const _craFirst = MileageRateBand(upTo: 5000);
const _craOver = MileageRateBand(over: 5000);
const _frFirst = MileageRateBand(upTo: 5000);
const _frMiddle = MileageRateBand(over: 5000, upTo: 20000);
const _frOver = MileageRateBand(over: 20000);

/// Every preset, grouped by country, the newest first within each.
const List<MileageRatePreset> kMileageRatePresets = [
  // United States: IRS business standard mileage rate, all business miles.
  // 2027: IR-2026-155 / Notice 2027-2 — 76.5 cents. Checked 2026-12-31.
  MileageRatePreset(
    id: 'us_irs_2027',
    countryId: '840',
    currencyId: '1',
    unit: MileageUnit.mile,
    taxYear: '2027',
    rate: '0.765',
    sourceUrl: _irs2027,
  ),
  // 2026 changed in the middle of the year, as 2011 and 2022 did: 76 cents
  // from 1 July (IR-2026-29), 72.5 cents before it (IR-2025-128 / Notice
  // 2026-10). `us_irs_2026` shipped alone, as the whole year's, so it stays the
  // first half's. Checked 2026-12-31.
  MileageRatePreset(
    id: 'us_irs_2026_jul',
    countryId: '840',
    currencyId: '1',
    unit: MileageUnit.mile,
    taxYear: '2026',
    months: MileageRateMonths(7, 12),
    rate: '0.76',
    sourceUrl: _irsRates,
  ),
  MileageRatePreset(
    id: 'us_irs_2026',
    countryId: '840',
    currencyId: '1',
    unit: MileageUnit.mile,
    taxYear: '2026',
    months: MileageRateMonths(1, 6),
    rate: '0.725',
    sourceUrl: _irs2026,
  ),
  // 2025: Notice 2025-5 — 70 cents. Checked 2026-12-14.
  MileageRatePreset(
    id: 'us_irs_2025',
    countryId: '840',
    currencyId: '1',
    unit: MileageUnit.mile,
    taxYear: '2025',
    rate: '0.70',
    sourceUrl: _irs2025,
  ),

  // United Kingdom: HMRC approved mileage allowance payments (AMAPs). Cars
  // and vans rose from 45p to 55p for the first 10,000 business miles from
  // 6 April 2026 (announced 21 May 2026, retrospective); everything else is
  // unchanged. GOV.UK rates page, updated 21 May 2026. Checked 2026-12-14.
  MileageRatePreset(
    id: 'gb_hmrc_2026_car_first',
    countryId: '826',
    currencyId: '2',
    unit: MileageUnit.mile,
    taxYear: '2026-27',
    rate: '0.55',
    band: _hmrcFirst,
    sourceUrl: _hmrc,
  ),
  MileageRatePreset(
    id: 'gb_hmrc_2026_car_over',
    countryId: '826',
    currencyId: '2',
    unit: MileageUnit.mile,
    taxYear: '2026-27',
    rate: '0.25',
    band: _hmrcOver,
    sourceUrl: _hmrc,
  ),
  MileageRatePreset(
    id: 'gb_hmrc_2026_motorcycle',
    countryId: '826',
    currencyId: '2',
    unit: MileageUnit.mile,
    taxYear: '2026-27',
    rate: '0.24',
    vehicle: MileageVehicleKind.motorcycle,
    sourceUrl: _hmrc,
  ),
  MileageRatePreset(
    id: 'gb_hmrc_2026_bicycle',
    countryId: '826',
    currencyId: '2',
    unit: MileageUnit.mile,
    taxYear: '2026-27',
    rate: '0.20',
    vehicle: MileageVehicleKind.bicycle,
    sourceUrl: _hmrc,
  ),
  // The same page's "2011 to 2026" table: cars and vans before 6 April 2026.
  MileageRatePreset(
    id: 'gb_hmrc_2025_car_first',
    countryId: '826',
    currencyId: '2',
    unit: MileageUnit.mile,
    taxYear: '2025-26',
    rate: '0.45',
    band: _hmrcFirst,
    sourceUrl: _hmrc,
  ),
  MileageRatePreset(
    id: 'gb_hmrc_2025_car_over',
    countryId: '826',
    currencyId: '2',
    unit: MileageUnit.mile,
    taxYear: '2025-26',
    rate: '0.25',
    band: _hmrcOver,
    sourceUrl: _hmrc,
  ),

  // Canada: reasonable per-kilometre allowance. 2027: Department of Finance
  // release of 22 December 2026, from 1 January 2027. Checked 2026-12-31.
  MileageRatePreset(
    id: 'ca_cra_2027_first',
    countryId: '124',
    currencyId: '9',
    unit: MileageUnit.km,
    taxYear: '2027',
    rate: '0.77',
    band: _craFirst,
    sourceUrl: _finance2027,
  ),
  MileageRatePreset(
    id: 'ca_cra_2027_over',
    countryId: '124',
    currencyId: '9',
    unit: MileageUnit.km,
    taxYear: '2027',
    rate: '0.71',
    band: _craOver,
    sourceUrl: _finance2027,
  ),
  MileageRatePreset(
    id: 'ca_cra_2027_territories_first',
    countryId: '124',
    currencyId: '9',
    unit: MileageUnit.km,
    taxYear: '2027',
    rate: '0.81',
    band: _craFirst,
    region: MileageRateRegion.canadianTerritories,
    sourceUrl: _finance2027,
  ),
  MileageRatePreset(
    id: 'ca_cra_2027_territories_over',
    countryId: '124',
    currencyId: '9',
    unit: MileageUnit.km,
    taxYear: '2027',
    rate: '0.75',
    band: _craOver,
    region: MileageRateRegion.canadianTerritories,
    sourceUrl: _finance2027,
  ),
  // 2026 (Department of
  // Finance release of 14 January 2026; the CRA's allowances page lists the
  // same). Checked 2026-12-14.
  MileageRatePreset(
    id: 'ca_cra_2026_first',
    countryId: '124',
    currencyId: '9',
    unit: MileageUnit.km,
    taxYear: '2026',
    rate: '0.73',
    band: _craFirst,
    sourceUrl: _cra,
  ),
  MileageRatePreset(
    id: 'ca_cra_2026_over',
    countryId: '124',
    currencyId: '9',
    unit: MileageUnit.km,
    taxYear: '2026',
    rate: '0.67',
    band: _craOver,
    sourceUrl: _cra,
  ),
  MileageRatePreset(
    id: 'ca_cra_2026_territories_first',
    countryId: '124',
    currencyId: '9',
    unit: MileageUnit.km,
    taxYear: '2026',
    rate: '0.77',
    band: _craFirst,
    region: MileageRateRegion.canadianTerritories,
    sourceUrl: _cra,
  ),
  MileageRatePreset(
    id: 'ca_cra_2026_territories_over',
    countryId: '124',
    currencyId: '9',
    unit: MileageUnit.km,
    taxYear: '2026',
    rate: '0.71',
    band: _craOver,
    region: MileageRateRegion.canadianTerritories,
    sourceUrl: _cra,
  ),

  // France: barème kilométrique for cars (thermal, hybrid, hydrogen), for
  // 2025 income declared in 2026 — not revalued since the arrêté of
  // 27 March 2023, so the same as 2022-2024. The full table is BOFiP's
  // https://bofip.impots.gouv.fr/bofip/2185-PGP.html/identifiant=BOI-BAREME-000001-20230720
  // (2022 income); service-public.gouv.fr A14686 of 9 April 2026 confirms the
  // freeze for 2025 income and repeats the 5 CV row. The 2026-income scale is published in spring 2027. An
  // electric car's amount is 20 % more; not applied here. Checked 2026-12-14.
  MileageRatePreset(
    id: 'fr_bareme_2025_3cv',
    countryId: '250',
    currencyId: '3',
    unit: MileageUnit.km,
    taxYear: '2025',
    rate: '0.529',
    fiscalHorsepower: 3,
    annualFormulas: [
      MileageRateFormula(band: _frFirst, perUnit: '0.529'),
      MileageRateFormula(band: _frMiddle, perUnit: '0.316', fixed: '1065'),
      MileageRateFormula(band: _frOver, perUnit: '0.370'),
    ],
    sourceUrl: _france,
  ),
  MileageRatePreset(
    id: 'fr_bareme_2025_4cv',
    countryId: '250',
    currencyId: '3',
    unit: MileageUnit.km,
    taxYear: '2025',
    rate: '0.606',
    fiscalHorsepower: 4,
    annualFormulas: [
      MileageRateFormula(band: _frFirst, perUnit: '0.606'),
      MileageRateFormula(band: _frMiddle, perUnit: '0.340', fixed: '1330'),
      MileageRateFormula(band: _frOver, perUnit: '0.407'),
    ],
    sourceUrl: _france,
  ),
  MileageRatePreset(
    id: 'fr_bareme_2025_5cv',
    countryId: '250',
    currencyId: '3',
    unit: MileageUnit.km,
    taxYear: '2025',
    rate: '0.636',
    fiscalHorsepower: 5,
    annualFormulas: [
      MileageRateFormula(band: _frFirst, perUnit: '0.636'),
      MileageRateFormula(band: _frMiddle, perUnit: '0.357', fixed: '1395'),
      MileageRateFormula(band: _frOver, perUnit: '0.427'),
    ],
    sourceUrl: _france,
  ),
  MileageRatePreset(
    id: 'fr_bareme_2025_6cv',
    countryId: '250',
    currencyId: '3',
    unit: MileageUnit.km,
    taxYear: '2025',
    rate: '0.665',
    fiscalHorsepower: 6,
    annualFormulas: [
      MileageRateFormula(band: _frFirst, perUnit: '0.665'),
      MileageRateFormula(band: _frMiddle, perUnit: '0.374', fixed: '1457'),
      MileageRateFormula(band: _frOver, perUnit: '0.447'),
    ],
    sourceUrl: _france,
  ),
  MileageRatePreset(
    id: 'fr_bareme_2025_7cv',
    countryId: '250',
    currencyId: '3',
    unit: MileageUnit.km,
    taxYear: '2025',
    rate: '0.697',
    fiscalHorsepower: 7,
    annualFormulas: [
      MileageRateFormula(band: _frFirst, perUnit: '0.697'),
      MileageRateFormula(band: _frMiddle, perUnit: '0.394', fixed: '1515'),
      MileageRateFormula(band: _frOver, perUnit: '0.470'),
    ],
    sourceUrl: _france,
  ),
];

/// The preset stored as [id], or null for none or one this build doesn't know.
MileageRatePreset? mileageRatePresetById(Object? id) {
  if (id is! String || id.isEmpty) return null;
  for (final preset in kMileageRatePresets) {
    if (preset.id == id) return preset;
  }
  return null;
}

/// What [preset] is on [date]: the same rate (authority, vehicle, place and
/// stretch of the year's distance) as published for that day, [preset] itself
/// where that is the one. Null where the app has none for it: a year before the
/// first one here, or one not published yet.
MileageRatePreset? mileageRatePresetOn(MileageRatePreset preset, Date date) {
  if (preset.appliesOn(date)) return preset;
  for (final p in kMileageRatePresets) {
    if (p.isSameScaleAs(preset) && p.band == preset.band && p.appliesOn(date)) {
      return p;
    }
  }
  return null;
}

/// Every preset, those for [countryId] (the company's, ISO 3166 numeric)
/// first, each group in the table's order (newest tax year first).
List<MileageRatePreset> mileageRatePresetsFor(String? countryId) => [
  ...kMileageRatePresets.where((p) => p.countryId == countryId),
  ...kMileageRatePresets.where((p) => p.countryId != countryId),
];

/// Who publishes [countryId]'s rates, as the authority names itself (never
/// translated): what a preset is listed under. Empty for a country with none.
String mileageRateAuthority(String countryId) => switch (countryId) {
  '840' => 'IRS',
  '826' => 'HMRC',
  '124' => 'CRA',
  '250' => 'Barème kilométrique',
  _ => '',
};

/// The bands of [preset]'s scale, by distance: the presets that differ from it
/// only in [MileageRatePreset.band] (HMRC's first 10,000 miles and over, the
/// CRA's first 5,000 km and over), [preset] among them. A trip is charged at
/// the band the user picks for it: the app never adds up a year's distance to
/// move to the next band itself. Empty for a rate with no bands.
List<MileageRatePreset> mileagePresetBands(MileageRatePreset preset) {
  if (preset.band == null) return const [];
  return [
    for (final p in kMileageRatePresets)
      if (p.band != null &&
          p.countryId == preset.countryId &&
          p.taxYear == preset.taxYear &&
          p.months == preset.months &&
          p.vehicle == preset.vehicle &&
          p.region == preset.region &&
          p.fiscalHorsepower == preset.fiscalHorsepower)
        p,
  ]..sort((a, b) => a.band!.over.compareTo(b.band!.over));
}

/// The fiscal horsepower rows of [preset]'s scale (France), smallest first,
/// [preset] among them. Empty for a rate that doesn't depend on it.
List<MileageRatePreset> mileagePresetHorsepowers(MileageRatePreset preset) {
  if (preset.fiscalHorsepower == null) return const [];
  return [
    for (final p in kMileageRatePresets)
      if (p.fiscalHorsepower != null &&
          p.countryId == preset.countryId &&
          p.taxYear == preset.taxYear &&
          p.months == preset.months &&
          p.vehicle == preset.vehicle)
        p,
  ]..sort((a, b) => a.fiscalHorsepower!.compareTo(b.fiscalHorsepower!));
}
