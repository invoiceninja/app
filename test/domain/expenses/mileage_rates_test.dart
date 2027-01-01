import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/expenses/mileage.dart';
import 'package:admin/domain/expenses/mileage_rates.dart';

Decimal _d(String v) => Decimal.parse(v);

void main() {
  test('ids are unique and safe to store as a settings path segment', () {
    final ids = kMileageRatePresets.map((p) => p.id).toList();
    expect(ids.toSet(), hasLength(ids.length));
    for (final id in ids) {
      expect(id, matches(RegExp(r'^[a-z0-9_]+$')), reason: id);
    }
  });

  test('every preset parses, is positive and cites an official source', () {
    for (final p in kMileageRatePresets) {
      expect(p.rate, greaterThan(Decimal.zero), reason: p.id);
      expect(Uri.parse(p.sourceUrl).scheme, 'https', reason: p.id);
      expect(
        Uri.parse(p.sourceUrl).host,
        anyOf(
          'www.irs.gov',
          'www.gov.uk',
          'www.canada.ca',
          'www.service-public.gouv.fr',
        ),
        reason: p.id,
      );
      expect(p.unit, MileageUnit.forCountry(p.countryId), reason: p.id);
      for (final f in p.annualFormulas) {
        f.perUnit;
        f.fixed;
      }
    }
  });

  // The verified numbers, pinned so an edit to the table is a deliberate one.
  test('the statutory rates', () {
    Map<String, String> rates(String country) => {
      for (final p in kMileageRatePresets.where((p) => p.countryId == country))
        p.id: p.rate.toString(),
    };
    expect(rates('840'), {
      'us_irs_2027': '0.765',
      'us_irs_2026_jul': '0.76',
      'us_irs_2026': '0.725',
      'us_irs_2025': '0.7',
    });
    expect(rates('826'), {
      'gb_hmrc_2026_car_first': '0.55',
      'gb_hmrc_2026_car_over': '0.25',
      'gb_hmrc_2026_motorcycle': '0.24',
      'gb_hmrc_2026_bicycle': '0.2',
      'gb_hmrc_2025_car_first': '0.45',
      'gb_hmrc_2025_car_over': '0.25',
    });
    expect(rates('124'), {
      'ca_cra_2027_first': '0.77',
      'ca_cra_2027_over': '0.71',
      'ca_cra_2027_territories_first': '0.81',
      'ca_cra_2027_territories_over': '0.75',
      'ca_cra_2026_first': '0.73',
      'ca_cra_2026_over': '0.67',
      'ca_cra_2026_territories_first': '0.77',
      'ca_cra_2026_territories_over': '0.71',
    });
    expect(rates('250'), {
      'fr_bareme_2025_3cv': '0.529',
      'fr_bareme_2025_4cv': '0.606',
      'fr_bareme_2025_5cv': '0.636',
      'fr_bareme_2025_6cv': '0.665',
      'fr_bareme_2025_7cv': '0.697',
    });
    expect(
      {for (final p in kMileageRatePresets) p.currencyId},
      {'1', '2', '9', '3'},
    );
  });

  test('a year whose rate changed is split by month, with no gap', () {
    final split = <String, List<MileageRatePreset>>{};
    for (final p in kMileageRatePresets.where((p) => p.months != null)) {
      (split['${p.countryId} ${p.taxYear}'] ??= []).add(p);
    }
    expect(split.keys, ['840 2026']);
    for (final MapEntry(:key, value: parts) in split.entries) {
      expect(
        [
          for (final p in parts)
            for (var m = p.months!.from; m <= p.months!.to; m++) m,
        ]..sort(),
        [for (var m = 1; m <= 12; m++) m],
        reason: key,
      );
    }
    // The id that shipped as the whole of 2026 is the first half's.
    final shipped = mileageRatePresetById('us_irs_2026')!;
    expect(shipped.months, const MileageRateMonths(1, 6));
    expect(mileageRatePresetById('us_irs_2026_jul')!.rate, _d('0.76'));
    expect(mileageRatePresetById('us_irs_2027')!.months, isNull);
  });

  test('bands: the UK and Canada split the year, the US does not', () {
    final car = mileageRatePresetById('gb_hmrc_2026_car_first')!;
    expect(car.band, const MileageRateBand(upTo: 10000));
    expect(car.band!.isFirst, isTrue);
    expect(
      mileageRatePresetById('gb_hmrc_2026_car_over')!.band,
      const MileageRateBand(over: 10000),
    );
    expect(
      mileageRatePresetById('ca_cra_2026_over')!.band,
      const MileageRateBand(over: 5000),
    );
    expect(
      mileageRatePresetById('ca_cra_2026_territories_first')!.region,
      MileageRateRegion.canadianTerritories,
    );
    expect(mileageRatePresetById('us_irs_2026')!.band, isNull);
    expect(
      mileageRatePresetById('gb_hmrc_2026_bicycle')!.vehicle,
      MileageVehicleKind.bicycle,
    );
  });

  test("France: a trip charges the first band; the year's scale is data", () {
    final cv5 = mileageRatePresetById('fr_bareme_2025_5cv')!;
    expect(cv5.fiscalHorsepower, 5);
    expect(cv5.annualFormulas, hasLength(3));
    expect(cv5.rate, cv5.annualFormulas.first.perUnit);
    // service-public.gouv.fr's worked example: 4,000 km at 5 CV is 2,544 €.
    expect(cv5.annualFormulas.first.annual(_d('4000')), _d('2544'));
    // The middle band: (d × 0.357) + 1,395.
    expect(cv5.annualFormulas[1].annual(_d('10000')), _d('4965'));
    // A typo guard: the bands meet at 5,000 km to within 2 € and at
    // 20,000 km to within 20 € (the official scale steps up there by 3-15 €).
    for (final p in kMileageRatePresets.where((p) => p.countryId == '250')) {
      final [first, middle, over] = p.annualFormulas;
      expect(
        (first.annual(_d('5000')) - middle.annual(_d('5000'))).abs(),
        lessThanOrEqualTo(_d('2')),
        reason: p.id,
      );
      final step = over.annual(_d('20000')) - middle.annual(_d('20000'));
      expect(step, greaterThanOrEqualTo(Decimal.zero), reason: p.id);
      expect(step, lessThanOrEqualTo(_d('20')), reason: p.id);
      expect(first.band, const MileageRateBand(upTo: 5000));
      expect(middle.band, const MileageRateBand(over: 5000, upTo: 20000));
      expect(over.band, const MileageRateBand(over: 20000));
    }
  });

  test('lookup by id: unknown, blank and non-string ids find nothing', () {
    expect(mileageRatePresetById('us_irs_2026')!.countryId, '840');
    expect(mileageRatePresetById('us_irs_2099'), isNull);
    expect(mileageRatePresetById(''), isNull);
    expect(mileageRatePresetById(null), isNull);
    expect(mileageRatePresetById(7), isNull);
  });

  test("the company's country first, then the rest in table order", () {
    final uk = mileageRatePresetsFor('826');
    expect(uk, hasLength(kMileageRatePresets.length));
    expect(uk.toSet(), kMileageRatePresets.toSet());
    final ukCount = kMileageRatePresets
        .where((p) => p.countryId == '826')
        .length;
    expect(uk.take(ukCount).every((p) => p.countryId == '826'), isTrue);
    expect(uk.first.id, 'gb_hmrc_2026_car_first');
    expect(
      uk.skip(ukCount).toList(),
      kMileageRatePresets.where((p) => p.countryId != '826').toList(),
    );
    expect(mileageRatePresetsFor('250').first.id, 'fr_bareme_2025_3cv');
    expect(mileageRatePresetsFor('276'), kMileageRatePresets);
    expect(mileageRatePresetsFor(null), kMileageRatePresets);
  });

  test('each country with presets names its authority', () {
    for (final p in kMileageRatePresets) {
      expect(mileageRateAuthority(p.countryId), isNotEmpty, reason: p.id);
    }
    expect(mileageRateAuthority('276'), '');
  });

  test("a band's siblings: the same scale, by distance", () {
    final first = mileageRatePresetById('gb_hmrc_2026_car_first')!;
    expect(mileagePresetBands(first).map((p) => p.id), [
      'gb_hmrc_2026_car_first',
      'gb_hmrc_2026_car_over',
    ]);
    final over = mileageRatePresetById('gb_hmrc_2025_car_over')!;
    expect(mileagePresetBands(over).map((p) => p.id), [
      'gb_hmrc_2025_car_first',
      'gb_hmrc_2025_car_over',
    ]);
    expect(
      mileagePresetBands(
        mileageRatePresetById('ca_cra_2027_first')!,
      ).map((p) => p.id),
      ['ca_cra_2027_first', 'ca_cra_2027_over'],
    );
    final territories = mileageRatePresetById('ca_cra_2026_territories_over')!;
    expect(mileagePresetBands(territories).map((p) => p.id), [
      'ca_cra_2026_territories_first',
      'ca_cra_2026_territories_over',
    ]);
    expect(mileagePresetBands(mileageRatePresetById('us_irs_2026')!), isEmpty);
    expect(
      mileagePresetBands(mileageRatePresetById('gb_hmrc_2026_bicycle')!),
      isEmpty,
    );
  });

  test("France's rows by fiscal horsepower", () {
    final five = mileageRatePresetById('fr_bareme_2025_5cv')!;
    expect(mileagePresetHorsepowers(five).map((p) => p.fiscalHorsepower), [
      3,
      4,
      5,
      6,
      7,
    ]);
    expect(
      mileagePresetHorsepowers(mileageRatePresetById('us_irs_2026')!),
      isEmpty,
    );
  });

  group('the rate on a date', () {
    String? on(String id, Date date) =>
        mileageRatePresetOn(mileageRatePresetById(id)!, date)?.id;

    test('a calendar year, and the part of one the IRS changed', () {
      expect(on('us_irs_2026', const Date(2026, 1, 1)), 'us_irs_2026');
      expect(on('us_irs_2026', const Date(2026, 6, 30)), 'us_irs_2026');
      expect(on('us_irs_2026', const Date(2026, 7, 1)), 'us_irs_2026_jul');
      expect(on('us_irs_2026', const Date(2026, 12, 31)), 'us_irs_2026_jul');
      expect(on('us_irs_2026', const Date(2027, 1, 1)), 'us_irs_2027');
      expect(on('us_irs_2027', const Date(2025, 12, 31)), 'us_irs_2025');
    });

    test("the UK's year turns on 6 April, the band and vehicle kept", () {
      expect(
        on('gb_hmrc_2026_car_over', const Date(2026, 4, 5)),
        'gb_hmrc_2025_car_over',
      );
      expect(
        on('gb_hmrc_2025_car_first', const Date(2026, 4, 6)),
        'gb_hmrc_2026_car_first',
      );
      expect(
        on('gb_hmrc_2025_car_first', const Date(2027, 4, 5)),
        'gb_hmrc_2026_car_first',
      );
      expect(
        on('gb_hmrc_2026_bicycle', const Date(2026, 4, 5)),
        isNull,
        reason: "no bicycle rate for 2025-26 here: never a car's",
      );
    });

    test('a territory keeps its own rates', () {
      expect(
        on('ca_cra_2026_territories_over', const Date(2027, 3, 1)),
        'ca_cra_2027_territories_over',
      );
    });

    test('none where it is not published yet', () {
      expect(on('fr_bareme_2025_5cv', const Date(2026, 5, 1)), isNull);
      expect(on('us_irs_2027', const Date(2024, 5, 1)), isNull);
    });

    test('no two rates of one scale and band cover the same day', () {
      for (final a in kMileageRatePresets) {
        for (final b in kMileageRatePresets) {
          if (a.id == b.id || !a.isSameScaleAs(b) || a.band != b.band) continue;
          expect(
            a.appliesOn(b.period.from) || b.appliesOn(a.period.from),
            isFalse,
            reason: '${a.id} and ${b.id}',
          );
        }
      }
    });

    test('newer: a later period of the same scale, whatever the band', () {
      bool newer(String a, String b) =>
          mileageRatePresetById(a)!.isNewerThan(mileageRatePresetById(b)!);
      expect(newer('us_irs_2026_jul', 'us_irs_2026'), isTrue);
      expect(newer('us_irs_2026', 'us_irs_2026_jul'), isFalse);
      expect(newer('us_irs_2026', 'us_irs_2026'), isFalse);
      expect(newer('gb_hmrc_2026_car_over', 'gb_hmrc_2025_car_first'), isTrue);
      expect(newer('us_irs_2027', 'ca_cra_2026_first'), isFalse);
    });
  });
}
