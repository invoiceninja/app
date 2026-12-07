import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/expenses/mileage.dart';

Decimal _d(String v) => Decimal.parse(v);

void main() {
  group('distance', () {
    test('one way, or there and back', () {
      expect(mileageDistance(odometer: false, distance: _d('42')), _d('42'));
      expect(
        mileageDistance(odometer: false, distance: _d('42'), roundTrip: true),
        _d('84'),
      );
    });

    test('an odometer measured the whole trip: never doubled', () {
      expect(
        mileageDistance(
          odometer: true,
          odometerStart: _d('45168'),
          odometerEnd: _d('45210.5'),
          roundTrip: true,
          distance: _d('999'),
        ),
        _d('42.5'),
      );
    });

    test('nothing until it can be told', () {
      expect(mileageDistance(odometer: false), isNull);
      expect(mileageDistance(odometer: true, odometerStart: _d('100')), isNull);
      expect(
        mileageDistance(
          odometer: true,
          odometerStart: _d('100'),
          odometerEnd: _d('90'),
        ),
        isNull,
        reason: 'the readings the wrong way round',
      );
    });
  });

  test('the amount is rounded to the currency', () {
    expect(mileageAmount(distance: _d('13'), rate: _d('0.725')), _d('9.43'));
    expect(
      mileageAmount(distance: _d('13'), rate: _d('0.725'), precision: 0),
      _d('9'),
    );
    expect(mileageAmount(distance: _d('13'), rate: null), isNull);
    expect(mileageAmount(distance: _d('13'), rate: Decimal.zero), isNull);
  });

  test('the note names the trip, as far as it was named', () {
    String note(String from, String to, {String? back}) => mileageNote(
      from: from,
      to: to,
      distance: '84',
      unit: MileageUnit.km,
      rate: '0.3',
      roundTripLabel: back,
    );
    expect(note('Office', 'Acme'), 'Office - Acme: 84 km × 0.3');
    expect(note('', ' Acme '), 'Acme: 84 km × 0.3');
    expect(note('', '', back: 'round trip'), '84 km × 0.3 (round trip)');
  });

  test('the note joins the notes, and replaces its own last one', () {
    expect(notesWithMileage('', 'A'), 'A');
    expect(notesWithMileage('Lunch\n', 'A'), 'Lunch\nA');
    expect(notesWithMileage('A\nLunch', 'B', previous: 'A'), 'B\nLunch');
    expect(notesWithMileage('A!', 'B', previous: 'A'), 'A!\nB');
  });

  test('the rate and unit come back from the settings', () {
    const key = MileageDefaults.settingsKey;
    final kept = MileageDefaults.fromSettings(const {
      key: {'rate': '0.725', 'unit': 'mi'},
    });
    expect(kept.rate, _d('0.725'));
    expect(kept.unit, MileageUnit.mile);
    expect(kept.toPatch(), {'$key.rate': '0.725', '$key.unit': 'mi'});
    for (final bad in <Map<String, dynamic>?>[
      null,
      const {},
      const {key: 'x'},
      const {
        key: {'rate': '-1', 'unit': 'furlong'},
      },
    ]) {
      final none = MileageDefaults.fromSettings(bad);
      expect(none.rate, isNull);
      expect(none.unit, isNull);
    }
  });
}
