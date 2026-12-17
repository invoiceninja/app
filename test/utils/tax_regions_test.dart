import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/value/country.dart';
import 'package:admin/utils/tax_regions.dart';

Country _country(String id, String iso2) => Country(
  id: id,
  name: iso2,
  iso2: iso2,
  iso3: '',
  swapCurrencySymbol: false,
  thousandSeparator: ',',
  decimalSeparator: '.',
  swapPostalCode: false,
);

/// A slice of the statics `countries`, as the server sends them.
final _statics = {
  for (final c in [
    _country('276', 'DE'),
    _country('250', 'FR'),
    _country('724', 'ES'),
    _country('578', 'NO'),
    _country('840', 'US'),
    _country('36', 'AU'),
    _country('826', 'GB'),
    _country('20', 'AD'),
    _country('124', 'CA'),
  ])
    c.id: c,
};

/// Pins the country → SellerSubregion routing table to React's
/// `useCalculateTaxesRegion.ts` + `SellerSubregion.tsx` behaviour. If the
/// React source list changes upstream, this test fails and the port stays
/// honest.
void main() {
  group('sellerSubregionForCountryId', () {
    test('US (country_id=840) routes to the US-state picker', () {
      expect(sellerSubregionForCountryId('840'), SellerSubregionKind.us);
    });

    test('AU (country_id=36) routes to the disabled AU placeholder', () {
      expect(sellerSubregionForCountryId('36'), SellerSubregionKind.australia);
    });

    test(
      'GB / UK (country_id=826) routes to the GB placeholder + is supported',
      () {
        expect(sellerSubregionForCountryId('826'), SellerSubregionKind.britain);
        // React `useCalculateTaxesRegion` lists GB as a supported seller. Post-
        // Brexit it is NOT in the EU set, so it must be listed explicitly or UK
        // companies never see the Calculate Taxes toggle.
        expect(kCalculateTaxesSupportedCountries.contains('GB'), isTrue);
      },
    );

    test(
      'AD / Andorra (country_id=20) routes to the disabled AD placeholder',
      () {
        // React `useCalculateTaxesRegion` lists AD as a supported seller.
        expect(sellerSubregionForCountryId('20'), SellerSubregionKind.andorra);
        expect(kCalculateTaxesSupportedCountries.contains('AD'), isTrue);
      },
    );

    test('null / empty country_id renders no picker', () {
      expect(sellerSubregionForCountryId(null), SellerSubregionKind.none);
      expect(sellerSubregionForCountryId(''), SellerSubregionKind.none);
    });

    test('unknown country_id renders no picker', () {
      expect(sellerSubregionForCountryId('999999'), SellerSubregionKind.none);
    });
  });

  group('an EU / EEA company resolves through the statics', () {
    // The fallback map holds only the four special-cased countries, so an EU
    // id like Germany's 276 used to resolve to nothing: Calculate Taxes was
    // hidden for every EU company and Seller Subregion never showed.
    for (final id in const ['276', '250', '724', '578']) {
      test('country_id $id → Calculate Taxes + the EU picker', () {
        expect(
          calculateTaxesAvailableForCountryId(id, countries: _statics),
          isTrue,
        );
        expect(
          sellerSubregionForCountryId(id, countries: _statics),
          SellerSubregionKind.eu,
        );
      });
    }

    test('the special-cased countries still route as before', () {
      expect(
        sellerSubregionForCountryId('840', countries: _statics),
        SellerSubregionKind.us,
      );
      expect(
        sellerSubregionForCountryId('826', countries: _statics),
        SellerSubregionKind.britain,
      );
      expect(calculateTaxesAvailableForCountryId('36'), isTrue);
    });

    test('an unsupported country stays off', () {
      expect(
        calculateTaxesAvailableForCountryId('124', countries: _statics),
        isFalse,
      );
      expect(
        sellerSubregionForCountryId('124', countries: _statics),
        SellerSubregionKind.none,
      );
      expect(calculateTaxesAvailableForCountryId(null), isFalse);
    });
  });

  group('region constants', () {
    test('kTaxRegionOrder matches React `CalculateTaxes.tsx`', () {
      expect(kTaxRegionOrder, ['US', 'EU', 'UK', 'AU', 'AD', 'SG']);
    });

    test('kTaxRegionsWithSalesThreshold is EU + UK + SG', () {
      // React renders the sales-above-threshold toggle for EURegions,
      // UKRegions, and SGRegions (`showSalesAboveThreshold`); US / AU / AD do
      // not.
      expect(kTaxRegionsWithSalesThreshold, {'EU', 'UK', 'SG'});
    });

    test('kEuCalculateTaxesCountries covers all React EU/EEA ISO codes', () {
      // 33 codes — 32 in `eu-countries.ts` (Spain has 3 sub-territories)
      // plus the EU/EEA non-EU members (NO/IS/LI). Match the React
      // canonical list exactly so the picker offers the same options.
      expect(kEuCalculateTaxesCountries.keys.toSet(), {
        'AT',
        'BE',
        'BG',
        'HR',
        'CY',
        'CZ',
        'DK',
        'EE',
        'FI',
        'FR',
        'DE',
        'GR',
        'HU',
        'IE',
        'IT',
        'LV',
        'LT',
        'LU',
        'NO',
        'IS',
        'LI',
        'MT',
        'NL',
        'PL',
        'PT',
        'RO',
        'SK',
        'SI',
        'ES',
        'ES-CN',
        'ES-ML',
        'ES-CE',
        'SE',
      });
    });

    test('kUsStates contains 50 states + DC', () {
      expect(kUsStates.length, 51);
      expect(kUsStates.containsKey('CA'), isTrue);
      expect(kUsStates.containsKey('DC'), isTrue);
    });
  });
}
